# 验证记录

## 1.0.1 思考强度修复
- 原因：1.0.0未包含reasoning_effort请求参数或选择器。
- 提供默认/none/minimal/low/medium/high/xhigh/max；发送与重新生成均生效、重启保留。默认不传参数。连接等待180秒、流空闲300秒以适应较长思考。
- 全量20项测试通过，flutter analyze无问题；release构建成功。新增测试覆盖7个参数值、默认省略、xhigh选择持久化及恢复。
- 真实接口gpt-6.2-sol：low/high/xhigh/max均HTTP200；ultra返回400，列出合法值none/minimal/low/medium/high/xhigh/max。HTTP200不能独立证明上游内部计算强度。
- 沿用原签名SHA256 f23f6ffe434b46ef98d473a2248f1381b6317d4afc5800e22ee25fe3bc38c920，Android12覆盖安装成功、版本1.0.1/code2；选择极高后强制退出重启显示思考：极高。
- 独立只读审查未发现实质性问题。

日期：2026-12-03。

- Flutter 全量测试：11 项通过（SSE UTF-8任意分片、截断EOF、HTTP鉴权错误隐藏密钥、附件持久化及多轮内容、非流式响应、空回复、HTTPS；首屏/设置、密钥读取失败仍恢复历史、小屏、横屏深色大字号）。
- flutter analyze：无问题。
- flutter build apk --release：成功，通用APK约56.7MiB，支持arm64-v8a、armeabi-v7a和x86_64，最低Android8/API26。
- 真实接口：GET /models 为200；gpt-6.2-sol 非流式、流式回复均200；红色PNG识别结果为“红色”。
- Android12 MuMu模拟器：安装/启动、密钥设置保存、PDF/DOCX/TXT/PNG经系统文件选择器读取全部通过；使用无效测试密钥发送，正确显示401错误并保留用户消息及附件；强制停止后重新启动恢复会话。
- APK使用本机独立RSA3072密钥二次签名，apksigner verify通过v2/v3；537个ZIP条目解压扫描均未发现用户API密钥。
- 独立代码审查3项Important均已处理：请求前保存用户消息；未完成SSE结束作为错误；密钥/历史独立加载且历史恢复失败时禁止覆盖。

验证范围：没有在用户实体手机测试；未做所有PDF字体/加密格式、所有Android厂商文件提供器兼容测试。扫描PDF不含OCR，旧DOC需另存DOCX。JPEG2000图片解码器未打包，不影响一般PDF文字提取。

## 1.0.2 应用名称和图标
- 按用户要求，Android应用名、窗口标题、聊天助手名称和关于页名称均改为codex。
- 图标直接使用用户提供的40x39粉色GPT原图；自适应及各密度图标已替换，原图SHA256 D6D6BDF23C10DA659BD4F396CA81066C726379A8BC925A7F15060A9B76A00F24。
- 原图分辨率较低，放大后略模糊，未重新绘制。
- 全量20项测试通过，flutter analyze无问题，release构建成功，原签名v2/v3验证通过。
- Android12模拟器覆盖安装成功，系统应用信息页已视觉核验codex名称和粉色图标。原包名与签名保留以支持直接升级。

## 1.0.3 高清粉色 GPT 图标
- 用户澄清附件只是参考；替换掉40x39截图，使用清晰的GPT结形矢量路径，粉色#F48FB1、白底#FFFFFF。名称保持codex。
- 自适应前景为Android VectorDrawable；旧式启动图标按48/72/96/144/192px分别渲染。原始SVG、来源和Windows重建脚本位于assets/icons和tools。
- Flutter全量20测试通过，analyze无问题；最终白底release构建成功，原签名v2/v3验证通过。
- Android12模拟器从1.0.2覆盖安装到1.0.3/code4成功，系统应用信息页视觉核验白底粉色GPT及codex名称，见codex-icon-white.png。
- 联网情况检查：客户端当前只调用chat/completions和models，没有网页读取或搜索工具调用。服务公开页面未给出可验证的搜索能力说明；未断言该中转服务支持内置搜索。本版不增加联网搜索功能。

