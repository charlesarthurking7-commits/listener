# Releasing Listener

A release is a git tag. Pushing `v0.2.0` runs [release.yml](../.github/workflows/release.yml):

1. The tag must match the version in [App/Info.plist](../App/Info.plist), have a section in
   [CHANGELOG.md](../CHANGELOG.md) and, unless it is a pre-release, be on `main`.
2. Every check in [ci.yml](../.github/workflows/ci.yml) runs again, on an app built from scratch.
3. The run waits for your approval.
4. The app that passed is signed with your Developer ID, packed in a disk image, notarised by
   Apple and stapled. It is then unpacked and tested as a download, on macOS 26 and on macOS 15,
   the oldest it supports: signature, Gatekeeper, notarisation, permissions, and a recorded call
   through the whole pipeline.
5. GitHub publishes `Listener.dmg` with its SHA-256 and a signed record of the commit that built it.

Any failure stops there, with nothing published. Nothing unsigned is ever published.

## Ship a version

1. In a pull request, set `CFBundleShortVersionString` in `App/Info.plist` and describe the
   changes under a heading with that number at the top of `CHANGELOG.md`, one line for each. Merge
   it once **CI passed** is green. The build number is the count of commits; leave it alone.
2. Try it as a pre-release, which `releases/latest` never points at:

   ```sh
   git switch main && git pull
   git tag v0.2.0-beta.1 && git push origin v0.2.0-beta.1
   ```

3. Approve it on the run's page: **Review deployments** > `release` > **Approve and deploy**.
4. Install the disk image from the Releases page and make a call with it.
5. Tag the same commit `v0.2.0`, push the tag and approve again.

`https://github.com/charlesarthurking7-commits/listener/releases/latest/download/Listener.dmg`
always downloads the newest stable version.

If a run fails for a reason outside the code (no runner, Apple's service down), use **Re-run
failed jobs**. If the code is at fault, fix it and use the next number: `-beta.2`, or `0.2.1`.

## Roll back

Point everyone at the last good version, then fix forward:

```sh
gh release edit v0.2.0 --prerelease      # no longer offered as the latest
gh release edit v0.1.0 --latest          # releases/latest downloads this again
```

Say why at the top of the bad release's notes. Listener does not update itself, so anyone who
installed the bad version has to quit it and drag the older app over it. Calls and settings stay
where they are. Never move or reuse a tag.

## Set up once

### 1. The Developer ID certificate

Only the Apple Developer account's Account Holder can make one.

1. Xcode > Settings > Accounts > your team > **Manage Certificates** > **+** > **Developer ID
   Application**.
2. Keychain Access > login > **My Certificates**: right-click "Developer ID Application: ..." >
   **Export**, save it as `DeveloperID.p12` and give it a strong password. Keep a copy of both in
   a password manager: Apple limits how many of these certificates you can have.

### 2. The App Store Connect API key, for notarisation

1. [App Store Connect](https://appstoreconnect.apple.com/access/integrations/api) > Users and
   Access > Integrations > App Store Connect API > **Team Keys**. The first time, click **Request
   Access**.
2. **Generate API Key**, name it `Listener notarisation`, access **Developer**.
3. Download `AuthKey_XXXXXXXXXX.p8`, which Apple offers only once, and note its **Key ID** and the
   **Issuer ID** above the list.

### 3. The `release` environment

GitHub > Settings > Environments > **New environment**, named `release`:

- **Required reviewers**: yourself. Leave **Prevent self-review** off.
- **Deployment branches and tags** > Selected > **Add rule** > Tag > `v*`.

Then add the five secrets to it. The first two commands read a file, the others ask for the value,
so nothing ends up in your shell history. Add them here, not as repository secrets, which every
workflow on every branch could read.

```sh
base64 -i DeveloperID.p12 | gh secret set DEVELOPER_ID_CERTIFICATE --env release
base64 -i AuthKey_XXXXXXXXXX.p8 | gh secret set NOTARY_KEY --env release
gh secret set DEVELOPER_ID_PASSWORD --env release    # the password of the .p12
gh secret set NOTARY_KEY_ID --env release
gh secret set NOTARY_ISSUER_ID --env release
```

Delete both files afterwards.

### 4. The rest of the repository's settings

- **Rules > Rulesets > New branch ruleset**, for the default branch, active: Restrict deletions,
  Block force pushes, Require a pull request before merging (0 approvals), and Require status
  checks to pass > add **CI passed**.
- **Rules > Rulesets > New tag ruleset**, for `v*`, active: Restrict creations, updates and
  deletions, with Repository admin on the bypass list.
- **Actions > General**: Require actions to be pinned to a full-length commit SHA; Require approval
  for all external contributors; Workflow permissions > Read repository contents.
- **Advanced Security**: turn on Dependabot alerts. Secret scanning and push protection are on.
- **General > Releases**: Enable release immutability, so that a published download cannot be
  swapped. Rolling back still works.

### 5. The first signed release

Signing cannot be tried without the secrets, so make the first run a pre-release: tag
`v0.1.0-beta.1` on `main`, with no other change. A missing secret fails the run by name.

macOS ties permissions to the signature. Going from a build you made yourself to the signed one,
macOS asks for the microphone, system audio, screen recording and accessibility once more, and
the Keychain asks about the API key. After that they last from version to version.

## What can go wrong

| The run says | Do this |
| --- | --- |
| Add to the release environment: ... | Add the secrets it names, then **Re-run failed jobs** |
| DEVELOPER_ID_CERTIFICATE holds no valid ... | The certificate expired or was exported without its private key. Export it again from **My Certificates** |
| HTTP status code 401 from notarytool | The key, Key ID and Issuer ID do not belong together, or the key was revoked |
| HTTP status code 403, a required agreement ... | Accept the new agreement at [developer.apple.com](https://developer.apple.com/account) |
| Apple did not notarise ... | Its log is printed above, naming the file and the reason |

## Swift packages

[Dependabot](../.github/dependabot.yml) updates the actions but not the Swift packages: it runs on
Linux, where `Package.swift` leaves FluidAudio out, so it would drop FluidAudio from
`Package.resolved`. Update them on a Mac with `swift package update` and let CI check the result.
CI fails when a package has a known vulnerability.
