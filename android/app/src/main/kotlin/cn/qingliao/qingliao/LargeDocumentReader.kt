package cn.qingliao.qingliao

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.provider.OpenableColumns
import android.util.Base64
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.io.MemoryUsageSetting
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.PDPage
import com.tom_roush.pdfbox.text.PDFTextStripper
import java.io.*
import java.nio.charset.CodingErrorAction
import java.nio.charset.CharacterCodingException
import java.util.UUID
import java.util.Locale
import java.util.zip.ZipFile
import javax.xml.parsers.SAXParserFactory
import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.ext.DefaultHandler2
import org.xml.sax.SAXException

/** Copies provider data to disk, streams extraction, and returns only a labelled local preview. */
class LargeDocumentReader(private val context: Context) {
    private val root get() = File(context.filesDir, "document_indexes")
    private val maxInput = 200L * 1024 * 1024
    private val maxCharacters = 512L * 1024 * 1024
    private val maxExpandedXml = 1024L * 1024 * 1024

    fun read(uri: Uri): Map<String, Any?> {
        var name = "附件"
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                c.getColumnIndex(OpenableColumns.DISPLAY_NAME).takeIf { it >= 0 }?.let { name = c.getString(it) ?: name }
                c.getColumnIndex(OpenableColumns.SIZE).takeIf { it >= 0 && !c.isNull(it) }?.let {
                    if (c.getLong(it) > maxInput) throw IOException("文件超过 200 MB，请先拆分")
                }
            }
        }
        val temp = File.createTempFile("document-", ".source", context.cacheDir)
        var documentId: String? = null
        try {
            val size = context.contentResolver.openInputStream(uri)?.use { input ->
                temp.outputStream().buffered().use { output ->
                    LargeDocumentIndex.copyBounded(input, output, maxInput)
                }
            } ?: throw IOException("无法打开文件")
            val mime = context.contentResolver.getType(uri).orEmpty()
            val ext = name.substringAfterLast('.', "").lowercase(Locale.ROOT)
            if (mime.startsWith("image/") || ext in listOf("jpg", "jpeg", "png", "webp", "heic", "bmp")) {
                return image(temp, name)
            }
            val id = UUID.randomUUID().toString()
            documentId = id
            LargeDocumentIndex.create(root, id, maxCharacters).use { sink ->
                when {
                    ext == "pdf" || mime == "application/pdf" -> pdf(temp, sink)
                    ext == "docx" || mime == "application/vnd.openxmlformats-officedocument.wordprocessingml.document" -> office(temp, sink, false)
                    ext == "pptx" || mime == "application/vnd.openxmlformats-officedocument.presentationml.presentation" -> office(temp, sink, true)
                    ext in listOf("txt", "md", "csv", "json", "log", "xml", "yaml", "yml", "py", "js", "ts", "java", "kt", "c", "cpp", "h", "html", "css", "sql") || mime.startsWith("text/") -> text(temp, sink)
                    else -> throw IOException("暂不支持此格式，请使用图片、PDF、DOCX、PPTX 或文本（旧版 DOC/PPT 请另存为 DOCX/PPTX）")
                }
            }
            val index = LargeDocumentIndex.open(root, id)
            return mapOf("name" to name, "text" to index.resolve("summary"), "documentId" to id,
                "sizeBytes" to size, "characterCount" to index.characters())
        } catch (e: Exception) {
            documentId?.let { id -> listOf(".chunks", ".meta", ".meta.tmp").forEach { File(root, id + it).delete() } }
            if (e is IOException) throw e
            throw IOException("无法读取文档，请检查文件是否损坏、加密或本机空间不足", e)
        } finally { temp.delete() }
    }

    fun resolve(documentId: String, query: String): String = LargeDocumentIndex.open(root, documentId).resolve(query.take(16000))

    fun prune(retainedIds: Set<String>) {
        if (root.canonicalFile.parentFile != context.filesDir.canonicalFile) throw IOException("文档索引目录路径无效")
        LargeDocumentIndex.prune(root, retainedIds)
    }

    private fun image(file: File, name: String): Map<String, Any?> {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        if (bounds.outWidth < 1 || bounds.outHeight < 1) throw IOException("无法读取图片，请转换为 PNG 或 JPEG")
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight).toLong() > 1600L * sample) sample *= 2
        val bitmap = BitmapFactory.decodeFile(file.path, BitmapFactory.Options().apply { inSampleSize = sample })
            ?: throw IOException("无法读取图片")
        try {
            val output = ByteArrayOutputStream()
            if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 85, output)) throw IOException("无法转换图片")
            return mapOf("name" to name, "image" to Base64.encodeToString(output.toByteArray(), Base64.NO_WRAP))
        } finally { bitmap.recycle() }
    }

    private fun pdf(file: File, sink: LargeDocumentIndex.Sink) {
        PDFBoxResourceLoader.init(context.applicationContext)
        PDDocument.load(file, MemoryUsageSetting.setupTempFileOnly().setTempDir(context.cacheDir)).use { doc ->
            if (!doc.currentAccessPermission.canExtractContent()) throw IOException("PDF 不允许提取文字，请先解除文档限制")
            val stripper = object : PDFTextStripper() {
                private var page = 0
                override fun startPage(value: PDPage) { sink.page(++page); super.startPage(value) }
            }
            stripper.writeText(doc, sink)
        }
    }

    private fun text(file: File, sink: Writer) {
        fun decoder(name: String) = charset(name).newDecoder().onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT)
        var encoding = "UTF-8"
        try {
            InputStreamReader(file.inputStream(), decoder(encoding)).use { reader ->
                val buffer = CharArray(32768)
                while (reader.read(buffer) >= 0) { /* Validate before writing any indexed chunks. */ }
            }
        } catch (_: CharacterCodingException) { encoding = "GB18030" }
        InputStreamReader(file.inputStream(), decoder(encoding)).use { reader ->
            val buffer = CharArray(32768)
            var first = true
            while (true) {
                val n = reader.read(buffer)
                if (n < 0) break
                if ((0 until n).any { buffer[it] == '\u0000' }) throw IOException("文件包含二进制数据，请转换为 UTF-8 文本")
                val start = if (first && n > 0 && buffer[0] == '\uFEFF') 1 else 0
                first = false
                sink.write(buffer, start, n - start)
            }
        }
    }

    private fun office(file: File, sink: LargeDocumentIndex.Sink, slides: Boolean) {
        ZipFile(file).use { zip ->
            val entries = if (slides) {
                PptxSlideOrder.entries(zip)
            } else listOfNotNull(zip.getEntry("word/document.xml"))
            if (entries.isEmpty()) throw IOException("文档正文不可读，请确认文件格式")
            var expanded = 0L
            val factory = SAXParserFactory.newInstance().apply { isNamespaceAware = true }
            factory.setFeature("http://xml.org/sax/features/external-general-entities", false)
            factory.setFeature("http://xml.org/sax/features/external-parameter-entities", false)
            // A lexical handler rejects DTDs, including internal entity expansion.
            entries.forEachIndexed { index, entry ->
                if (slides) sink.page(index + 1)
                zip.getInputStream(entry).use { source ->
                    val bounded = object : FilterInputStream(source) {
                        override fun read(): Int { val n = super.read(); if (n >= 0) checkSize(1); return n }
                        override fun read(b: ByteArray, off: Int, len: Int): Int {
                            val n = `in`.read(b, off, len); if (n > 0) checkSize(n); return n
                        }
                        fun checkSize(n: Int) { expanded += n; if (expanded > maxExpandedXml) throw IOException("文档解压内容超过 1 GB，请拆分文件后重试") }
                    }
                    val handler = object : DefaultHandler2() {
                        override fun startDTD(name: String?, publicId: String?, systemId: String?) { throw SAXException("文档 XML 不允许 DTD") }
                        private var inText = false
                        override fun resolveEntity(publicId: String?, systemId: String?) = InputSource(StringReader(""))
                        override fun startElement(uri: String?, localName: String?, qName: String?, attrs: Attributes?) {
                            val tag = localName ?: qName?.substringAfter(':')
                            if (tag == "t") inText = true
                            if (tag == "tab") sink.write("\t")
                            if (tag == "br") sink.write("\n")
                        }
                        override fun characters(ch: CharArray, start: Int, length: Int) { if (inText) sink.write(ch, start, length) }
                        override fun endElement(uri: String?, localName: String?, qName: String?) {
                            val tag = localName ?: qName?.substringAfter(':')
                            if (tag == "t") inText = false
                            if (tag == "p" || tag == "tr") sink.write("\n")
                        }
                    }
                    factory.newSAXParser().xmlReader.apply {
                        contentHandler = handler
                        entityResolver = handler
                        errorHandler = handler
                        setProperty("http://xml.org/sax/properties/lexical-handler", handler)
                    }.parse(InputSource(bounded))
                }
            }
        }
    }
}




