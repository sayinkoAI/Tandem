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
install -m 755 "$bin/Tandem" "$app/Contents/MacOS/Tandem"
codesign --force --sign "${CODE_SIGN_IDENTITY:--}" --options runtime --timestamp=none "$app"
codesign --verify --strict "$app"
ln -sfn Tandem.app/Contents/MacOS/Tandem build/tandem
printf 'Built %s\nCLI   %s\n' "$app" "$PWD/build/tandem"
