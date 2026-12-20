# Nestory 代码导览

iPhone 负责选择、上传和浏览文件。Mac 上的 FastAPI 服务负责鉴权、读写硬盘和维护索引。macOS 菜单栏应用通过本机 HTTP 接口查看状态和传输记录，通过 launchctl 控制服务。两个客户端都依赖服务端，文件最终存放位置由所用接口决定。

## Mac 网页传输版

使用 [打包脚本](../scripts/build-macos.sh) 生成的 DMG 包含独立的 [网页服务](../server/desktop.py) 和 [前端资源](../server/web)。[EmbeddedServer.swift](../clients/macos/Sources/Core/EmbeddedServer.swift) 启动内置程序，通过匿名管道传入本次运行的管理凭证。管道关闭后服务退出。直接通过 Xcode 运行未包含该程序的目标时，继续使用原服务管理模式。

- 默认绑定 `127.0.0.1:18765`。用户确认后额外绑定检测到的唯一 utun 私网 IPv4 地址（100.64.0.0/10）。地址消失时退回本机模式。地址检测不能证明网络归属，需与 Tailscale 客户端核对。连接异常时检查两端是否在线、私网访问策略是否允许 TCP 18765，以及 macOS 防火墙是否允许应用接收连接。
- 配对码随机生成，有效期 120 秒，限 6 次尝试，成功后失效。二维码使用 URL 片段，网页配对后使用当前标签页的会话凭证，最多 12 小时。重启服务断开所有设备。所有配对设备均可读取同一组文件和最近文字消息。
- 数据保存在 `~/Library/Application Support/Nestory/`。Shared 目录内的文件与原生版的备份目录互相独立。网页服务没有加载原生版的硬盘管理路由。关闭窗口保留菜单栏和服务，退出应用或 Mac 休眠会影响连接。
- 开发者在安装完整 Xcode 和 Python 3.13 的 Mac 上从仓库根目录执行以下命令。脚本在临时目录创建虚拟环境，使用 PyInstaller 嵌入服务，生成当前架构的安装包和校验值。运行测试时使用临时目录和随机回环端口。

```sh
NESTORY_PYTHON=/opt/homebrew/bin/python3.13 scripts/build-macos.sh
(cd dist && shasum -a 256 -c Nestory-arm64.dmg.sha256)
python3 scripts/test-desktop.py /Applications/Nestory.app/Contents/Helpers/NestoryServer
```

下面的 8000 端口、原生相册备份和 LaunchAgent 说明适用于原生客户端开发模式。

## 从哪里读起

| 想了解的部分 | 入口与职责 |
| --- | --- |
| 服务启动 | [run.py](../server/run.py) 用 Uvicorn 启动开发服务。[main.py](../server/app/main.py) 在生命周期开始时初始化照片表，挂载四组路由。 |
| 服务公共层 | [config.py](../server/app/core/config.py) 从环境和工作目录下的 .env 读取配置。[auth.py](../server/app/core/auth.py) 校验 Bearer Token。[storage.py](../server/app/core/storage.py) 检查挂载点和照片目录。[database.py](../server/app/core/database.py) 建立 SQLite WAL 连接。[feed.py](../server/app/core/feed.py) 管理传输记录。 |
| 共享模型 | [APIModels.swift](../clients/shared/APIModels.swift) 定义容量、备份统计与传输记录的解码模型。两个 App 直接编译同一份源码。 |
| iOS 导航 | [NestoryApp.swift](../clients/ios/Sources/App/NestoryApp.swift) 打开 [ContentView.swift](../clients/ios/Sources/App/ContentView.swift)，显示备份中心、硬盘浏览、隔空快传、设置四个页签。 |
| iOS 网络 | [SettingsView.swift](../clients/ios/Sources/Features/Settings/SettingsView.swift) 保存地址与令牌。[APIClient.swift](../clients/ios/Sources/Core/APIClient.swift) 拼接请求、添加认证头、探测状态。[MultipartBuilder.swift](../clients/ios/Sources/Core/MultipartBuilder.swift) 将上传请求体写入临时文件。 |
| Mac 管理端 | [NestoryMacApp.swift](../clients/macos/Sources/App/NestoryMacApp.swift) 定义菜单栏和主窗口。[DashboardView.swift](../clients/macos/Sources/Features/Dashboard/DashboardView.swift) 与 [FeedBubbleRow.swift](../clients/macos/Sources/Features/Dashboard/FeedBubbleRow.swift) 展示仪表盘和传输记录。[NestoryManager.swift](../clients/macos/Sources/Core/NestoryManager.swift) 读取配置和日志、管理进程、查询统计、发送文本、在 Finder 中定位文件。 |

