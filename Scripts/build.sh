#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product Tandem
bin="$(swift build -c release --show-bin-path)"
app="$PWD/build/Tandem.app"
icons="$PWD/.build/Tandem.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
swift Scripts/Icon.swift "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/Tandem.icns"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
rm -rf "$app/Contents/Resources/Fonts"
mkdir -p "$app/Contents/Resources/Fonts"
install -m 644 Resources/Fonts/* "$app/Contents/Resources/Fonts/"
install -m 755 "$bin/Tandem" "$app/Contents/MacOS/Tandem"
# A stable identity keeps macOS permissions across rebuilds. Ad-hoc signing does not.
identity="${CODE_SIGN_IDENTITY:-}"
if [ -z "$identity" ]; then
    if security find-identity -p codesigning | grep -q '"Local Dev Signing"'; then
        identity="Local Dev Signing"
    else
        identity="-"
    fi
fi
codesign --force --sign "$identity" --options runtime --timestamp=none "$app"
codesign --verify --strict "$app"
ln -sfn Tandem.app/Contents/MacOS/Tandem build/tandem
printf 'Built %s\nCLI   %s\n' "$app" "$PWD/build/tandem"
