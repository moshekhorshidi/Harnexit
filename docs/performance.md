# Performance testing

Harnexit has to stay quick and safe with large workspaces: team repositories with tens of
thousands of files, thousands of skills and hundreds of MCP servers. This page explains how
to measure that, the targets, what is automated, and the latest baseline.

Work in this order: measure a baseline, optimize, then run the same profiles again on the
same Mac.

## Incremental indexing and cancellation checks

Run `HARNEXIT_STABILITY_CYCLES=100 ./scripts/test-performance --profiles large,very-large --suites Search,Interface,Memory --iterations 3` for repeated additions and deletions. The Search suite checks unchanged group reuse each cycle. The incremental metric measures updating the in-memory index from a file list. It excludes FSEvents latency, the 300 ms coalescing window, discovery and UI rendering. Use Instruments Points of Interest to correlate **External refresh**, **Build index**, **Filter index** and **Git fetch**. No paths or file contents are included in these intervals.

After `./scripts/test-macos`, run `HARNEXIT_PERF=1 swift test --package-path macos --skip-build --disable-xctest --filter cancelStalledFetch`. This uses a loopback server, checks cancellation within two seconds, checks for surviving Git processes and reads repository status again.

## Run it

```sh
scripts/test-performance --quick          # small and medium, a few minutes
scripts/test-performance                  # small to very large (50,000 files)
scripts/test-performance --profiles small,medium,large,very-large,stress --network --launch
```

| Option | Effect |
|---|---|
| `--quick` | Small and medium workspaces, 3 repetitions |
| `--profiles` | Sizes to measure: `small`, `medium`, `large`, `very-large`, `stress` |
| `--suites` | Some suites only, such as `Search,Git` |
| `--network` | Adds the stalled-network Git test, which runs about 25 seconds |
| `--launch` | Also launches the built app (`build/Harnexit.app`) in the background a few times, to measure launch time, idle CPU and memory. Windows appear briefly. |
| `--baseline` | Records the results without failing on missed targets |

What the runner does:
1. It generates synthetic workspaces once and caches them in
   `build/performance/workspaces`.
2. It builds the tests in release mode in `build/.perf-build`.
3. It runs each suite in its own process, so memory and timings don't mix, and runs memory
   once per size.
4. It writes `build/performance/<run>/report.md`, `results.jsonl`, `machine.json` and
   `test-output.log`. `build/performance/latest` points to the newest run.

It exits with status 1 when a target is missed, unless `--baseline` is given. The normal
test run (`scripts/test-macos`) builds the benchmarks but skips them: they run only when
`HARNEXIT_PERF=1` is set.

The **Performance** workflow records a quick baseline every Monday at 04:23 UTC.
It uploads the report even when a benchmark misses its target. Run it manually
for custom profiles or to enforce targets. Hosted runners vary from run to run, so
compare reports from the same kind of machine.

## Workspaces

`scripts/perf-workspace PROFILE DESTINATION` writes a deterministic workspace and a
`.perf-manifest.json` with the counts the app should find.

| Profile | Files | Skills | Context files | MCP servers |
|---|---|---|---|---|
| small | 100 | 16 | 10 | 21 |
| medium | 1,000 | 211 | 190 | 225 |
| large | 10,000 | 2,091 | 1,990 | 1,125 |
| very-large | 50,000 | 10,349 | 9,492 | 2,250 |
| stress | 100,000 | about 20,700 | about 19,000 | 2,250 |

What each workspace contains:
- **Skills (about 55% of files):** `SKILL.md` files with scripts, references and assets,
  spread over the Claude, shared `.agents`, Cursor (including nested category folders),
  GitHub, Gemini and OpenCode roots. About 8% of skill names also appear in a second root.
- **Context (about 20%):** rules, commands, subagents and memory, at most 250 files per
  folder.
- **Configuration:** instructions, settings with permissions, hooks and plugins, and MCP
  servers in all five configuration files.
- **Large files:** large and bigger workspaces add a 200 KB `SKILL.md` in about 1% of skills
  and one 3 MB `SKILL.md`.
- **Noise:** the rest is project files that discovery must skip: `node_modules` (including
  look-alike `.claude/skills` folders), `src`, `vendor`, `.venv` and `build`.

Variants:
- `--git` commits the workspace, adds a local bare origin and tracks `origin/main`.
  `--changed N` edits N agent files and adds N/10 new ones. `--incoming N` pushes N
  changes to origin without pulling them. The runner uses 20/5 (small), 100/20 (medium),
  1,000/100 (large) and 10,000/500 (very-large).