## 业务流程与数据位置

### 相册备份

1. [BackupHubView.swift](../clients/ios/Sources/Features/Backup/BackupHubView.swift) 统一提供相册和普通文件备份入口。
2. [PhotoBackupService.swift](../clients/ios/Sources/Features/PhotoBackup/PhotoBackupService.swift) 申请相册授权，按创建时间倒序扫描可访问的资源，每批 200 个本地标识发给服务端。
3. [照片路由](../server/app/modules/photos/router.py) 和 [请求响应模型](../server/app/modules/photos/schemas.py) 定义接口。[service.py](../server/app/modules/photos/service.py) 按设备及资源标识查库，检查对应文件是否存在，清理失效索引并返回缺失项。
4. 客户端只上传缺失项。大于 30 MiB 的资源按 4 MiB 分片，服务端在 `LOCAL_DATA_DIR/uploads/<upload_id>` 暂存并合并。客户端根据设备、相册标识、文件名、拍摄时间、分片大小和原文件内容计算稳定的会话 ID。重新开始时会再次导出并读取原片，向服务端查询并跳过已收到的分片。旧版本生成的随机会话 ID 无法复用。
5. 两条上传路径都按 SHA-256 去重。新文件归档至 `PHOTO_BACKUP_DIR/YYYY/MM`，相同内容可复用已有文件。索引写入 `LOCAL_DATA_DIR/db/hub.db` 的 [photo_assets 表](../server/app/modules/photos/models.py)。
6. [系统统计](../server/app/modules/system/router.py) 分别计算记录数、不同哈希数和索引大小。大小按所有记录求和，共用文件会重复计入。排查实际空间请看磁盘容量。

### 普通文件与硬盘浏览

- [FileBackupService.swift](../clients/ios/Sources/Features/FileBackup/FileBackupService.swift) 负责上传和进度回调。[FolderPickerView.swift](../clients/ios/Sources/Features/DiskBrowser/FolderPickerView.swift) 用于选择目录。未指定目标时写入 `FILE_BACKUP_DIR/YYYY/MM`，指定非空 target_dir 时相对外接卷根目录写入。
- [DiskBrowserView.swift](../clients/ios/Sources/Features/DiskBrowser/DiskBrowserView.swift) 负责目录导航与管理操作。[DiskBrowserService.swift](../clients/ios/Sources/Features/DiskBrowser/DiskBrowserService.swift) 处理缓存、下载和变更请求。[FilePreviewViews.swift](../clients/ios/Sources/Features/DiskBrowser/FilePreviewViews.swift) 提供 Quick Look 和视频播放。
- [文件路由](../server/app/modules/files/router.py) 有两套路径基准。list 和 download 使用文件备份目录，browse、raw、新建、重命名和删除使用整个外接卷。自选目录上传后，去硬盘浏览页查找。删除目录会递归删除内容，操作范围可超出备份目录。

### 隔空快传

