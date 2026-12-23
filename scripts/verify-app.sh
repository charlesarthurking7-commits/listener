#!/bin/bash
# Checks build/Listener.dmg the way someone who downloaded it meets it: takes the app out
# of the disk image, inspects it, runs it and plays a recorded call through it.
# With --notarised it must also pass Gatekeeper as a Developer ID app Apple has notarised.
set -euo pipefail
cd "$(dirname "$0")/.."

image="build/Listener.dmg"
work="$(mktemp -d)"
trap 'hdiutil detach -quiet "$work/volume" 2>/dev/null || true; rm -rf "$work"' EXIT

fail() {
    echo "FAILED: $*" >&2
    exit 1
}

# Compares two texts and shows how they differ.
expect_same() {
    diff <(echo "$2") <(echo "$3") || fail "$1 (< expected, > found)"
    echo "ok: $1"
}

(cd build && shasum -a 256 --check Listener.dmg.sha256)
mkdir "$work/volume"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$work/volume" "$image"
expect_same "Applications shortcut" /Applications "$(readlink "$work/volume/Applications")"
app="$work/Listener.app"
ditto "$work/volume/Listener.app" "$app"
binary="$app/Contents/MacOS/listener"

info() {
    plutil -extract "$1" raw "$app/Contents/Info.plist" || fail "Info.plist has no $1"
}
plutil -lint "$app/Contents/Info.plist"
version="$(plutil -extract CFBundleShortVersionString raw App/Info.plist)"
expect_same "version" "$version" "$(info CFBundleShortVersionString)"
[[ "$(info CFBundleVersion)" =~ ^[0-9]+$ ]] || fail "the build number is not a number"
# macOS ends an app that reaches for the microphone or the Mac's audio without these.
for key in NSMicrophoneUsageDescription NSAudioCaptureUsageDescription NSSpeechRecognitionUsageDescription; do
    [ -n "$(info "$key")" ] || fail "$key is empty"
done
[ -f "$app/Contents/Resources/$(info CFBundleIconFile).icns" ] || fail "the icon is missing"

expect_same "architecture" arm64 "$(lipo -archs "$binary")"
expect_same "minimum macOS" "$(info LSMinimumSystemVersion)" \
    "$(vtool -show-build "$binary" | awk '$1 == "minos" { print $2 }')"
# A library found only next to Xcode would load here and nowhere else.
expect_same "libraries come with macOS or the app" "$(ls "$app/Contents/Frameworks")" \
    "$(otool -L "$binary" | tail -n +2 | awk '{ print $1 }' | grep -vE '^(/usr/lib|/System/Library)/' |
        sed 's|^@rpath/||' | sort || true)"
expect_same "nowhere else to look for them" "" \
    "$(otool -l "$binary" | sed -nE 's|^ *path (.*) \(offset [0-9]+\)$|\1|p' | grep -vE '^(/usr/lib/swift$|@)' || true)"

codesign --verify --strict --deep --verbose=2 "$app"
signature="$(codesign --display --verbose=4 "$app" 2>&1)"
grep -q '^CodeDirectory .*flags=.*runtime' <<<"$signature" || fail "the hardened runtime is off"
expect_same "entitlements" "$(plutil -convert json -o - App/Listener.entitlements)" \
    "$(codesign --display --entitlements - --xml "$app" 2>/dev/null | plutil -convert json -o - -)"

if [ "${1:-}" = "--notarised" ]; then
    grep -q '^Authority=Developer ID Application: ' <<<"$signature" || fail "not signed with a Developer ID"
    grep -q '^Timestamp=' <<<"$signature" || fail "the signature has no secure timestamp"
    codesign --verify --strict --verbose=2 "$image"
    xcrun stapler validate "$image"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$image"
    spctl --assess --type execute --verbose=2 "$app"
fi

expect_same "listener --version" "$version ($(info CFBundleVersion))" "$("$binary" --version)"

# A recorded call through the whole pipeline: everything in its script must be heard and
# saved. No summary, and calls kept out of the real library.
fixture="Fixtures/delayed-executions"
cat >"$work/settings.json" <<JSON
{ "storage": { "directory": "$work/calls" }, "summary": { "enabled": false } }
JSON
"$binary" replay "$fixture/me.wav" "$fixture/them.wav" --script "$fixture/script.json" --speed 8 \
    --settings "$work/settings.json" | tee "$work/replay.txt"
said="$(jq -r '.lines[].text' "$fixture/script.json" | sort)"
expect_same "replayed transcript" "$said" \
    "$(sed -nE 's/^\[[0-9:]+\] (Me|Them) +//p' "$work/replay.txt" | sort)"
expect_same "saved transcript" "$said" "$(cat "$work"/calls/*/transcript.jsonl | jq -r .text | sort)"

echo "Verified $image: Listener $version ($(info CFBundleVersion))"
