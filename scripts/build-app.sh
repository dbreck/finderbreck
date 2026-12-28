#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
# Stage a separately signed bundle while the installed development app is open.
# Never truncate an executable mapped by a running FinderBreck process.
case "${1:-}" in
  --stage) APP="$PWD/build/staged/FinderBreck.app" ;;
  "")
    APP="$PWD/build/FinderBreck.app"
    if pgrep -x FinderBreck >/dev/null; then
      print -u2 "FinderBreck is running. Quit it normally before replacing its bundle, or use --stage."
      exit 1
    fi
    ;;
  *) print -u2 "Usage: $0 [--stage]"; exit 2 ;;
esac
swift build --configuration release --build-system native
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources"
cp docs/SwiftTerm-LICENSE.txt "$APP/Contents/Resources/"
if [[ -f Resources/AppIcon.icns ]]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
cp .build/release/FinderBreck "$APP/Contents/MacOS/FinderBreck"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>FinderBreck</string>
<key>CFBundleDisplayName</key><string>FinderBreck</string>
<key>CFBundleIdentifier</key><string>com.clearph.finderbreck</string>
<key>CFBundleExecutable</key><string>FinderBreck</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.14</string>
<key>CFBundleVersion</key><string>15</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>FinderBreck looks for file servers on your network so you can connect to them.</string>
<key>NSBonjourServices</key><array><string>_smb._tcp</string></array>
<key>CFBundleDocumentTypes</key>
<array>
  <dict>
    <key>CFBundleTypeName</key><string>Folder</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>LSItemContentTypes</key>
    <array>
      <string>public.folder</string>
      <string>public.directory</string>
      <string>public.volume</string>
    </array>
  </dict>
</array>
</dict></plist>
PLIST
# Keep the designated requirement stable across local rebuilds so macOS can
# retain privacy consent. Do not silently fall back to ad-hoc signing.
SIGNING_IDENTITY="${FINDERBRECK_SIGNING_IDENTITY:-Apple Development: Daniel Breckenridge (UGZ8K97ZCF)}"
codesign --force --sign "$SIGNING_IDENTITY" --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"
echo "$APP"
