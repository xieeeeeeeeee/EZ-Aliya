# DSH Go 聊天/文件工作流借鉴

用户已选先完善聊天文件工作流，明确不要桌宠。沿用EZ Aliya独立Flutter实现、白底少量粉色、手机直接API，不引入桌宠/悬浮角色/电脑依赖/本机Shell。

- 消息队列：每会话独立，回复期间可编辑下一条、排队、删除或立即发送。成功完成后顺序处理；错误、主动停止或重启后暂停，须用户继续。持久化草稿，不让排队内容提前进入当前模型上下文。
- 真实过程：折叠运行卡显示实际阶段、耗时、真实网页工具调用次数与完成/失败/停止状态；不展示或伪造模型内部思维链。
- 会话：置顶、重命名；完整导出Markdown（含生成文稿内容/附件名称，不含API密钥及二进制图片），系统保存与Android分享面板。
- 外观：延续1.0.8布局，完善运行卡、队列卡和操作面板，支持暗色及小屏。

接口：ChatMessage.run:RunLog?；Conversation.pinned:bool、queuedMessages:List<ChatMessage>（JSON queued）；RunLog.stage/addTool/finish、steps/toolCount/status/elapsedMs；ChatApi.onTool(String label)。NativeServices.exportConversation(Conversation,{bool share=false}):Future<String?>。

- [x] 核心模型与真实工具事件、回归测试。
- [x] 排队/打断/继续、会话管理与运行卡UI。
- [x] Markdown保存和系统分享桥接。
- [x] 全量验证、安卓演示与覆盖安装、原签名1.0.9/code10、GitHub同步。

参考：https://github.com/ccch1mneyyy/dsh-Go （插话/打断、完成后折叠过程、分享/导出）；独立实现相关能力，不包含参考项目源码或角色资产。
