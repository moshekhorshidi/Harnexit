# Architecture and scope

The desktop targets macOS and uses SwiftUI. A portable Swift library contains the user-scope read paths, destinations, and inventory logic. The Linux Docker CLI and macOS GUI use that same library directly. HarnexitKit performs macOS filesystem transactions. The CLI retains the earlier version 2 NUL protocol for native-root consumers; JSON includes physical paths and linked entries across readers.

The vault keeps immutable content-addressed bundles and a versioned manifest with deployment baselines. New workspaces use `.harnexit`. Harnexit opens an existing `.harnex` or `.harness-hub` vault in place, preserving revisions, pending transactions and backups. If multiple vault directories exist, Harnexit asks the user to resolve the ambiguity before opening either vault. The macOS bundle identifier stays stable across upgrades. New transactions stage outside the live skills tree. Recovery understands earlier journals stored inside that tree and the harness records written by version 0.2.0.

The inventory describes known user directories. It counts distinct folder names and shows each physical occurrence. It does not determine a running agent's effective permissions, project overrides or version. For a write into a shared directory, the planner checks all supported readers; a second direct Claude Code or Codex copy requires acknowledgment of both paths and their overlapping readers. Ambiguous destinations and incomplete visibility checks block writes. A linked bundle is visible but cannot be written or imported through its link.

The first release focuses on local skills, context and reviewable changes. Existing MCP file merging and project-specific profiles need independent compatibility tests. Gateway execution, credential brokerage and code sandboxing have no implementation or release commitment.

Incomplete scans return the accessible entries and per-root warnings in the GUI and JSON. The CLI writes these warnings to stderr for text and legacy NUL output. Inventory success means the workspace could be opened. Automation that requires complete coverage should check every JSON row for an empty `issues` array.