- `--corrupt` adds damage the app must survive: malformed JSON and TOML, invalid UTF-8, a
  binary rule, a 249-character file name, a decomposed accent, a newline in a name, 40 levels of
  nesting, a FIFO, two link loops and an unreadable folder.

## Targets

Each automated metric records its median and 95th percentile over repeated runs, or a single
value.

| Metric | Target | Statistic | Measured by |
|---|---|---|---|
| Cold launch to window | < 2 s | value | `measure-launch`: first launch after a build |
| Warm launch | < 1 s | p95 | `measure-launch` |
| Tab switch | < 100 ms | p95 | Interface: the page changes in the window, sidebar not included |
| File selection | < 100 ms | p95 | Interface: preview read for the largest files and a sample |
| Search typing delay | 150 ms debounce | | Manual, verify the delay in Instruments |
| Search processing, 10K files | < 100 ms | p95 | Search: every query type, and per keystroke |
| Search processing, 50K files | < 300 ms | p95 | Search |
| Initial indexing, 10K files | < 3 s | median | Discovery: open plus the search index, warm file cache |
| Initial indexing, 50K files | < 15 s | median | Discovery |
| Idle CPU | < 1% | value | Memory (model and window) and `measure-launch` (app) |
| Idle memory, small workspace | < 150 MB | value | Memory; also `measure-launch` for the empty app |
| Memory with 50K files | < 500 MB | value | Memory |
| Scrolling | 60 FPS | | Manual: Instruments |
| Main-thread stalls over 250 ms | none | max | Interface: watchdog and frame times while a workspace opens |
| Crashes and deadlocks | none | | Every suite; parallel Git reads run under a time limit |
| Data loss | none | | Library: byte-for-byte comparison after bulk work and backup and restore |

Memory measured inside the test process includes the test runner, about 3.5 MB, which the
report lists first.

## What is covered

Status legend:
- **Auto:** in the suite.
- **Manual:** steps below.
- **Gap:** needs a product change first.

| Area | Item | Status |
|---|---|---|
| Startup | Cold launch empty | Auto (`--launch`; true cold needs a restart) |
| | Cold launch with 50K files | Gap: the app doesn't reopen the last workspace. Proxy: launch plus *Initial indexing*. |
| | Reopen last workspace | Gap |
| | Offline launch | Manual. Update checks are the only launch-time network use. |
| | Unavailable folder | Auto: *Open a missing folder* |
| | Damaged configuration | Auto: *Open damaged workspace* |
| | Usable while indexing | Auto: *Frame time while indexing*, *Longest main-thread stall while opening* |
| Search | All sizes, typing and deleting, long paste, thousands of matches, no match | Auto |
| | Debounce, cancelling outdated searches | Manual, inspect the Search intervals while typing rapidly and confirm only the final query updates the list |
| | Cached index | Shared across tab switches. Refresh still causes a full rebuild. |
| | Files changing during search | Gap: no file monitoring |
| | Result opens the right page | Auto at the data level; manual in the UI |
| | Switching tabs during search, scrolling thousands of results | Manual |
| Navigation | Tab switch, file selection, 100 switches | Auto |
| | Work a page does after its first frame | Auto for the Search page: the longest main-thread stall, CPU and memory in the 5 s after it opens |
| | 60 FPS scrolling, resizing, large text | Manual |
| Skills and files | 10K skills listed | Auto: *Skills found* (capacity) |
| | 3 MB `SKILL.md` open and save | Auto |
| | Import, sync, archive, Trash and restore hundreds, backup and restore | Auto, with content checks |
| | Duplicates across roots | Auto: overlapping syncs are refused and counted |
| | Changed by another app meanwhile | Covered by unit tests (stale saves are refused) |
| | No data loss on interruption | Manual: quit during a bulk import, reopen, compare |
| Projects | Rapid switching, deep nesting, dependency folders, missing folders | Auto |
| | 100 recents | Not applicable: the list keeps the 12 most recent repositories by design |
| Git Sync | 50K tracked, 10K changed, incoming updates | Auto |
| | Outgoing secret scan, review warnings, share and push | Auto, up to 11,000 files in one commit |
| | Refused connection; stalled server (`--network`) | Auto |
| | Parallel operations (deadlocks), leftover processes | Auto |
| | Thousands of Git commands in a row | Auto: open files and memory come back, and Git still works after the largest review |
| | Authentication failure | Manual against a private remote (Git never prompts) |
| | Cancelling a Git operation | Gap: no cancel in the app |
| MCP | 100 to 1,000 servers in configuration | Auto: discovery, capacity, page render |
| | 100 to 10,000 tools, oversized, malformed, silent, cancel, 100 at once | Auto |
| | No credentials sent or shown | Auto for requests and reports; manual for logs |
| Memory and CPU | Idle, peak, growth over 100 searches, switches and refreshes, release on close | Auto |
| | Leaks | Auto (weak reference); manual in Instruments Leaks |
| | 8-hour run | Manual |
| File monitoring | External changes, bursts, branch switches, sleep and wake | Gap: Harnexit doesn't watch files. The workspace reloads on Refresh. |
| | No continuous scanning | Auto: idle CPU |
| Instrumentation | Signposts | Manual, inspect Build index and Filter index in the Search category |

