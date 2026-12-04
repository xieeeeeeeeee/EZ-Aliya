# EZ Aliya Android

可安装的中文GPT客户端，支持流式聊天、停止/重新生成/复制、本地多会话、图片和文件问答、系统浅深色。

## 安装和首次使用
1. 把 qingliao-1.0.6.apk 发送到安卓手机，打开文件安装（Android 8或更高）。按手机提示允许当前文件管理器安装此应用。已安装1.0.0可直接覆盖升级，无需卸载。
2. 打开“EZ Aliya”，点右上角设置。
3. API地址已填 https://www.yoyoapi.top/v1 ，模型默认 gpt-6.2-sol。
4. 粘贴自己的API密钥，点“测试连接并获取模型”，然后“保存设置”。安装包不包含密钥。
5. 在输入框左侧点加号选择附件，再输入问题发送。

## 思考强度
聊天页点模型栏下方的“思考：默认”可选择默认、关闭（none）、最少（minimal）、轻度（low）、中等（medium）、高（high）、极高（xhigh）、极限（max）。自动保存，下次发送或重新生成生效。
默认不发送 reasoning_effort，其他档位按原值传给API；支持情况由服务方和模型决定。当前接口实测low/high/xhigh/max成功，ultra明确被拒绝，因此不提供。高强度可能增加等待时间和用量。

## 文件
支持PNG/JPEG/WebP等可由Android解码的图片、PDF文字、Word .docx、TXT/MD/CSV/JSON以及常见代码文本。
每条消息最多4个文件，每个最多20MB，单文档最多60000字符。PDF最多200页。扫描PDF需先OCR，也可上传页面截图。旧.doc需另存为.docx。
文档在手机上提取文字后发送；图片压缩成JPEG后发送。文件会随该会话后续问题继续作为上下文；图片需所选模型支持视觉。服务方可能另有上下文/额度限制。

## 本地数据
密钥用Android Keystore AES-GCM加密；配置和聊天记录保存在应用私有目录，不自动云备份。卸载会删除本地记录，侧栏可删除单个会话。消息与附件仅发送给所配置的API。

## 开发
项目独立目录，Flutter 3.44.0 / Dart3.12；Android compile/target36、min26；JDK21；Gradle8.13、AGP8.13.2、Kotlin2.2.20。
```
flutter pub get
flutter test
flutter analyze
flutter build apk --release
```
Flutter构建产物默认使用开发签名；交付APK另用项目独立私钥签名。在Windows执行 ./sign-apk.ps1 -AndroidSdk <SDK目录> -JavaHome <JDK目录>，输出dist/qingliao-1.0.6.apk。
独立签名私钥和随机密码仅存在原项目 .private 目录，未放入源码包。请备份该目录以便未来覆盖升级；源代码可以不带这些文件重建，但会使用新签名。

验证记录见 docs/verification.md。无实体手机验证，已在Android12模拟器安装并验证文件读取和历史恢复。

PDF提取使用Apache-2.0许可的PDFBox-Android（https://github.com/TomRoush/PdfBox-Android），其他Flutter包许可证可在设置“开源许可”查看。

## 联网搜索
聊天页“联网搜索”开关默认开启，会记住选择。开启后使用所配API的Responses/web_search工具执行搜索，也可直接发送网址要求读取和总结；答案附可点击来源，用手机浏览器打开。关闭后使用原有流式聊天。联网检索完成后边生成边显示回答，并显示连接、检索、回答阶段，等待期间可停止；接口不支持或没有执行工具时明确报错，不静默回退成普通回答。
已实测当前接口gpt-6.2-sol的真实搜索及打开example.com网页。公开网页可能受登录、验证码、付费墙或服务端抓取限制；不能保证每个网址都能读取。联网可能产生服务方搜索及模型用量费用。

## 公式与特殊格式
支持行内公式 $...$、\(...\)，以及独立公式 $$...$$、\[...\]，常见上下标、分式、根号、积分和矩阵。支持普通Markdown表格、列表、代码块和HTML sub/sup上下标。公式超宽可左右滑动；代码中的公式语法不执行；旧对话会按新渲染器重新显示，原文复制保留。
使用本地Flutter公式渲染器，不依赖电脑、网页服务或在线公式网站。仅支持其TeX数学命令子集；不支持的宏保留原文并提示，mhchem/chemfig、Mermaid等专门结构绘图未实现，不承诺任意LaTeX包兼容。
