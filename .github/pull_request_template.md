## What does this change?

<!-- A short description, and the issue it fixes (e.g. "Fixes #12"). -->

## How was it tested?

<!-- Devices and OS versions: Mac model + macOS, iPhone/Android + OS version. -->

## Checklist

- [ ] `cd Packages/MacRemoteKit && swift test` passes (if Swift code changed)
- [ ] `cd Apps/Android && ./gradlew testDebugUnitTest` passes (if Android code changed)
- [ ] Protocol changes land in **both** MacRemoteKit and the Kotlin `protocol` package, with `InteropTest` updated
- [ ] `project.yml` edited and project regenerated with `xcodegen generate` (if targets/files changed)
- [ ] Screenshots or a recording included for UI changes
- [ ] README and `CHANGELOG.md` (Unreleased) updated if behaviour or setup changed
- [ ] No secrets, keystores or personal signing settings committed
