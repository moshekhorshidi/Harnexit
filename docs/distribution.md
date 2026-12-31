# Distribution

Harnexit 0.7 is distributed through a Homebrew source formula. Keep Gatekeeper enabled. Publish a cask only after validating the exact signed release on clean Macs.

## Local and source builds

Set the version in `macos/Sources/SkillInventory/Version.swift` and update the changelog and guides. Run `./scripts/check-app --release` (Python 3.11+) and `./scripts/test-container`. The build derives the numeric bundle version and full prerelease label from the CLI. Set `HARNEXIT_BUILD_NUMBER` to an increasing integer for distribution.

The source-tag workflow verifies the packaged CLI version against the tag. Check Verify, Linux CLI and Homebrew results when their inputs change. Run Mac compatibility manually for a release candidate before tagging. A local signature supports testing on the build Mac.

## Update notices

From 0.7.6, manual checks show the latest stable GitHub release. Launch checks stay quiet unless the release notes include a critical fix that applies to the installed version. Harnexit never runs Homebrew for the user.

For a critical fix only, add a standalone HTML comment such as `<!-- harnexit-critical-before: 1.2.3 -->` to the GitHub release body. Replace the example with the first stable version containing the fix. Carry that line forward in subsequent stable releases so users who skipped the fix still see the notice. Advance the threshold only for a new critical fix. Leave 0.7.6 unmarked.

## Homebrew source formula

This repository doubles as the tap. The source formula builds on the user's Mac, includes a sample workspace and adds the bundled CLI to Homebrew's bin directory. The tap command `brew harnexit install` runs the formula and links its stable opt path into Applications. `brew harnexit uninstall` removes only matching links after uninstalling. The plain formula cannot write outside its sandbox. A Git clone build installs a standalone copy unless CI or `HARNEXIT_SKIP_INSTALL=1` is set. Run `scripts/check-finder-install` to test both layouts in temporary directories. Homebrew fetches the pinned Yams source before the sandboxed build. SwiftPM's nested sandbox is disabled only inside that build.

1. For a new version, push the reviewed source commit on the feature or release branch. From the clean repository root run `./scripts/pin-homebrew`. It checks the version and changelog, compares the public GitHub archive against the commit, then updates the formula URL, checksum and version. Review `git diff -- Formula/harnexit.rb`, check the Yams resource against `macos/Package.resolved`, then commit and push the formula on that branch. Open one PR for both commits. If the source changes again, regenerate the pin from the corrected source with the previous formula. Keep the pinned commit reachable when merging. For a same-version rebuild, update the pin manually and increment the formula's numeric `revision`.
2. Merge the formula into the default branch. Confirm that a fresh account can clone the repository before announcing public availability.
3. On a clean Mac, follow the README tap and install commands, then run `brew test moshekhorshidi/harnexit/harnexit`. Check `harnexit app`, open a disposable copy of the sample and verify Search. Check upgrade and uninstall separately. A previous manual CLI shortcut can take precedence in PATH.
4. For a prepublication check, use a temporary local tap with the same formula and run its install and test. This verifies the pinned source with your current Git permissions, not anonymous access.

## Binary distribution

Set `DEVELOPER_ID_APPLICATION` and `NOTARY_PROFILE` to your Apple signing identity and notarytool Keychain profile, then run `./scripts/package-release`. The script signs with the hardened runtime, submits to Apple, staples, checks Gatekeeper, and produces a universal ZIP and DMG with individual checksums. Both the app and CLI must contain arm64 and x86_64. Use an Xcode toolchain that ships Intel Swift compatibility libraries, such as Xcode 16.4. The optional `--unsigned` mode produces local ad hoc test files only. Never attach these files to a release.

### Release gates

1. Check out the exact release commit. Require passing Verify, Security, Pages checks and Mac compatibility results. Test the specific compiler regression with `scripts/check-swift-compatibility 6.3.3`. An unavailable compiler is a missing result. Use a Mac with the matching Apple toolchain if the hosted image lacks it.
2. Run `scripts/test-performance --quick` on a consistent machine. Investigate missed targets. Run `scripts/check-homebrew --upgrade` on a clean runner with the full Git history and tags to exercise a temporary tap. Separately test upgrading a previous Homebrew installation and verify workspace files and backups.
3. Set the signing variables above. Run `scripts/package-release` on the signing Mac. Verify both checksums and run `scripts/prepare-cask`. This checks the stapled ZIP contents and writes a candidate under `build/Casks/`. Keep it out of the public tap until the release URL works.
4. Test the DMG and ZIP on macOS 14 and the latest macOS, including an M1 and a supported Intel Mac. Record results in the release review. Verify both processors on real hardware before advertising support.
5. After approval, publish the exact signed archives and their checksums on the matching GitHub release. Test the candidate in an isolated tap with `brew install --cask`, launch the app and CLI, then uninstall and reinstall. Confirm the downloaded digest. Submit the reviewed file under `Casks/harnexit.rb` and update the installation guides together. Keep the source formula available via `--formula`. Never install both providers of the same CLI together.
6. If installation regresses, withdraw the affected cask or revert its pin and digest to the last verified release. Preserve workspace backups. Never reuse a published tag for new bytes.

Test the downloaded archive on a clean Mac of the advertised architecture. Verify launch, discovery, import, sync, rollback and uninstall. Record the macOS version, architecture, Gatekeeper assessment and workflow result for each supported build. Test an upgrade with an existing vault and restore a backup. For a managed deployment, exercise install, upgrade and removal through the intended device-management system on a pilot group. Only then attach the notarized archive, publish its checksum and provide a cask. An App Store distribution would also require a sandboxed folder picker, persistent security-scoped bookmarks, App Store provisioning, and separate end-to-end tests. Draft entitlements live in `macos/AppStore`.
