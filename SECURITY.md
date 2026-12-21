# Security Policy

## Supported versions

| Version | Supported |
|---|---|
| 0.3.x | Yes |
| < 0.3 | No |
| 0.4.0-tailscale (pre-release) | Best effort |

Please update to the newest 0.3.x release of both the Mac host and the phone app before reporting.

## Reporting a vulnerability

Please **do not** open a public issue for security problems.

Report it privately through GitHub's private vulnerability reporting:
**https://github.com/Eeman1113/MacRemote/security/advisories/new**

Include as much as you can: affected component (Mac host, iPhone, Android, MacRemoteKit), versions, steps to reproduce or a proof of concept, and the impact you expect. You'll get an acknowledgement as soon as possible, and we'll keep you updated while a fix is prepared. With your permission, you'll be credited in the advisory and release notes.

## Security design (summary)

MacRemote is local-first: no cloud, no account. Control traffic stays on your network and is end-to-end encrypted.

- **Pairing:** X25519 key agreement with a commit-then-reveal step and a 6-digit short authentication string that both users confirm. A man-in-the-middle attacker has a 1-in-10⁶ chance per attempt. Neither device trusts the other until both users confirm.
- **Sessions:** mutual HMAC challenge-response on the 32-byte pairing key, then HKDF per-direction keys with ChaCha20-Poly1305 and implicit counters. Replayed, reordered or tampered frames close the session.
- **Storage:** keys stay in the Keychain on each Apple device (`ThisDeviceOnly`, not synced).
- **What the host accepts:** every command is validated, key codes are checked against an allowlist, and only allowlisted apps can be launched. The host never runs shell commands from the phone. Command IDs are de-duplicated.

Issues in any of these areas, or ways to bypass the host's allowlists, are in scope.
