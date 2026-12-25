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
<key>CFBundleShortVersionString</key><string>1.1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Look and Grab listens for two claps, which lock the Mac, and for the names of its modes. Sound is never saved or sent.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Look and Grab hears the names of its modes, such as &quot;Batman mode&quot;, and a few short commands. It understands them on this Mac, and nothing is saved or sent.</string>
<key>NSCalendarsFullAccessUsageDescription</key><string>Look and Grab shows your next appointments on the screen that a mode fills. It changes nothing, and nothing is saved or sent.</string>
<key>NSLocationUsageDescription</key><string>Look and Grab shows the weather where you are on the Iron Man screen. A weather service gets your place to about 10 km, and nothing is saved.</string>
<key>NSLocationWhenInUseUsageDescription</key><string>Look and Grab shows the weather where you are on the Iron Man screen. A weather service gets your place to about 10 km, and nothing is saved.</string>
<key>NSCameraUsageDescription</key><string>Look and Grab sees which screen you look at and when you pinch. Pictures are never saved or sent.</string>
</dict></plist>
PLIST
swiftc -O -swift-version 5 Glide/*.swift Core.swift Hands.swift Windows.swift Slide.swift Motions.swift Claps.swift System.swift Styles.swift World.swift WorldCheck.swift Worlds/*.swift Show.swift Armor.swift Machine.swift Weather.swift Workshop.swift Cave.swift Mask.swift Fling.swift TextBox.swift Check.swift main.swift -o "$app/Contents/MacOS/LookAndGrab"
xattr -cr "$app"
codesign --force --timestamp=none --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
echo "Built $app"
