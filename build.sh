#!/bin/sh
# Builds "Look and Grab.app" here.
set -eu
cd "$(dirname "$0")"
app="Look and Grab.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Icon/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.fling.look-and-grab</string>
<key>CFBundleName</key><string>Look and Grab</string>
<key>CFBundleExecutable</key><string>LookAndGrab</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.4</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSCameraUsageDescription</key><string>Look and Grab sees which screen you look at and when you pinch. Pictures are never saved or sent.</string>
</dict></plist>
PLIST
swiftc -O -swift-version 5 Glide/*.swift Core.swift Hands.swift Windows.swift Slide.swift Motions.swift System.swift TextBox.swift Check.swift main.swift -o "$app/Contents/MacOS/LookAndGrab"
xattr -cr "$app"
codesign --force --timestamp=none --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
echo "Built $app"
