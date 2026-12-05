package cn.qingliao.qingliao

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager

/** Protects the existing Flutter connection; never owns credentials or replays a request. */
class BackgroundReplyService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var wakeLock: PowerManager.WakeLock? = null
    private var requestId: String? = null
    private var ending = false
    private val deadline = Runnable { interrupt("timeout") }

    companion object {
        private const val CHANNEL = "aliya_background_reply"
        private const val RESULT_CHANNEL = "aliya_reply_result"
        private const val ACTIVE_NOTIFICATION = 810
        private const val RESULT_NOTIFICATION = 811
        private const val START = "cn.qingliao.REPLY_START"
        private const val STOP = "cn.qingliao.REPLY_STOP"
        private const val LIMIT_MS = 30L * 60 * 1000
        private data class Task(val id: String, var stage: String)
        // Accessed only on Android's main thread, including the MethodChannel handler.
        private var desired: Task? = null
        private var instance: BackgroundReplyService? = null
        var appVisible = false
        var onInterrupted: ((String, String) -> Unit)? = null

        fun begin(context: Context, id: String) {
            require(id.isNotEmpty() && id.length <= 100)
            desired = Task(id, "正在准备，可切换应用或锁屏")
            val service = instance
            if (service != null && !service.ending) {
                service.activate(desired!!)
            } else {
                try {
                    context.startForegroundService(Intent(context, BackgroundReplyService::class.java).setAction(START))
                } catch (e: Exception) {
                    if (desired?.id == id) desired = null
                    throw e
                }
            }
        }

        fun update(id: String, stage: String) {
            val task = desired ?: return
            if (task.id != id) return
            task.stage = stage.take(80)
            instance?.takeUnless { it.ending }?.let {
                it.manager().notify(ACTIVE_NOTIFICATION, it.notification(task.stage, task.id))
            }
        }

        fun finish(id: String, status: String) {
            if (desired?.id != id) return
            desired = null
            instance?.finishService(status)
        }
    }

    private fun manager() = getSystemService(NotificationManager::class.java)

    override fun onCreate() {
        super.onCreate()
        instance = this
        manager().createNotificationChannel(NotificationChannel(CHANNEL, "后台思考", NotificationManager.IMPORTANCE_LOW))
        manager().createNotificationChannel(NotificationChannel(RESULT_CHANNEL, "回复完成", NotificationManager.IMPORTANCE_DEFAULT))
    }

    private fun openApp(): PendingIntent = PendingIntent.getActivity(
        this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )

    private fun notification(stage: String, id: String): Notification {
        val stop = PendingIntent.getService(this, 1,
            Intent(this, BackgroundReplyService::class.java).setAction(STOP).putExtra("id", id),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_reply_notification)
            .setContentTitle("EZ Aliya · 后台思考")
            .setContentText(stage)
            .setContentIntent(openApp())
            .setOngoing(true).setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .addAction(Notification.Action.Builder(null, "停止生成", stop).build())
            .build()
    }

    private fun activate(task: Task) {
        ending = false
        requestId = task.id
        val notification = notification(task.stage, task.id)
        if (Build.VERSION.SDK_INT >= 29) startForeground(ACTIVE_NOTIFICATION, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        else startForeground(ACTIVE_NOTIFICATION, notification)
        manager().cancel(RESULT_NOTIFICATION)
        handler.removeCallbacks(deadline)
        handler.postDelayed(deadline, LIMIT_MS)
        releaseWakeLock()
        wakeLock = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "EZAliya:reply")
            .apply { setReferenceCounted(false); acquire(LIMIT_MS + 5000) }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            if (intent.getStringExtra("id") == desired?.id) interrupt("stopped")
            else if (desired == null) stopSelf()
            return START_NOT_STICKY
        }
        val task = desired
        if (task == null) {
            // A quick cancellation can arrive before Android delivers the start command.
            startForeground(ACTIVE_NOTIFICATION, notification("正在结束", ""))
            finishService("stopped")
        } else activate(task)
        return START_NOT_STICKY
    }

    private fun interrupt(reason: String) {
        val id = desired?.id ?: requestId
        desired = null
        finishService(reason)
        if (id != null) onInterrupted?.invoke(id, reason)
    }

    private fun finishService(status: String) {
        ending = true
        handler.removeCallbacks(deadline)
        releaseWakeLock()
        stopForeground(STOP_FOREGROUND_REMOVE)
        if (!appVisible && status in listOf("completed", "failed", "timeout")) {
            val text = when (status) {
                "completed" -> "回复或文件内容已准备好，点击查看"
                "timeout" -> "后台运行已达时限，点击查看已保存内容"
                else -> "本次回复未完成，点击查看并重试"
            }
            try {
                manager().notify(RESULT_NOTIFICATION, Notification.Builder(this, RESULT_CHANNEL)
                    .setSmallIcon(R.drawable.ic_reply_notification).setContentTitle("EZ Aliya")
                    .setContentText(text).setContentIntent(openApp()).setAutoCancel(true)
                    .setVisibility(Notification.VISIBILITY_PRIVATE).build())
            } catch (_: SecurityException) { /* Notification permission may be denied. */ }
        }
        stopSelf()
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
    }

    override fun onTimeout(startId: Int, fgsType: Int) { interrupt("timeout") }
    override fun onTaskRemoved(rootIntent: Intent?) { interrupt("stopped") }
    override fun onDestroy() {
        handler.removeCallbacks(deadline)
        releaseWakeLock()
        if (instance === this) instance = null
        // An unexpected service stop must also stop the Flutter connection.
        val task = desired
        if (!ending && task?.id == requestId) {
            desired = null
            onInterrupted?.invoke(task!!.id, "stopped")
        }
        super.onDestroy()
    }
    override fun onBind(intent: Intent?): IBinder? = null
}
