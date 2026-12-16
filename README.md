# Harnexit

A local macOS app and Docker CLI for developers who use skills across multiple AI coding tools. See which tools already read a skill, review changes, and keep recoverable revisions.

![Native inventory showing where the fixture skills are visible](docs/images/inventory.png)

## Try it

Clone [Harnexit on GitHub](https://github.com/moshekhorshidi/Harnexit). From the checkout, run the following command with Docker and Compose installed.

```sh
docker compose run --build --rm harnexit discover --json /inventory
```

It reads the synthetic fixtures. The default runtime is read-only and offline. To inspect your own data, set `HARNEXIT_FIXTURE_HOME` to a **dedicated directory containing copies** of the supported roots. The CLI also supports text and legacy NUL-delimited output.

On macOS 14 or newer with Swift 6.1+ development tools:

```sh
./scripts/test-macos
./scripts/build-macos
open "build/Harnexit.app"
```

The installed app runs without Docker or a toolchain. SwiftPM downloads the pinned YAML parser on the first native build. For a private first run, copy `tests/fixtures/home` to a temporary directory and choose that copy in the app.

## What you can do

- **Harnesses** shows physical origins, shared visibility and linked entries. It inventories Claude Code, Cursor, Codex, OpenCode, Antigravity App, CLI and IDE, and legacy Gemini CLI directories. Unreadable or oversized folders produce a partial inventory with the affected path. A linked entry is informational. Its target is never opened.
- **Review import** checks the skill name and description, previews file and text changes, then saves a verified copy. Large and binary changes have a path summary.
- **Skill library** edits SKILL.md, restores earlier revisions, prunes history, removes library entries and uninstalls unchanged copies created by this app. Independent edits block replacement or uninstall.
- **Sync to** checks other tools that read the same folders. If Cursor already sees a Claude skill, the review shows its original location. To share between Claude Code and Codex, import the skill, choose the other tool under **Sync to**, and review both paths. Confirm the extra copy when Cursor or OpenCode can see both. Independent edits still require review.
- **Profiles** group skills for reviewed sync. The toolbar backup menu exports revisions and profiles, or restores them into an empty library.
- **Native CLI** supports `harnexit sync --dry-run <harness-id> <skill> <workspace>` and `harnexit mcp render codex docs https://example.org/mcp`.
- **MCP configuration** previews project configuration for HTTPS servers in Claude Code, Cursor, or Codex. Existing configurations require manual merging.

Backups are readable files. Harnexit creates `.harnexit` in a new workspace and opens an existing `.harness-hub` library in place. Build this source candidate using the commands above. A supported downloadable build requires Developer ID signing, notarization and a clean-Mac installation test.

[Architecture and compatibility](docs/architecture.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Changelog](CHANGELOG.md) · [MIT license](LICENSE)
