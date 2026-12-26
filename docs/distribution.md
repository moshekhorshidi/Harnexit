# Distribution

Harnexit 0.6 is distributed through a Homebrew source formula. The old v0.2.0 archive used an ad-hoc signature. The cask was withdrawn from this branch. Preserve Gatekeeper when evaluating releases.

## Local and source builds

Run `./scripts/test-macos`, `./scripts/test-container`, `./scripts/build-macos`, then `python3 scripts/check-cli "build/Harnexit.app/Contents/Helpers/harnexit"` (Python 3.11+). Set the version in macos/Sources/SkillInventory/Version.swift and record the release in the changelog. The build derives the numeric bundle version and full prerelease label from the CLI. Set `HARNEXIT_BUILD_NUMBER` to an increasing integer for distribution.

The source-tag workflow verifies the packaged CLI version against the tag. Repository maintainers should require both Verify jobs before merging. A local signature supports testing on the build Mac.

## Homebrew source formula

This repository doubles as the tap. The source formula builds on the user's Mac, includes a sample workspace and adds the bundled CLI to Homebrew's bin directory. It leaves any existing Applications copy untouched. Homebrew fetches the pinned Yams source before the sandboxed build. SwiftPM's nested sandbox is disabled only inside that build.

1. Push the reviewed app source first. Pin the archive URL in `Formula/harnexit.rb` to that commit, verify the downloaded archive against the reviewed source, and set its SHA-256 checksum and CLI version. If replacing a build at the same version, increment the formula's numeric `revision`. Match the Yams resource to `macos/Package.resolved`.
2. Merge the formula into the default branch. Confirm that a fresh account can clone the repository before announcing public availability.
3. On a clean Mac, follow the README tap and install commands, then run `brew test moshekhorshidi/harnexit/harnexit`. Check `harnexit app`, open a disposable copy of the sample and verify Search. Check upgrade and uninstall separately. A previous manual CLI shortcut can take precedence in PATH.
4. For a prepublication check, use a temporary local tap with the same formula and run its install and test. This verifies the pinned source with your current Git permissions, not anonymous access.

## Binary distribution

Set `DEVELOPER_ID_APPLICATION` and `NOTARY_PROFILE` to your Apple signing identity and notarytool Keychain profile, then run `./scripts/package-release`. The script signs with the hardened runtime, submits to Apple, staples, checks Gatekeeper, and produces an architecture-specific ZIP with its checksum. The optional `--unsigned` mode is for local packaging checks.

Test the downloaded archive on a clean Mac of the advertised architecture. Verify launch, discovery, import, sync, rollback and uninstall. Record the macOS version, architecture, Gatekeeper assessment and workflow result for each supported build. Test an upgrade with an existing vault and restore a backup. For a managed deployment, exercise install, upgrade and removal through the intended device-management system on a pilot group. Only then attach the notarized archive, publish its checksum and provide a cask. An App Store distribution would also require a sandboxed folder picker, persistent security-scoped bookmarks, App Store provisioning, and separate end-to-end tests. Draft entitlements live in `macos/AppStore`.
