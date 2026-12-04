package cn.qingliao.qingliao

import android.content.Context
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import org.json.JSONObject
import java.io.File
import java.util.UUID
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/** Offline, structured document generation. All Office text remains editable. */
class DocumentExporter(private val context: Context) {
    private data class Section(val heading: String, val body: String)
    private data class Spec(val format: String, val title: String, val sections: List<Section>)
    private data class Slide(val heading: String, val lines: List<String>, val cover: Boolean = false)

    fun generate(spec: JSONObject): File {
        val input = parse(spec)
        val directory = File(context.cacheDir, "generated")
        check(directory.isDirectory || directory.mkdirs()) { "无法创建文档缓存目录" }
        val file = File(directory, "${UUID.randomUUID()}.${input.format}")
        try {
            when (input.format) {
                "docx" -> docx(input, file)
                "pptx" -> pptx(input, file)
                "pdf" -> pdf(input, file)
            }
            return file
        } catch (error: Exception) {
            file.delete()
            throw error
        }
    }

    private fun parse(json: JSONObject): Spec {
        val format = json.opt("format") as? String
        require(format in listOf("pptx", "docx", "pdf")) { "文档格式必须是 pptx、docx 或 pdf" }
        val title = json.opt("title") as? String
        require(!title.isNullOrBlank()) { "文档标题不能为空" }
        val array = json.optJSONArray("sections")
        require(array != null && array.length() in 1..40) { "文档需要 1 至 40 个章节" }
        var length = title.length.toLong()
        val sections = (0 until array.length()).map { index ->
            val section = array.optJSONObject(index)
            require(section != null) { "第 ${index + 1} 个章节格式错误" }
            val heading = section.opt("heading") as? String
            val body = section.opt("body") as? String
            require(heading != null && body != null) { "每个章节必须有 heading 和 body 文本" }
            length += heading.length + body.length
            Section(clean(heading), clean(body))
        }
        require(length <= 80000) { "文档文字总量不能超过 80000 字符" }
        return Spec(format!!, clean(title), sections)
    }

    // XML 1.0 permits tab, CR, LF and valid Unicode scalar values only.
    private fun clean(value: String): String = buildString {
        var index = 0
        while (index < value.length) {
            val cp = value.codePointAt(index)
            if (cp == 9 || cp == 10 || cp == 13 || cp in 0x20..0xD7FF || cp in 0xE000..0xFFFD || cp in 0x10000..0x10FFFF) appendCodePoint(cp)
            index += Character.charCount(cp)
        }
    }.replace("\r\n", "\n").replace('\r', '\n')

    private fun xml(value: String) = value.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;").replace("'", "&apos;")
    private fun ZipOutputStream.part(path: String, value: String) {
        putNextEntry(ZipEntry(path).apply { time = 0L })
        write(("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" + value).toByteArray(Charsets.UTF_8))
        closeEntry()
    }
    private val relNs = "http://schemas.openxmlformats.org/package/2006/relationships"
    private val officeRel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
    private fun relationships(vararg items: Triple<String, String, String>) = "<Relationships xmlns=\"$relNs\">" + items.joinToString("") { (id, type, target) -> "<Relationship Id=\"$id\" Type=\"$officeRel$type\" Target=\"$target\"/>" } + "</Relationships>"
    private fun contentTypes(parts: List<Pair<String, String>>) = "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>" + parts.joinToString("") { (path, type) -> "<Override PartName=\"/$path\" ContentType=\"application/vnd.openxmlformats-officedocument.$type+xml\"/>" } + "</Types>"

