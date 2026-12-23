#!/bin/bash
# Prints the GitHub release notes for a tag, such as v0.2.0 or v0.2.0-beta.1: that
# version's section of CHANGELOG.md, and how to install and check the download. Fails when
# the tag is not the version in App/Info.plist, or the changelog says nothing about it.
# Without a tag, the notes for the version in App/Info.plist.
set -euo pipefail
cd "$(dirname "$0")/.."

version="$(sed -n '/CFBundleShortVersionString/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}' App/Info.plist)"
tag="${1:-v$version}"
repository="${GITHUB_REPOSITORY:-charlesarthurking7-commits/listener}"

if ! [[ "$tag" =~ ^v([0-9]+\.[0-9]+\.[0-9]+)(-(alpha|beta|rc)\.[0-9]+)?$ ]]; then
    echo "$tag is not a version tag. Use v1.2.3, or v1.2.3-beta.1 for a pre-release." >&2
    exit 1
fi
if [ "${BASH_REMATCH[1]}" != "$version" ]; then
    echo "$tag does not match App/Info.plist, which says $version." >&2
    exit 1
fi

changes="$(awk -v heading="## $version" '/^## / { inside = $0 == heading; next } inside' CHANGELOG.md)"
if ! [[ "$changes" =~ [^[:space:]] ]]; then
    echo "CHANGELOG.md has nothing under \"## $version\"." >&2
    exit 1
fi

cat <<NOTES
$changes

## Install

Open \`Listener.dmg\` and drag Listener to Applications. It needs an Apple Silicon Mac with macOS 15 or later; speech recognition on the Mac needs macOS 26.

The app is signed with a Developer ID and notarised by Apple. To check that a download is the one built here from this tag:

\`\`\`sh
shasum -a 256 --check Listener.dmg.sha256
gh attestation verify Listener.dmg --repo $repository
\`\`\`
NOTES
