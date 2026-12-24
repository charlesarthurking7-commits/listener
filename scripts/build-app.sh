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
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/listener"
cp App/Info.plist "$app/Contents/Info.plist"
if build_number="$(git rev-list --count HEAD 2>/dev/null)"; then
    plutil -replace CFBundleVersion -string "$build_number" "$app/Contents/Info.plist"
fi
cp App/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"

# Parts of the Swift runtime newer than macOS 15 come with Xcode, and SwiftPM only links
# to them there: the app would open on this Mac and on none without Xcode. So they are
# packed with the app, which then looks for them there instead. An installed Metal
# toolchain is searched too, but need not have them.
libraries="$(otool -L "$binary" | sed -nE 's|^.*@rpath/([^ ]+) .*|\1|p')"
otool -l "$binary" | sed -nE 's|^ *path (.*/usr/lib/swift-.*) \(offset [0-9]+\)$|\1|p' | while read -r runtime; do
    for library in $libraries; do
        if [ -f "$runtime/$library" ]; then
            cp "$runtime/$library" "$app/Contents/Frameworks/"
        fi
    done
    install_name_tool -delete_rpath "$runtime" "$app/Contents/MacOS/listener"
done
for library in $libraries; do
    if [ ! -f "$app/Contents/Frameworks/$library" ]; then
        echo "$library is in none of the toolchains Listener was built with" >&2
        exit 1
    fi
done
install_name_tool -add_rpath @executable_path/../Frameworks "$app/Contents/MacOS/listener"

scripts/sign-app.sh