    private fun docx(spec: Spec, file: File) {
        fun paragraph(text: String, style: String) = "<w:p><w:pPr><w:pStyle w:val=\"$style\"/></w:pPr><w:r><w:t xml:space=\"preserve\">${xml(text).replace("\t", "</w:t><w:tab/><w:t xml:space=\"preserve\">")}</w:t></w:r></w:p>"
        val body = buildString {
            append(paragraph(spec.title, "Title"))
            spec.sections.forEach { section ->
                if (section.heading.isNotBlank()) append(paragraph(section.heading, "Heading1"))
                section.body.split('\n').forEach { append(paragraph(it, "Normal")) }
            }
        }
        ZipOutputStream(file.outputStream().buffered()).use { zip ->
            zip.part("[Content_Types].xml", contentTypes(listOf("word/document.xml" to "wordprocessingml.document.main", "word/styles.xml" to "wordprocessingml.styles")))
            zip.part("_rels/.rels", relationships(Triple("rId1", "officeDocument", "word/document.xml")))
            zip.part("word/_rels/document.xml.rels", relationships(Triple("rId1", "styles", "styles.xml")))
            zip.part("word/document.xml", "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>$body<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/><w:pgMar w:top=\"1200\" w:right=\"1200\" w:bottom=\"1200\" w:left=\"1200\" w:header=\"600\" w:footer=\"600\" w:gutter=\"0\"/></w:sectPr></w:body></w:document>")
            zip.part("word/styles.xml", """<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:eastAsia="Microsoft YaHei"/><w:sz w:val="22"/><w:color w:val="26354A"/><w:lang w:val="en-US" w:eastAsia="zh-CN"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="160" w:line="360" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style><w:style w:type="paragraph" w:styleId="Title"><w:name w:val="Title"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="400"/></w:pPr><w:rPr><w:b/><w:color w:val="173B54"/><w:sz w:val="44"/></w:rPr></w:style><w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:pPr><w:keepNext/><w:spacing w:before="320" w:after="160"/><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:color w:val="087E8B"/><w:sz w:val="30"/></w:rPr></w:style></w:styles>""")
        }
    }

    /** Conservative explicit line breaks keep content inside slide bounds in different Office fonts. */
    private fun wrap(text: String, units: Int): List<String> {
        val result = mutableListOf<String>()
        text.replace('\t', ' ').split('\n').forEach { paragraph ->
            val line = StringBuilder()
            var width = 0
            var index = 0
            while (index < paragraph.length) {
                val cp = paragraph.codePointAt(index)
                // Count every glyph as full width; this also bounds unknown fallback fonts.
                val size = 2
                if (width + size > units && line.isNotEmpty()) {
                    result.add(line.toString()); line.setLength(0); width = 0
                }
                line.appendCodePoint(cp); width += size
                index += Character.charCount(cp)
            }
            result.add(line.toString())
        }
        return result
    }

    private fun pptx(spec: Spec, file: File) {
        val slides = mutableListOf<Slide>()
        val titles = wrap(spec.title, 44)
        if (titles.size <= 3) slides.add(Slide(titles.joinToString("\n"), listOf("EZ Aliya · 离线文档"), true))
        else titles.chunked(9).forEachIndexed { i, lines -> slides.add(Slide(if (i == 0) "文档标题" else "文档标题 · 续", lines)) }
        spec.sections.forEachIndexed { index, section ->
            val headings = wrap(section.heading.ifBlank { "章节 ${index + 1}" }, 44)
            val heading = if (headings.size <= 2) headings.joinToString("\n") else "章节 ${index + 1}"
            if (headings.size > 2) wrap(section.heading, 70).chunked(10).forEach { slides.add(Slide("章节 ${index + 1} · 标题", it)) }
            wrap(section.body.replace(Regex("\n{3,}"), "\n\n"), 70).chunked(10).forEachIndexed { page, lines ->
                slides.add(Slide(heading + if (page > 0) " · 续" else "", lines))
            }
        }
        ZipOutputStream(file.outputStream().buffered()).use { zip ->
            val parts = mutableListOf("ppt/presentation.xml" to "presentationml.presentation.main", "ppt/slideMasters/slideMaster1.xml" to "presentationml.slideMaster", "ppt/slideLayouts/slideLayout1.xml" to "presentationml.slideLayout", "ppt/theme/theme1.xml" to "theme")
            slides.indices.forEach { parts.add("ppt/slides/slide${it + 1}.xml" to "presentationml.slide") }
            zip.part("[Content_Types].xml", contentTypes(parts))
            zip.part("_rels/.rels", relationships(Triple("rId1", "officeDocument", "ppt/presentation.xml")))
            zip.part("ppt/presentation.xml", "<p:presentation $pptNamespaces><p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rId1\"/></p:sldMasterIdLst><p:sldIdLst>" + slides.indices.joinToString("") { "<p:sldId id=\"${256 + it}\" r:id=\"rId${it + 2}\"/>" } + "</p:sldIdLst><p:sldSz cx=\"12192000\" cy=\"6858000\" type=\"screen16x9\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>")
            zip.part("ppt/_rels/presentation.xml.rels", relationships(*(listOf(Triple("rId1", "slideMaster", "slideMasters/slideMaster1.xml")) + slides.indices.map { Triple("rId${it + 2}", "slide", "slides/slide${it + 1}.xml") }).toTypedArray()))
            zip.part("ppt/slideMasters/slideMaster1.xml", "<p:sldMaster $pptNamespaces><p:cSld><p:spTree>$groupShape</p:spTree></p:cSld>$colorMap<p:sldLayoutIdLst><p:sldLayoutId id=\"2147483649\" r:id=\"rId1\"/></p:sldLayoutIdLst><p:txStyles><p:titleStyle/><p:bodyStyle/><p:otherStyle/></p:txStyles></p:sldMaster>")
            zip.part("ppt/slideMasters/_rels/slideMaster1.xml.rels", relationships(Triple("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml"), Triple("rId2", "theme", "../theme/theme1.xml")))
            zip.part("ppt/slideLayouts/slideLayout1.xml", "<p:sldLayout $pptNamespaces type=\"blank\" preserve=\"1\"><p:cSld name=\"Blank\"><p:spTree>$groupShape</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>")
            zip.part("ppt/slideLayouts/_rels/slideLayout1.xml.rels", relationships(Triple("rId1", "slideMaster", "../slideMasters/slideMaster1.xml")))
            zip.part("ppt/theme/theme1.xml", theme)
            slides.forEachIndexed { i, slide ->
                zip.part("ppt/slides/slide${i + 1}.xml", slideXml(slide, i + 1, slides.size))
                zip.part("ppt/slides/_rels/slide${i + 1}.xml.rels", relationships(Triple("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml")))
            }
        }
    }

    private val pptNamespaces = "xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\""
    private val groupShape = "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>"
    private val colorMap = "<p:clrMap bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/>"
    private fun textShape(id: Int, name: String, x: Int, y: Int, w: Int, h: Int, text: String, size: Int, color: String, bold: Boolean = false): String {
        val paragraphs = text.split('\n').joinToString("") { line -> "<a:p><a:pPr><a:lnSpc><a:spcPts val=\"${(size + 8) * 100}\"/></a:lnSpc></a:pPr><a:r><a:rPr lang=\"zh-CN\" sz=\"${size * 100}\" b=\"${if (bold) 1 else 0}\"><a:solidFill><a:srgbClr val=\"$color\"/></a:solidFill><a:latin typeface=\"Aptos\"/><a:ea typeface=\"Microsoft YaHei\"/></a:rPr><a:t>${xml(line)}</a:t></a:r><a:endParaRPr lang=\"zh-CN\" sz=\"${size * 100}\"/></a:p>" }
        return "<p:sp><p:nvSpPr><p:cNvPr id=\"$id\" name=\"$name\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"${x * 12700}\" y=\"${y * 12700}\"/><a:ext cx=\"${w * 12700}\" cy=\"${h * 12700}\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:noFill/></p:spPr><p:txBody><a:bodyPr wrap=\"none\" lIns=\"0\" tIns=\"0\" rIns=\"0\" bIns=\"0\" anchor=\"t\"><a:noAutofit/></a:bodyPr><a:lstStyle/>$paragraphs</p:txBody></p:sp>"
    }
    private fun slideXml(slide: Slide, number: Int, total: Int): String {
        val dark = slide.cover
        val heading = textShape(2, "Title", 64, if (dark) 154 else 54, 832, if (dark) 180 else 96, slide.heading, if (dark) 36 else 30, if (dark) "FFFFFF" else "173B54", true)
        val body = textShape(3, "Content", 64, if (dark) 370 else 170, 832, if (dark) 70 else 300, slide.lines.joinToString("\n"), 20, if (dark) "9DE0D9" else "33465B")
        val footer = textShape(4, "Page", 64, 496, 832, 28, "EZ Aliya   /   ${number.toString().padStart(2, '0')} — $total", 11, if (dark) "9DE0D9" else "64788C")
        return "<p:sld $pptNamespaces><p:cSld><p:bg><p:bgPr><a:solidFill><a:srgbClr val=\"${if (dark) "173B54" else "F6F8FA"}\"/></a:solidFill><a:effectLst/></p:bgPr></p:bg><p:spTree>$groupShape$heading$body$footer</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>"
    }
    private val theme: String get() {
        val colors = listOf("dk1" to "173B54", "lt1" to "FFFFFF", "dk2" to "33465B", "lt2" to "F6F8FA", "accent1" to "087E8B", "accent2" to "F5A65B", "accent3" to "69B9AD", "accent4" to "627DA0", "accent5" to "AD83B1", "accent6" to "CED7E0", "hlink" to "087E8B", "folHlink" to "627DA0")
        val fills = "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>".repeat(3)
        val lines = "<a:ln w=\"12700\"><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill><a:prstDash val=\"solid\"/></a:ln>".repeat(3)
        return "<a:theme xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" name=\"EZ Aliya\"><a:themeElements><a:clrScheme name=\"Ocean\">" + colors.joinToString("") { (key, value) -> "<a:$key><a:srgbClr val=\"$value\"/></a:$key>" } + "</a:clrScheme><a:fontScheme name=\"EZ Aliya\"><a:majorFont><a:latin typeface=\"Aptos Display\"/><a:ea typeface=\"Microsoft YaHei\"/><a:cs typeface=\"\"/></a:majorFont><a:minorFont><a:latin typeface=\"Aptos\"/><a:ea typeface=\"Microsoft YaHei\"/><a:cs typeface=\"\"/></a:minorFont></a:fontScheme><a:fmtScheme name=\"EZ Aliya\"><a:fillStyleLst>$fills</a:fillStyleLst><a:lnStyleLst>$lines</a:lnStyleLst><a:effectStyleLst>${"<a:effectStyle><a:effectLst/></a:effectStyle>".repeat(3)}</a:effectStyleLst><a:bgFillStyleLst>$fills</a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>"
    }

    private fun pdf(spec: Spec, file: File) {
        val document = PdfDocument()
        var page: PdfDocument.Page? = null
        var y = 54f
        var pageNumber = 0
        val width = 499
        val bottom = 772f
        fun finishPage() { page?.let { document.finishPage(it) }; page = null }
        fun nextPage() {
            finishPage()
            pageNumber++
            page = document.startPage(PdfDocument.PageInfo.Builder(595, 842, pageNumber).create())
            y = 54f
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(100, 120, 140); textSize = 9f; typeface = Typeface.DEFAULT }
            page!!.canvas.drawText("EZ Aliya  /  $pageNumber", 48f, 810f, paint)
        }
        fun block(text: String, size: Float, bold: Boolean, color: Int, after: Float) {
            if (page == null) nextPage()
            val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                textSize = size; this.color = color
                typeface = Typeface.create("sans-serif", if (bold) Typeface.BOLD else Typeface.NORMAL)
            }
            val layout = StaticLayout.Builder.obtain(text, 0, text.length, paint, width)
                .setAlignment(Layout.Alignment.ALIGN_NORMAL).setIncludePad(true)
                .setLineSpacing(4f, 1f).build()
            var start = 0
            while (start < layout.lineCount) {
                val top = layout.getLineTop(start)
                var end = start
                while (end < layout.lineCount && layout.getLineBottom(end) - top <= bottom - y) end++
                if (end == start) { nextPage(); continue }
                val height = layout.getLineBottom(end - 1) - top
                val canvas = page!!.canvas
                canvas.save()
                canvas.clipRect(48f, y, 547f, y + height)
                canvas.translate(48f, y - top)
                layout.draw(canvas)
                canvas.restore()
                y += height
                start = end
                if (start < layout.lineCount) nextPage()
            }
            y += after
        }
        try {
            block(spec.title, 25f, true, Color.rgb(23, 59, 84), 24f)
            spec.sections.forEach { section ->
                if (section.heading.isNotBlank()) {
                    if (page != null && y > bottom - 85) nextPage()
                    block(section.heading, 17f, true, Color.rgb(8, 126, 139), 12f)
                }
                // Layout each paragraph separately to bound memory even at the maximum input size.
                section.body.split('\n').forEach { block(it, 11f, false, Color.rgb(38, 53, 74), 6f) }
            }
            finishPage()
            file.outputStream().buffered().use { document.writeTo(it) }
        } finally {
            finishPage()
            document.close()
        }
    }
}
