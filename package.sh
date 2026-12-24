#!/bin/zsh
# Builds build/Sidestick.app. Add --install to copy it to /Applications and start it.
set -e
cd "${0:A:h}"
swift build -c release --product Sidestick
bin="$(swift build -c release --show-bin-path)/Sidestick"
app=build/Sidestick.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/Sidestick"

work=$(mktemp -d)
"$bin" --icon "$work/icon.png"
mkdir "$work/AppIcon.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s "$work/icon.png" --out "$work/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$work/icon.png" --out "$work/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$work/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
rm -rf "$work"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Sidestick</string>
<key>CFBundleDisplayName</key><string>Sidestick</string>
<key>CFBundleIdentifier</key><string>app.sidestick.mac</string>
<key>CFBundleExecutable</key><string>Sidestick</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Sidestick writes down what you say while you hold the triangle button. The sound never leaves this Mac.</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force -s - "$app"
codesign --verify --strict "$app"
echo "Built $app"

if [[ "$1" == --install ]]; then
  osascript -e 'if application id "app.sidestick.mac" is running then tell application id "app.sidestick.mac" to quit' 2>/dev/null || true
  rm -rf /Applications/Sidestick.app
  ditto "$app" /Applications/Sidestick.app
  # The old build's permissions do not fit the new one. Clear them so macOS asks again and the switch works on the first try.
  for p in Accessibility Microphone; do tccutil reset $p app.sidestick.mac >/dev/null || true; done
  open /Applications/Sidestick.app
  echo "Installed. macOS asks for the Accessibility and microphone permissions again after every new build."
fi
