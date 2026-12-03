# 联网搜索和网页读取

用户已明确要求加入。实测现有中转Responses API可执行web_search并返回url_citation。

实现：联网开关默认开启并持久化，联网调用Responses、强制工具执行，关闭继续原chat/completions；保留图片、文档、历史和思考强度。服务端搜索工具负责搜索及公开网页读取。来源以可点击HTTPS/HTTP链接显示，原生浏览器打开。错误或未执行工具明确失败，不静默降级。联网等待显示状态，不声称实时逐字输出。

- [x] 请求与来源/失败回归测试先运行失败。
- [x] 实现独立联网模块、开关和安全链接打开。
- [x] 全量测试、分析、真实搜索和指定网页读取验证。
- [x] 版本1.0.4、原签名构建，Android覆盖安装及联网开关视觉核验，交付APK。

参考：https://developers.openai.com/api/docs/guides/tools-web-search