## Manual checks

- In MCP, enter ` DLP   Test ` with a valid HTTPS address. Confirm the preview and saved key both read `DLP-Test`. Try adding `dlp test` again in the same configuration and verify Save is disabled. Search for `dlp_test`, then edit the address and check that the existing key is unchanged.
- Open Workspace Search, type rapidly and clear the field. Check that no previous query takes over. Use Show more destinations for a file with many servers and open an entry past the first eight. Switch tabs and check that Instruments shows only one index build until Refresh.
- Edit Markdown and JSON with light and dark appearances. Type accents and emoji, use composition, paste, undo, redo and save. Confirm only text reaches disk and that reverting an edit clears its background. Try a file over 256 KiB to check plain editing. Test VoiceOver and full keyboard access.

- **Instruments:** use Time Profiler, Allocations, Leaks, Hangs, SwiftUI and File Activity.
  Open the very-large workspace, search, switch pages and refresh. Look for hangs over
  250 ms, growing allocations and repeated file reads.
- **Scrolling:** with Core Animation FPS on, scroll the Search results for `e` (about 18,700
  groups in very-large) and the context lists.
- **Hardware:** repeat the quick and full runs on 8, 16 and 32 GB Apple Silicon Macs, and on
  the oldest and newest supported macOS. Also run:
  - on battery and in Low Power Mode;
  - under memory pressure (`memory_pressure -l warn`);
  - with Xcode, Docker and a browser open.
- **Sleep and wake:** open a large workspace, sleep the Mac for 5 minutes, wake it, then
  refresh and fetch.
- **8-hour run:** leave the very-large workspace open. Every few minutes search, refresh and
  fetch, and note the footprint with `footprint <pid>` each hour.
- **Network:** use Network Link Conditioner (100% loss, then 3G) for Fetch, Pull and the
  MCP connection test.

## Release review after the Search and editor changes

**Local preview only.** On 21 December 2026 the Apple M4 Pro test Mac (48 GB, macOS 26.6.2, battery) ran release benchmarks with synthetic workspaces. Results are specific to this machine and uncommitted working tree.

The first rerun (`20261221-201822`) included Git and MCP. It missed two Search opening targets and two query targets. Limiting visible groups alone left files with hundreds of destinations. The final version also limits the initial destinations per group and compares normalized UTF-8 keys directly. The focused Search, Interface and Discovery rerun (`20261221-203918`, three configured iterations) met 43 targets with 14 additional observations. Those results supersede the four earlier misses. Raw reports are local under `build/performance/<run>/report.md`.

| Metric | 10K | 50K | Target |
|---|---:|---:|---:|
| Search page longest main-thread stall | 41.67 ms | 38.89 ms | 250 ms |
| Cached filtering while typing, p95 excluding debounce | 3.83 ms | 20.16 ms | 100 / 300 ms |
| Tab switch, p95 | 39.92 ms | 41.33 ms | 100 ms |
| Preview read, p95 | 0.55 ms | 2.32 ms | 100 ms |
| Open plus full index, median with warm filesystem | 607 ms | 3,037 ms | 3 / 15 s |
| Skills found | 2,091/2,091 | 10,349/10,349 | 100% |

The earlier Git and MCP run measured 4.42 s for reviewing 11,000 files (baseline 155 s), 25.03 s for the stalled fetch (budget 30 s) and 38 ms p95 for listing all 10,000 tools. Git review still reads individual settings files. These measurements predate isolation of background fetches. These timings predate the final password pattern adjustment. Retest before shipping.

