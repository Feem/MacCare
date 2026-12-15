#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' BuildTools/Info.plist)"
DIR="$PWD/dist/$VERSION"
APP="$DIR/轻理.app"
if [[ ! -d "$APP" ]]; then
  ./build.sh
fi
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")" != "$VERSION" ]]; then
  echo 'Version mismatch, rebuild with ./build.sh' >&2
  exit 1
fi
codesign --verify --deep --strict "$APP"
temp="$(mktemp -d "${TMPDIR:-/tmp}/MacCare-dmg.XXXXXXXX")"
stage="$temp/staging"
mkdir "$stage"
ditto --norsrc --noextattr "$APP" "$stage/轻理.app"
codesign --verify --deep --strict "$stage/轻理.app"
ln -s /Applications "$stage/Applications"
cat > "$stage/安装说明.txt" <<'EOF'
轻理 · Mac 本地工具箱

适用于 Apple 芯片和 macOS 14 或更高版本。

1. 若正在使用旧版轻理，请先退出旧版。
2. 将“轻理”拖入 Applications 文件夹，等待复制完成。
3. 在访达中推出此磁盘映像，从“应用程序”打开轻理。
4. 按 ⌘2 查看系统优化，或在首页选择快速扫描。

当前版本使用本地临时签名，未经 Apple 公证。若系统阻止打开，可从项目仓库获取源码，在本机编译。
文件清理默认不勾选任何项目，请先核对路径。移入废纸篓不会立刻释放磁盘空间。
EOF
asset="MacCare-$VERSION-arm64.dmg"
hdiutil create -quiet -volname "轻理 $VERSION" -srcfolder "$stage" -fs HFS+ -format UDZO -imagekey zlib-level=9 "$temp/$asset"
hdiutil verify -quiet "$temp/$asset"
mv "$temp/$asset" "$DIR/$asset"
(cd "$DIR" && shasum -a 256 "$asset" > "$asset.sha256" && shasum -a 256 -c "$asset.sha256")
echo "Created $DIR/$asset"