- [DropView.swift](../clients/ios/Sources/Features/Drop/DropView.swift) 展示时间线和发送入口。[DropService.swift](../clients/ios/Sources/Features/Drop/DropService.swift) 发送文字、照片和文件。[快传路由](../server/app/modules/drop/router.py) 将文件存入服务进程用户的 `~/Downloads/NestoryDrop`。
- Mac 发给手机的文字同时写入 `LOCAL_DATA_DIR/drop_inbox.json`（最多 30 条）和 `transfer_feed.json`（同目录，最多 100 条）。两端界面读取共享时间线，默认请求 80 条。清空时间线会影响两端显示，收件箱与已落盘文件仍保留。

## API 速查

统一前缀为 `/api/v1`。以下 25 个方法与路径组合中，只有 GET /health 允许匿名调用。其余请求使用 `Authorization: Bearer <API_TOKEN>`。

| 分组 | GET | POST | DELETE |
| --- | --- | --- | --- |
| 系统 | /health、/auth-test、/stats | — | — |
| /photos | /list、/download/{photo_id} | /check、/upload、/chunk/init、/chunk/upload、/chunk/complete | — |
| /files | /list、/download、/browse、/raw | /upload、/mkdir、/rename | /item |
| /drop | /feed、/inbox | /send、/send-text、/push-text | /feed、/inbox/{item_id} |

## 从旧版本升级

- 同一签名团队覆盖安装时保留原 Bundle ID，继续使用原有的钥匙串、后台任务标识和队列。照片索引继续使用 `db/hub.db`，无需迁移文件。
- Mac 管理端优先读取 `NESTORY_ROOT` 和 `NESTORY_PORT`，也识别旧版环境变量。未安装新版 LaunchAgent 时沿用现有的 `com.junlai.macminihub` 服务，避免重复启动。
- 新安装默认使用 `~/Downloads/NestoryDrop`。如只有旧版 `~/Downloads/MacMiniDrop` 目录，仍使用原目录。改名不会移动或删除既有文件。

## 本地运行与排查

从项目根目录进入 server。已有可用虚拟环境时可跳过创建和安装。

```sh
cd server
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
```

在 server/.env 配置 API_TOKEN、EXTERNAL_VOLUME_PATH、PHOTO_BACKUP_DIR、FILE_BACKUP_DIR、LOCAL_DATA_DIR。外接卷路径应指向实际挂载点，照片目录需预先存在，两个备份目录建议设在该卷下。本地数据目录可指向项目根目录下的 data。不要提交令牌或运行数据。

确认 8000 端口未被托管服务占用后，在 server 目录运行 `.venv/bin/python run.py`。开发入口启用自动重载并监听所有网络接口。只在本机调试时可用 `.venv/bin/python -m uvicorn app.main:app --host 127.0.0.1 --port 8000`。

| 现象 | 检查顺序 |
| --- | --- |
| iOS 测试连接失败 | 用 Xcode 打开 [双端工程](../clients/Nestory.xcodeproj)，核对设置中的地址应包含 /api/v1。先在 Mac 请求 http://127.0.0.1:8000/api/v1/health 。若返回 503，检查卷挂载和照片目录。若本机正常，再检查手机网络及服务监听地址。 |
| 测试成功但上传失败 | 设置页只请求 health。用带认证头的 /auth-test 单独验证令牌，再检查目标目录与写权限。 |
| Mac 管理端无法启停 | NestoryManager 默认按编译时源码路径定位项目，连接本机 8000 端口。可通过管理端环境变量 NESTORY_ROOT、NESTORY_PORT 覆盖。服务配置位于 ~/Library/LaunchAgents/com.junlai.nestory.plist。该 LaunchAgent 文件未随项目提供。核对工作目录、解释器路径及 data/logs 下的 server.out.log 和 server.err.log。 |

## iPhone 备份队列

点击「立即备份新照片」创建相册快照。中断后使用「继续上次备份」完成原队列。期间新增的资源可以在本轮完成后再次备份，也可以点击「重新扫描相册（包含新增照片）」替换当前队列。重新扫描会重新核对 Mac 索引，保留 Mac 上的备份和分片。

