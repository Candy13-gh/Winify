# 参与 Winify 开发

## 本地构建

需要 macOS 13+、支持 Swift 5.9 或更新版本的 Apple Command Line Tools，无需完整 Xcode，无第三方依赖。进入项目根目录执行以下命令。

```sh
./build.sh test
./build.sh --no-install
```

生成的 `dist/Winify.app` 仅包含本机架构，无 Apple 公证。运行 `./build.sh snapshot` 可在 `.build/` 生成主窗口、空列表和独立设置窗口的深浅色预览。预览使用隔离的示例数据。在本机图形会话中可运行 `./build.sh ui-test`，额外模拟点击模块按钮。此测试使用默认窗口尺寸和本机控件坐标。

### 本机开发签名

未配置证书时默认使用临时签名，改动代码后 macOS 可能要求重新授权。经常在同一台 Mac 上更新时，可在首次构建前运行一次 `Scripts/setup-signing.sh`。它会在登录钥匙串中创建或复用名为 `Winify Local Development` 的自签名代码签名身份。私钥以不可导出的方式导入，项目只在 Git 忽略的 `.winify-signing-identity` 中保存公开的证书指纹。脚本不会改动系统信任设置。该身份仅供本机开发，不适合公开分发。

之后照常运行 `./build.sh install`。主程序和访达扩展共用证书，各自保留原有应用标识。从临时签名切换后，请在系统设置中为安装版重新授权一次。换工作副本后，在同一台 Mac 上重新运行配置脚本即可复用原证书。保留钥匙串中的证书及私钥，丢失后即使新建同名证书也会改变签名身份。

已配置的证书不可用时构建会失败。如果已安装版本使用证书签名，安装脚本会在退出运行中的程序前校验新主程序和扩展是否满足旧版的签名要求，拒绝用临时签名或不兼容的身份覆盖。原理见 [Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)。

### 安装与更新

- `./build.sh install` 构建并安装到 `/Applications/Winify.app`。如果安装版或本项目的构建版正在运行，安装成功后会重新启动安装版。
- 在项目根目录运行 `touch .winify-auto-install` 后，普通的 `./build.sh` 也会自动安装。此设置仅对当前工作副本生效，删除该标记文件即可关闭。
- 使用 `./build.sh --no-install` 可单次跳过安装。测试、截图和 `swift build` 都不会触发安装。

## 代码与验证

- [App](Sources/Winify/App) 管理菜单栏、主窗口、权限和设置。[Modules](Sources/Winify/Modules) 按功能组织，注册入口是 [ModuleID](Sources/Winify/App/Dashboard.swift)。
- [WinifyFinder](Sources/WinifyFinder) 是单独打包的访达扩展。与主程序共用的文件由 [compile.sh](Scripts/compile.sh) 列出。改动共享代码时请验证两个目标。
- [测试程序](Tests/WinifyTests) 使用项目的构建脚本运行。提交前执行 `./build.sh test` 和 `./build.sh --no-install`。涉及交互时，参照[手动验证清单](Docs/Testing.md)检查受影响的模块。请用临时文件测试移动和删除。
- 新增或修改模块时，请同步更新首页、[使用指南](Docs/Guide.md)和测试。涉及第三方资源时，请记录[来源及许可](THIRD_PARTY.md)。

## 反馈与贡献

反馈问题时请提供系统版本、芯片架构、Winify 版本和构建号、启用的相关模块、复现步骤、预期与实际表现。窗口相关问题请附上目标应用版本。请先遮盖用户名、窗口标题、聊天内容和文件路径，只附必要的日志片段。

每个变更尽量解决一个问题。请说明影响范围、验证结果和仍需实机确认的部分。提交前检查 Git 作者邮箱，避免提交签名材料、本地配置或真实用户数据。

## 源码发布检查

在干净的工作树中核对两个 Info.plist 的版本号、[项目许可](LICENSE)、应用内鸣谢及资源来源。以下命令从已提交的文件生成源码包，排除本机配置、构建缓存、Git 历史和设计草稿。

```sh
mkdir -p dist
git archive --format=zip --prefix=Winify/ -o dist/Winify-source.zip 'HEAD^{tree}'
```

在空目录中解压并运行测试及不安装的构建。检查主程序、访达扩展、空白模板和许可文件都在包内。归档规则仅作用于源码包，推送分支仍会公开该分支的历史记录。发布可执行文件前，另外核对签名、公证、第三方许可及对应版本源码。

## 打包供本机架构试用的 App

在 Git 工作副本中运行 `Scripts/package.sh`。脚本从当前提交导出源码，忽略未提交的改动、开发签名和自动安装设置。在独立目录中构建后，它会解压并校验 ZIP 内的主程序和访达扩展，在 `dist/` 下生成同名的 ZIP 和 Markdown 说明。脚本不会安装或上传文件。

说明中的首次打开命令绑定本次构建的代码签名哈希。分发时请将对应的说明、ZIP 校验值和源码版本一起提供。临时签名不证明开发者身份，首次运行也可以依照 [Apple 的说明](https://support.apple.com/zh-cn/102445)在系统设置中确认。不要对恶意软件或文件损坏警告使用该命令。
