import 'dart:convert';

const documentFormats = {
  'pptx': 'PowerPoint 演示文稿',
  'docx': 'Word 文档',
  'pdf': 'PDF 文档',
};
String documentPrompt(String request, String format) =>
    '''根据当前对话及附件创建${documentFormats[format]}。用户要求：$request
只返回一个JSON对象，不要下载链接或代码：{"title":"文档标题","sections":[{"heading":"章节/幻灯片标题","body":"正文，使用换行组织段落或项目"}]}。
内容使用中文，内容完整、具体，最多30节，总文字不超过60000字符。PPT每节正文控制在500字以内；文档正文可更详细。不要声称已保存文件，应用会据此生成真正的文件。只返回JSON。''';

Map<String, dynamic> parseDocumentSpec(String response, String format) {
  if (!documentFormats.containsKey(format)) {
    throw const FormatException('不支持的生成格式');
  }
  final start = response.indexOf('{'), end = response.lastIndexOf('}');
  if (start < 0 || end <= start) throw const FormatException('模型未返回有效文档结构，请重试');
  final data = jsonDecode(response.substring(start, end + 1));
  if (data is! Map ||
      data['title'] is! String ||
      (data['title'] as String).trim().isEmpty ||
      (data['title'] as String).length > 200) {
    throw const FormatException('文档缺少有效标题');
  }
  final sections = data['sections'];
  if (sections is! List || sections.isEmpty || sections.length > 40) {
    throw const FormatException('文档必须包含1至40个章节');
  }
  var length = (data['title'] as String).length;
  final normalized = <Map<String, String>>[];
  for (final section in sections) {
    if (section is! Map ||
        section['heading'] is! String ||
        section['body'] is! String) {
      throw const FormatException('文档章节格式无效');
    }
    final heading = section['heading'] as String,
        body = section['body'] as String;
    if (heading.length > 200 ||
        (heading.trim().isEmpty && body.trim().isEmpty)) {
      throw const FormatException('文档章节为空或标题过长');
    }
    length += heading.length + body.length;
    if (length > 80000) throw const FormatException('生成内容超过80000字符，请减少篇幅后重试');
    normalized.add({'heading': heading, 'body': body});
  }
  return {'format': format, 'title': data['title'], 'sections': normalized};
}
