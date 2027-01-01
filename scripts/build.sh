#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
APP_NAME='Leið.app'
APP_PATH="$REPO_ROOT/build/$APP_NAME"
EXECUTABLE="$REPO_ROOT/.build/debug/LeidApp"

cd "$REPO_ROOT"
swift build

mkdir -p "$APP_PATH/Contents/MacOS"
cp "$EXECUTABLE" "$APP_PATH/Contents/MacOS/LeidApp"
chmod +x "$APP_PATH/Contents/MacOS/LeidApp"

mkdir -p "$APP_PATH/Contents/Resources/Licenses"
cp docs/licenses/THIRD_PARTY_NOTICES.md "$APP_PATH/Contents/Resources/Third-Party-Notices.md"
cp docs/licenses/libxmp-4.7.4-COPYING.txt "$APP_PATH/Contents/Resources/Licenses/"
cp docs/licenses/libxmp-4.7.4-CREDITS.txt "$APP_PATH/Contents/Resources/Licenses/"
cp docs/licenses/libxmp-prowizard-LICENSE.txt "$APP_PATH/Contents/Resources/Licenses/"

cat > "$APP_PATH/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDisplayName</key>
	<string>Leið</string>
	<key>CFBundleName</key>
	<string>Leið</string>
	<key>CFBundleIdentifier</key>
	<string>com.mafo02.leid</string>
	<key>CFBundleExecutable</key>
	<string>LeidApp</string>
	<key>CFBundleShortVersionString</key>
	<string>0.1.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>NSHighResolutionCapable</key>
	<true/>
</dict>
</plist>
PLIST

echo "Built application bundle: $APP_PATH"
