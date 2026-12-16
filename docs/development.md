# Developing Tandem

[Back to Tandem](../README.md) · [Getting started](getting-started.md) · [How it works](how-it-works.md)

## Build and run

Tandem runs on macOS 14 or later. Building requires Swift 6 and the macOS 26 SDK or later from Xcode or Apple’s Command Line Tools. The Swift package has no external dependencies.

Run these commands from the repository root.

```sh
make build
open build/Tandem.app
```

Follow the [first-run checklist](getting-started.md#first-run) to grant Accessibility and, if you want to watch windows, Screen Recording.

## Tests

```sh
make test
```

To save PNG previews of the panel states, set `TANDEM_PREVIEWS` to an output directory when running the tests.

```sh
mkdir -p build/previews
TANDEM_PREVIEWS="$PWD/build/previews" make test
```

### Live verification

A live wake quits and reopens Skydive and can spend credits. Start with the [one-minute test](getting-started.md#try-a-one-minute-pause) when Skydive is idle. Check for exactly one message in its conversation. An empty composer alone can’t prove delivery.

In a December 2026 test on one Mac, ten wake cycles each produced one message in Skydive’s history. Nine waits ended early. Two of those recovered from a deliberate focus switch after paste. On the tenth cycle, Tandem restarted during a one-minute timer and woke Skydive at the original deadline.

A video ending and a short run in a coding agent’s terminal have also triggered wakes. The stillness intervals are starting points. The external finish check still needs an end-to-end test against a live service. The timer restart test didn’t cover restoring a watched window.

## Signing local builds

macOS ties permissions to the signed app. With ad-hoc signing, a rebuild can lose access even if the switch still looks enabled in System Settings.

[The build script](../Scripts/build.sh) uses `CODE_SIGN_IDENTITY` when set. Otherwise it looks for **Local Dev Signing** in the login keychain and falls back to ad-hoc signing. A stable signing identity helps preserve permissions across rebuilds.

## Releases and Homebrew

Tandem is self-signed and isn’t notarised by Apple. The Homebrew formula is prepared in this repository. Use the [source build](#build-and-run) until a release archive and formula are published.

### Prepare a release

1. For the first release only, run `sh Scripts/make-release-cert.sh` to create **Tandem Release Signing** in the login keychain. Back up the private key securely outside the repository. Anyone with it can sign an update under the same identity. Losing it may require users to grant permissions again.
2. Run `make release`. [The release script](../Scripts/release.sh) builds for Apple silicon and Intel, signs the universal app, creates a zip in `build/release/` and prints its SHA-256 checksum.
3. Upload the zip to the matching GitHub release. Update the download URL and checksum in [the formula](../Packaging/tandem-skydive.rb), then copy it to `Formula/tandem-skydive.rb` in the `sayinkoAI/homebrew-tap` repository.

### Verify the published formula

After publishing, test both a clean installation and an upgrade.

```sh
brew install sayinkoAI/tap/tandem-skydive
tandem-skydive
```

Check whether macOS allows first launch and whether Accessibility and Screen Recording permissions survive an upgrade signed with the same certificate. If Gatekeeper blocks the app, review **System Settings → Privacy & Security**. macOS may also prompt for Keychain access after an update. These behaviors still need verification on a clean Mac.
