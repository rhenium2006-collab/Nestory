#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
work="${NESTORY_BUILD_DIR:-$(mktemp -d /private/tmp/nestory-build.XXXXXX)}"
python="${NESTORY_PYTHON:-python3.13}"
mkdir -p "$work" dist
echo "Build directory: $work"
if [[ ! -x "$work/venv/bin/python" ]]; then "$python" -m venv "$work/venv"; fi
py="$work/venv/bin/python"
"$py" -m pip install -r server/requirements.txt -r server/requirements-desktop.txt
# Package only the UI assets served by the helper.
web=$(mktemp -d "$work/web.XXXXXX")
cp server/web/index.html server/web/app.js server/web/style.css "$web/"
export PYINSTALLER_CONFIG_DIR="$work/cache"
"$py" -m PyInstaller --noconfirm --onefile --name NestoryServer --workpath "$work/py" \
  --specpath "$work" --distpath "$work/bin" --add-data "$web:web" \
  --collect-submodules uvicorn --hidden-import aiofiles.threadpool server/desktop.py
xcodebuild -project clients/Nestory.xcodeproj -scheme Nestory-macOS -configuration Release \
  -derivedDataPath "$work/xcode" -destination "platform=macOS,arch=$(uname -m)" \
  ARCHS="$(uname -m)" ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO build
stage=$(mktemp -d "$work/image.XXXXXX")
app="$stage/Nestory.app"
ditto "$work/xcode/Build/Products/Release/Nestory.app" "$app"
mkdir -p "$app/Contents/Helpers"
ditto "$work/bin/NestoryServer" "$app/Contents/Helpers/NestoryServer"
codesign --force --sign - "$app/Contents/Helpers/NestoryServer"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
cp docs/Setup.txt "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -ov -format UDZO -volname Nestory -srcfolder "$stage" "$PWD/dist/Nestory-$(uname -m).dmg"
hdiutil verify "$PWD/dist/Nestory-$(uname -m).dmg"
# Export the same signed bundle as the disk image, including its helper.
if [[ -e dist/Nestory.app ]]; then
  mv dist/Nestory.app "$stage/previous.app"
fi
mv "$app" dist/Nestory.app
