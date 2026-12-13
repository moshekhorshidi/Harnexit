# Harness Hub

Manage local agent skills for Claude Code, Cursor, Codex, Gemini CLI and OpenCode on macOS. Import a skill with its resources, edit it once, and preview exactly which files will change in each destination.

## Open the app

Open **Harness Hub.app** and select **Use my home folder**. The app inventories the user skill directory of each supported harness and creates a private `.harness-hub` library in the selected workspace. **Choose folder** opens an isolated workspace instead. The packaged app runs offline on macOS 14 or later without Docker, Node, Rust or an agent account.

1. In **Harnesses**, choose **Review import**. Check the source, paths and file count before applying.
2. In **Skill library**, choose **Edit SKILL.md**. Saving creates a library revision.
3. Choose **Sync to…** and review the destination. Harness Hub requires another review if the source or destination changed since the preview. Independently edited copies can be imported as new revisions.
4. Use **History** to restore a revision. Sync it explicitly to update installed copies. Use the **Library backups** toolbar menu to export all revisions and profiles or restore into an empty workspace.

**Profiles** group library skills for reviewed deployment. Each skill is an independent transaction. If a profile stops partway, the app reports how many completed. Refresh and review the remaining changes.

**MCP configuration** previews a project configuration for a credential-free HTTPS endpoint in Claude Code, Cursor or Codex. Copy it or create a new file in a project you select. For existing configurations, copy the entry and merge it manually. Harness Hub does not launch servers or store tokens. Project formats follow the [Claude Code](https://code.claude.com/docs/en/mcp), [Cursor](https://cursor.com/docs/context/mcp), and [Codex](https://developers.openai.com/codex/mcp/) configuration guides.

## Test without touching your agent setup

Copy `tests/fixtures/home` into a temporary folder, then use **Choose folder** to open the copy. Import the Claude Code skill named **review**, edit it, and sync it to Cursor. Inspect `.cursor/skills/review/SKILL.md` in the copy. The original Claude Code file retains its previous contents.

For the read-only CLI, Docker with Compose is the only prerequisite:

```sh
./scripts/test-container
```

To scan a private copy of your own layout:

```sh
HARNESS_FIXTURE_HOME=/absolute/path/to/inventory docker compose run --build --rm harness
```

## Build on a Mac

Install Rust and Apple Command Line Tools with Swift 6 or newer on the build machine. The native SwiftUI app bundles the same Rust discovery executable used by Docker. There are no third-party Rust or Swift packages.

```sh
cargo fmt --all --check
cargo clippy --workspace --all-targets --locked --offline -- -D warnings
cargo test --workspace --locked --offline
swift test --package-path macos --disable-xctest
./scripts/build-macos
open "build/Harness Hub.app"
```

The build script checks that `Cargo.toml` and `macos/Info.plist` declare the same version and stamps a build number from the commit count. Set `HARNESS_BUILD_NUMBER` for release builds. The build script creates an ad-hoc signed local app for the build machine's architecture. Public binary distribution still requires Developer ID signing, notarization and a clean-machine install test. The repository includes a macOS CI job for integration tests and packaging.

## Storage and compatibility

| Harness | User skills directory |
| --- | --- |
| Claude Code | `.claude/skills` |
| Cursor | `.cursor/skills` |
| Codex | `.agents/skills` |
| Gemini CLI | `.gemini/skills` (also read by Antigravity CLI) |
| OpenCode | `.config/opencode/skills` |

Gemini CLI and OpenCode also read `.agents/skills`, and OpenCode reads `.claude/skills`. A skill synced to one of those directories and to the harness's own directory can appear twice in that harness.

A harness counts as installed when its directory exists. Every directory on the path must be a real directory: Harness Hub reports a harness reached through a symbolic link as absent and refuses to sync into it. Inventory checks directory names and the presence of a regular `SKILL.md`. It does not infer installed app versions, discover plugin caches or execute scripts. Linked bundles are skipped. Import requires regular files and directories, up to 512 entries, 12 nested directory levels, 4 MiB per file and 16 MiB per bundle.

The vault stores complete bundles as readable files under `.harness-hub/revisions/<sha256>/`. The versioned `library.json` manifest records names, revision history, profile membership and managed destinations. The app verifies content hashes before using snapshots, uses a writer lock, and journals directory replacements before activation. A changed or unverifiable copy stops automatic recovery. Keep both copies for manual review if the app reports that condition.

Profiles currently contain skills. Gateway execution, background watching, cross-device sync and credential management are outside this version. MIT licensed.

## Add a harness

Supported harnesses are listed once, in `ADAPTERS` in `crates/core/src/lib.rs`. The app reads that list from the bundled `harness` helper, so adding a harness for skills is one entry:

```rust
Adapter { id: "example", name: "Example Agent", base: ".example" },
```

- `id` is a stable lowercase identifier. Never change it after release.
- `base` is the harness directory relative to the home folder, with `/` between components, such as `.config/opencode`. Skills live in its `skills` subdirectory. Synced copies are recorded by this path, so changing it orphans them.
- Cite the vendor page that documents the skills directory in a comment above the entry, and add a fixture under `tests/fixtures/home` with its line in `scripts/test-container`.

`cargo test` checks that entries are unique and safe. Project MCP configuration is separate: add a case to `MCPTarget` in `macos/Sources/HubKit/MCP.swift` only for a format the vendor documents.

## Public binary packaging

On a Mac with a Developer ID Application certificate and a configured notarytool Keychain profile, set `DEVELOPER_ID_APPLICATION` and `NOTARY_PROFILE`, then run `./scripts/package-release`. The script signs a separate distribution copy with the hardened runtime, submits to Apple, staples the ticket, runs Gatekeeper assessment, and creates a ZIP and SHA-256 checksum in `build/`. Verify the ZIP on a clean Mac of the advertised architecture before uploading it to a release.
