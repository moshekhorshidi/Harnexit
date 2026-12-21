# Harnexit

One home for everything your coding agents know. Harnexit is a local macOS app and CLI for developers who use several AI coding tools: Claude Code, Cursor, Codex, Antigravity, OpenCode, Pi and GitHub Copilot. It shows the skills, instructions, subagents, hooks, rules, commands, plugins, memory, permissions and servers each tool loads, copies them between tools after a review, and keeps recoverable revisions.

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

## Editing

Choose **Compact** or **Wide** in a skill, project or file editor. Harnexit remembers the size. Press ⌘S to save or Escape to cancel. If you have unsaved changes, you can keep editing or discard them. A failed save leaves the draft open. Saving a skill creates a library revision. Sync it separately to update installed copies.

Use **New…** in Instructions, Rules, Commands or Subagents to choose a destination. For named files, enter the name without an extension. The file is created only when you save. Harnexit checks file syntax where supported. Each tool may have additional requirements.

## What you can do

- **Home** starts with a short welcome: open your home folder for your personal setup, or a project folder for what your team shares through Git. Then it shows the open folder, every part of Harnexit with live counts, and the version, update status and links to the documentation and release notes.
- **Context** lists eleven kinds of agent context for every tool: instructions, subagents, hooks, rules, commands, plugins, memory, permissions, and the scripts, assets and references inside skills. Each item shows which tools read it, its size in tokens, and a preview of the file or of its section in a shared settings file. Filter by tool, **Edit** a file in Harnexit, open it in your text editor or show it in Finder. Edits are checked before saving: JSON and JSONC must parse, TOML gets a structural check, and a Markdown header must be valid YAML. **Copy to…** converts instructions, subagents, commands and rules into another tool's format, lists every field that can't carry over, and writes only after you review it. A replaced file is kept in the vault under `replaced/`.
- **Harnesses** shows physical origins, shared visibility and linked entries. Filter by harness, search names and paths, or choose **Shared only**. Expand one harness or collapse all. The total counts each discovered SKILL.md path once and excludes links. Pi and GitHub Copilot support project and personal skill folders. Antigravity CLI still discovers compatible skills in .gemini/skills. Unreadable or oversized folders produce a partial inventory with the affected path. A linked entry is informational. Its target is never opened.
- **Review import** checks the skill name and description, previews file and text changes, then saves a verified copy. Large and binary changes have a path summary.
- **Skill library** edits SKILL.md, restores earlier revisions, prunes history, moves entries to Trash and uninstalls unchanged copies created by this app. Independent edits block replacement or uninstall. Each change shows what it deletes and what it keeps before you confirm.
- **Trash** keeps removed library entries with their history, projects and installation records. Restore one, delete it permanently or empty Trash. Installed files are never touched. Backups don't include Trash.
- **Sync to** checks other tools that read the same folders. If Cursor already sees a Claude skill, the review shows its original location. To share between Claude Code and Codex, import the skill, choose the other tool under **Sync to**, and review both paths. Confirm the extra copy when Cursor or OpenCode can see both. Independent edits still require review.
- **Projects** group the skills a project needs for one reviewed sync. The toolbar backup menu exports revisions and projects, or restores them into an empty library.
- **Native CLI** supports `harnexit discover <folder>`, `harnexit context [--json] <folder>`, `harnexit sync --dry-run <harness-id> <skill> <workspace>`, `harnexit mcp render codex docs https://example.org/mcp` and `harnexit mcp test https://example.org/mcp`. `harnexit app` opens the Harnexit window. The binary is at `Harnexit.app/Contents/Helpers/harnexit`. To type `harnexit` anywhere, link it into a folder on your PATH, for example `ln -s /Applications/Harnexit.app/Contents/Helpers/harnexit ~/.local/bin/harnexit`.
- **MCP configuration** previews project configuration for HTTPS servers in Claude Code, Cursor, or Codex, and **Test connection** checks that the address answers as an MCP server (Streamable HTTP), shows its name, protocol version and tools, and explains sign-in or older-transport answers. It sends no credentials. Use **Edit** to merge a new entry into an existing workspace configuration manually.
- **Team repo** works with agent context in a team's Git repository, for example a service whose `AGENTS.md`, rules, `.mcp.json` and `.claude/settings.json` everyone's agents read. Open a clone, or clone one from an https:// or SSH address (it goes into `~/Developer` or `~/Projects`, never straight into your home folder). Team repo lists each agent file as changed here, new, shared or personal, and the agent files the team changed since your last pull, with diffs. **Share with team…** commits only the files you tick, on a new `harnexit/` branch, pushes it and opens the pull request page. Teammates review it and, once it's merged, everyone gets it with **Pull**. Harnexit uses your own `git` and its sign-in, never force-pushes, rebases or merges, and never stages personal files such as `CLAUDE.local.md` or `.claude/settings.local.json`. The toolbar switches between the team repositories you've opened.
- **About** in the sidebar opens the documentation, release notes and contributor guide, and shows Team Harnexit. The same links are on Home and in the Help menu.
- **Copy anything**: select text anywhere in the main window or a review and press ⌘C. In Context, ⌘C on a selected item copies its path.
- **Settings** (⌘,) orders and hides the sidebar tabs, turns the update check at launch on or off, and adjusts text size (80–180%, also View ▸ Make Text Bigger ⌘= and Smaller ⌘−), bold text, appearance, control size, row spacing, monospaced paths, date style and the text editor font.

Backups are readable files. Harnexit creates `.harnexit` in a new workspace and opens an existing `.harness-hub` library in place. Build this source candidate using the commands above. A supported downloadable build requires Developer ID signing, notarization and a clean-Mac installation test.

[Architecture and compatibility](docs/architecture.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Changelog](CHANGELOG.md) · [MIT license](LICENSE)
