# Security policy

## Report a vulnerability privately

Use [Report a vulnerability](https://github.com/moshekhorshidi/Harnexit/security/advisories/new) for private reports. Keep sensitive details out of public issues, discussions and pull requests.

Include the Harnexit version or commit, macOS version, affected operation, expected behavior and impact. Use minimal synthetic files for reproduction. Remove account names, paths, URLs with credentials, private prompts and real configuration values. Never send a live secret. If a credential was exposed, revoke or rotate it immediately.

## What stays on disk

- The local library, revision history, replaced files and backup exports can contain plaintext settings and instructions. Store backups privately. Trash is excluded from exports.
- New libraries use `.harnexit/`. Existing `.harnex/` or `.harness-hub/` libraries can still be opened. A local ignore file helps keep library contents out of Git. Check for already tracked files before committing.
- Discovery reports linked entries without opening their targets. Partial inventories include warnings. Check them before relying on a scan.
- A skill can include executable scripts. Inspect the complete bundle before syncing it to an agent that might run those scripts. The same applies to hooks, permissions and MCP configurations.

## Network access

| Action | What happens |
| --- | --- |
| Open Documentation | The GitHub Pages site uses Cloudflare Web Analytics for visit counts and page performance. No workspace data is sent. Help → Offline Guide opens the bundled copy without analytics. |
| Check for updates | Harnexit requests release metadata from GitHub. You can disable automatic checks in Settings. |
| Test an MCP connection | Harnexit contacts the HTTPS service to initialize a session and request its tool list. The probe does not supply stored credentials. Only test addresses you trust. |
| Enable Git Sync | Harnexit uses system Git and your configured authentication. Trusted repositories can fetch automatically. Sharing pushes a branch to the configured remote. |

## Git trust and sharing limits

Choose **Open without Git Sync** to browse an unfamiliar repository. Git Sync disables Git hooks and filesystem monitors and checks local and worktree settings for unsafe commands, Git LFS transfer programs, credential handlers and transport overrides. Reviews show invisible and text-reordering characters as code points. These controls do not sandbox Git. Verify both fetch and push destinations before sharing.

Review each diff and any earlier commits that could be pushed. Harnexit checks selected files, branch names and commit messages for likely credentials. It also checks outgoing objects beyond locally known origin references, or the reachable history for a separate push address. A pattern scan can miss a credential or flag a harmless example. Use environment references such as `${ENV_VAR}` where supported.

PNG, JPEG, GIF and WebP signatures bypass text inspection, including image metadata. Unsupported binary content, non-UTF-8 text, Git LFS pointers and objects over 32 MiB can block sharing. Use a trusted client for LFS transfers and inspect the underlying files separately.

## Repository checks

Contributors can [install the local pre-push check](CONTRIBUTING.md#check-for-secrets-before-pushing). GitHub Actions also runs Gitleaks on the checked-out files and reachable history with redacted output. These checks are separate from the app's Git Sync scanner. A passing scan cannot establish that a repository is safe to publish. Review commit metadata, screenshots, binary assets and logs separately.

## AI repair handoff

Harnexit never invokes a model or grants an agent filesystem access. Copies are ordinary private files in the Mac temporary directory, not an OS sandbox. Processes running as the same user can still read or change them. Inspect every copy before sharing. Pattern checks can miss secrets. Full reports contain relative filenames. Clipboard contents may be visible to other applications. Crashes can leave temporary folders named Harnexit-Repair-* behind. Use a chat without filesystem tools and paste suggested replacements for review. Changes to agent configuration can enable commands later, even when syntax checks pass.
