#!/bin/bash
# Signs build/Listener.app.
#
# macOS ties Microphone and System Audio Recording permissions to the app's code
# signature. An ad-hoc signature changes on every build, so macOS asks again after
# each rebuild. A signing certificate in the keychain keeps them across builds (see
# README): an Apple Development one is used first, then one named "Listener Dev";
# LISTENER_SIGNING_IDENTITY picks another. Only the Apple one carries a Team ID, without
# which the Keychain's "Always Allow" lasts only until the next build.
set -euo pipefail
cd "$(dirname "$0")/.."

app="build/Listener.app"
identity="${LISTENER_SIGNING_IDENTITY:-}"
identities="$(security find-identity -p codesigning 2>/dev/null || true)"
if [ -z "$identity" ]; then
    identity="$(sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' <<<"$identities" | head -1)"
fi
if [ -z "$identity" ] && grep '"Listener Dev"' <<<"$identities" >/dev/null; then
    identity="Listener Dev"
fi
identity="${identity:--}"

# Notarisation needs the hardened runtime, which hands the app silence from the
# microphone unless App/Listener.entitlements asks for it. Every build uses both, so
# that what is tested behaves like what is released.
options=(--force --options runtime --entitlements App/Listener.entitlements)
case "$identity" in
"Developer ID"*) options+=(--timestamp) ;;
esac
codesign "${options[@]}" --sign "$identity" "$app"

echo "Signed $app with ${identity/#-/an ad-hoc identity}"
