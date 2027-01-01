# Get started with Harnexit

Harnexit runs locally. You can use it without connecting a repository or testing a server. Check the [Mac requirements](../README.md#install-on-macos) before installing.

## Find Harnexit

Quit Harnexit, then copy this whole block into Terminal. It adds the [Harnexit repository](https://github.com/moshekhorshidi/Harnexit) to Homebrew, installs or updates the app and opens the Homebrew copy.

```sh
brew tap moshekhorshidi/harnexit https://github.com/moshekhorshidi/Harnexit.git &&
brew install --formula moshekhorshidi/harnexit/harnexit &&
"$(brew --prefix)/bin/harnexit" app
```

**“No available formula with the name harnexit”?** Use the block above even if you already have the app. Homebrew needs the repository before it can find Harnexit. A standalone app in Applications stays separate. If you only want to keep using that copy, you can skip Homebrew.

### Add a missing Finder shortcut

Optional. Run `brew harnexit install` to add a shortcut that follows upgrades. If Homebrew blocks this command, review the [tap command](https://github.com/moshekhorshidi/Harnexit/blob/main/cmd/brew-harnexit) first. If you trust it, run `brew trust --command moshekhorshidi/harnexit/harnexit` and retry.

Existing apps in Applications are preserved. If an older copy opens, use `"$(brew --prefix)/bin/harnexit" app`.

## Verify installation

Check the Homebrew copy directly. For this release the expected result is `harnexit 0.7.7`.

```sh
"$(brew --prefix)/bin/harnexit" --version
```

- **Swift missing**. Run `xcode-select --install` and check `swift --version` after installation.
- **Older version**. Run `brew update` and repeat the [setup block](#find-harnexit). Use `which -a harnexit` to check for an older command on your PATH.
- **Optional upgrades**. From 0.7.6, launch notices are reserved for critical fixes. Choose **Harnexit → Check for Updates** to see optional releases.
- **Uninstall**. Follow the [removal instructions](../README.md#update-or-uninstall). Your projects and local libraries stay in place.

## Try a safe first change

1. Choose **Try demo workspace** on Home. This creates temporary sample files. The example server uses a reserved, nonworking address. The demo is disposable.
2. Select **Health**. Two folders contain a skill named `review`. Two agents reading the same physical path count as one location. A duplicate name alone does not mean a copy should be deleted.
3. Press **⇧⌘F**, type `AGENTS.md` and open the Instructions result. Edit and save a line. The editor checks whether the original changed during editing.
4. In **Harnesses**, select a skill and review the import. Importing into the library and syncing to another agent are separate decisions.
5. Click the folder in the toolbar and choose your own project. For unfamiliar repositories, choose **Open without Git Sync**.

## Sync an MCP server

Use a project folder for project-specific configuration. In the home folder, automatic setup and sync support Codex and Cursor only. A project containing `.claude/projects` still uses project settings.

1. In a disposable project, open **MCP servers**. Select a saved HTTPS server. To try a sample, choose Microsoft Learn and save it for Claude Code.
2. Choose **Sync to…**. Select **Codex** and **Cursor**. Each row shows the file that would change. Claude Code and GitHub Copilot share one destination. Antigravity and Antigravity CLI share another.
3. Choose **Review changes…**. Inspect each proposed entry and the address it would replace. Check that the URL itself contains no secrets. **Back** changes your selection. **Cancel** writes nothing.
4. Choose **Apply changes**. The summary lists updated files and backups. **Undo sync** restores replaced files and removes newly created configurations if they still match the sync. Use it before closing the summary.
5. After choosing **Done**, reload the receiving tools if needed and configure authentication separately.

Sync is a one-time local copy. It does not start a server, transfer headers, tokens, environment variables or local commands, or push a Git commit. Review shared project files before committing them. JSON formatting may change. Custom authentication on an existing destination entry, comments, unsupported tables, case conflicts and links may require manual review. If another editor changes a file during review, reopen the dialog.

## Restore an MCP server

Select a server in **MCP servers**. Check its tool name and file path, especially if several tools use the same server name. Harnexit recognizes OpenCode entries under both `mcp` and `mcp.servers`.

1. Choose **Move to Trash** beside **Show in Finder** and confirm. This removes the selected entry for all tools that read that file. Other entries stay in place.
2. Open **Trash** in the same workspace. Choose **Manage → Restore** for the server. Only restore servers you trust, since a tool may run a configured command when it reloads.
3. If several entries were removed from the same file, restore the newest first. Harnexit checks the saved copy and stops if the current file has changed. Review the local backup manually if necessary.

Removing an item from Trash leaves separate file backups in the workspace vault. These can contain credentials. Keep them private. Exported skill libraries do not include Trash or these configuration backups.

## Understand Workspace Health

Home shows the latest local scan. Select Health below Home to see the findings in priority order. Compare duplicate skills or overrides side by side, or open an editable file. Dismiss hides an unchanged finding across scans while the workspace stays open without changing the totals.

On macOS, run `harnexit health .` (alias `harnexit doctor .`) for counts only. In CI, `harnexit health --check .` returns 2 for critical findings, warnings or incomplete checks, 1 for a scan error and 0 for hints alone or no findings.

Workspace Health checks recognized instruction and configuration files and installed skill manifests. It reports likely credentials, syntax problems, possible overrides, duplicate names and missing simple local Markdown links. It does not interpret arbitrary prompts, validate every vendor schema, inspect every file in a repository or contact endpoints. Manual review can indicate a valid local transport.

The scan skips links, oversized files and unsupported content. It checks up to 20,000 paths, 2,000 links, 1 MiB per file and 64 MiB of text overall. Review incomplete checks before relying on results. **Export counts only** writes a text summary with the app version and aggregate counts. Review any screenshots separately for private information.

Use the backup menu to export a library into a private location. In **Workspace Health**, choose **Verify backup** and select the exported folder. Verification checks the manifest and referenced revisions without restoring them. A library export excludes Trash and does not back up the entire project.

## Everyday controls

| Action | Control |
| --- | --- |
| Navigate to a page | ⌘K |
| Find a file | ⇧⌘F |
| Refresh the workspace | ⌘R |
| Save an edited document | ⌘S |
| Reopen the previous workspace without Git trust | Settings → General → Reopen the last workspace |
| Review recent operations or cancel a fetch | Activity in the toolbar |
| Get shortcut help or release highlights | Help menu |

Drop a workspace folder to open it. With a destination workspace open, drop a skill folder or its SKILL.md to review an import.

## Add to workspace (local preview)

1. Open a destination workspace. Use **Try demo workspace** for a disposable test.
2. In **Skill library**, choose **Import skill** for a skill already installed in a harness. Choose **Install skill** for a local folder or public GitHub repository. The toolbar **Add** menu also offers **New skill** and other workspace resources. Use a local checkout for a private repository.
3. For GitHub, use a repository URL such as `https://github.com/owner/repository`. The app checks out the default branch temporarily. Review the source, select items with the checkboxes and inspect files using the file picker. **Skipped** lists conflicts and unsupported items. Only use trusted sources. Credential checks can miss secrets.
4. Choose **Add selected**. Each selected item is saved separately. Check the summary for failures. Existing files and library entries are protected. Instructions, rules, commands and subagents are created at matching supported paths. MCP servers use their own connection form. Project hooks and permission settings are excluded.
5. New skills go into the library. Choose a harness and **Review installation** to see which tools will read each copy. Approve the sync to install, or choose **Done** to keep the skills in the library.

The preview accepts a skill folder, immediate child skill folders, and skills under recognized harness directories or `skills/`. It limits a review to 512 candidates and 32 MiB of accepted content. Those limits do not cap the Git download. Linked files, unsupported binary formats and Git LFS pointers can prevent import. Review bundled scripts before using a skill.

## Get help

For a failed update, quit the app and repeat the [setup block](#find-harnexit). If it still fails, share the first error, macOS version, processor and Swift version. Remove personal paths and secrets first.

Ask in [Discussions](https://github.com/moshekhorshidi/Harnexit/discussions) or [report a problem](https://github.com/moshekhorshidi/Harnexit/issues/new/choose). Send sensitive reports through [private reporting](https://github.com/moshekhorshidi/Harnexit/security/advisories/new).

## Review AI repairs

1. Open **Workspace Health → Export report or prepare AI repairs**. Choose **View report**. If you filtered or selected files, use **Show** to switch between the full scan and those results. Use **Export** for Markdown or JSON. A full report requires no file selection. Reports contain relative filenames. Use **Export counts only** for anonymous diagnostics.
2. Search by skill or path and filter by category. **Select all** includes every eligible file, even offscreen. **Select all matches** adds matches to your selection. While filtering, **Clear all** also clears hidden selections. Choose **Prepare copies** to copy selected files. Copies are limited to 256 KiB per file and 64 MiB total. Files with suspected credentials or incomplete checks are excluded. Harnexit writes numbered text copies outside your workspace. No AI is contacted.
3. Choose **Show copies in Finder** to inspect the numbered text copies, HEALTH_REPORT.md and REPAIR_INSTRUCTIONS.md. Each file’s **Show in Finder** menu reveals its original, temporary copy or available backup. Send only files you may share to a separate AI chat without filesystem tools. A temporary directory does not restrict other apps. Never grant an agent access to your original workspace for this workflow.
4. Copy a complete replacement without code fences and choose **Paste and review** for its file. Alternatively edit the numbered copy and choose **Review copy**. Read the diff carefully, especially commands, server addresses and permission changes. Format checks cannot prove these are safe.
5. Approve one file at a time. Harnexit backs up the original, saves the reviewed change and rescans. Use **Undo** during this session. Ending the session or quitting removes the copies and in-memory undo. To find saved originals later, reopen AI Repair Workspace and choose **Finder → File backups**. If another editor changed the original, review it manually before starting again.

## Contact

Email Moshe Khorshidi at [moshekhorshidi@gmail.com](mailto:moshekhorshidi@gmail.com) for help. Keep credentials and private configuration files out of email. [Report security issues privately](../SECURITY.md).
