# Distribution

The public v0.2.0 cask refers to the original Harness Hub archive and checksum. Keep it pinned until a tested successor is ready. A source prerelease can ship independently of a downloadable app.

## Local and source builds

Run `./scripts/test-macos`, `./scripts/test-container`, `./scripts/build-macos`, then `python3 scripts/check-cli "build/MK Skill Ledger.app/Contents/Helpers/mk-skill-ledger"` (Python 3.11+). Record the version in the CLI, Info.plist and changelog. Prerelease suffixes belong in the CLI version and source tag. Set `HARNESS_BUILD_NUMBER` to an increasing integer for distribution.

The source-tag workflow verifies the packaged CLI version against the tag. Repository maintainers should require both Verify jobs before merging. A local signature supports testing on the build Mac.

## Binary distribution

Set `DEVELOPER_ID_APPLICATION` and `NOTARY_PROFILE` to your Apple signing identity and notarytool Keychain profile, then run `./scripts/package-release`. The script signs with the hardened runtime, submits to Apple, staples, checks Gatekeeper, and produces an architecture-specific ZIP with its checksum. The optional `--unsigned` mode is for local packaging checks.

Test the downloaded archive on a clean Mac of the advertised architecture. Verify launch, discovery, import, sync, rollback and uninstall. Only then attach the notarized archive, publish its checksum and update a cask. An App Store distribution would also require a sandboxed folder picker, persistent security-scoped bookmarks, App Store provisioning, and separate end-to-end tests. Draft entitlements live in `macos/AppStore`.
