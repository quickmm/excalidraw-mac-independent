# Excalidraw for Mac 1.2.0

这是一个由社区独立维护的 macOS 白板客户端，与 Excalidraw 官方无隶属关系。内置 Excalidraw 0.18.1，支持离线绘图、保存可编辑文件、导出 PNG 和 SVG，以及通过系统分享面板转发。基于 Swift、AppKit 和 WKWebView，适用于 macOS 13 或更高版本，支持 Apple 芯片和 Intel。

## 安装与更新

从[最新发布页](https://github.com/quickmm/excalidraw-mac-independent/releases/latest)下载 DMG。请先保存画稿并退出旧版，再打开磁盘映像，把 Excalidraw 拖入「应用程序」。若已安装 1.0.2 或更早的版本，请选择替换。安装后推出磁盘映像，从「应用程序」打开客户端。

发布流程使用本地临时代码签名，未经过 Apple 公证。macOS 可能会阻止首次打开。先核对下载来源和发布页的 SHA256SUMS，确认可信后再参考 [Apple 的安全说明](https://support.apple.com/zh-cn/102445)。更新包签名和 Apple 公证用途不同。

发布版在运行期间每天检查一次客户端更新。新版本可用时会提示确认安装。也可以打开「Excalidraw → 检查更新…」。在「版本与更新设置…」中能查看更新记录、当前版本和自动检查开关。画稿、分享链接、转发客户端和本机数据位置请看[使用说明](Guide.txt)。

## 用文字生成可编辑流程图

打开「文件 → AI 流程图…」（⇧⌘F），选择方向与服务商，将个人 API Key 填入密钥栏，描述过程后点击「生成并插入」。例如，输入「用户提交退款申请，未发货则直接退款，已发货则先退货验收。验收通过后退款，未通过转人工处理，最后通知用户」。

| 服务商 | 获取个人密钥 | 预设模型 |
| --- | --- | --- |
| ChatGPT（OpenAI） | [OpenAI API Keys](https://platform.openai.com/api-keys) | [gpt-5.4-mini](https://developers.openai.com/api/docs/models/gpt-5.4-mini) |
| DeepSeek | [DeepSeek API Keys](https://platform.deepseek.com/api_keys) | [deepseek-flash](https://api-docs.deepseek.com/zh-cn/) |

模型栏留空即可使用预设，也可以填写该平台支持 Chat Completions 和 JSON 输出的模型名称。调用可能产生费用，具体取决于平台和账户。[ChatGPT 订阅与 OpenAI API 独立计费](https://help.openai.com/en/articles/9039756-managing-billing-for-chatgpt-and-the-api-platform)。

生成时，原生面板通过 HTTPS 将输入的描述和绘图指令发给选定的平台。客户端不附加现有画稿、历史提示或素材库。可选择在成功后将凭据存入本机钥匙串，在同一面板移除。密钥不会写入画稿、应用包或分享文件。离线画图、打开画稿与导出均不需要密钥。

模型只能返回由标题、节点和连线组成的 JSON。原生代码校验类型、数量、长度和引用后，才将图结构交给本地编辑器。Dagre 在本机排列节点，Excalidraw 负责文字绑定与连线编辑。生成上限为 30 个节点和 50 条边。新图插在已有内容右侧，按 ⌘Z 可一次撤销整个插入。请核实分支逻辑和复杂连线。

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

AI 测试用 URLProtocol 模拟两个平台的成功、拒绝、超时和取消响应，使用内存密钥存储。图形界面测试会插入两份原生图形并验证绑定、导出和撤销。测试不需要个人 API Key。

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
