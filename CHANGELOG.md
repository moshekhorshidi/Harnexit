# Changelog

## 0.3.0-alpha.1 (source candidate)

- Renamed Harness Hub and its MK Skill Ledger preview to **Harnexit**. The macOS bundle is `Harnexit.app`. Use `harnexit` for both the CLI and Docker Compose service. Existing vaults and version 2 CLI records remain readable.
- Added reviewed Claude Code and Codex sharing, partial inventory diagnostics and Antigravity surface-specific discovery. Withdrew the historical unsigned-download cask from the source candidate.
- Unified discovery in Swift, added shared-path checks and linked entries, and moved sync staging outside the skills tree.
- Added portable skill metadata validation, bounded text previews, dated revisions, profile management, uninstall and history pruning.

## 0.2.0 - 2026-12-14

### Added
- Antigravity (`.gemini/config/skills`, read by Antigravity CLI and the Antigravity app) and OpenCode (`.config/opencode/skills`) skill directories.
- Gemini CLI (legacy) (`.gemini/skills`) for importing skills left from Gemini CLI, which Antigravity CLI replaced.
- Homebrew cask (`Casks/harness-hub.rb`). `scripts/package-release --unsigned` builds an unsigned release and updates the cask.
- Groundwork for the Mac App Store: privacy manifest, export compliance and copyright keys, draft sandbox entitlements and [docs/distribution.md](docs/distribution.md).
- Harness directories can be nested, such as `.config/opencode`. Every directory on the path must be a real directory, not a link.
- `harness --version`.
- CI lint job running `cargo fmt --check` and `cargo clippy -D warnings`.

### Changed
- Supported harnesses are defined once, in the Rust `ADAPTERS` registry. The app reads them from the bundled helper instead of keeping its own list.
- `harness discover --null` output is now version 2: a protocol header, then one record per harness with its identifier, name and directory. The app rejects a helper that writes another version.
- Discovery errors show the helper's message instead of a generic one.
- Unfinished sync journals record the harness identifier, name and directory. Journals written by 0.1.0 are still recovered.
- `scripts/build-macos` fails when `Cargo.toml` and `macos/Info.plist` versions differ, and stamps `CFBundleVersion` from `HARNESS_BUILD_NUMBER` or the commit count.

## 0.1.0

- Initial version: skill inventory, reviewed import and sync, revision history, profiles, library backups and project MCP configuration for Claude Code, Cursor and Codex.
