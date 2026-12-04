# EZ Aliya 文件创建与200MB读取

用户已确认优先PPTX、DOCX、PDF。实现中独立模块由子代理开发、主代理集成与验证。

## 约定
- 单文件最大200MiB，输入用磁盘缓存及流式处理，不能把200MB完整ByteArray跨平台传输。
- 大文件全文在本机索引；每轮模型只收到相关段落并明确说明范围，不能假称模型完整审阅200MB。PDF扫描件不承诺OCR。
- 创建入口在聊天页。模型生成有结构的标题/章节正文，经校验后本机写真实PPTX/DOCX/PDF，通过Android系统保存面板另存。不得运行模型代码。
- 维持EZ Aliya、包名与签名、历史、联网、思考及公式功能。版本1.0.7/code8。

## 任务
- [x] Native LargeDocumentReader(context).read(uri): Map，返回name/text/documentId/sizeBytes/characterCount；resolve(documentId,query):String，返回不超过约48000字符的相关片段和明确范围说明。PDF/DOCX/PPTX/文本/图片，200MiB输入限制。
- [x] Native DocumentExporter(context).generate(spec):File。spec为format(pptx/docx/pdf)、title、sections:[{heading,body}]，真实Office ZIP或PDF；模块内限制结构规模并转义XML。
- [x] Flutter扩展Attachment元数据，提问前检索附件；生成文件对话框/结构解析/保存入口；原生桥接读取、检索、生成、保存。
- [x] 先写回归测试，验证生成文件的格式与内容；原有功能回归、200MiB读取边界、安卓保存/打开及覆盖升级。
- [x] 审查与打包交付。
