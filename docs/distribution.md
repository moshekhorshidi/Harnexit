# Distribution

Harness Hub ships through three channels. Each needs more from Apple than the one before it.

| Channel | Status | Needs |
| --- | --- | --- |
| Local build | Available | Rust and Swift on the build Mac |
| Homebrew cask | Available, unsigned | A public repository and a GitHub Release per version |
| Mac App Store | Planned | Apple Developer Program, App Sandbox, App Store Connect listing |

## Version numbers

- `CFBundleShortVersionString` in `macos/Info.plist` and `version` in `Cargo.toml` hold the release version, such as `0.2.0`. `scripts/build-macos` stops if they differ.
- `CFBundleVersion` is the build number. It must increase with every release, and the App Store rejects a build number it has seen. Set `HARNESS_BUILD_NUMBER` for release builds. Otherwise the build script uses the commit count.
- Record every release in `CHANGELOG.md`.

## Publish a Homebrew release

The cask is `Casks/harness-hub.rb`. Homebrew downloads the archive from the GitHub Release, so the repository must be public.

1. Update the version in `Cargo.toml` and `macos/Info.plist`, and the changelog.
2. Build the archive. Without a Developer ID certificate, pass `--unsigned`:

   ```sh
   HARNESS_BUILD_NUMBER=2 ./scripts/package-release --unsigned
   ```

   The script writes `build/Harness-Hub-<version>-arm64.zip` and its checksum, and sets the version and `sha256` in the cask.
3. Commit the cask, tag `v<version>` and push both.
4. Create the GitHub Release for that tag and attach the ZIP. With the GitHub CLI:

   ```sh
   gh release create v0.2.0 build/Harness-Hub-0.2.0-arm64.zip --title "Harness Hub 0.2.0" --notes "See CHANGELOG.md for the changes in this version."
   ```

5. Check the install on another Mac or account: `brew install --cask harness-hub`.

The cask's `caveats` tell people how to approve an unsigned app. Remove them once releases are notarized.

### Notarized releases

With an Apple Developer Program membership, create a Developer ID Application certificate and store notarytool credentials with `xcrun notarytool store-credentials`. Then set `DEVELOPER_ID_APPLICATION` and `NOTARY_PROFILE` and run `./scripts/package-release` without arguments. The script signs with the hardened runtime, notarizes, staples the ticket and checks the result with Gatekeeper. Notarized apps open without the Privacy & Security step, and Homebrew's main cask repository accepts only notarized apps.

## Mac App Store

Already in place:

- A stable bundle identifier, `io.github.moshekhorshidi.harnesshub`.
- Version and build numbers that follow App Store rules.
- `ITSAppUsesNonExemptEncryption` set to false. The app only hashes files.
- A privacy manifest, `macos/PrivacyInfo.xcprivacy`, bundled in every build. It declares no tracking and no collected data.
- Draft sandbox entitlements in `macos/AppStore/`. No build uses them yet.

Still to do:

1. **App Sandbox.** The App Store requires it. A sandboxed app can only use folders the person picks, so:
   - Replace **Use my home folder** with an open panel that starts in the home folder, and store a security-scoped bookmark so the workspace reopens after a restart.
   - Sign the bundled `harness` helper with `macos/AppStore/Helper.entitlements` so it inherits the app's sandbox, and confirm it can read the chosen folder.
   - Test every workflow with the sandbox on: import, sync, backups and MCP configuration.
2. **Signing.** Register the bundle identifier in the Apple Developer account, create Apple Distribution and Mac Installer Distribution certificates and a Mac App Store provisioning profile, embed the profile and sign with the entitlements above.
3. **Packaging.** Build a signed installer package with `productbuild` and upload it with Transporter, or move the build into an Xcode project and use its Archive and upload flow.
4. **App Store Connect.** Create the app record, description, screenshots, category, privacy policy URL and privacy answers, which must match the privacy manifest.

Sandboxing changes how the app gets access to agent folders. Plan it as a feature with its own UX review, not only a build setting.
