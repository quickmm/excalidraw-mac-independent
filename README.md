# Excalidraw for Mac 1.4.2

这是一个由社区独立维护的 macOS 白板客户端，与 Excalidraw 官方无隶属关系。内置 Excalidraw 0.18.1，支持离线绘图、保存可编辑文件、导出 PNG 和 SVG，以及通过系统分享面板转发。基于 Swift、AppKit、SwiftUI 和 WKWebView，适用于 macOS 13 或更高版本，支持 Apple 芯片和 Intel。

## 安装与更新

从[最新发布页](https://github.com/quickmm/excalidraw-mac-independent/releases/latest)下载 DMG。请先保存画稿并退出旧版，再打开磁盘映像，把 Excalidraw 拖入「应用程序」。若已安装 1.0.2 或更早的版本，请选择替换。安装后推出磁盘映像，从「应用程序」打开客户端。

发布流程使用本地临时代码签名，未经过 Apple 公证。macOS 可能会阻止首次打开。先核对下载来源和发布页的 SHA256SUMS，确认可信后再参考 [Apple 的安全说明](https://support.apple.com/zh-cn/102445)。更新包签名和 Apple 公证用途不同。

发布版在运行期间每天检查一次客户端更新。新版本可用时会提示确认安装。也可以打开「Excalidraw → 检查更新…」。在「版本与更新设置…」中能查看更新记录、当前版本和自动检查开关。画稿、分享链接、转发客户端和本机数据位置请看[使用说明](Guide.txt)。

## 在右侧对话里画图和改图

点「AI 流程图」或按 ⇧⌘F 打开右侧聊天栏，左侧画布可以继续编辑。首次使用点右上角设置，选择服务商，粘贴个人 API Key，然后按下方步骤选择模型。输入拼音时提示文字会隐藏，组词期间回车交给输入法处理。确认文字后回车发送，Shift 加回车换行。

1. 先说「画一张请假审批流程图，包括员工提交、主管审批、人事备案和通知员工」。
2. 接着说「加一个不通过的分支，退回修改后重新提交」。同一张图会更新，回复下方可撤销。
3. 在画布上选中某一步，输入「把这一步改成绿色」。也可以先问「还有哪些情况漏了，先别改图」。

放大某个节点后打开或收起侧栏，会保持当前缩放。右侧栏若挡住单个选中节点，画布会水平移开一点，收起时会尊重你刚才的手动平移和缩放。编辑已有图时会保留仍存在的选中节点。新生成的流程图会自动适配视野，已有流程图可点击对话栏顶部的图名查看全图。拖动分隔线可调宽度。要改另一张图，选中它的节点后点「编辑选中」。对于旧版或手绘流程，请框选一张完整的流程图，包括带绑定文字的节点、绑定箭头和可选的独立标题。点纸笔图标可新建对话，原图保留。新图会放在已有内容右边。

| 服务商 | 获取个人密钥 | 预设模型 |
| --- | --- | --- |
| ChatGPT（OpenAI） | [OpenAI API Keys](https://platform.openai.com/api-keys) | [gpt-5.4-mini](https://developers.openai.com/api/docs/models/gpt-5.4-mini) |
| DeepSeek | [DeepSeek API Keys](https://platform.deepseek.com/api_keys) | [deepseek-flash](https://api-docs.deepseek.com/zh-cn/) |

### 选择模型和测试连接

1. 点「测试连接」读取账号的模型列表，查看耗时或错误提示。此操作只请求 [OpenAI 模型列表](https://developers.openai.com/api/reference/resources/models/methods/list)或 [DeepSeek 模型列表](https://api-docs.deepseek.com/zh-cn/api/list-models/)，不会生成内容。更改密钥或切换平台会清除上一次连接的结果。
2. 点模型名称即能搜索账号列出的对话模型。未连接或未列出对话模型时会提供常用选项。也可输入完整模型 ID。账号列表不能保证每个模型都有调用权限或兼容 Chat Completions 和 JSON 输出。
3. 选择「思考强度」。客户端根据 [OpenAI 对话接口](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create)和已知模型的支持情况提供档位。DeepSeek 优先采用列表返回的[思考模式](https://api-docs.deepseek.com/zh-cn/guides/thinking_mode/)档位。遇到未知模型会采用模型默认设置，省略未确认的参数。
4. 可选的「测试模型」使用所选模型和强度发送一条固定消息，检查能否返回指定的 JSON，可能产生少量费用。两项测试均不读取画稿或对话。
5. 点击「完成并返回对话」。已勾选保存时，成功通过任一测试后点完成，或首次对话成功后，密钥会存入本机钥匙串。两个服务商的密钥和模型设置分别保存。

实际用量与费用取决于服务商、模型和思考强度。[ChatGPT 订阅与 OpenAI API 独立计费](https://help.openai.com/en/articles/9039756-managing-billing-for-chatgpt-and-the-api-platform)。

只有主动发送消息时，客户端才会通过 HTTPS 把这次请求、同一平台最近最多五轮有效对话和当前目标流程图的结构发送给所选服务商。图结构包括标题、节点、颜色标记、选中节点、布局方向和连线。其他图形、图片、素材库和整个文件不会随请求发送。不要把敏感信息放入消息或流程图。离线绘图、保存和导出无需密钥。

每个画稿窗口单独维护对话，收起聊天栏后仍能继续，关闭窗口即清除。保存文件只增加图形标记，不含聊天记录或 API Key。重新打开可以继续修改图形。客户端会在每次发送前重读画布，在写入前检查目标是否发生变化。若有冲突，请点「重试」。模型可以只回复文字。需要修改画布时，原生程序先校验图结构，再由 Dagre 和 Excalidraw 在本地排版、绑定和提交一次可撤销的修改。每图最多 30 个节点、50 条边。改变结构、方向或文字尺寸时可能重新排版。请检查复杂连线和判断逻辑。

## 维护发布源

1. [检查编辑器](.github/workflows/upstream.yml)每天在 UTC 04:17 定时运行，也能在 Actions 中手动运行。它跟踪 [@excalidraw/excalidraw](https://www.npmjs.com/package/@excalidraw/excalidraw) 的 npm 正式版，跳过预览版和未发布的源码提交。若有新版，工作流会校验依赖、递增客户端版本和构建号，在 Mac 上测试，再核对待提交文件的摘要。通过后才会向 `main` 推送升级并调用发布流程。
2. [发布客户端](.github/workflows/release.yml)在独立的作业中构建、签名和发布。工作流要求启用 Actions，允许工作流向 `main` 普通推送并创建 Release。构建只使用仓库变量 `SPARKLE_PUBLIC_KEY`。签名作业通过标准输入读取仓库机密 `SPARKLE_PRIVATE_KEY`。两个值应来自同一对专用的 [Sparkle 签名密钥](https://sparkle-project.org/documentation/publishing/)。请妥善备份并限制仓库写入权限。
3. Release 包含 DMG、签名的 `appcast.xml` 和 SHA256SUMS。客户端通过 GitHub 的最新版下载地址获取更新清单，并在解包前验证签名。更新查询不包含用户画稿。若提交后发布失败，可修复失败原因，再在 `main` 上手动运行发布工作流。手动发布新版本时请同步修改 package.json、锁文件、Info.plist 中的版本和递增构建号、说明及 RELEASE_NOTES.md。保留已发布版本的文件和标签。

根据 [GitHub 的定时工作流规则](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows)，公开仓库连续 60 天无活动时定时任务会被停用。此时在 Actions 中选择检查编辑器的工作流，点击 Enable workflow 后手动运行一次。

## 从源码构建

在已安装 Apple Command Line Tools 和 Node.js 22 或 24 的 Mac 上，进入当前目录后运行下列命令。首次安装依赖需要联网。

```sh
npm ci --ignore-scripts --no-fund --no-audit
npm run build
bash Installer/package.sh
```

输出在 `build/`，包含应用、分享用 ZIP 和安装用 DMG。打包需要 Python 3 和 pip。默认的本地构建不连接客户端发布源，可选择检查编辑器稳定版。独立发行时请按发布工作流设置自己的 `SPARKLE_FEED_URL`、`SPARKLE_PUBLIC_KEY` 和 `SPARKLE_RELEASES_URL`，并用配套的私钥签名。重新构建或升级依赖时请使用干净的工作目录。

## 验证

```sh
npm test
node --test Tests/upstream.test.mjs
node Tests/release.mjs
codesign --verify --deep --strict --verbose=2 build/Excalidraw.app
lipo -archs build/Excalidraw.app/Contents/MacOS/Excalidraw
```

测试需在登录图形界面的 Mac 上运行。测试 App 存储在隔离的临时目录，依次检查示例、草稿、撤销、重做、PNG、SVG、保存与重开、图片保留、链接保护以及应用自打包。测试程序只在本地生成示例快照，使用 Web Crypto 和 zlib 检验 Swift 生成的分享数据，不向线上服务上传，也不向其他人发送文件。测试截图存放在 build 目录中。

AI 测试用 URLProtocol 模拟两个平台的成功、拒绝、超时和取消响应，使用内存密钥存储。测试覆盖分页列表、思考档位、请求参数、切换账号、连接和模型测试。图形界面测试覆盖输入法组词、选词与取消、清空后恢复提示、连续对话改图、只回答不改图、画布手动编辑、并发冲突、撤销重做、选择旧图、保存重开、侧栏开合、局部视图、窗口缩放与隐私边界。测试不需要个人 API Key。

## 数据流

- Web/desk.jsx 嵌入编辑器，负责中文界面、序列化和导出。Tools/bundle.mjs 打包脚本、字体及第三方声明。Liberation 未打包，旧版 Helvetica 字体在本机使用系统回退。
- Sources/Assets.swift 仅从应用资源目录提供本地内容。网页使用内容安全策略限制远程资源，外部网页通过默认浏览器打开。
- Sources/Board.swift 管理窗口、原子写入、恢复草稿和系统分享。导出 PNG 默认为 2 倍像素，长边上限 6000 像素，总像素上限 1500 万。SVG 内嵌使用的字形。
- Sources/Storage.swift 使用 CryptoKit 实现 Excalidraw v2 加密快照格式。分享链接只处理没有图片的画稿。用户明确确认后才请求第三方服务。该接口并非承诺长期可用的公共 API，生产发布前应确认其使用条件，使用无敏感信息的画稿做端到端验证。
- Sources/Distribution.swift 使用 macOS 内置 codesign 检查完整性，调用 ditto 打包应用与说明，无需额外安装命令行工具。

## 对外发布

若具备自己的 Developer ID Application 证书和公证凭据，可在本机导出环境变量 `SIGN_IDENTITY` 和 `NOTARY_PROFILE`，分别指定证书名与 notarytool 的钥匙串配置名称，再运行构建和打包命令。脚本会依次签名、提交公证并装订票据。发布前请在其他 Mac 上再次验证下载和首次启动。

- [Apple 应用公证说明](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
- [Apple 安全打开应用](https://support.apple.com/zh-cn/102445)
- [Excalidraw 项目与 MIT 许可](https://github.com/excalidraw/excalidraw)
- [分享格式参考](https://github.com/excalidraw/excalidraw/blob/master/packages/excalidraw/data/encode.ts)

## 图标

应用与欢迎页使用 [Excalidraw 公开的 SVG 图标](https://github.com/excalidraw/excalidraw/blob/c2afe49b0c37eef1983e65fc6a4a15d873a1fd0c/public/favicon.svg)。构建时用 AppKit 渲染各档尺寸并生成 ICNS。本项目为独立 Mac 客户端，与 Excalidraw 官方无隶属关系。

## 许可

本项目新增代码使用 MIT 许可。第三方依赖、内置字体各自保留原许可。应用含完整声明，亦可在构建完成后查看 build/Notices.txt。转发请保留许可。
