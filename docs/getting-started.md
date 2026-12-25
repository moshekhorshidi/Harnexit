# Get started with Harnexit

[Install with Homebrew](../README.md#install-on-macos) and launch with `harnexit app`. The app runs locally. You can use it without connecting a repository or testing a server.

## Try a safe first change

1. Choose **Try demo workspace** on Home. This creates temporary sample files. The example server uses a reserved, nonworking address. The demo is disposable.
2. Select **Doctor**. Two folders contain a skill named `review`. Two agents reading the same physical path count as one location. A duplicate name alone does not mean a copy should be deleted.
3. Press **⇧⌘F**, type `AGENTS.md` and open the Instructions result. Edit and save a line. The editor checks whether the original changed during editing.
4. In **Harnesses**, select a skill and review the import. Importing into the library and syncing to another agent are separate decisions.
5. Click the folder in the toolbar and choose your own project. For unfamiliar repositories, choose **Open without Git Sync**.

## Understand Doctor

Doctor checks recognized instruction and configuration files and installed skill manifests. It reports likely credentials, syntax problems, possible overrides, duplicate names and missing simple local Markdown links. It does not interpret arbitrary prompts, validate every vendor schema, inspect every file in a repository or contact endpoints. Manual review can indicate a valid local transport.

The scan skips links, oversized files and unsupported content. It checks up to 20,000 paths, 2,000 links, 1 MiB per file and 64 MiB of text overall. Review incomplete checks before relying on results. **Export counts only** writes a text summary with the app version and aggregate counts. Review any screenshots separately for private information.

Use the backup menu to export a library into a private location. In **Doctor**, choose **Verify backup** and select the exported folder. Verification checks the manifest and referenced revisions without restoring them. A library export excludes Trash and does not back up the entire project.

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

Drop a folder to open it. Drop a recognized installed skill folder or its SKILL.md from the current workspace to review an import. For unsupported source folders, inspect their contents before installing them with your harness.

## Get help

Run `which -a harnexit` if an older app opens. Use `"$(brew --prefix harnexit)/bin/harnexit" app` to launch the Homebrew copy. For a failed update, quit the app and run `brew update` followed by `brew upgrade moshekhorshidi/harnexit/harnexit`.

Ask in [Discussions](https://github.com/moshekhorshidi/Harnexit/discussions) or [report a problem](https://github.com/moshekhorshidi/Harnexit/issues/new/choose). Send sensitive reports through [private reporting](https://github.com/moshekhorshidi/Harnexit/security/advisories/new).