The adapters model documented default user paths. Cursor also reads the Claude and Codex compatibility directories. [Cursor skill directories](https://cursor.com/docs/skills)

Codex reads the user `.agents/skills` directory and follows linked bundles. This app reports a link as unmanaged and never opens its target. [Codex skills](https://developers.openai.com/codex/skills/)

[OpenCode](https://opencode.ai/docs/skills/) uses .opencode/skills in a project and .config/opencode/skills at home. [Pi](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/skills.md) uses .pi/skills in projects and .pi/agent/skills at home. [GitHub Copilot](https://docs.github.com/en/copilot/how-tos/copilot-on-github/customize-copilot/customize-cloud-agent/add-skills) uses .github/skills in projects and .copilot/skills at home. All three also read .agents/skills. Project Copilot and OpenCode can read .claude/skills. Discovery stays within the selected workspace. A standalone copy with only a personal root and no Git metadata uses that personal root.

Antigravity App and CLI read both the shared user folder and the native configuration folder. The CLI also reads CLI-specific and legacy Gemini folders. Retired adapter identifiers remain readable for journal recovery and the original NUL protocol. The inventory covers default one-level user bundles. Plugin, version-channel, project and custom manifest resolution are outside this release. [Google Antigravity skill locations](https://antigravity.google/docs/skills/)

## Context inventory

`ContextSource.all` in the portable library lists every location Harnexit scans, and drives the scan, the CLI and the in-app help. Paths are relative to the open folder, so one table covers a home folder and a project. Discovery reads at most 16 KB of each file to label it and a section of each settings file to count entries. It lists a link without opening its target, stops after 20,000 directory entries, and reports partial results per path.

In a project, `AGENTS.md`, `AGENTS.override.md`, `CLAUDE.md` and `GEMINI.md` files in subfolders are listed too, up to six folders deep, with the readers of the matching top-level file. The search skips hidden folders, which have their own sources, and dependency or build folders such as `node_modules`, `vendor`, `build` and `target`. It stops after 2,000 folders or 50,000 entries and reports that the list is partial. A home folder is never searched this way, because the search would reach every project inside it.

Workspace Health separately lists files an administrator installed for every account on the Mac: Claude Code's `managed-settings.json`, `managed-settings.d/*.json`, `CLAUDE.md` and `managed-mcp.json` in `/Library/Application Support/ClaudeCode/`, Codex's `/etc/codex/requirements.toml` and `/etc/codex/managed_config.toml`, and configuration profiles for `com.anthropic.claudecode` and `com.openai.codex` in `/Library/Managed Preferences`. They are read only, and Workspace Health shows their setting names but never their values. Settings kept only inside an app, such as Cursor user rules, stay outside the scan.

Some readers depend on which files exist. Claude Code reads `AGENTS.md` only without a `CLAUDE.md`, and OpenCode reads `CLAUDE.md` only without an `AGENTS.md`. Codex skips `AGENTS.md` when `AGENTS.override.md` is present.

Copy to converts instructions, subagents (Markdown, or TOML for Codex), commands and rules. Rules keep their trigger: always on, file patterns, or chosen by the agent. Fields without an equivalent are left out and named in the review, including tool restrictions, which the copy doesn't inherit. The write uses an exclusive create or an atomic swap, verifies that the destination still matches the review, and keeps the replaced text under `replaced/` in the vault.

Locations come from each tool's documentation in December 2026: [Claude Code memory](https://code.claude.com/docs/en/memory), [subagents](https://code.claude.com/docs/en/sub-agents), [hooks](https://code.claude.com/docs/en/hooks), [settings](https://code.claude.com/docs/en/settings), [plugins](https://code.claude.com/docs/en/plugins-reference), [managed settings](https://code.claude.com/docs/en/managed-settings) · Cursor, whose documentation now lives at docs.grok.com: [rules](https://docs.grok.com/build/agents-window/rules), [subagents](https://docs.grok.com/build/agents-window/subagents), [hooks](https://docs.grok.com/build/agents-window/hooks), [plugins](https://docs.grok.com/build/agents-window/plugins), [run modes](https://docs.grok.com/build/agents-window/agent/security/run-modes) · Codex: [AGENTS.md](https://developers.openai.com/codex/guides/agents-md), [subagents](https://developers.openai.com/codex/subagents), [hooks](https://developers.openai.com/codex/hooks), [rules](https://developers.openai.com/codex/rules), [memories](https://developers.openai.com/codex/memories), [configuration](https://developers.openai.com/codex/config-reference), [managed configuration](https://developers.openai.com/codex/enterprise/managed-configuration) · OpenCode: [rules](https://opencode.ai/docs/rules/), [agents](https://opencode.ai/docs/agents/), [commands](https://opencode.ai/docs/commands/), [plugins](https://opencode.ai/docs/plugins/), [permissions](https://opencode.ai/docs/permissions/) · Antigravity: [discovery](https://antigravity.google/docs/customization-discovery), [rules](https://antigravity.google/docs/rules), [hooks](https://antigravity.google/docs/hooks), [subagents](https://antigravity.google/docs/subagents), [plugins](https://antigravity.google/docs/plugins), [permissions](https://antigravity.google/docs/permissions).

## Team repositories

Harnexit Git Sync runs the system `/usr/bin/git` from HarnexitKit (`Git.swift`, `TeamRepo.swift`). Arguments go straight to the process, never through a shell, with `--literal-pathspecs` so a file name is never a pattern. `GIT_TERMINAL_PROMPT=0` and `GCM_INTERACTIVE=never` stop Git from asking for anything: it signs in with the user's SSH agent or credential helper, or fails with its own message. Every command has a timeout. Harnexit stores no tokens, and a clone address that contains a password is refused.

Agent files are the locations in `ContextSource.all`, every skill root's `skills` folder, `.opencode/skills`, `.mcp.json` and `.cursor/mcp.json`. Status, diffs and incoming changes are limited to them. `CLAUDE.local.md`, `.claude/settings.local.json`, `.claude/agent-memory-local` and any `*.local.*` file are personal: shown, never staged.

- **Connect** verifies the repository root after the user grants trust. It leaves Git metadata intact. The library creates a local `.gitignore` inside its vault when one is missing, including when Git Sync is off. Existing ignore rules and tracked files require separate review.
- **Staged edits** on selected files stop sharing before branch creation. Unrelated staged files remain in the index.
- **Clone** accepts `https://`, `ssh://` and `git@host:owner/repo` addresses only, runs `git clone --` with `GIT_ALLOW_PROTOCOL=https:ssh`, and refuses a destination that exists and isn't empty. Choosing the home folder as the parent clones into `~/Developer` instead.
- **Check for updates** runs `git fetch --prune`, in the background after approval. Incoming changes are `git diff HEAD...@{u}` on the agent files.
- **Pull** runs `git pull --ff-only`. When local edits or a diverged branch would need a merge, Git refuses and nothing changes.
- **Share with team** switches to a new branch, stages and commits only the chosen agent files (`git commit --only`), checks outgoing objects for likely credentials and pushes the inspected commit by its object ID. If the commit fails, Harnexit returns to the previous branch. The pull request page is built from the remote address for GitHub, GitLab and Bitbucket. Harnexit never force-pushes, rebases, resets work or merges.

Editing writes through the same create-or-swap path as Copy to, after a format check: JSON and JSONC must parse to an object, TOML gets a structural check with line numbers, and Markdown front matter must be valid YAML.

The App Sandbox can't run `/usr/bin/git`, so Harnexit Git Sync needs a different design for a Mac App Store build.

## Workspace refresh and Git concurrency

The active workspace owns one FSEvents stream. Events for recognized sources are coalesced before a local scan. Changes outside skill roots reuse installations and previously discovered skill folders. Skill changes, lost events and manual refresh trigger full discovery. An automatic refresh preserves drafts and Undo, checks Git status only in an enabled repository and never initiates a fetch. The model discards results from a superseded workspace or version.

Search compares filename groups against the previous index. Changed groups get new sorted destinations and normalized search keys. Removed groups are dropped. Switching folders clears the cache.

Background fetch uses a separate serial queue. Cancellation interrupts Git and its dedicated process group when available. Changing workspaces cancels outstanding fetches. Pull, push, branch changes and sharing remain serialized with local writes and are unavailable during a fetch.

Pull, push, sharing and cloning can be cancelled during their network step only. Pull is a cancellable fetch followed by a local `merge --ff-only` of the upstream. Sharing commits locally, then pushes in a cancellable step, so a cancelled share keeps its commit for a later push. A remote updates its branch in one step, so a cancelled push either completed or did not happen. A cancelled clone removes the folder it created. Local steps are never interrupted, so a stopped Git process can't leave a half-written index.

Git Sync never runs repository hooks or Git LFS filters from the repository's own settings. When a repository has a `.gitattributes` entry with `filter=lfs`, a `.lfsconfig` file, an installed hook in `.git/hooks`, or a Husky, pre-commit or Lefthook configuration, the Git Sync page and the share sheet say so before anything is committed.
