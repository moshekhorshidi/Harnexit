# Changelog

## Unreleased

- Filter Health findings by category and file path, select all eligible repair files and preview or export reports for all findings, matches or selected files. Large scans no longer require groups of 25.

## 0.7.7

- Contributors can run `./scripts/quick-check` locally or `./scripts/push-check` to push a committed branch and follow its GitHub result. App pull requests reuse the Swift test build for Finder and CLI checks.
- This optional maintenance release includes the skill renaming and update preferences from 0.7.6. No workspace migration is required.

## 0.7.6

- Only critical fixes prompt you at launch. Check for Updates still shows optional releases. You can keep working without running Homebrew.
- Use Rename skill or edit the YAML name to move tracked folders and update their headers together. Projects and revision history stay with the skill. Restore a version to recover its previous name. Conflicts and local edits stop the rename.

## 0.7.5

- Security: Git Sync shows a new file as plain text. A file that starts like a Git patch can no longer hide its first lines from review. Harnexit does not follow links, and says when it shows only the first 256 KB.
- Security: Git Sync uses Git file modes to flag executable files, symbolic links and submodules, including replacements split across two patch headers. Git previews reject output above 4 MiB.
- Security: the CLI and connection tests replace control and invisible characters in names and server messages, so they cannot control your terminal. File previews show these characters too.
- Open a library after an interrupted sync, even if its skills folder was deleted afterwards.

## 0.7.4

- Give the Add button space inside the toolbar so its border stays separate from the toolbar outline. The sidebar, Home layout and window size are unchanged.
- Reduce duplicate GitHub Actions runs and share a macOS 26 runner for Homebrew and Swift compatibility checks.

## 0.7.3

- Use **Add** in the toolbar to create skills, instructions, rules, commands, subagents and MCP servers. Review skills and context files from a folder or public GitHub repository. Adding a skill to the library and installing it into a harness are separate steps.
- Security: Git Sync and repair reviews no longer drop text after a lone carriage return, U+2028 or similar separator, or after a combining character at the start of a line. Control, bidirectional and invisible characters appear as `⟨U+202E⟩`.
- Security: Git Sync stops for repository settings that start Git LFS transfer programs, LFS extensions, configured hooks or trailer commands.
- Restore OpenCode servers and home folder servers that 0.7.1 moved to Trash. The MCP screen lists home folder configuration files it does not manage.
- Say when a change only affects line endings. Editing or duplicating a subagent keeps Windows line endings.
- Recover interrupted syncs using the recorded staging folder and saved revision. Leave unrelated hidden folders untouched. A failed backup leaves no hidden folder.
- Accept unquoted Cursor globs such as `*.ts`. Report repeated TOML keys and tables, invalid numeric syntax and malformed escapes. Limit dotted names to 64 levels. Count a Codex server with an `env` table once.
- Keep MCP connection results across refreshes. Include the LibYAML license in the app.

## 0.7.2

- Bound TOML nesting and YAML header processing to protect startup and workspace scans. YAML aliases require manual editing.
- Preserve OpenCode permission order during MCP edits. Keep the selected server across refreshes and bind Trash confirmation to the original file, workspace and server.
- Ignore Claude chat transcript writes. Keep dismissed Health findings and eligible repair selections across refreshes.
- Show long lines in change previews, handle Windows line endings, and keep duplicated subagents in their original subfolders.
- Recognize the actual home folder independently of Claude project data. Limit automatic home MCP setup and sync to Codex and Cursor.
- Give the Microsoft Learn example a visible button in the MCP footer.

## 0.7.1

- Distinguish same-named MCP servers by file and show the configuration actions beside each other. The Microsoft Learn example now sits in the footer.
- Read OpenCode servers under either `mcp` or `mcp.servers` and preserve the existing layout when editing or syncing.
- Move supported MCP entries to workspace Trash. Restore checks the backup and stops if a newer edit would be overwritten. Configuration backups remain separate from Trash.

## 0.7.0

- Sync an HTTPS MCP server to multiple tools in the same workspace. Preview each generated entry and review address conflicts before applying.
- Shared configuration files appear once. Existing files are backed up, and Undo sync checks for later edits before restoring files.

## 0.6.0

- Use `brew harnexit install` to add Harnexit to Finder and `brew harnexit uninstall` to remove it. Building a Git clone now installs an independent copy when Applications has no Harnexit app.

