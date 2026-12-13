# Harness Hub

Manage local agent skills for Claude Code, Cursor and Codex on macOS. Import a skill with its resources, edit it once, and preview exactly which files will change in each destination.

## Open the app

Open **Harness Hub.app** and select **Use my home folder**. The app inventories the three supported user skill directories and creates a private `.harness-hub` library in the selected workspace. **Choose folder** opens an isolated workspace instead. The packaged app runs offline on macOS 14 or later without Docker, Node, Rust or an agent account.

1. In **Harnesses**, choose **Review import**. Check the source, paths and file count before applying.
2. In **Skill library**, choose **Edit SKILL.md**. Saving creates a library revision.
3. Choose **Sync to…** and review the destination. Harness Hub requires another review if the source or destination changed since the preview. Independently edited copies can be imported as new revisions.
4. Use **History** to restore a revision. Sync it explicitly to update installed copies. Use the **Library backups** toolbar menu to export all revisions and profiles or restore into an empty workspace.

**Profiles** group library skills for reviewed deployment. Each skill is an independent transaction. If a profile stops partway, the app reports how many completed. Refresh and review the remaining changes.

**MCP configuration** previews a project configuration for a credential-free HTTPS endpoint. Copy it or create a new file in a project you select. For existing configurations, copy the entry and merge it manually. Harness Hub does not launch servers or store tokens. Project formats follow the [Claude Code](https://code.claude.com/docs/en/mcp), [Cursor](https://cursor.com/docs/context/mcp), and [Codex](https://developers.openai.com/codex/mcp/) configuration guides.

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
cargo test --workspace --locked --offline
swift test --package-path macos --disable-xctest
./scripts/build-macos
open "build/Harness Hub.app"
```

The build script creates an ad-hoc signed local app for the build machine's architecture. Public binary distribution still requires Developer ID signing, notarization and a clean-machine install test. The repository includes a macOS CI job for integration tests and packaging.

## Storage and compatibility

Supported user skill roots are `.claude/skills`, `.cursor/skills` and `.agents/skills`. Inventory checks directory names and the presence of a regular `SKILL.md`. It does not infer installed app versions, discover plugin caches or execute scripts. Linked bundles are skipped. Import requires regular files and directories, up to 512 entries, 12 nested directory levels, 4 MiB per file and 16 MiB per bundle.

The vault stores complete bundles as readable files under `.harness-hub/revisions/<sha256>/`. The versioned `library.json` manifest records names, revision history, profile membership and managed destinations. The app verifies content hashes before using snapshots, uses a writer lock, and journals directory replacements before activation. A changed or unverifiable copy stops automatic recovery. Keep both copies for manual review if the app reports that condition.

Profiles currently contain skills. Gateway execution, background watching, cross-device sync and credential management are outside this version. MIT licensed.

## Public binary packaging

On a Mac with a Developer ID Application certificate and a configured notarytool Keychain profile, set `DEVELOPER_ID_APPLICATION` and `NOTARY_PROFILE`, then run `./scripts/package-release`. The script signs a separate distribution copy with the hardened runtime, submits to Apple, staples the ticket, runs Gatekeeper assessment, and creates a ZIP and SHA-256 checksum in `build/`. Verify the ZIP on a clean Mac of the advertised architecture before uploading it to a release.
