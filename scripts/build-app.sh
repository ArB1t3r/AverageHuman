#!/bin/bash
# Developer build. Official downloads contain publisher-managed Google and iCloud configuration.
set -euo pipefail
cd "$(dirname "$0")/.."
configuration=release
[[ "${1:-}" == "--debug" ]] && configuration=debug
identity="${AVERAGEHUMAN_SIGNING_IDENTITY:--}"
if [[ "${AVERAGEHUMAN_REQUIRE_STABLE_SIGNING:-0}" == 1 && "$identity" == - ]]; then
    echo 'Set AVERAGEHUMAN_SIGNING_IDENTITY to your own signing certificate.' >&2; exit 1
fi
swift build -c "$configuration"
bin="$(swift build -c "$configuration" --show-bin-path)"
app=build/AverageHuman.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp "$bin/AverageHuman" "$bin/averagehuman-mcp" "$app/Contents/MacOS/"
if [[ -d "$app/Contents/Frameworks/SQLCipher.framework" ]]; then rm -rf "$app/Contents/Frameworks/SQLCipher.framework"; fi
cp -R "$bin/SQLCipher.framework" "$app/Contents/Frameworks/"
for executable in AverageHuman averagehuman-mcp; do
    install_name_tool -add_rpath '@executable_path/../Frameworks' "$app/Contents/MacOS/$executable" 2>/dev/null || true
done
cp Resources/Info.plist "$app/Contents/Info.plist"
python3 scripts/package-google-oauth.py "$app/Contents/Resources/GoogleOAuthClient.json"
cp -R Resources/LinkCleaning "$app/Contents/Resources/"
cp Resources/DarkReader-LICENSE.txt "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/Nook-LICENSE.txt"
cp UPSTREAM.md "$app/Contents/Resources/"
# CloudKit is a publisher capability, never a backend users deploy themselves.
profile="${AVERAGEHUMAN_CLOUDKIT_PROFILE:-}"
entitlements="${AVERAGEHUMAN_CLOUDKIT_ENTITLEMENTS:-}"
if [[ -n "$profile" || -n "$entitlements" ]]; then
    [[ -f "$profile" && -f "$entitlements" && "$identity" != - ]] || { echo 'CloudKit requires your profile, entitlements and signing identity.' >&2; exit 1; }
    cp "$profile" "$app/Contents/embedded.provisionprofile"
    /usr/libexec/PlistBuddy -c 'Add :AverageHumanCloudKitEnabled bool true' "$app/Contents/Info.plist"
else
    rm -f "$app/Contents/embedded.provisionprofile"
fi
iconset=build/AppIcon.iconset
mkdir -p "$iconset"
swift scripts/make-icon.swift build/AppIcon-1024.png
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" build/AppIcon-1024.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size*2))" "$((size*2))" build/AppIcon-1024.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o build/AppIcon.icns
cp build/AppIcon.icns "$app/Contents/Resources/"
codesign --force --sign "$identity" "$app/Contents/Frameworks/SQLCipher.framework"
codesign --force --identifier app.averagehuman.mail --sign "$identity" "$app/Contents/MacOS/averagehuman-mcp"
if [[ -n "$entitlements" ]]; then
    codesign --force --entitlements "$entitlements" --sign "$identity" "$app"
else
    codesign --force --sign "$identity" "$app"
fi
codesign --verify --deep --strict "$app"
echo "Built $app (developer build; not notarized for public distribution)"
