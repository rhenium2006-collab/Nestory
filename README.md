# Nestory

用 Mac 和外接硬盘备份 iPhone 相册、管理文件、互传文字和照片。iOS 与 macOS 应用共用一个 Xcode 工程，分别连接同一个 FastAPI 服务。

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
│   ├── app/                   FastAPI 入口、公共层和业务模块
│   ├── tests/                 服务端回归测试
│   └── .env.example           本地配置模板
└── docs/                      架构、接口与排查指南
```

两个客户端都将程序入口放在 `App/`、平台服务放在 `Core/`、用户功能放在 `Features/`。修改两端共用的响应字段时，先看 [共享模型](clients/shared/APIModels.swift) 和 [接口速查](docs/architecture.md#api-速查)。

## 启动服务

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

## 构建应用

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
