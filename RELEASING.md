# Official distribution

End users should receive a publisher-configured app, download it or install it through Homebrew, and sign in with Google. They must not need to provision a server or create a Google Cloud project.

## Release gates

1. Review the exact Mac-only source snapshot and final release asset. Keep iOS source, user data, private documentation, signing material and local configuration out of the public repository. Retain third-party source and notices.
2. Build with the publisher's Desktop OAuth client, stable signing identity and CloudKit capabilities. Never bundle user OAuth tokens, database keys, cloud-AI keys or the tracking owner key.
3. Export a separate Developer ID application with Production CloudKit entitlements. Do not change the maintainer's installed development app's identity as a packaging side effect.
4. Enable hardened runtime, remove development debugging entitlements, notarize with Apple, staple the ticket and validate Gatekeeper acceptance.
5. Validate the production CloudKit schema and encrypted configuration sync with dedicated test accounts/devices. Core Google email must work without enabling iCloud or tracking.
6. Resolve Google branding and scope verification before advertising unrestricted public Google sign-in. Do not silently reduce scopes or replace the project's clients.
7. Test first launch, Google sign-in, mail reading/sending, sign-out and reinstall on a clean account. Test with explicit test messages; never send to third parties as a release check.
8. Publish a versioned GitHub Release and SHA-256 checksum. Generate a Homebrew cask from the final, immutable artifact. Never use `sha256 :no_check`, disable quarantine or disable Gatekeeper.

## Cost boundary

Gmail data is fetched directly from Google. Cross-device configuration uses private CloudKit records. The website uses GitHub Pages; downloads can use GitHub Releases. Optional AI uses the user's chosen local model or provider account. There is no required AverageHuman-hosted application server. Outgoing open tracking is not a free hosted promise.

Apple Developer membership, any future domain and Google verification/security-assessment requirements must be budgeted separately. Do not assume that optional transmission of restricted Gmail data to AI services qualifies for an installed-app assessment exemption. No new paid service is provisioned merely by publishing this source.

The macOS client remains free/open source. iOS source is private and future App Store distribution may be paid. Shared open-source components must retain their licenses when used in that separate app. Establish contribution licensing before accepting changes if future dual licensing is desired; do not promise that already-granted open-source rights can be revoked.
