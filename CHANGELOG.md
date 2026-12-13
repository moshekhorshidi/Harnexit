# Changelog

## Unreleased

### Added
- Gemini CLI (`.gemini/skills`, also read by Antigravity CLI) and OpenCode (`.config/opencode/skills`) skill directories.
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
