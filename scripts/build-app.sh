#!/bin/bash
# Builds build/Listener.app around the SwiftPM binary and signs it (see sign-app.sh).
# The version is CFBundleShortVersionString in App/Info.plist; the build number is the
# count of commits.
set -euo pipefail
cd "$(dirname "$0")/.."

configuration="${CONFIGURATION:-release}"
app="build/Listener.app"

# Dependencies that declare no platforms are compiled for macOS 10.13, the rest for 15.
# Optimised builds then link differently laid out copies of the same inlined async
# specialisation, such as Clock.sleep(for:), and the app aborts with "freed pointer was
# not the last allocation". Compiling every module for the package's minimum (15.0 in
# Package.swift) keeps the copies identical.
target=(-Xswiftc -target -Xswiftc "$(uname -m)-apple-macosx15.0")

swift build --configuration "$configuration" --product listener "${target[@]}"
binary="$(swift build --configuration "$configuration" --show-bin-path "${target[@]}")/listener"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/listener"
cp App/Info.plist "$app/Contents/Info.plist"
if build_number="$(git rev-list --count HEAD 2>/dev/null)"; then
    plutil -replace CFBundleVersion -string "$build_number" "$app/Contents/Info.plist"
fi
cp App/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
# Geist and Geist Mono, registered by the app at launch (Fonts.swift), with their licence.
mkdir -p "$app/Contents/Resources/Fonts"
cp App/Fonts/*.ttf App/Fonts/OFL.txt "$app/Contents/Resources/Fonts/"

scripts/sign-app.sh
