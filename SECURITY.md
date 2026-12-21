# Security

For a suspected vulnerability, contact the maintainer privately through the contact information on the repository owner's GitHub profile, or use **Report a vulnerability** in the repository Security tab if available. Include the build, macOS version, and the affected operation. Use synthetic fixtures and redact credentials, workspace paths, and skill contents from reports.

Discovery reads directory metadata. Linked entries are listed without opening their targets. Review and sync operate on bounded regular files in physical directories. Treat a skill from another developer as code: the importing app never runs bundled scripts, but the receiving harness can use them.

Library revisions and exported backups contain the selected files in plaintext. Store backups in a private destination. Signing or notarization authenticates the application publisher; it does not certify the contents of imported skills.

Context previews read files and settings sections in place. Discovery and the CLI print names, paths, counts and readers, not values; the app's preview pane shows the text of the selected file or section. Open in Editor uses the default text editor, so a script is shown, never run. Copy to writes only after review, into the open folder, and keeps the replaced text under `replaced/` in the vault.

The update check sends one request to api.github.com for the latest release. It carries no account, workspace or device information. Turn it off in Settings. MCP Test connection contacts only the address you enter.

Team repo runs your own `git` with your existing sign-in (SSH agent or credential helper). Harnexit stores no tokens, disables Git's password prompts, accepts only https:// and SSH clone addresses, and refuses addresses that contain a password. It stages only the agent files you choose, never personal files, never force-pushes, rebases or merges, and pulls only when no merge is needed. A shared hook, permission, MCP server or script runs on every teammate's machine once merged, so the share review warns about each one. Review pull requests that change them as you would code.
