# Harnexit

[![Verify](https://github.com/moshekhorshidi/Harnexit/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/moshekhorshidi/Harnexit/actions/workflows/test.yml) · [MIT license](LICENSE) · macOS 14+

Find out which coding agents read a file, edit it once, and review what changes before you share it. Harnexit is a native Mac app with a companion CLI.

![Harnexit showing the workspace sidebar and agent configuration tools with sample data](docs/images/workspace.png)

## Try it from source

**Developer preview.** The current release is available as source. A notarized download and Homebrew cask are pending. Use macOS 14 or later with Git and a Swift 6.1 or newer toolchain. The first build downloads the pinned YAML dependency.

```sh
git clone https://github.com/moshekhorshidi/Harnexit.git
cd Harnexit
HARNEXIT_SKIP_INSTALL=1 ./scripts/build-macos
open build/Harnexit.app
```

To keep the app, quit it and copy `build/Harnexit.app` into Applications. See [distribution](docs/distribution.md) for signing and release checks.

## Explore a sample workspace

Try the sample files before opening a real project. Run these commands from the checkout to create a disposable copy and reveal it in Finder.

```sh
demo="$(mktemp -d)"
cp -R tests/fixtures/home "$demo/workspace"
open "$demo"
```

1. Open the **workspace** folder in Harnexit. In **Harnesses**, see which agents share a skill directory.
2. Press **⇧⌘F** and search for `SKILL.md`. If several tools use a file, choose the destination that matches your project.
3. Import a skill into **Skill library**, make an edit and save a revision. Choose **Sync to** to inspect the proposed changes before updating an installed copy.

## What you can manage

| Task | Where to start |
| --- | --- |
| Find instructions, rules, hooks, subagents and settings | **Context** shows file paths, previews and the tools that read them. |
| Reuse a setup across projects | **Projects** groups skills for a reviewed sync. |
| Connect an MCP server | **MCP** previews the configuration and can test an HTTPS endpoint without sending stored credentials. |
| Share a change with teammates | **Harnexit Git Sync** shows diffs and can push selected files to a review branch. |
| Undo a change | **Skill library** restores earlier revisions. **Trash** restores removed library entries. |

Supported tools include Claude Code, Codex, Cursor, Antigravity, OpenCode, Pi and GitHub Copilot. See [paths and compatibility](docs/architecture.md) for discovery limits. Open **Documentation** in the app for the offline guide.

## Privacy and safe use

Opening a workspace can create a local `.harnexit/` library. Revisions, replaced files and exported backups can contain private text. Backups exclude Trash. Keep these files out of Git.

Choose **Open without Git Sync** for unfamiliar folders. Trusted repositories can fetch automatically. Review scripts, hooks and credentials before sharing. Read the [security policy](SECURITY.md) for network activity, scanner limits and private reporting.

## Use the CLI

After building, inspect the sample inventory and context files without installing a global command.

```sh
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
