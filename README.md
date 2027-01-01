# Harnexit

[![Quick checks](https://github.com/moshekhorshidi/Harnexit/actions/workflows/quick.yml/badge.svg?branch=main)](https://github.com/moshekhorshidi/Harnexit/actions/workflows/quick.yml) · [![Verify](https://github.com/moshekhorshidi/Harnexit/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/moshekhorshidi/Harnexit/actions/workflows/test.yml) · [MIT license](LICENSE) · macOS 14+

Harnexit is a native macOS app and CLI for managing the skills, instructions and MCP settings your coding agents read. Find duplicate skills and broken links, compare instructions across tools, and review changes before they reach your project.

[Documentation](https://moshekhorshidi.github.io/Harnexit/) · [Workspace Health](https://moshekhorshidi.github.io/Harnexit/#doctor) · [Contributing](CONTRIBUTING.md)

![Home with Workspace Health and the tools found in a sample project](site/workspace.png)

## Install on macOS

Use [Homebrew](https://brew.sh/) to build the Mac app and CLI together. The current installer compiles source on your Mac. A notarized download and a Homebrew Cask are still in testing.

| Requirement | What to check |
| --- | --- |
| macOS | Sonoma 14 or later. Run `sw_vers -productVersion`. |
| Apple silicon | M1 and later use the same arm64 build. |
| Intel | Runtime validation pending. |
| Build tools | Xcode Command Line Tools with Apple Swift 6.1 or newer. Check `swift --version`. |

[Getting started](docs/getting-started.md) · [Releases](https://github.com/moshekhorshidi/Harnexit/releases) · [Roadmap](ROADMAP.md) · [Discussions](https://github.com/moshekhorshidi/Harnexit/discussions)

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

[Verify or troubleshoot your installation](docs/getting-started.md#verify-installation).

### A first look without opening your files

Choose **Try demo workspace**, then **Health**. Compare two copies of a sample skill, inspect a configuration and try an edit in the temporary folder. Press **⌘K** to jump between pages.

### Your first project

1. Click **Choose folder…** and select your project. Choose **Open without Git Sync** to explore a repository without connecting to its remote.
2. Press **⇧⌘F** and find a file such as `AGENTS.md` or `SKILL.md`. Choose a destination to see which tools use it.
3. Choose **Add → Install skill** in the toolbar to review a folder or public GitHub repository. Inspect the files, including scripts, before choosing **Add selected**. Keep the skill in your library or choose **Review installation** to sync it to a harness.
4. For skills already on your Mac in a harness, use **Skill library → Import skill**.

Choose **Skill library → Rename skill** and enter a name such as `optimal-coder`. Use up to 64 lowercase letters and digits with single hyphens between words. Saving a new YAML `name` in **Edit skill** or restoring a previous name does the same thing. Harnexit moves tracked folders in this workspace, including imported originals, and updates their `SKILL.md` names. It keeps each copy's other content intact. Sync other edits separately. A conflicting destination, untracked copy or local change stops the rename for review.

## Sync an MCP server across tools

In a project, open **MCP servers**, select an HTTPS server and choose **Sync to…**. Pick one or more destinations, review the address and file for each, then apply. Harnexit converts the entry to the destination format. You can undo the sync before closing the summary.

In your home folder, automatic setup and sync are limited to Codex and Cursor. Open a project for other tools. Harnexit preserves OpenCode permission order when updating MCP servers.

Only the name and HTTPS address travel between tools. Configure authentication separately. [See supported destinations and limits](https://moshekhorshidi.github.io/Harnexit/#mcp).

### Manage a server

Select the server under its tool name. **Edit configuration**, **Show in Finder** and **Move to Trash** sit together under **Configuration file**. Removing a server affects all tools using that file. To restore it, choose **Trash → Manage → Restore**. [Recovery details](docs/getting-started.md#restore-an-mcp-server)

## Review an AI repair

Open **Health → Export report or prepare AI repairs**. Choose **View report** to review findings without copying files. Search by skill name or path and filter by finding type. Use **Select all** or **Select all matches**, then **Create workspace** to copy eligible files to a temporary folder. Harnexit sends nothing to an AI service.

![AI Repair Workspace with search, report options and Select all for 428 eligible files](site/repairs.png)

Inspect the copies before sharing them. Use a chat without filesystem access, paste the proposed replacement, then review the diff. Approve one file at a time. Harnexit saves a backup and scans again. **Undo** is available until the session ends. [Full workflow and limits](docs/getting-started.md#review-ai-repairs)

## Use Terminal

From your project folder, list installed skills or inspect the context files your agents read.

```sh
harnexit discover .
harnexit context .
harnexit health .
harnexit --help
```

On macOS, `harnexit doctor .` is an alias for `harnexit health .`. In CI, `harnexit health --check .` returns 2 for warnings, critical findings or incomplete checks, 1 for a scan error and 0 for hints alone or no findings.

For a larger example, copy the Homebrew sample to a temporary folder and choose **workspace** in Finder.

```sh
demo="$(mktemp -d)"
cp -R "$(brew --prefix harnexit)/share/harnexit/example" "$demo/workspace"
open "$demo"
harnexit app
```

## Update or uninstall

You can keep using your installed version without running Homebrew. Starting with 0.7.6, only critical fixes trigger an update notice at launch. Choose **Harnexit → Check for Updates** to see optional releases. Harnexit never runs a Homebrew upgrade automatically.

To update, repeat the [install steps](#install-on-macos). If Homebrew still shows an older version, run `brew update` first.

To remove the Homebrew copy, quit Harnexit and run `brew uninstall moshekhorshidi/harnexit/harnexit`. If you added the optional Finder shortcut, use `brew harnexit uninstall` instead to remove it too. Then run `brew untap moshekhorshidi/harnexit`. Your projects and libraries stay in place.

## What you can manage

| Task | Where to start |
| --- | --- |
| Review AI repairs | Export findings, prepare numbered text copies and review each proposed change before applying it. [Repair workflow](docs/getting-started.md#review-ai-repairs) |
| Check workspace health | **Workspace Health** flags duplicate skills, local link problems, Codex overrides and possible credentials. Export counts or verify a library backup. |
| Find instructions, rules, hooks, subagents and settings | **Context** shows file paths, previews and the tools that read them. |
| Reuse a setup across projects | **Projects** groups skills for a reviewed sync. |
| Connect and sync an MCP server | **MCP servers** tests HTTPS endpoints and previews changes across tools. |
| Share a change with teammates | **Harnexit Git Sync** shows diffs and can push selected files to a review branch. |
| Undo a change | **Skill library** restores earlier revisions. **Trash** restores removed skills and MCP servers. |

Supported tools include Claude Code, Codex, Cursor, Antigravity, OpenCode, Pi and GitHub Copilot. See [paths and compatibility](docs/architecture.md) for discovery limits. Open **Documentation** in the app for the GitHub Pages guide. For the bundled copy, choose **Help → Offline Guide**.

## Privacy and safe use

Opening a workspace can create a local `.harnexit/` library. Revisions, replaced files and exported backups can contain private text. Backups exclude Trash. Keep these files out of Git.

Choose **Open without Git Sync** for unfamiliar folders. Trusted repositories can fetch automatically. Review scripts, hooks and credentials before sharing. Read the [security policy](SECURITY.md) for network activity, scanner limits and private reporting.

## Run from a checkout

To install an independent copy without Homebrew, use macOS 14 or later and Swift 6.1 or newer.

```sh
git clone https://github.com/moshekhorshidi/Harnexit.git
cd Harnexit
./scripts/build-macos
```

The first build copies the app to Applications. You can move the checkout afterwards. If a copy already exists, the build leaves it in place and prints the new build path. To replace a manually installed copy, quit the app, move that copy to the Trash and rebuild. To uninstall a clone build, move its Applications copy to the Trash.

For development, build the app from the current checkout and inspect the sample workspace. See [distribution](docs/distribution.md) for packaging and release checks.

```sh
HARNEXIT_SKIP_INSTALL=1 ./scripts/build-macos
open build/Harnexit.app
cli=build/Harnexit.app/Contents/Helpers/harnexit
"$cli" discover --json tests/fixtures/home
"$cli" context --json tests/fixtures/home
```

With Docker Compose, you can also try discovery on Linux or macOS. The default container runs offline with read-only sample data.

```sh
docker compose run --build --rm harnexit discover --json /inventory
```

To use your own fixtures, point `HARNEXIT_FIXTURE_HOME` at a dedicated directory of copies. Avoid mounting your entire home folder.

## Project resources

[Contributing](CONTRIBUTING.md) · [Code of conduct](CODE_OF_CONDUCT.md) · [Security](SECURITY.md) · [Performance tests](docs/performance.md) · [Changelog](CHANGELOG.md) · [License](LICENSE)

For general questions, email Moshe Khorshidi at [moshekhorshidi@gmail.com](mailto:moshekhorshidi@gmail.com). For vulnerabilities, use [private reporting](SECURITY.md).
