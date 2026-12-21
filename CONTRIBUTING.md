# Contributing to MacRemote

Thanks for your interest in MacRemote! Bug reports, fixes, docs improvements and new ideas are all welcome. This guide covers what you need to get going.

## Project layout

| Path | What it is |
|---|---|
| `Apps/macOS` | MacRemote Host, the Mac menu-bar app (Swift/SwiftUI, macOS 15+) |
| `Apps/iOS` | MacRemote for iPhone (Swift/SwiftUI, iOS 26.1+) |
| `Apps/Android` | MacRemote for Android (Kotlin/Jetpack Compose, Android 8+) |
| `Packages/MacRemoteKit` | Shared Swift package: wire protocol, pairing and session crypto, framing, command router |

## Building

### Mac host and iPhone app
You need **Xcode 26 or newer**.

1. `open MacRemote.xcodeproj`
2. For each target you build (**MacRemoteHost**, **MacRemote**), open **Signing & Capabilities** and set **Team** to your Personal Team. A stable signing identity lets macOS remember the Accessibility permission between builds.
3. Pick the **MacRemoteHost** scheme and **My Mac**, or the **MacRemote** scheme and your iPhone, then press **⌘R**.

The README has step-by-step device setup (Developer Mode, trusting the developer, pairing).

### `project.yml` and XcodeGen
The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen). If you add files, targets or settings, edit `project.yml` and regenerate rather than hand-editing the `.xcodeproj`:

```sh
brew install xcodegen
xcodegen generate
```

Commit both `project.yml` and the regenerated project.

### Android app
You need **JDK 17** and the **Android SDK (API 36)**.

```sh
cd Apps/Android
./gradlew assembleDebug      # or assembleRelease
```

Without a `keystore.properties` file, the release build is signed with your debug key. Never commit keystores or `keystore.properties`.

## Running tests

```sh
# Shared Swift package
cd Packages/MacRemoteKit && swift test

# Android unit tests (includes InteropTest)
cd Apps/Android && ./gradlew testDebugUnitTest
```

Please make sure both pass before opening a pull request that touches the protocol or crypto.

## The protocol rule: Kotlin mirrors Swift byte for byte

The Android protocol code in `Apps/Android/app/src/main/java/com/eeman1113/macremote/protocol` is a byte-for-byte mirror of `Packages/MacRemoteKit`. The Mac host only speaks one protocol, so the two must never drift.

If you change anything on the wire (commands, framing, pairing, handshake, key derivation, encryption):

- Make the change in **both** MacRemoteKit and the Kotlin `protocol` package, in the same pull request.
- Update or extend **`InteropTest`**, which pairs with the Swift `ServerHandshake` over TCP and checks every command.
- Add or update the Swift tests in MacRemoteKit.

Pull requests that change only one side of the protocol can't be merged.

## Pull requests

- Keep each PR focused on one change. Small PRs get reviewed faster.
- Describe what changed and why, and how you tested it (which devices and OS versions).
- Include screenshots or a short recording for UI changes.
- Follow the style of the surrounding code. No new third-party dependencies without discussing it first.
- Security-sensitive changes (pairing, sessions, the host's command allowlists) get extra scrutiny; explain your reasoning.
- Update the README if you change setup steps or user-visible behaviour, and add a line to `CHANGELOG.md` under **Unreleased**.

## Questions and ideas

Ask questions and share ideas in [GitHub Discussions](https://github.com/Eeman1113/MacRemote/discussions). Use [Issues](https://github.com/Eeman1113/MacRemote/issues) for bugs and concrete feature requests.

Please report security vulnerabilities privately; see [SECURITY.md](SECURITY.md).

## Good first issues

New here? Look for issues labelled [`good first issue`](https://github.com/Eeman1113/MacRemote/labels/good%20first%20issue). If you want to work on one, leave a comment so others know it's taken.

## Code of conduct

This project follows the [Contributor Covenant](CODE_OF_CONDUCT.md). By taking part, you agree to uphold it.

## License

By contributing, you agree that your contributions are licensed under the project's MIT License.
