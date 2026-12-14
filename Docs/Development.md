# 构建与测试

Harbor 使用 SwiftUI 和 AppKit 实现窗口、服务器列表、文件表格及原生菜单。每个连接启动一个独立的 Go 子进程，通过标准输入和标准输出交换带请求标识的 JSON 行。SSH、SFTP 和 FTP 直接连接目标服务器，前端与连接组件之间不监听网络端口。

终端由本地 WebKit 视图加载随应用提供的 xterm.js。每个 SSH 标签拥有自己的 PTY。终端按字节传输数据，WebKit 确认已处理的数据量后，连接组件才继续放行更多输出。大量终端输出不会共用文件管理通道的缓冲额度。

## 构建环境

- 安装了 Apple Command Line Tools 或 Xcode 的 macOS。构建目标为 macOS 14.0。
- Swift 5 语言模式。开发版在 Swift 6.4.2 与 macOS 27.2 SDK 上编译验证。
- Go 1.27.5 或兼容的较新版本。Go 依赖由 `Engine/go.mod` 和 `Engine/go.sum` 固定。
- 生成通用包需要 SDK 同时提供 `arm64`、`x86_64` 两套目标。若本机 SDK 只能构建当前架构，请使用默认构建命令。

从仓库根目录运行。已安装合适版本的 Go 时跳过第一行。引导脚本只会把经 SHA-256 核验的 Go 官方工具链解压到 `.build/go`，不会修改全局 PATH。

```bash
./Scripts/bootstrap-go.sh
./Scripts/build.sh
open Harbor.app
```

如果默认的 Go 模块代理超时，可以仅在当前终端执行 `export GOPROXY='https://goproxy.cn|https://proxy.golang.org'` 后重试。请保留 `go.sum` 和模块校验。

`Scripts/build.sh` 会在临时目录完成构建与本地签名，验证通过后再放到项目根目录。它只会替换带有本项目 bundle ID 的应用。制作包含双架构应用的 ZIP 可运行下列命令。

```bash
./Scripts/package.sh
(cd dist && shasum -a 256 -c SHA256SUMS.txt)
```

ZIP 和校验文件生成在 `dist/`，不跟踪到 Git 中。打包脚本会解压产物，重新核验两套架构及签名，并对比解压后的主程序和连接组件。

## 验证

测试需要 Python 3、macOS 自带的 OpenSSL 与 OpenSSH 工具以及可用的图形会话。本次验证使用 Apple Command Line Tools 提供的 Python 3.9.6。初次运行会在 `.build/testenv` 创建隔离环境，按 `Tests/requirements.txt` 安装本机测试依赖。

```bash
./Scripts/test.sh
```

- Go 单元测试检查路径与名称、目录遍历、文本大小及编码、冲突命名，以及失败时对原有文件的保护。
- `Tests/integration.py` 启动仅绑定 `127.0.0.1` 的 SSH、SFTP、FTP、显式及隐式 FTPS 服务。每次使用临时文件、临时密钥和独立 SSH Agent。测试覆盖主机指纹、认证、PTY、SSH 重新交换密钥、取消、目录传输、编辑和数据完整性。
- `Tests/UITest.swift` 在独立 bundle ID 和隔离配置目录中运行。它通过应用模型驱动原生窗口，检查 WebKit 终端实际渲染结果及文件往返。界面截图保留在 `.build/review.*`，最近一次的目录路径记录在 `.build/review-path`。
- 要单独验证钥匙串接口，可执行 `HARBOR_CHECK_KEYCHAIN=1 ./Scripts/check-ui.sh`。该可选用例使用独立的随机账号和值，完成创建、读回、更新、删除后再次核实不存在此项。
- 已构建正式版后，可直接验证包内的连接组件。

```bash
.build/testenv/bin/python3 Tests/integration.py Harbor.app/Contents/MacOS/harbor-engine
```

本机测试无法覆盖所有服务器策略、证书链、语言编码、网络故障或目标操作系统版本。Intel 架构已交叉构建并核验二进制结构，运行测试使用 Apple 芯片。

## 项目目录

| 目录 | 内容 |
| --- | --- |
| `Sources/` | 表单、连接状态、原生文件表格、传输队列、终端桥接、设置与编辑器 |
| `Engine/` | 连接组件、SSH 会话、FTP 与 SFTP 文件操作、传输及单元测试 |
| `Resources/` | 应用图标、离线终端资源与第三方许可 |
| `Scripts/` | 构建、打包、资源更新与测试脚本 |
| `Tests/` | 临时服务器、协议集成用例及原生应用验证 |
| `Docs/` | 构建说明与界面截图 |

已提交的前端资源可直接打包。若需要按锁文件重新生成 xterm.js 资源，安装 Node.js 和 npm 后执行 `./Scripts/update-terminal.sh`。图标源文件位于 `Scripts/Icon.swift`。

```bash
mkdir -p .build
swift Scripts/Icon.swift .build/Harbor.iconset
iconutil -c icns .build/Harbor.iconset -o Resources/Harbor.icns
cp .build/Harbor.iconset/icon_128x128@2x.png Resources/Mark.png
```
