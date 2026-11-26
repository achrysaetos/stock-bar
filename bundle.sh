#!/bin/zsh
# Builds StockBar.app into ./build, installs it to /Applications, and relaunches it.
set -euo pipefail
cd "${0:A:h}"

swift build -c release
app=build/StockBar.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp .build/release/StockBar "$app/Contents/MacOS/StockBar"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>StockBar</string>
    <key>CFBundleIdentifier</key><string>local.StockBar</string>
    <key>CFBundleName</key><string>Stock Bar</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
echo "Built $app"

# `open` only reactivates a running copy, so quit it before launching the new build.
pkill -x StockBar || true
for _ in {1..50}; do pgrep -x StockBar >/dev/null || break; sleep 0.1; done
pkill -9 -x StockBar || true
rm -rf /Applications/StockBar.app
cp -R "$app" /Applications/
# LaunchServices can briefly still track the old copy and refuse with -600, so retry.
for attempt in 1 2 3 4 5; do
    open /Applications/StockBar.app && break
    (( attempt == 5 )) && exit 1
    sleep 1
done
echo "Installed and launched /Applications/StockBar.app"
