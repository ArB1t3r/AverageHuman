# AverageHuman for Mac

**We all want to be super, but being average is free.**

A free, open-source native Gmail client for macOS, with keyboard navigation, split inboxes, reminders, encrypted local storage and optional writing assistance. Based on the MIT-licensed Nook core; see [UPSTREAM.md](UPSTREAM.md).

## Download status

Official direct-download and Homebrew installation are being prepared. There is no public release binary yet. Normal users will use the official preconfigured app and sign in with Google; they will not need to create OAuth credentials, build the app or deploy a backend. Do not disable Gatekeeper to run an unofficial package.

[Project website](https://arb1t3r.github.io/AverageHuman/) · [Privacy](https://arb1t3r.github.io/AverageHuman/privacy.html) · Support: dev.ddai@gmail.com

## What's included

- SwiftUI/AppKit desktop UI; keyboard navigation, command palette, multiple Gmail accounts and local search.
- Split inboxes and tags, reminders, drafts, attachments, contacts and calendar features.
- SQLCipher-encrypted local mail storage; OAuth tokens and API keys in Keychain.
- Optional local AI or your own cloud AI provider. External providers may charge for usage.
- Optional encrypted iCloud configuration sync; opt-in local MCP integration.

The macOS client and shared code in this repository are open source. The separate iOS application is not included and may be sold separately. No promise of free iOS distribution or free hosted services is made. The app has no required AverageHuman-hosted mail server: it connects directly to Google. iCloud synchronization uses Apple's private CloudKit database, with publisher-managed configuration. The experimental outgoing tracking integration is optional and is not an included hosted service.

## Development

Requires macOS 26+, Xcode/Swift 6 toolchain and Apple silicon for the currently tested build.

```sh
bash scripts/build-app.sh
open build/AverageHuman.app --args --demo --windowed
bash scripts/test.sh
```

Source builds default to a credential-free developer configuration and can explore a fictional inbox. Developers who want live Google sign-in must supply their own **Desktop** OAuth client JSON through `AVERAGEHUMAN_GOOGLE_CLIENT_FILE`. Never commit that file. `AVERAGEHUMAN_REQUIRE_GOOGLE_CLIENT=1` prevents accidental publication without a configured client. Native desktop OAuth client configuration is distributable application identity, not a user's access/refresh token; user tokens are never bundled.

For repeat local builds, set `AVERAGEHUMAN_SIGNING_IDENTITY` to your own persistent certificate and `AVERAGEHUMAN_REQUIRE_STABLE_SIGNING=1`. Changing signing identity can affect Keychain access. Optional CloudKit builds also require your own `AVERAGEHUMAN_CLOUDKIT_PROFILE` and `AVERAGEHUMAN_CLOUDKIT_ENTITLEMENTS`, matching the container configured in the source. These publisher settings are separate from end-user setup.

## Security and release readiness

Read [SECURITY.md](SECURITY.md) and [RELEASING.md](RELEASING.md). Google OAuth is in production but branding/data-access verification is not complete. Source availability does not imply Google verification or readiness for unrestricted public distribution.

## License

The application code is MIT licensed, retaining upstream notices. Third-party components keep their own licenses: SQLCipher, the adapted Dark Reader transforms, and the ClearURLs rules subset (LGPL-3.0, with notices and source data in `Resources/LinkCleaning`). See `UPSTREAM.md` and bundled license files. AverageHuman's name and logo identify the official project; source availability is not an endorsement of third-party builds.