Key paths for follow-up include `SearchIndex.swift` (incremental index) and `WorkspaceSearch.swift` (cached results and debounce), `Inventory.swift` (root scan budget), `TeamRepo.swift` (fetch and warnings) and `CodeEditor.swift` (temporary layout attributes). The editor uses syntax heuristics and highlights added or modified lines, with position-based comparison above 2,000 combined lines. Deleted lines have no visible text to shade. Above 256 KiB the editor uses plain text.

**Release gates** include clean-Mac installation, Developer ID signing and notarization, bundle identifier and preference migration review, accessibility, editor input and scrolling checks, testing other hardware, sleep and wake, the eight-hour soak and the 100K stress profile. Confirm public repository visibility and commit email preferences before publishing. PDF, Office, archive and font sharing remain restricted when the contents cannot be inspected. LFS pointers require an LFS client. A vault ignore file does not remove files previously tracked by Git.

## Baseline

Measured on 21 December 2026 on an Apple M4 Pro with 48 GB and macOS 26.6.2, on battery
power without Low Power Mode. It used release builds of `b170ffa` with the uncommitted work on
`feature/trash-and-settings`. Git, Memory and Interface include the two Git fixes below.
Discovery, Library and MCP ran earlier the same day, without them; those suites don't run
Git. The file cache was warm. Each value is the median, or the 95th percentile (p95) where
the target uses one.

| Metric | 100 files | 1,000 | 10,000 | 50,000 | Target |
|---|---|---|---|---|---|
| Initial indexing: open and search index | 8 ms | 56 ms | 531 ms | 2.7 s | 3 s at 10K, 15 s at 50K |
| Search, slowest query, p95 | 0.4 ms | 4.9 ms | 52 ms | 248 ms | 100 ms at 10K, 300 ms at 50K |
| Search while typing, per keystroke, p95 | 0.4 ms | 5.3 ms | 55 ms | 269 ms | same |
| Tab switch, p95 | 36 ms | 42 ms | 49 ms | 47 ms | 100 ms |
| Opening Search: longest main-thread stall | 29 ms | 92 ms | 480 ms | 1.3 s | 250 ms |
| Memory added by the Search page | 2 MB | 13 MB | 51 MB | 171 MB | |
| File selection, p95 | 0.2 ms | 0.3 ms | 0.6 ms | 2.2 ms | 100 ms |
| Longest main-thread stall while opening | 90 ms | 73 ms | 85 ms | 71 ms | 250 ms |
| Memory with the workspace open, Search page listing every file | 55 MB | 77 MB | 178 MB | 320 MB | 150 MB small, 500 MB at 50K |
| Memory growth over 100 tab switches | 0.0 MB | 0.0 MB | 0.4 MB | 0.7 MB | 25 MB |
| Memory growth over 100 searches | 0.0 MB | 0.2 MB | 2.4 MB | 8.7 MB | 25 MB |
| Idle CPU with the workspace open | 0.03% | 0.03% | 0.03% | 0.01% | 1% |
| Skills found | 100% | 100% | 100% | 99.45% | all |
| Read Git state | 126 ms | 138 ms | 291 ms | 1.1 s | |
| Share review warnings | 0.30 s | 1.4 s | 15 s | 155 s | |
| Share with the team: commit, secret scan and push | 0.45 s | 0.63 s | 4.1 s | 30 s | |

Other results:
- **Launch:** the first launch after a build reaches its window in 465 ms, and warm launches
  in 344 ms (p95 352 ms). With the empty window open the app uses 38 MB and 0.1% CPU.
- **Library**, in the 10,000-file workspace with 300 skills:
  - per skill: import 4 ms, sync to Codex 107 ms, archive 3.6 ms, move to Trash 4.4 ms and
    restore 4.6 ms;
  - a 3 MB `SKILL.md` opens in 2.9 ms and saves in 8.4 ms;
  - a backup takes 177 ms and its restore 205 ms;
  - no skill was changed or lost.
- **MCP:** a server with 5,000 tools answers in 15 ms, and 100 connection tests at once take
  27 ms. A server with 10,000 tools sends more than the 1 MB reply limit, so it shows as
  connected with no tools.
