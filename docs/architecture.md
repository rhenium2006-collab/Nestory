# Nestory developer guide

## Mac browser transfers

The [DMG build](../scripts/build-macos.sh) bundles a [web server](../server/desktop.py) and [browser UI](../server/web). The Mac app passes a temporary admin credential through a pipe. Closing the pipe stops the helper. Closing the window leaves the menu bar app running.

The helper listens on 127.0.0.1:18765. Phone access adds a single detected tunnel address in 100.64.0.0/10 after confirmation. Verify it in Tailscale. If the address disappears, access returns to localhost. Check the firewall and Tailscale rules for TCP 18765 if pairing fails.

Codes expire after two minutes or six attempts. Each code pairs one browser tab for up to 12 hours. Restarting the service ends all sessions. Browsers share recent messages and top-level files in ~/Library/Application Support/Nestory/Shared/. The helper excludes native backup and drive management routes.

Build with Xcode and Python 3.13. Run the helper test against an installed copy.

```sh
scripts/build-macos.sh
(cd dist && shasum -a 256 -c Nestory-arm64.dmg.sha256)
python3 scripts/test-desktop.py /Applications/Nestory.app/Contents/Helpers/NestoryServer
```

## Native development server

For an upgrade, stop the server first. Move the previous .env to ~/Library/Application Support/Nestory/Server/ and its local data to the data subfolder. Update LOCAL_DATA_DIR or remove it to use the default. Keep external backup paths unchanged.

For a new installation, mount the drive and create the backup folders. From the repository root, run the following commands.

```sh
cd server
umask 077
home="$HOME/Library/Application Support/Nestory/Server"
mkdir -p "$home/data/logs"
python3 -m venv "$home/venv"
"$home/venv/bin/python" -m pip install -r requirements.txt
cp -n .env.example "$home/.env"
openssl rand -hex 32
```

Set API_TOKEN in `$home/.env` to the generated value and configure the drive and backup paths. Local data defaults to `$home/data`. Start the server with `"$home/venv/bin/python" -B run.py`. Point LaunchAgent logs to `$home/data/logs/server.out.log` and `server.err.log`.

The development server binds to all interfaces. A token grants access to the entire mounted volume, including recursive deletion. Use a trusted network. Run one Uvicorn process because [JSON writes](../server/app/core/persistence.py) use process-local locks.

Open [Nestory.xcodeproj](../clients/Nestory.xcodeproj) in Xcode with the iOS 27.2 SDK.

- **Nestory-iOS** requires iOS 27.2 or later. Select a signing team. In Settings, enter the token and a reachable URL such as `http://mac.local:8000/api/v1`.
- **Nestory-macOS** requires macOS 14 or later. Select My Mac. Without the packaged helper, the app manages the development service. NESTORY_PORT overrides the default port. Service controls use org.nestory.server by default. To use a different LaunchAgent, save its label in `$home/agent-label`.

Use your own bundle IDs and signing team. Keep both unchanged for upgrades to retain Keychain access and queued tasks. Pass private overrides to xcodebuild with `-xcconfig` outside the checkout.

## Native API

Paths are relative to `/api/v1`. Both clients use [shared models](../clients/shared/APIModels.swift).

| Group | GET | POST | DELETE |
| --- | --- | --- | --- |
| System | /health, /auth-test, /stats | — | — |
| /photos | /list, /download/{photo_id} | /check, /upload, /chunk/init, /chunk/upload, /chunk/complete | — |
| /files | /list, /download, /browse, /raw | /upload, /mkdir, /rename | /item |
| /drop | /feed, /inbox | /send, /send-text, /push-text | /feed, /inbox/{item_id} |

File uploads default to FILE_BACKUP_DIR/YYYY/MM. List and download use FILE_BACKUP_DIR. Custom destinations, browsing, raw reads and file operations use the volume root.

Transfers go to LOCAL_DATA_DIR/Transfers. LOCAL_DATA_DIR holds drop_inbox.json (30 messages) and transfer_feed.json (100 events). Clearing history affects both clients and leaves files and inbox messages intact.

## Photo backup and recovery

The [iOS queue](../clients/ios/Sources/Core/BackupQueue.swift) stores identifiers and states per server and device in Application Support/PhotoBackup/queue.sqlite. Resume continues the current snapshot. Rescan replaces it and includes new assets while retaining archived files and uploaded parts.

1. Check up to 200 identifiers per request. The [server](../server/app/modules/photos/service.py) removes stale index entries and returns missing assets.
2. Read missing originals, downloading from iCloud if needed. Files over 30 MiB use 4 MiB parts in LOCAL_DATA_DIR/uploads. Stable upload IDs let retries skip received parts.
3. Merge and deduplicate by SHA-256. Store originals in PHOTO_BACKUP_DIR/YYYY/MM and index them in LOCAL_DATA_DIR/db/hub.db. Statistics count shared bytes once per record.
4. Remove confirmed rows. On resume, wait for background transfers and recheck uncertain or failed rows. Transient errors retry after 1, 2, 4 and 8 seconds.

Submitted transfers can continue in the background. Reading originals, preparing parts and merging require runtime. Keep the app open if background execution is denied. After a force quit, resume manually.

Check the token for HTTP 401, permissions for 403, the mount and photo folder for 503, and free space on both drives for 507.

## Tests

```sh
(cd server && "$HOME/Library/Application Support/Nestory/Server/venv/bin/python" -B -m unittest discover -s tests -v)
swiftc clients/ios/Sources/Core/BackupQueue.swift clients/ios/Tests/BackupQueueTests.swift -o /tmp/nestory-queue-tests
/tmp/nestory-queue-tests
```

On a device, back up a small photo and a video over 30 MiB. Lock the screen, interrupt the network and resume. Verify playback and confirm a second backup skips both files.
