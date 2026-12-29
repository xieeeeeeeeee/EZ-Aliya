package cn.qingliao.qingliao

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.provider.OpenableColumns
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.Xml
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.security.KeyStore
import java.util.concurrent.Executors
import java.util.zip.ZipInputStream
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.xmlpull.v1.XmlPullParser
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.text.PDFTextStripper

class MainActivity : FlutterActivity() {
    private var backgroundEvents: MethodChannel? = null
    private val executor = Executors.newSingleThreadExecutor()
    private var picker: MethodChannel.Result? = null
    private var savePicker: MethodChannel.Result? = null
    private var exportFile: File? = null
    // Worker-confined leases: an imported index survives pruning until Dart acknowledges it.
    private val awaitingIndexes = mutableSetOf<String>()
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        backgroundEvents = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "qingliao/background")
        BackgroundReplyService.onInterrupted = { id, reason ->
            backgroundEvents?.invokeMethod("interrupted", mapOf("id" to id, "reason" to reason))
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "qingliao/native").setMethodCallHandler { call, result ->
            if (call.method in listOf("beginBackgroundReply", "updateBackgroundReply", "endBackgroundReply", "moveToBackground")) {
                try {
                    val args = call.arguments as? Map<*, *>
                    when (call.method) {
                        "beginBackgroundReply" -> {
                            BackgroundReplyService.begin(this, args?.get("id") as String)
                            if (android.os.Build.VERSION.SDK_INT >= 33 && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                                val preferences = getSharedPreferences("background-notifications", MODE_PRIVATE)
                                if (!preferences.getBoolean("asked", false)) {
                                    preferences.edit().putBoolean("asked", true).apply()
                                    requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 810)
                                }
                            }
                        }
                        "updateBackgroundReply" -> BackgroundReplyService.update(args?.get("id") as String, args["stage"] as String)
                        "endBackgroundReply" -> BackgroundReplyService.finish(args?.get("id") as String, args["status"] as String)
                        "moveToBackground" -> moveTaskToBack(true)
                    }
                    result.success(true)
                } catch (_: Exception) { result.error("background", "系统未允许后台运行", null) }
                return@setMethodCallHandler
            }
            if (call.method == "exportConversation") {
                if (savePicker != null || picker != null) { result.error("busy", "已有文件等待选择或保存", null); return@setMethodCallHandler }
                savePicker=result
                executor.execute {
                    try {
                        val args=call.arguments as Map<*, *>
                        val content=args["content"] as String
                        val extension = if (args["format"] == "csv") "csv" else "md"
                        val mime = if (extension == "csv") "text/csv" else "text/markdown"
                        val bytes = (if (extension == "csv") "\uFEFF$content" else content).toByteArray(Charsets.UTF_8)
                        require(bytes.size<=8*1024*1024) { "导出超过8MB，请分段保存" }
                        val directory=File(cacheDir,"exports").apply {mkdirs()}
                        directory.listFiles()?.filter {it.isFile && it.lastModified()<System.currentTimeMillis()-7L*24*60*60*1000}?.forEach {it.delete()}
                        val file=File(directory,"${java.util.UUID.randomUUID()}.$extension").apply {writeBytes(bytes)}
                        val title=(args["title"] as? String ?: "会话").replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"),"_").take(80)
                        runOnUiThread {
                            try {
                                if(args["share"]==true) {
                                    val uri=androidx.core.content.FileProvider.getUriForFile(this,"$packageName.sharedfiles",file,"$title.$extension")
                                    val intent=Intent(Intent.ACTION_SEND).apply {type=mime;putExtra(Intent.EXTRA_STREAM,uri);putExtra(Intent.EXTRA_SUBJECT,title);addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);clipData=android.content.ClipData.newRawUri("会话",uri)}
                                    startActivity(Intent.createChooser(intent,"分享会话"));savePicker=null;result.success(uri.toString())
                                } else {
                                    exportFile=file
                                    startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {addCategory(Intent.CATEGORY_OPENABLE);type=mime;putExtra(Intent.EXTRA_TITLE,"$title.$extension")},702)
                                }
                            } catch (_:Exception) {file.delete();exportFile=null;savePicker=null;result.error("export","无法打开导出或分享面板",null)}
                        }
                    } catch(e:Exception){runOnUiThread {savePicker=null;result.error("export",e.message ?: "导出失败",null)}}
                }
                return@setMethodCallHandler
            }
            if (call.method == "saveDocument") {
                if (savePicker != null || picker != null) { result.error("busy", "已有文件等待选择或保存", null); return@setMethodCallHandler }
                savePicker = result
                executor.execute {
                    try {
                        val spec = org.json.JSONObject(call.arguments as Map<*, *>)
                        val file = DocumentExporter(this).generate(spec)
                        val format = spec.getString("format")
                        val mime = when(format) { "pptx" -> "application/vnd.openxmlformats-officedocument.presentationml.presentation"; "docx" -> "application/vnd.openxmlformats-officedocument.wordprocessingml.document"; else -> "application/pdf" }
                        val title = spec.getString("title").replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), "_").take(80)
                        runOnUiThread {
                            try {
                                exportFile = file
                                startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE); type = mime
                                    putExtra(Intent.EXTRA_TITLE, "$title.$format")
                                }, 702)
                            } catch (_: Exception) { file.delete(); exportFile=null; savePicker=null; result.error("save", "无法打开系统保存面板", null) }
                        }
                    } catch (e: Exception) { runOnUiThread { savePicker=null; result.error("export", e.message ?: "文件生成失败", null) } }
                }
                return@setMethodCallHandler
            }
            if (call.method == "openUrl") {
                try {
                    val uri = Uri.parse(call.arguments as String)
                    require((uri.scheme == "https" || uri.scheme == "http") && !uri.host.isNullOrEmpty() && uri.userInfo == null)
                    startActivity(Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE))
                    result.success(null)
                } catch (_: Exception) { result.error("browser", "无法打开链接，请检查是否安装浏览器", null) }
                return@setMethodCallHandler
            }
            if (call.method == "pickFile") {
                if (picker != null || savePicker != null) { result.error("busy", "文件选择器正在使用", null); return@setMethodCallHandler }
                picker = result
                try {
                    startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        putExtra(Intent.EXTRA_ALLOW_MULTIPLE, false)
                    }, 701)
                } catch (_: Exception) { picker = null; result.error("picker", "无法打开系统文件选择器", null) }
                return@setMethodCallHandler
            }
            executor.execute {
                try {
                    val value: Any? = when (call.method) {
                        "readKey" -> readKey()
                        "saveKey" -> { saveKey(call.arguments as String); null }
                        "resolveDocument" -> {
                            val args = call.arguments as Map<*, *>
                            LargeDocumentReader(this).resolve(args["documentId"] as String, args["query"] as String)
                        }
                        "pruneIndexes" -> {
                            val retained=(call.arguments as List<*>).filterIsInstance<String>().toMutableSet()
                            awaitingIndexes.removeAll(retained)
                            retained.addAll(awaitingIndexes)
                            val history=org.json.JSONArray(File(filesDir,"history.json").let {if(it.exists()) it.readText() else "[]"})
                            for(i in 0 until history.length()) {
                                val conversation=history.getJSONObject(i)
                                val messages=org.json.JSONArray()
                                for(key in listOf("messages","queued")) {
                                    val source=conversation.optJSONArray(key) ?: continue
                                    for(j in 0 until source.length()) messages.put(source.getJSONObject(j))
                                }
                                for(j in 0 until messages.length()) {
                                    val attachments=messages.getJSONObject(j).optJSONArray("attachments") ?: continue
                                    for(k in 0 until attachments.length()) attachments.getJSONObject(k).optString("documentId").takeIf {it.isNotEmpty()}?.let {retained.add(it)}
                                }
                            }
                            LargeDocumentReader(this).prune(retained); null
                        }
                        "readHistory" -> File(filesDir, "history.json").let { if (it.exists()) it.readText() else "[]" }
                        "saveHistory" -> {
                            val file = File(filesDir, "history.json")
                            val temp = File(filesDir, "history.tmp")
                            temp.outputStream().use { it.write((call.arguments as String).toByteArray(Charsets.UTF_8)); it.fd.sync() }
                            if (!temp.renameTo(file)) throw Exception("保存失败")
                            null
                        }
                        else -> throw Exception("不支持的操作")
                    }
                    runOnUiThread { result.success(value) }
                } catch (e: Exception) { runOnUiThread { result.error("storage", if(call.method == "resolveDocument") e.message ?: "索引读取失败" else "本机加密或存储操作失败，请检查可用空间后重试", null) } }
            }
        }
    }
    override fun onResume() {
        super.onResume()
        BackgroundReplyService.appVisible = true
    }
    override fun onPause() {
        BackgroundReplyService.appVisible = false
        super.onPause()
    }
    override fun onDestroy() {
        // FlutterActivity owns this engine: do not leave a notification after its destruction.
        BackgroundReplyService.onInterrupted = null
        backgroundEvents = null
        stopService(Intent(this, BackgroundReplyService::class.java))
        super.onDestroy()
    }
    @Deprecated("Uses platform file picker")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 702) {
            val result=savePicker ?: return
            val file=exportFile
            savePicker=null; exportFile=null
            val uri=data?.data
            if(resultCode!=Activity.RESULT_OK || uri==null || file==null) {file?.delete();result.success(null);return}
            executor.execute {
                try {
                    contentResolver.openOutputStream(uri)?.use { output -> file.inputStream().use { it.copyTo(output) } }
                        ?: throw Exception("无法写入所选位置")
                    runOnUiThread { result.success(uri.toString()) }
                } catch (e:Exception) {runOnUiThread {result.error("save",e.message ?: "保存失败",null)}}
                finally {file.delete()}
            }
            return
        }
        if (requestCode != 701) return
        val result = picker ?: return
        picker = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) { result.success(null); return }
        executor.execute {
            try {
                val file = LargeDocumentReader(this).read(uri)
                (file["documentId"] as? String)?.let { awaitingIndexes.add(it) }
                runOnUiThread { result.success(file) }
            } catch (e: Exception) { runOnUiThread { result.error("file", e.message ?: "无法读取文件", null) } }
        }
    }
    private fun secret(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey("qingliao_api", null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder("qingliao_api", KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    private fun saveKey(value: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secret())
        val encrypted = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        val prefs = getSharedPreferences("vault", MODE_PRIVATE)
        if (!prefs.edit().putString("iv", Base64.encodeToString(cipher.iv, Base64.NO_WRAP)).putString("key", Base64.encodeToString(encrypted, Base64.NO_WRAP)).commit()) throw Exception("保存失败")
    }
    private fun readKey(): String {
        val prefs = getSharedPreferences("vault", MODE_PRIVATE)
        val encrypted = prefs.getString("key", null) ?: return ""
        val iv = prefs.getString("iv", null) ?: throw Exception("加密数据不完整")
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, secret(), GCMParameterSpec(128, Base64.decode(iv, Base64.NO_WRAP)))
        return String(cipher.doFinal(Base64.decode(encrypted, Base64.NO_WRAP)), Charsets.UTF_8)
    }
}
