# 执行记录
1.0.1：修复思考强度缺失。增加默认/none/minimal/low/medium/high/xhigh/max；真实参数、持久化、聊天页入口和较长超时。20测试通过，静态检查无问题，真实API及Android12覆盖升级和xhigh恢复通过。
用户已同意，独立新仓库 codex/qingliao-android 原地执行。
接口 /models 和 /chat/completions 已真实验证。
预检 Task2 使用Task1接口，无冲突。
决定：全新项目使用独立仓库，不从用户主目录仓库建立worktree。
Task1 complete：API测试通过，真实API模型/聊天/SSE/图片识别已验证。
Task2 complete：中文界面、原生4类附件、Keystore及原子写历史完成；11项测试通过，analyze无问题。
Task3 complete：release通用APK构建完成，独立签名v2/v3验证通过，Android12模拟器安装运行、4类附件、401提示、重启恢复均验证。
审查修复：请求前写用户历史、意外SSE EOF报错、密钥和历史独立读取且历史失败禁写。
R8规则：仅忽略PDFBox可选JPEG2000解码类，不包含该图片解码功能。
源码归档不含.private签名资料、API密钥及build目录；实体手机兼容范围见verification.md。
1.0.2：按用户明确指定改名codex，图标直接复用附件粉色GPT原图，原签名和包名保留；20测试、analyze、release构建、签名及Android12覆盖安装和视觉核验通过。

1.0.3：按用户澄清，截图仅作参考。重新制作高清粉色GPT矢量启动图标，背景改白色；原名称、包名和签名保留。20测试、analyze、最终release、签名验证以及Android12覆盖安装和图标视觉核验通过。已解释当前客户端未接搜索/网页工具，未把普通对话声称为联网。

1.0.4：用户要求加入联网；已接入实际验证支持的Responses/web_search，默认开启且保存开关，来源可点击，错误不降级。26测试与分析、release签名及Android12覆盖安装通过；实际ChatApi搜索和open_page读取网页均成功。白底粉色GPT图标和codex名称保留。

1.0.5：修复联网整段完成才显示造成的长等待，改为SSE逐段显示与阶段状态，不改变思考档位。30测试和实际接口对照验证通过；单样本正文首显14.8秒→8.4秒，总耗时仍约14秒，不能承诺稳定比例。

1.0.6：改名EZ Aliya；修复截图公式显示原始LaTeX问题，引入本地数学渲染，检查四定界符及科学/化学常见格式、Markdown表格/代码/金额；42测试通过，模拟器公式样例视觉核验通过。

1.0.7：新增PPTX/DOCX/PDF本机生成保存；200MiB输入+全文本机索引/相关选段，PPTX正文读取。47应用测试、原生索引/Office导出测试、Android200MiB实读末尾检索、三格式保存回读、独立读取器和PDF排版、正式签名覆盖升级均通过。继续保持EZ Aliya名称和白底粉色图标。
