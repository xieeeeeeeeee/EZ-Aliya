# 手机界面参考（2026-12-04）

用户要求重点借鉴DSHgo，同时参考豆包与DeepSeek；已选白底、少量粉色。这里只研究公开产品交互，采用本项目自己的Flutter实现，不复制第三方源码、角色或品牌图像。

## 已查看的原始资料
- [DSH Go](https://github.com/ccch1mneyyy/dsh-Go)：[模型/主机选择截图](https://raw.githubusercontent.com/ccch1mneyyy/dsh-Go/main/docs/assets/f-remote-zh-light.webp)、[过程与完成截图](https://raw.githubusercontent.com/ccch1mneyyy/dsh-Go/main/docs/assets/f-steer-zh-light.webp)。观察到轻量顶栏、选项面板、完成后的过程收起、文件条目。对应本项目：紧凑模型入口、单行状态、独立文件卡。
- [另一同名DSHgo](https://github.com/just-a-FA-for-name/DSHgo)：README记录抽屉默认收起、切换会话/遮罩/返回关闭及连接状态。对应会话抽屉、明确状态和重试，不引入远程桌面或隧道依赖。
- [DeepSeek官方手机界面](https://www.deepseek.com/images/download/mobile-en-606.webp)、[下载页](https://www.deepseek.com/en/download/)：观察到白色阅读区、浅灰输入区、思考/搜索轻量控制、附件入口及历史列表。对应本项目：工具靠近输入区，助手正文不包大色块，用户气泡浅粉。
- [豆包官方App Store](https://apps.apple.com/cn/app/id6459478672)：查看公开六张宣传合成图，观察到简洁顶栏、任务入口、结果卡和正文尾部操作。不能据此断言真实Android手势/加载行为。

## 设计约束
保持EZ Aliya及粉色GPT启动图标；配色采用白/灰/石墨文字、少量粉色。触点至少48dp；支持暗色、小屏、横屏、大字及键盘。所有入口必须关联已有真实功能，不添加未实现的语音/图片生成控件。保留联网、模型与思考选择、200MiB索引、PPTX/DOCX/PDF生成及数学公式。

参考图只作为研究资料，未纳入应用资产。具体实现和可用性以本项目测试与安卓实际截图为准。
