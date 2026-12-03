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
    private val executor = Executors.newSingleThreadExecutor()
    private var picker: MethodChannel.Result? = null
    private val limit = 20 * 1024 * 1024
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "qingliao/native").setMethodCallHandler { call, result ->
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
                if (picker != null) { result.error("busy", "文件选择器正在使用", null); return@setMethodCallHandler }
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
                } catch (_: Exception) { runOnUiThread { result.error("storage", "本机加密或存储操作失败，请检查可用空间后重试", null) } }
            }
        }
    }
    @Deprecated("Uses platform file picker")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 701) return
        val result = picker ?: return
        picker = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) { result.success(null); return }
        executor.execute {
            try {
                val file = readAttachment(uri)
                runOnUiThread { result.success(file) }
            } catch (e: Exception) { runOnUiThread { result.error("file", e.message ?: "无法读取文件", null) } }
        }
    }
    private fun limitedRead(input: java.io.InputStream, max: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            if (out.size() + count > max) throw Exception("文件过大，请拆分后再添加（单文件最多 20 MB）")
            out.write(buffer, 0, count)
        }
        return out.toByteArray()
    }
    private fun readAttachment(uri: Uri): Map<String, Any?> {
        var name = "附件"
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val n = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (n >= 0) name = cursor.getString(n) ?: name
                val s = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (s >= 0 && !cursor.isNull(s) && cursor.getLong(s) > limit) throw Exception("文件超过 20 MB，请先拆分")
            }
        }
        val bytes = contentResolver.openInputStream(uri)?.use { limitedRead(it, limit) } ?: throw Exception("无法打开文件")
        val mime = contentResolver.getType(uri) ?: ""
        val ext = name.substringAfterLast('.', "").lowercase()
        if (mime.startsWith("image/") || ext in listOf("jpg", "jpeg", "png", "webp", "heic", "bmp")) {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            if (bounds.outWidth < 1 || bounds.outHeight < 1) throw Exception("无法读取图片，请转换为 PNG 或 JPEG")
            var sample = 1
            while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 1600) sample *= 2
            val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample }) ?: throw Exception("无法读取图片")
            val out = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.JPEG, 85, out)
            bitmap.recycle()
            return mapOf("name" to name, "image" to Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP))
        }
        val text = when {
            ext == "pdf" || mime == "application/pdf" -> {
                PDFBoxResourceLoader.init(applicationContext)
                PDDocument.load(bytes).use { doc ->
                    if (doc.numberOfPages > 200) throw Exception("PDF 超过 200 页，请拆分后添加")
                    if (!doc.currentAccessPermission.canExtractContent()) throw Exception("PDF 不允许提取文字，请先解除文档限制")
                    val writer = object : java.io.Writer() {
                        val content = StringBuilder()
                        override fun write(c: CharArray, offset: Int, length: Int) {
                            if (content.length + length > 60000) throw Exception("文档超过 60,000 字符，请拆分后添加")
                            content.append(c, offset, length)
                        }
                        override fun flush() {}
                        override fun close() {}
                    }
                    PDFTextStripper().writeText(doc, writer)
                    writer.content.toString()
                }
            }
            ext == "docx" -> {
                var extracted: String? = null
                ZipInputStream(bytes.inputStream()).use { zip ->
                    while (true) {
                        val entry = zip.nextEntry ?: break
                        if (entry.name != "word/document.xml") continue
                        val xml = limitedRead(zip, 4 * 1024 * 1024)
                        val parser = Xml.newPullParser()
                        parser.setFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES, true)
                        parser.setInput(xml.inputStream(), "UTF-8")
                        val out = StringBuilder()
                        var inText = false
                        while (parser.eventType != XmlPullParser.END_DOCUMENT) {
                            when (parser.eventType) {
                                XmlPullParser.START_TAG -> { if (parser.name == "t") inText = true; if (parser.name == "tab") out.append('\t') }
                                XmlPullParser.TEXT -> if (inText) out.append(parser.text)
                                XmlPullParser.END_TAG -> { if (parser.name == "t") inText = false; if (parser.name in listOf("p", "tr")) out.append('\n') }
                            }
                            if (out.length > 60000) throw Exception("文档超过 60,000 字符，请拆分后添加")
                            parser.next()
                        }
                        extracted = out.toString()
                        break
                    }
                }
                extracted ?: throw Exception("DOCX 内容不可读，请确认文件格式")
            }
            ext in listOf("txt", "md", "csv", "json", "log", "xml", "yaml", "yml", "py", "js", "ts", "java", "kt", "c", "cpp", "h", "html", "css", "sql") || mime.startsWith("text/") -> {
                if (bytes.size > 1024 * 1024) throw Exception("文本过大，请拆分后添加")
                if (bytes.contains(0.toByte())) throw Exception("此文件不是支持的文本编码，请转换为 UTF-8")
                try { Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(bytes)).toString().removePrefix("\uFEFF") }
                catch (_: Exception) { charset("GB18030").decode(ByteBuffer.wrap(bytes)).toString() }
            }
            else -> throw Exception("暂不支持此格式，请使用图片、PDF、DOCX 或文本（旧版 DOC 请另存为 DOCX）")
        }.trim()
        if (text.isBlank()) throw Exception("未提取到文字；扫描 PDF 请先做 OCR，或上传页面截图")
        if (text.length > 60000) throw Exception("文档超过 60,000 字符，请拆分后添加")
        return mapOf("name" to name, "text" to text)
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
