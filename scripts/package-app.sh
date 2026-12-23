#!/bin/bash
# Packs build/Listener.app into build/Listener.dmg, with its SHA-256 beside it.
#
# With a Developer ID in LISTENER_SIGNING_IDENTITY the disk image is also signed,
# notarised by Apple and stapled, which needs an App Store Connect API key: its file in
# NOTARY_KEY_FILE, and NOTARY_KEY_ID and NOTARY_ISSUER_ID.
set -euo pipefail
cd "$(dirname "$0")/.."

identity="${LISTENER_SIGNING_IDENTITY:-}"
image="build/Listener.dmg"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

mkdir "$work/contents"
ditto build/Listener.app "$work/contents/Listener.app"
ln -s /Applications "$work/contents/Applications"
hdiutil create -volname Listener -srcfolder "$work/contents" -format ULFO -ov "$image"

if [[ "$identity" == "Developer ID"* ]]; then
    codesign --force --timestamp --sign "$identity" "$image"
    credentials=(--key "$NOTARY_KEY_FILE" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")
    # notarytool can exit 0 for a rejected upload, so read its verdict.
    xcrun notarytool submit "$image" "${credentials[@]}" --wait --timeout 45m --output-format json \
        >"$work/verdict.json"
    if [ "$(jq -r .status "$work/verdict.json")" != "Accepted" ]; then
        cat "$work/verdict.json"
        xcrun notarytool log "$(jq -r .id "$work/verdict.json")" "${credentials[@]}"
        echo "Apple did not notarise $image: see the log above." >&2
        exit 1
    fi
    xcrun stapler staple "$image"
fi

(cd build && shasum -a 256 Listener.dmg >Listener.dmg.sha256)
echo "Packed $image"
cat "$image.sha256"
