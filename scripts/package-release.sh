#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"

VERSION="${FINDERBRECK_VERSION:-0.1.15}"
BUILD_NUMBER="${FINDERBRECK_BUILD:-16}"
SIGNING_IDENTITY="${FINDERBRECK_RELEASE_IDENTITY:-Developer ID Application: Daniel Breckenridge (7DMXWUCLVN)}"
NOTARY_PROFILE="${NOTARY_PROFILE:-finderbreck}"
SKIP_NOTARY="${SKIP_NOTARY:-0}"

RELEASE_DIR="$PWD/build/releases"
STAGE_DIR="$RELEASE_DIR/stage"
APP="$STAGE_DIR/FinderBreck.app"
SUBMISSION="$RELEASE_DIR/FinderBreck-notarization.zip"
ZIP_ARTIFACT="$RELEASE_DIR/FinderBreck-${VERSION}.zip"
ZIP_LATEST="$RELEASE_DIR/FinderBreck.zip"
DMG_ARTIFACT="$RELEASE_DIR/FinderBreck-${VERSION}.dmg"
DMG_LATEST="$RELEASE_DIR/FinderBreck.dmg"

# Clear earlier results first, so a run that stops halfway leaves nothing that looks finished.
rm -rf "$STAGE_DIR"
rm -f "$ZIP_ARTIFACT" "$ZIP_LATEST" "$DMG_ARTIFACT" "$DMG_LATEST"
if [[ "$SKIP_NOTARY" != "1" ]] && ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
  print -u2 "The notarization login '$NOTARY_PROFILE' can't be read. macOS hides it while the screen is locked."
  exit 1
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> Building Release binary (arm64 + x86_64 universal)..."
# One architecture at a time. Building both at once stamps the app as made with the macOS 14 SDK, and macOS
# then runs it in compatibility mode: a folder sent by another app opens a blank second window.
SLICES=()
for arch in arm64 x86_64; do
  # Each has its own build folder; sharing one fails on the second run.
  BUILD=(swift build --configuration release --build-system native --arch "$arch" --scratch-path "$PWD/.build/release-$arch")
  "${BUILD[@]}"
  SLICES+=("$("${BUILD[@]}" --show-bin-path)/FinderBreck")
done
lipo -create "${SLICES[@]}" -output "$APP/Contents/MacOS/FinderBreck"
SDK=$(xcrun --sdk macosx --show-sdk-version)
for arch in arm64 x86_64; do
  STAMP=$(vtool -arch "$arch" -show-build "$APP/Contents/MacOS/FinderBreck" | awk '$1 == "sdk" { print $2 }')
  if [[ "$STAMP" != "$SDK" ]]; then
    print -u2 "The $arch build is stamped with SDK ${STAMP:-unknown} instead of $SDK."
    exit 1
  fi
done

cp docs/SwiftTerm-LICENSE.txt "$APP/Contents/Resources/SwiftTerm-LICENSE.txt"
if [[ -f Resources/AppIcon.icns ]]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>FinderBreck</string>
<key>CFBundleDisplayName</key><string>FinderBreck</string>
<key>CFBundleIdentifier</key><string>com.clearph.finderbreck</string>
<key>CFBundleExecutable</key><string>FinderBreck</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>${VERSION}</string>
<key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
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

echo "==> Signing with Developer ID (Hardened Runtime + secure timestamp)..."
codesign --force --deep --options runtime --timestamp --sign "$SIGNING_IDENTITY" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

if [[ "$SKIP_NOTARY" != "1" ]]; then
  echo "==> Submitting to Apple Notarization (profile: $NOTARY_PROFILE)..."
  rm -f "$SUBMISSION"
  ditto -c -k --keepParent "$APP" "$SUBMISSION"
  xcrun notarytool submit "$SUBMISSION" \
    --keychain-profile "$NOTARY_PROFILE" \
    --wait \
    --output-format json > "$RELEASE_DIR/notarization.json"

  NOTARY_STATUS=$(/usr/bin/plutil -extract status raw -o - "$RELEASE_DIR/notarization.json")
  NOTARY_ID=$(/usr/bin/plutil -extract id raw -o - "$RELEASE_DIR/notarization.json")
  if [[ "$NOTARY_STATUS" != "Accepted" ]]; then
    print -u2 "Notarization failed ($NOTARY_STATUS). Submission ID: $NOTARY_ID"
    xcrun notarytool log "$NOTARY_ID" --keychain-profile "$NOTARY_PROFILE" >&2 || true
    exit 1
  fi
  echo "==> Notarization Accepted ($NOTARY_ID). Stapling..."
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  spctl --assess --type execute --verbose "$APP"
  rm -f "$SUBMISSION"
fi

echo "==> Packaging ZIP and DMG..."
ditto -c -k --keepParent "$APP" "$ZIP_ARTIFACT"
cp "$ZIP_ARTIFACT" "$ZIP_LATEST"

DMG_STAGE="$RELEASE_DIR/dmg-root"
rm -rf "$DMG_STAGE"
mkdir -p "$DMG_STAGE"
ditto "$APP" "$DMG_STAGE/FinderBreck.app"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create -volname "FinderBreck" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_ARTIFACT"
rm -rf "$DMG_STAGE"

if [[ "$SKIP_NOTARY" != "1" ]]; then
  codesign --force --timestamp --sign "$SIGNING_IDENTITY" "$DMG_ARTIFACT"
  xcrun notarytool submit "$DMG_ARTIFACT" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_ARTIFACT"
  xcrun stapler validate "$DMG_ARTIFACT"
fi

cp "$DMG_ARTIFACT" "$DMG_LATEST"

(
  cd "$RELEASE_DIR"
  shasum -a 256 "$(basename "$DMG_ARTIFACT")" "$(basename "$ZIP_ARTIFACT")" > "FinderBreck-${VERSION}.sha256"
)

echo "==> Release artifacts ready:"
ls -lh "$DMG_ARTIFACT" "$DMG_LATEST" "$ZIP_ARTIFACT" "$RELEASE_DIR/FinderBreck-${VERSION}.sha256"
