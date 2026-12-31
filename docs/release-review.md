# Harnexit desktop release checks

The working tree builds a local Apple silicon candidate. Public binary distribution still requires the checks in [Distribution](distribution.md). Check the version with the packaged CLI.

## Workflow review

| Area | Primary workflow | Check before shipping |
| --- | --- | --- |
| Home and sidebar | Choose a home folder or project. Navigate by section and count. | Switch between two folders containing identically named files. Confirm selections, messages and filters belong to the current folder. |
| Health | Open a disposable project with a broken Markdown link. | Compare the counts in Home, Health and `harnexit health .`. Confirm `health --check` exits with 2. |
| AI Repair Workspace | Stage a copy, paste a correction and inspect the diff. | Verify no original changes before approval. Apply, rescan, undo and end the session. Confirm the backup remains and staged copies are gone. |
| Harnesses | Find an installed skill and review its origin before import. | Check duplicate names, linked skills and partial discovery. |
| Skill library | Search, edit a revision, then review sync separately. | Edit a skill externally during a review. Verify that the app refuses a stale write. Restore a previous revision. |
| Projects | Choose a name and skills in a dedicated editor. Review sync for one destination. | Filter the list and verify hidden selections survive. Cause a conflict midway through a batch. Check the completed count and refreshed inventory. |
| Instructions, rules, commands and subagents | Choose New, select a tool path, edit and save. Review conversions before copying. | Try an existing path, a new path and a path created externally while editing. Check the file with its target tool. |
| Hooks, plugins, memory and permissions | Inspect the relevant section before editing the enclosing file. | Check that unrelated sections survive a save. Inspect malformed configuration and inaccessible roots. |
| Scripts, assets and references | Inspect or reveal the original. Edit supported text files. | Verify that links, folders and binary files stay outside the text editor. Check executable mode after a script edit. |
| MCP | Generate a configuration, test explicitly, or edit an existing workspace file. | Test a controlled server, an authentication challenge and a timeout. Check that creating a configuration cannot overwrite a file. |
| Harnexit Git Sync | Inspect diffs, choose changes, share a branch and review upstream updates. | Use a disposable remote. Verify personal files, unrelated staged changes, failed authentication and conflicting pulls. |
| Trash and backups | Undo or restore before permanent deletion. Export a separate library backup. | Restore into a fresh workspace. Verify revision history and project membership. Trash is excluded from backups. |
| Settings, About and updates | Adjust appearance, sidebar and update preferences. Open documentation and release links. | Check keyboard navigation, VoiceOver, offline startup and the update opt-out in the installed build. |

## Limits of verification

Automated tests exercise the model and filesystem. Rendered previews cover layout in both appearances with several text sizes. They do not exercise keyboard focus, switching size mid-edit, quitting with an unsaved draft, live remote credentials or Gatekeeper on another Mac. Run the workflows above with disposable data before public distribution.

Context file validation checks supported syntax. It does not verify every tool's schema. Keep a separate backup of the workspace. Saved file copies live in the local vault and can contain sensitive settings.

Before tagging, verify that the source checkout includes the new Swift files, icon resources, test fixtures and tests. Run the [distribution checks](distribution.md#release-gates) from that checkout. On a Mac without a Homebrew installation of Harnexit, run `scripts/check-homebrew --upgrade` to install the reviewed previous formula, upgrade, uninstall and reinstall. Fetch full history and tags so the script can select the previous stable version. A local build includes untracked files that a tag would omit.

## Public launch checklist

- Review the history for private data, including author addresses, before changing repository visibility. Changing future commit metadata does not change existing commits.
- Require passing Verify jobs for the release commit. Verify public access to the README, download and release notes while signed out.
- Use site/social-preview.png for the repository preview. Suggested description is “Local macOS app and CLI for managing coding agent skills, instructions and MCP settings.” Suggested topics include macos, swiftui, developer-tools, coding-agents and mcp.
- Record the current Harnexit build with fixture data. Verify captions, title, links and the final frame before publishing.
- Follow the notarization and clean-Mac checks in [Distribution](distribution.md) before publishing a download or Homebrew cask.
