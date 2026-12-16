# Architecture and scope

The desktop targets macOS and uses SwiftUI. A portable Swift library contains the user-scope read paths, destinations, and inventory logic. The Linux Docker CLI and macOS GUI use that same library directly. HarnexitKit performs macOS filesystem transactions. The CLI retains the earlier version 2 NUL protocol for native-root consumers; JSON includes physical paths and linked entries across readers.

The vault keeps immutable content-addressed bundles and a versioned manifest with deployment baselines. New workspaces use `.harnexit`. Harnexit opens an existing `.harness-hub` vault in place, preserving revisions, pending transactions and backups. If both directories exist, Harnexit asks the user to resolve the ambiguity before opening either vault. The macOS bundle identifier stays stable across upgrades. New transactions stage outside the live skills tree. Recovery understands earlier journals stored inside that tree and the harness records written by version 0.2.0.

The inventory describes known user directories. It counts distinct folder names and shows each physical occurrence. It does not determine a running agent's effective permissions, project overrides or version. For a write into a shared directory, the planner checks all supported readers; a second direct Claude Code or Codex copy requires acknowledgment of both paths and their overlapping readers. Ambiguous destinations and incomplete visibility checks block writes. A linked bundle is visible but cannot be written or imported through its link.

The first release focuses on local skills and reviewable changes. Existing MCP file merging, instruction-file translation and project-specific profiles need independent compatibility tests. Gateway execution, credential brokerage and code sandboxing have no implementation or release commitment.

Incomplete scans return the accessible entries and per-root warnings in the GUI and JSON. The CLI writes these warnings to stderr for text and legacy NUL output. Inventory success means the workspace could be opened. Automation that requires complete coverage should check every JSON row for an empty `issues` array.

The adapters model documented default user paths. Cursor also reads the Claude and Codex compatibility directories. [Cursor skill directories](https://cursor.com/docs/skills)

Codex reads the user `.agents/skills` directory and follows linked bundles. This app reports a link as unmanaged and never opens its target. [Codex skills](https://developers.openai.com/codex/skills/)

OpenCode reads Claude and shared user roots as well as its native directory. Gemini CLI documents the shared directory as an alias. [OpenCode discovery](https://opencode.ai/docs/skills/) · [Gemini CLI discovery](https://geminicli.com/docs/cli/skills/)

Antigravity App and CLI read both the shared user folder and the native configuration folder. The CLI also reads CLI-specific and legacy Gemini folders. The IDE has its own legacy folder and uses the native configuration folder. The inventory covers default one-level user bundles. Plugin, version-channel, project and custom manifest resolution are outside this release. [Google Antigravity skill locations](https://antigravity.google/docs/skills/)
