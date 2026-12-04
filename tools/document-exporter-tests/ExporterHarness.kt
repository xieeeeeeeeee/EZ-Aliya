package cn.qingliao.qingliao

import android.content.Context
import java.io.File
import java.util.zip.ZipFile
import javax.xml.parsers.DocumentBuilderFactory
import org.json.JSONArray
import org.json.JSONObject

// Standalone JVM contract test: Android Context is replaced only at the filesystem boundary.
// PDF uses Android Canvas and must additionally be exercised on an Android device.
fun main(args: Array<String>) {
    val output = File(args[0]).apply { mkdirs() }
    val exporter = DocumentExporter(Context(output))
    fun spec(format: String, body: String = "中文 <内容> & editable\nsecond line") = JSONObject()
        .put("format", format).put("title", "季度总结 & 计划")
        .put("sections", JSONArray().put(JSONObject().put("heading", "成果").put("body", body)))
    val factory = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
    for (format in listOf("docx", "pptx")) {
        val file = exporter.generate(spec(format))
        check(file.extension == format && file.parentFile?.name == "generated")
        ZipFile(file).use { zip ->
            val names = zip.entries().asSequence().map { it.name }.toList()
            check("[Content_Types].xml" in names && "_rels/.rels" in names)
            names.filter { it.endsWith(".xml") || it.endsWith(".rels") }.forEach {
                factory.newDocumentBuilder().parse(zip.getInputStream(zip.getEntry(it)))
            }
            val content = names.filter { if (format == "docx") it == "word/document.xml" else it.matches(Regex("ppt/slides/slide\\d+\\.xml")) }
                .joinToString("") { factory.newDocumentBuilder().parse(zip.getInputStream(zip.getEntry(it))).documentElement.textContent }
            check("季度总结 & 计划" in content && "中文 <内容> & editable" in content)
        }
        file.copyTo(File(output, "fixture.$format"), overwrite = true)
    }
    // Removing pagination or dropping overflow content must fail this test.
    val longBody = (1..1000).joinToString("\n") { "第${it}段内容：中文内容 ABCDEFGHIJKLMNOPQRSTUVWXYZ" }
    val longSpec = spec("pptx", longBody)
    longSpec.getJSONArray("sections").getJSONObject(0).put("heading", "中".repeat(48))
    val long = exporter.generate(longSpec)
    ZipFile(long).use { zip ->
        val slides = zip.entries().asSequence().filter { it.name.matches(Regex("ppt/slides/slide\\d+\\.xml")) }.toList()
        check(slides.size > 20)
        val text = slides.joinToString("") { factory.newDocumentBuilder().parse(zip.getInputStream(it)).documentElement.textContent }
        check("第1000段内容" in text && "第1段内容" in text)
        // A full-width glyph occupies one em. Explicit lines must fit their text boxes.
        slides.forEach { entry ->
            val slide = factory.newDocumentBuilder().parse(zip.getInputStream(entry))
            val shapes = slide.getElementsByTagNameNS("http://schemas.openxmlformats.org/presentationml/2006/main", "sp")
            for (i in 0 until shapes.length) {
                val shape = shapes.item(i) as org.w3c.dom.Element
                val ext = shape.getElementsByTagNameNS("http://schemas.openxmlformats.org/drawingml/2006/main", "ext").item(0) as org.w3c.dom.Element
                val boxWidthPoints = ext.getAttribute("cx").toDouble() / 12700.0
                val runs = shape.getElementsByTagNameNS("http://schemas.openxmlformats.org/drawingml/2006/main", "r")
                for (j in 0 until runs.length) {
                    val run = runs.item(j) as org.w3c.dom.Element
                    val properties = run.getElementsByTagNameNS("http://schemas.openxmlformats.org/drawingml/2006/main", "rPr").item(0) as org.w3c.dom.Element
                    val fontPoints = properties.getAttribute("sz").toDouble() / 100.0
                    val textNode = run.getElementsByTagNameNS("http://schemas.openxmlformats.org/drawingml/2006/main", "t").item(0).textContent
                    check(textNode.codePointCount(0, textNode.length) * fontPoints <= boxWidthPoints) { "Slide line exceeds its box: $textNode" }
                }
            }
        }
    }
    long.copyTo(File(output, "overflow.pptx"), overwrite = true)
    // Every package relationship must resolve to an actual fixed part within the ZIP.
    for (fixture in listOf("fixture.docx", "fixture.pptx", "overflow.pptx")) {
        ZipFile(File(output, fixture)).use { zip ->
            zip.entries().asSequence().filter { it.name.endsWith(".rels") }.forEach { entry ->
                val doc = factory.newDocumentBuilder().parse(zip.getInputStream(entry))
                val nodes = doc.getElementsByTagNameNS("http://schemas.openxmlformats.org/package/2006/relationships", "Relationship")
                for (i in 0 until nodes.length) {
                    val target = (nodes.item(i) as org.w3c.dom.Element).getAttribute("Target")
                    val base = if (entry.name == "_rels/.rels") "" else entry.name.substringBeforeLast("/_rels/") + "/"
                    val resolved = java.net.URI(base + target).normalize().toString()
                    check(!resolved.startsWith("../") && zip.getEntry(resolved) != null) { "Missing relationship: $resolved" }
                }
            }
        }
    }
    // Invalid XML controls must be removed without damaging supplementary Unicode.
    exporter.generate(spec("docx", "emoji 😀\u0001 end")).let { file ->
        ZipFile(file).use { zip ->
            val doc = factory.newDocumentBuilder().parse(zip.getInputStream(zip.getEntry("word/document.xml")))
            check("emoji 😀 end" in doc.documentElement.textContent)
        }
    }
    for (bad in listOf(spec("exe"), spec("pdf", "x".repeat(80001)), spec("docx").put("sections", JSONArray((1..41).map { JSONObject().put("heading", "a").put("body", "b") })))) {
        check(runCatching { exporter.generate(bad) }.exceptionOrNull() is IllegalArgumentException)
    }
    check(runCatching { exporter.generate(JSONObject().put("format", "docx")) }.exceptionOrNull() is IllegalArgumentException)
    println("PASS: OOXML packages, Unicode, overflow pagination, and input limits; fixtures: $output")
}