- Homebrew revision 1 simplifies two MCP server prompts that caused Swift 6.3.3 to time out during compilation. Existing workspaces need no migration.

- Workspace Health replaces Doctor in the sidebar as Health. Home and the toolbar share a background scan. Compare skill copies and instruction overrides side by side.
- AI Repair Workspace exports Markdown and JSON reports, prepares selected text copies and checks proposed edits. Review each diff, back up and apply a file, or undo it during the session.
- Run `harnexit health .` or `harnexit doctor .` on macOS. Add `--check` for CI exit codes.
- Documentation opens the live site. Help includes an offline guide. Wide windows now use the available space.

## 0.5.2

- Open a workspace, run Doctor or search a folder directly from the welcome screen.
- Press ⌘K and use the arrow keys to navigate commands, with or without a search. Return opens the highlighted result.
- View the developer profile and GitHub avatar offline in Team Harnexit.

## 0.5.1

- Open Documentation from the sidebar, Help, About or ⌘K. If GitHub Pages is unavailable, the full guide opens from the app.

## 0.5.0

- Cancel a pull, push, share or clone from the status bar or Activity while it downloads or uploads. A cancelled share keeps its commit for a later push, and a cancelled clone removes its partial folder.
- Context lists `AGENTS.md`, `AGENTS.override.md`, `CLAUDE.md` and `GEMINI.md` files in a project's subfolders, and refreshes when they change.
- Workspace Doctor lists Claude Code and Codex settings managed by your organization, read only and without their values, and flags instructions such as "never push" when it finds no matching permission rule mentioning the action.
- Git Sync says when a repository uses Git LFS or Git hooks, before you share.
- Reopening the last workspace moved to Settings ▸ General.

## 0.4.0

- Try a temporary demo, use ⌘K to navigate and opt into reopening the previous folder without Git Sync.
- Review workspace findings, export counts and check library exports with Doctor.
- Use Activity to monitor operations. Drop a workspace or review a recognized installed skill before importing it.
- Added draft protection on quit, shortcut help and release highlights.

## 0.3.1

- External file changes refresh the workspace automatically. Search reuses unchanged filename groups.
- Background Git fetches can be cancelled in Git Sync and no longer occupy the library queue.
- MCP server names and new context filenames accept spaces and use hyphens between words. The MCP form previews the saved key and detects duplicates regardless of case.
- Find servers directly in MCP. Workspace and tab searches tolerate differences in case, spaces, hyphens, periods and underscores. Workspace Search caches its index, cancels stale queries and loads results in batches.
- The file editor highlights common Markdown and configuration syntax and shades unsaved line edits. Files over 256 KiB use plain editing.
- New library folders ignore their own contents in Git even when Git Sync is off. Sharing detects short password assignments and blocks Git LFS pointers.
- Raised skill discovery capacity, reduced Git review work, shortened the fetch deadline and increased the MCP tool list response limit to 4 MiB.


- Added a repository trust prompt and **Open without Git Sync**. The workspace stays available if Git cannot connect. Git Sync names unsafe local or worktree settings and disables hooks and file monitors.
- Added checks for likely credentials in selected files and outgoing history, with file and line diagnostics. Batched inspection supports larger histories, recognized image formats and text up to 32 MiB per object.
- Replaced background Git pipe readers with private temporary streams to avoid stalls under load.
- Added workspace search, guided specialist creation, editable templates and an offline guide.
- Added Compact and Wide editors for library skills, context files, team files and projects. Editors keep drafts open on errors and ask before discarding changes.
- Added library search and creation of instructions, rules, commands and subagents. Context saves now detect byte-level conflicts and retain separate backups for rapid edits.
- Added **Harnexit Git Sync**, for agent context kept in a team's Git repository. Open a clone, or clone one from an https:// or SSH address into `~/Developer`, and switch between team repositories from the toolbar. It lists every agent file with its state (changed here, new, shared, personal), shows the agent files the team changed since your last pull, and shows each change as a diff. **Share with team…** commits only the files you choose, on a new `harnexit/` branch, pushes it with your own Git sign-in and opens the pull request page on GitHub, GitLab or Bitbucket. It warns when a change touches hooks, permissions, MCP servers or scripts. **Pull** only fast-forwards and stops without touching your edits.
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
