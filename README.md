# Nestory

在 Mac 上收发文件、照片和文字。手机可以直接使用浏览器配对。仓库同时保留原生 iOS 相册备份和外接硬盘管理的开发版本。

## Mac 网页版快速上手

1. 打开 `Nestory-arm64.dmg`，将 Nestory 拖入 Applications，再从应用程序启动。当前为 Apple 芯片本地测试版，使用临时签名，未经 Apple 公证。请核实来源，不要全局关闭系统安全保护。
2. 默认仅本机可访问。点击「网页连接 → 生成配对码 → 在 Mac 上打开网页」即可试用。安装包已内置运行环境，无需 Python、Xcode 或 .env。
3. 在 Mac 和手机上连接[同一个 Tailscale 私网](https://tailscale.com/docs/how-to/quickstart)。核对界面显示的私网 IPv4 地址后开启手机访问，再生成配对码，用手机相机扫码或手动打开显示的网址。只在 Mac 端点「开启手机访问」会启用私网监听，重启 App 后需重新开启。
4. 在 Mac 点「在 Finder 中打开」即可放入或取出文件。手机在网页中选择「文件」或「文字」。单个文件最大 2 GiB，上传过程中请保持浏览器打开。

[安装与手机连接说明](docs/安装与手机连接.txt) · [网页服务设计与打包](docs/architecture.md#mac-网页传输版)

网页端只共享指定目录顶层的普通文件和传输消息，不提供自动相册备份、整盘浏览或远程删除。使用 HTTP 和 Tailscale 私网，勿将 18765 端口直接转发到公网。

## 项目结构

```text
Nestory/
├── clients/
│   ├── Nestory.xcodeproj   两个平台的 Xcode 入口
│   ├── shared/                跨平台 API 数据模型
│   ├── ios/                   iPhone 与 iPad 应用
│   │   ├── Sources/           App、Core、Features
│   │   ├── Resources/         图标与 Info.plist
│   │   └── Tests/             备份队列测试
│   └── macos/                 Mac 菜单栏管理应用
│       ├── Sources/           App、Core、Features
│       └── Resources/         图标与 Info.plist
├── server/
│   ├── desktop.py             安装版独立网页服务
│   ├── web/                   浏览器界面
│   ├── app/                   FastAPI 入口、公共层和业务模块
│   ├── tests/                 服务端回归测试
│   └── .env.example           本地配置模板
├── scripts/                   Mac 打包与安装包测试
└── docs/                      架构、接口与排查指南
```

两个客户端都将程序入口放在 `App/`、平台服务放在 `Core/`、用户功能放在 `Features/`。修改两端共用的响应字段时，先看 [共享模型](clients/shared/APIModels.swift) 和 [接口速查](docs/architecture.md#api-速查)。

## 开发模式 · 启动原生客户端服务

在 Mac 上挂载外接盘并创建照片与文件备份目录。从仓库根目录运行下列命令。已有环境可跳过对应步骤。

```sh
cd server
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
cp -n .env.example .env
openssl rand -hex 32
```

把最后一条命令生成的值填入 `server/.env` 的 `API_TOKEN` 并取消该行注释。按[配置模板](server/.env.example)修改挂载点和两个备份目录。使用 `../data` 时，服务工作目录应为 `server/`。

在 `server/` 中运行 `.venv/bin/python run.py`，然后检查 [本机健康接口](http://127.0.0.1:8000/api/v1/health)。开发服务监听所有网络接口，持有令牌的客户端可以管理整个外接卷，包括删除目录。请仅在可信网络使用，勿直接暴露到公网。

## 开发模式 · 构建应用

用支持 iOS 27.2 SDK 和当前工程格式的 Xcode 打开 [Nestory.xcodeproj](clients/Nestory.xcodeproj)，选择对应 Scheme。

| Scheme | 平台 | 首次运行 |
| --- | --- | --- |
| `Nestory-iOS` | iOS 27.2+ | 真机安装前在 Signing & Capabilities 选择自己的团队。打开设置，填写手机可访问的 Mac 地址（例如 `http://macmini.local:8000/api/v1`）和同一个令牌。 |
| `Nestory-macOS` | macOS 14+ | 选择 My Mac。默认读取构建时仓库里的 `server/.env`，可用 `NESTORY_ROOT` 指定其他仓库路径。 |

使用自己的签名团队时，可按需改用唯一的 Bundle Identifier。更换标识会改变应用的数据容器。Mac 的服务启停按钮依赖本机 LaunchAgent，手动启动服务可直接使用 HTTP 功能。详见[运行与排查](docs/architecture.md#本地运行与排查)。

## 测试与文档

从仓库根目录运行以下测试。它们使用临时数据，不操作真实相册或备份盘。

```sh
(cd server && .venv/bin/python -B -m unittest discover -s tests -v)
swiftc clients/ios/Sources/Core/BackupQueue.swift clients/ios/Tests/BackupQueueTests.swift -o /tmp/nestory-queue-tests
/tmp/nestory-queue-tests
```

[架构与数据流](docs/architecture.md) · [备份队列](docs/architecture.md#iphone-备份队列) · [后台运行和断点恢复](docs/architecture.md#iphone-长时间备份)