## 1.0.4 联网搜索和网页读取
- 接入现有API的Responses/web_search。联网默认开启并持久化；关闭仍走原chat/completions流式路径。
- 强制执行联网工具；未完成、未调用工具、HTTP失败等明确错误。联网回答等待完成后显示，可停止。图片、文档、历史、reasoning_effort按Responses格式保留。
- url_citation来源显示可点击HTTP(S)链接，原生ACTION_VIEW打开；拒绝其他协议和含用户信息的链接。
- 实际ChatApi代码对用户配置接口的gpt-6.2-sol/low探测均HTTP200/completed：搜索OpenAI官网返回action=search；读取https://example.com/返回action=open_page及页面标题/内容。两者带来源链接。测试密钥仅通过临时进程环境使用，未写入源码或APK。
- 26项测试通过、analyze无问题、release构建成功，原签名v2/v3验证通过。
- Android12从1.0.3覆盖安装到1.0.4/code5成功，主界面联网开关默认开启、极高思考设置保留，截图codex-web.png。
- 边界：没有实体手机验证。需要模型和中转支持工具；登录/付费/验证码页面受服务端抓取能力限制。联网当前为完成后整体显示，普通聊天仍流式。
- 独立只读代码审查未发现实质性问题；Android实际关闭联网后强制停止/重启，开关保持关闭，验证后恢复开启。

## 1.0.5 联网等待优化
- 定位：1.0.4使用stream:false，并等待整个响应结束才yield正文；改用Responses SSE，确认工具完成后逐段显示正文，完成后补来源。增加连接/检索/回答阶段状态；保留选定思考强度。
- 回归：受控未结束HTTP流中300ms内收到首段正文；该测试在旧代码失败。新增任意UTF8字节切分、完整/截断/失败流检查；全量30测试通过，分析无问题。
- 实际同题单次对照（gpt-6.2-sol/low）：旧式JSON首段14780ms/完成14781ms；SSE首段8379ms/完成14384ms；新回答989字符，旧677字符。仅一次样本、内容和服务负载不同，不代表稳定加速比例。证明客户端能在整段完成前显示正文，未证明上游搜索总耗时明显下降。
- 独立审查未发现实质性问题。普通聊天流式、文件、来源链接、错误不保存不完整正文和停止取消保持。
- 最终release构建和原签名v2/v3验证通过；Android12从1.0.4覆盖升级到1.0.5/code6成功，联网开关和思考设置保留。

## 1.0.6 EZ Aliya 与公式修复
- 用户截图中的 \(\mathrm{Ph{-}CH(CH_3){-}NH_2}\) 原被Markdown转义为普通文本；复现测试发现Math组件为0。
- 添加flutter_math_fork本地渲染及Markdown扩展，支持四种常用公式定界符、常见上下标/分式/积分/根号/矩阵、HTML sub/sup，超宽横向滑动，错误保留原文。代码片段及金额不误判。
- 名称在Android标签、标题、助手标签及关于页统一改EZ Aliya，包名/签名不变，白底粉色GPT图标保留；版本1.0.6/code7。
- 全量42测试通过，包括截图原式、各定界符、表格嵌入公式、代码和金额、超宽320px、错误公式、流式半截转完整、公式后正文不丢失。独立审查发现的公式后文字解析问题已修复并回归验证。
- Android12使用独立预览入口实际显示截图三种化学式、二次方程、积分、矩阵、表格及代码，视觉核验见ez-aliya-math.png。预览入口仅在dist中，交付使用正常lib/main.dart。
- 支持数学TeX子集，不支持任意LaTeX包或chemfig/mhchem/Mermaid绘图；未识别宏保留提示和原文，不静默消失。
- 正式lib/main.dart安装包release构建及原签名v2/v3验证通过；Android12覆盖安装到1.0.6/code7成功，正式聊天主界面名称EZ Aliya、极高思考和联网开关保留。审查问题均修复，复审无剩余重要问题。
