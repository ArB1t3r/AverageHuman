# Security

Report vulnerabilities privately to **dev.ddai@gmail.com**. Do not include mailbox contents, access tokens, pairing keys or private signing material in public issues. Provide a minimal reproduction using fictional data.

## Pre-publication review — 2026-11-26

The review covered the native mail client's credential handling, Google OAuth and loopback callback, encrypted storage, account removal, HTML rendering, remote images, attachments, optional AI data flows, encrypted CloudKit configuration sync, MCP access, build inputs and dependencies. It combined source review, automated secret scanning, regression tests and build verification. This is not an independent penetration-test certificate or a guarantee that every vulnerability has been found.

Fixed before publication:

1. Removed a mailbox-diagnostic CLI path that bypassed the MCP opt-in. Permission is now checked before opening the database or requesting its Keychain key.
2. Enforced read-only database connections for MCP, including legacy plaintext stores; this path cannot migrate or write the database.
3. Enforced the remote image byte limit while streaming, rather than after an unbounded download; the transfer has a resource timeout and is cancelled when rejected.
4. Removed account-specific tracking identifiers and queued label operations when an account is removed, preserving other accounts' data.
5. Blocked remote mail content by default when no explicit preference exists; existing choices remain intact.

The companion reference tracking service was also reviewed locally and hardened, but it is not part of this public Mac-source release. It is not required for email or iCloud sync. A fixed test-only key was replaced with a new random key per test; production has no fallback owner token.

Validation: 407 core and 26 app regression tests passed. The companion service's four tests passed. macOS signed build and iOS simulator build passed. The installed Mac bundle's signature and executable hashes were checked, its prior signing requirement and Google configuration preserved, and it reopened successfully. Automated credential scanning and dependency checks are recorded in the release preparation report.

## Trust boundaries and remaining limitations

- Device compromise, malicious local processes running as the same user, and authorized connected assistants are outside the encrypted-store threat model. Enable MCP only for tools trusted with mailbox contents; their own data-sharing policies apply.
- Allowing remote mail content authorizes requests to sender-controlled hosts. The app does not provide a network-isolation proxy or guarantee blocking of every private-network destination, redirect or DNS-rebinding case. External content remains blocked by default. Sender allow rules are convenience preferences, not proof of sender authentication.
- The remote image cache bounds image bodies; this is not a global cap on every WebKit resource when remote content is explicitly allowed.
- User-exported attachments, profile-image caches and backups have separate retention/protection properties. Removing an account is not a secure erasure of all exports, backups or cloud-held data.
- AI and iCloud are optional. Cloud AI can receive selected message content; iCloud configuration can include encrypted third-party API keys and mailbox metadata. Neither feature should be described as exclusively local.
- Google verification, production CloudKit validation and Apple public distribution checks are separate release gates. No live mailbox penetration testing, cloud-tenant isolation penetration testing or exhaustive fuzzing was performed in this review.
- Known-advisory queries are limited by advisory coverage, particularly native/binary and transitive dependencies; a zero-result query is not proof of security.
