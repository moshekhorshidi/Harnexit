# Changelog

## 0.3.0-alpha.1 (source candidate)

- Added Compact and Wide editors for library skills, context files, team files and projects. Editors keep drafts open on errors and ask before discarding changes.
- Added library search and creation of instructions, rules, commands and subagents. Context saves now detect byte-level conflicts and retain separate backups for rapid edits.
- Added **Team repo**, for agent context kept in a team's Git repository. Open a clone, or clone one from an https:// or SSH address into `~/Developer`, and switch between team repositories from the toolbar. It lists every agent file with its state (changed here, new, shared, personal), shows the agent files the team changed since your last pull, and shows each change as a diff. **Share with team…** commits only the files you choose, on a new `harnexit/` branch, pushes it with your own Git sign-in and opens the pull request page on GitHub, GitLab or Bitbucket. It warns when a change touches hooks, permissions, MCP servers or scripts. **Pull** only fast-forwards and stops without touching your edits.
- Added **Edit** for context files: instructions, rules, subagents, commands, settings and MCP files. Harnexit checks JSON, JSONC, TOML and Markdown headers before saving, refuses to save if the file changed since you opened it, and keeps the previous version in the vault.
- Added **Context**: instructions, subagents, hooks, rules, commands, plugins, memory, permissions, and skill scripts, assets and references for every supported tool, with readers, token estimates, previews and a tool filter. `harnexit context [--json] <folder>` prints the same inventory on macOS and Linux.
- Added **Copy to…** for instructions, subagents, commands and rules. It converts the format for the destination tool, names the fields it can't carry over, and refuses to write if the destination changed after the review. Replaced files are kept in the vault.
- Added a Home page: a short welcome before you open a folder, then the open folder, every part of Harnexit with live counts, the version, an update check against GitHub releases (Settings can turn it off), and documentation and release-note links.
- New app icon, Harnexit Index, with its SVG source in `macos/Icon`, and a Harnexit wordmark.
- Text in the main window and in reviews can be selected and copied with ⌘C. The sidebar takes the app's mint or teal over the system material, the window opens large enough to show Home without scrolling, and empty screens are centred.
- Added an About group to the sidebar: Documentation, Release notes and Contribute open in the browser, and Team Harnexit introduces the people behind the app. The open folder now shows under the window title on every page.
- Settings now has Appearance, Sidebar and Updates tabs. Sidebar moves tabs up or down, between the Workspace and Context groups, and hides the ones you don't use.
- Renamed Profiles to **Projects**. Existing libraries and backups keep their groups.
- Added Trash. Removing a library entry now moves it to Trash with its history, projects and installation records, with Undo in the status bar. Delete permanently and Empty Trash free the space.
- Pruning now lists how many revisions it deletes, from which dates, and offers a backup first. Clean-up skips damaged unused revisions and leftover stages instead of reporting a failed change.
- Added **Test connection** for MCP servers in the app and `harnexit mcp test <https-url>` in the CLI. It sends `initialize`, lists tools, ends the session and reports sign-in or older-transport answers. `harnexit app` opens the Harnexit window. `--help` now lists every command.
- Added Settings for text size, bold text, appearance, control size, row spacing, monospaced paths, date style and the editor font, with View menu text-size shortcuts.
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