- **Git:** a fetch from a local origin takes 34–37 ms at every size, so in real use the
  network decides. The secret scan of changed files takes 2.9 s for 11,000 files. 80 Git
  reads at once on GCD threads and Swift tasks finish with none failing, and no Git process
  is left running after timeouts. A refused connection fails in 33 ms. A server that never
  answers holds Git Sync for the full 90-second timeout.

## Baseline findings and current status

Priorities follow the checklist: P0 means long work on the main thread, freezes, crashes,
data loss or outdated work that isn't cancelled.

| Priority | Baseline finding | Current status |
|---|---|---|
| P0 | Sharing more than about 4,000 files at once crashed the app. `share` passed every path as an argument, and Foundation raises an exception Swift can't catch past 4,096 arguments. | Fixed: the paths go to Git on standard input, and the Git runner refuses long argument lists with an error instead of crashing. `GitProcessTests` shares 4,200 files. |
| P0 | Every Git command left its two output files open and its finished `Process` in memory. In a repository that's four files per command, because each one also runs a configuration check. An app opened from Finder may have 256 files open, and a Team repo status read runs about ten commands. So around the sixth refresh, Git Sync, and then every file operation in the app, would fail until a restart. | Fixed: `Git.swift` closes the files and waits with a termination handler. `GitProcessTests` guards it. |
| P0 | Opening the Search page builds the index and lists every file on the main thread before anything is typed. The app freezes for 480 ms at 10,000 files and 1.3 s at 50,000, and the page adds 171 MB. | Background indexing with the first 50 groups and up to eight destinations per group visible initially. Both lists expand on demand. |
| P0 | Search filters in the view body on the main thread, on every keystroke, and never cancels an outdated search. At 50,000 files a single-letter query blocks typing for about 250 ms per keystroke. | Background filtering with cancellation checks and a final check before publishing results. |
| P1 | There is no debounce, so every keystroke starts a full search. | Implemented a 150 ms debounce for nonempty input. Clearing the field restores the cached groups immediately. |
| P1 | The search index is rebuilt on the main actor after every refresh: 142 ms at 50,000 files. | One shared index build per workspace version. Search reuses the sorted choices and normalized keys of unchanged filename groups. |
| P1 | Skill discovery stops after 4,096 entries in one folder (`Inventory.swift`), so 57 of 10,349 skills are missing at 50,000 files. The app says "Inventory entry limit reached". | Removed the per-folder limit. The overall budget remains 8,192 directory entries per root. |
| P1 | The share review starts Git once per file (`git show HEAD:path`): 15 s for 1,100 files and 155 s for 11,000. | Only configuration files need a committed copy for comparison. Configuration-heavy shares could still benefit from batching. |
| P1 | Git Sync and library work share one serial queue, so a stalled fetch blocks other work until its 90-second timeout. | The fetch deadline is now 25 seconds. Fetch runs on a separate queue with a Cancel fetch action. |
| P1 | There are no `OSSignposter` intervals, so Instruments can't show where time goes in the app. | Instruments intervals cover indexing, filtering, external refresh and Git fetch. |
| P2 | Each sync preview runs a full skill discovery, about 107 ms per skill at 10,000 files. | Open: reuse the inventory that's already loaded. |
| P2 | Each Git command first runs a separate configuration check, which doubles the number of Git processes. | Open: check once per operation. |
| P2 | A server with more tools than fit in 1 MB shows as connected with no tools, without saying why. | Tool responses have a separate 4 MiB limit. An unavailable list is reported explicitly. |
| P2 | Cancelling an MCP connection test reports "didn't finish answering within 10 seconds". | Cancellation now has its own message. |
| P2 | Any failure to start Git is reported as "Install Apple's Command Line Tools", which hid the leak above. | Launch failures now preserve the underlying error. |
| P2 | Harnexit doesn't watch files, so changes made in other apps show only after Refresh. | FSEvents coalesces relevant changes. Manual Refresh remains available. |
| P2 | Harnexit doesn't reopen the last workspace at launch. | Open |

## Adding a benchmark

1. Add a test to the matching suite in `macos/Tests/PerformanceTests`. Every suite is
   `.serialized` and `.enabled(if: Perf.enabled)`.
2. Time work with `sample { … }`, or for a single run `timed { … }` (`timedAsync` when the
   work is async). Record it with `Report.record(…)` and a goal from `Budgets.swift`, or
   `.info` when there is no target.
3. Add a capacity or integrity check next to new timings, so a fast result can't hide
   missing work.
4. Run `scripts/test-performance --quick --suites <Suite>`.
