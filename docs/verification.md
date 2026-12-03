# 验证记录

日期：2026-12-03。

- Flutter 全量测试：11 项通过（SSE UTF-8任意分片、截断EOF、HTTP鉴权错误隐藏密钥、附件持久化及多轮内容、非流式响应、空回复、HTTPS；首屏/设置、密钥读取失败仍恢复历史、小屏、横屏深色大字号）。
- flutter analyze：无问题。
- flutter build apk --release：成功，通用APK约56.7MiB，支持arm64-v8a、armeabi-v7a和x86_64，最低Android8/API26。
- 真实接口：GET /models 为200；gpt-6.2-sol 非流式、流式回复均200；红色PNG识别结果为“红色”。
- Android12 MuMu模拟器：安装/启动、密钥设置保存、PDF/DOCX/TXT/PNG经系统文件选择器读取全部通过；使用无效测试密钥发送，正确显示401错误并保留用户消息及附件；强制停止后重新启动恢复会话。
- APK使用本机独立RSA3072密钥二次签名，apksigner verify通过v2/v3；537个ZIP条目解压扫描均未发现用户API密钥。
- 独立代码审查3项Important均已处理：请求前保存用户消息；未完成SSE结束作为错误；密钥/历史独立加载且历史恢复失败时禁止覆盖。

验证范围：没有在用户实体手机测试；未做所有PDF字体/加密格式、所有Android厂商文件提供器兼容测试。扫描PDF不含OCR，旧DOC需另存DOCX。JPEG2000图片解码器未打包，不影响一般PDF文字提取。