[BackupQueue.swift](../clients/ios/Sources/Core/BackupQueue.swift) 在 iPhone 的 Application Support/PhotoBackup/queue.sqlite 中按服务器地址和设备标识隔离任务，只记录资源标识和状态。切换服务器后，原队列保留在原地址下。

| 状态 | 恢复方式 |
| --- | --- |
| check | 待比对，每批最多 200 项。比对结果整批提交。 |
| ready | Mac 已确认缺失，可直接读取原片。 |
| sending | 正在准备或上传。恢复时先等待系统遗留任务结束，再向 Mac 核对未确认项。 |
| failed | 原片读取等单项错误。本轮跳过，下次继续时重新比对。若原片已删除或不再授权，可重新扫描。 |
| 已确认 | 整文件上传成功、分片合并成功或 Mac 确认已有文件后，删除对应队列行。 |

最多同时处理 3 项，视频一次只导出一个。每项确认后补充下一项。暂停会取消已提交的当前上传，正在读取的 iCloud 原片可能需要等待本次读取结束。系统重新唤醒 App 时，整文件成功回调可直接更新队列。分片回调只代表该片上传成功。下次开始前会等系统任务结束，再清理专用暂存目录。

## iPhone 长时间备份

- 照片备份直接调用带认证的比对接口，跳过设置页 2.5 秒的探测。[TokenStore.swift](../clients/ios/Sources/Core/TokenStore.swift) 在首次读取时尝试将旧令牌迁入设备钥匙串，写入成功后移除旧值。
- [PhotoTransfers.swift](../clients/ios/Sources/Core/PhotoTransfers.swift) 在用户启动备份时申请 BGContinuedProcessingTask，使用后台 URLSession 传输已经准备好的文件或分片。锁屏后系统可能延迟调度。未获批准时界面会提示保持前台。原片读取、准备下一个分片和合并请求都需要 App 获得运行时间。
- 网络错误及部分临时 HTTP 错误在请求返回后分别等待 1、2、4、8 秒重试。系统等待网络的时间另计。401 检查令牌，403 检查服务账户能否读写外接卷和本地目录，503 检查挂载与照片目录，507 检查 Mac 本地盘与外接盘剩余空间。
- 手动暂停、系统终止或重试耗尽后，继续备份只核对未比对、失败和状态不确定的项目。已归档文件会跳过，未完成的大文件会查询分片状态。强制退出后不会自行重启整批任务。首次大批量备份建议接电，保持 iPhone 和 Mac 网络可达。
- 若 iCloud 原片尚未下载，界面会显示读取阶段。切换网络前后可根据读取、上传、合并三个阶段定位等待位置。

## 更新和验证

1. 在没有传输任务时通过 Mac 管理端重启服务，确保加载新代码。iPhone 端在 Nestory-iOS 目标中选择签名团队并安装新版，保留原有应用数据。工程当前最低部署版本为 iOS 27.2。
2. 在 server 目录运行 `.venv/bin/python -B -m unittest discover -s tests -v`。测试使用临时目录，覆盖分片中断与恢复、合并长度错误、重复备份、失效索引、并发同名文件、时间线、接口唯一性和存储错误响应。
3. 真机选择包含小照片与大于 30 MiB 视频的相册开始备份。切换到其他应用、锁屏，再恢复前台观察进度。上传中短暂断网后恢复，确认已传分片未重复提交。暂停后重开备份，检查视频可播放，再执行一次应跳过已完成项。
4. [persistence.py](../server/app/core/persistence.py) 使用进程内锁和原子替换，适用于当前单进程 Uvicorn 部署。多进程部署前需将共享写入改为跨进程事务。

在项目根目录运行队列测试。测试使用独立临时数据库，不读取手机相册。

```sh
swiftc clients/ios/Sources/Core/BackupQueue.swift clients/ios/Tests/BackupQueueTests.swift -o /tmp/nestory-queue-tests
/tmp/nestory-queue-tests
```
