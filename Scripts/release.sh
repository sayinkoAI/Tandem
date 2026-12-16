#!/bin/sh
# Build the copy of Tandem that other people install: both chip types, signed with the
# release certificate, zipped for the Homebrew formula in Packaging/.
#
# Tandem is not notarised by Apple, which needs a paid developer account. Two things make
# it installable anyway: Homebrew formulas download without the quarantine mark, so
# Gatekeeper does not block the app, and every release is signed with the same certificate
# (see Scripts/make-release-cert.sh), so macOS keeps its permissions across updates.
set -eu
cd "$(dirname "$0")/.."
identity="${RELEASE_IDENTITY:-Tandem Release Signing}"
if ! security find-identity -p codesigning | grep -Fq "\"$identity\""; then
    echo "No \"$identity\" certificate. Run: sh Scripts/make-release-cert.sh" >&2
    exit 1
fi
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
out="$PWD/build/release"
app="$out/Tandem.app"
zip="$out/Tandem-$version.zip"
rm -rf "$out"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Fonts" "$out/Tandem.iconset"

# The Command Line Tools can't build both chip types in one go, so build each and join them.
for arch in arm64 x86_64; do
    swift build -c release --product Tandem --triple "$arch-apple-macosx14.0" --scratch-path ".build/release-$arch"
done
lipo -create \
    "$(swift build -c release --triple arm64-apple-macosx14.0 --scratch-path .build/release-arm64 --show-bin-path)/Tandem" \
    "$(swift build -c release --triple x86_64-apple-macosx14.0 --scratch-path .build/release-x86_64 --show-bin-path)/Tandem" \
    -output "$app/Contents/MacOS/Tandem"
chmod 755 "$app/Contents/MacOS/Tandem"

swift Scripts/Icon.swift "$out/Tandem.iconset"
iconutil -c icns "$out/Tandem.iconset" -o "$app/Contents/Resources/Tandem.icns"
rm -rf "$out/Tandem.iconset"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
install -m 644 Resources/Fonts/* "$app/Contents/Resources/Fonts/"

codesign --force --sign "$identity" --options runtime --timestamp=none "$app"
codesign --verify --strict "$app"
ditto -c -k --keepParent "$app" "$zip"
printf 'Built    %s\nVersion  %s\nsha256   %s\nSigned   %s\n' "$zip" "$version" \
    "$(shasum -a 256 "$zip" | cut -d' ' -f1)" "$(codesign -d -r- "$app" 2>&1 | sed -n 's/^designated => //p')"
