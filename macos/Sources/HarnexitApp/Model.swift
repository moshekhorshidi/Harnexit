import AppKit
import HarnexitKit
import OSLog
import SwiftUI

struct Review: Identifiable, Sendable {
  let id = UUID()
  let plans: [Plan]
  var issues: [String] = []
}
struct Editor: Identifiable, Sendable {
  let id = UUID()
  let name: String
  let baseline: String
  let text: String
}
/// A context file open for editing. `before` is the text when it was opened,
/// or nil for a new file, so a save can tell if it changed meanwhile.
struct FileEditor: Identifiable, Sendable {
  let id = UUID()
  let path: String
  let before: String?
  let text: String
  var promptOnly = false
}
@MainActor final class Model: ObservableObject {
  nonisolated static let gitSyncOffMessage = "Git Sync is off for this workspace."
  private let log = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "Harnexit", category: "Workspace")
  struct TrustRequest: Identifiable {
    let id = UUID()
    let url: URL
    let message: String
    let share: Bool
  }
  @Published var tool: WorkspaceTool?
  @Published var activity = [String]()
  @Published var dismissedFindings = Set<WorkspaceDoctor.Finding>()
  @Published var repairSession: RepairSession?
  @Published var repairReceipts = [String: RepairSession.Receipt]()
  @Published var healthReport: WorkspaceDoctor?
  @Published var healthProblem: String?
  @Published var doctorTask: Task<WorkspaceDoctor, Error>?
  @Published var currentOperation = ""
  @Published var retryFolder: URL?
  var dirtyEditor = false
  var dirtyServer = false
  var started = false
  var demo: URL?
  func record(_ event: String) {
    activity = Array(
      ([Date().formatted(date: .omitted, time: .standard) + "  " + event] + activity).prefix(5))
  }
  @Published var trustRequest: TrustRequest?
  @Published var home: URL? { didSet { if oldValue != home { dismissedFindings.removeAll() } } }
  @Published var installations: [Installation] = []
  @Published var context: ContextInventory?
  /// The tool the Context screens are filtered by, kept across kinds.
  @Published var contextTool: Harness?
  @Published var adding: AddRoute?
  @Published var newServerRequest = 0
  var startAddingServer = false
  /// Changes after every refresh, so open previews reload.
  @Published var contextVersion = 0 {
    didSet {
      doctorTask?.cancel()
      healthReport = nil
      healthProblem = nil
      searchIndex?.cancel()
      searchIndex = nil
    }
  }
  // Tabs share a single build even when navigating away before it finishes.
  var previousIndex: SearchIndex?
  private var monitor: WorkspaceMonitor?
  private var pendingRefresh: Task<Void, Never>?
  private var skillsChanged = false
  private var scanning = false
  private let network = DispatchQueue(label: "Harnexit.fetch", qos: .utility)
  private var activeFetch: GitCancellation?
  private static let timing = OSSignposter(
    subsystem: Bundle.main.bundleIdentifier ?? "Harnexit", category: "Workspace")
  var searchIndex: Task<SearchIndex, Never>?
  @Published var sharePlan: ContextShare.Plan?
  @Published var update: UpdateCheck.Status?
  @Published var checkingForUpdates = false
  @Published var library: LibraryState?
  @Published var busy = false
  /// The running pull, push, share or clone, which Cancel can stop.
  @Published var cancellable: GitCancellation?
  @Published var cancelRequested = false
  @Published var message = ""
  @Published var error: String?
  @Published var review: Review?
  @Published var editor: Editor?
  private let worker = DispatchQueue(label: "Harnexit.library", qos: .userInitiated)

  /// The skill just moved to Trash, offered as Undo in the status bar.
  @Published var undoTrash: UUID?

  /// The open folder's Git state, when it is the top of a repository.
  @Published var repo: TeamRepo.Status?
  /// Why Git couldn't read the repository or reach the team's remote.
  @Published var repoProblem: String?
  @Published var fetching = false
  @Published var sharingWithTeam = false
  @Published var cloning = false
  @Published var fileEditor: FileEditor?
  /// Why the last save from the editor failed, shown in the editor.
  @Published var fileProblem: String?
  /// Repositories opened before, most recent first.
  @Published var repos: [String] = UserDefaults.standard.stringArray(forKey: Model.reposKey) ?? []
  static let reposKey = "team.repositories"
  private var fetched: [String: Date] = [:]

  func run<T: Sendable>(
    _ operation: @escaping @Sendable () throws -> T,
    label: String = "Workspace operation",
    cancellation: GitCancellation? = nil,
    failed: (@MainActor @Sendable (String) -> Void)? = nil,
    done: @escaping @MainActor @Sendable (T) -> Void
  ) {
    guard !busy else { return }
    currentOperation = label
    busy = true
    cancellable = cancellation
    cancelRequested = false
    undoTrash = nil
    worker.async {
      let result = Result { try operation() }
      DispatchQueue.main.async {
        self.busy = false
        self.cancellable = nil
        self.cancelRequested = false
        switch result {
        case .success(let value):
          self.record(label + " completed")
          done(value)
        case .failure(let problem) where cancellation?.isCancelled == true:
          // A cancel is the user's choice, not an error. Show what is left.
          self.record(label + " cancelled")
          self.message =
            problem is CancellationError ? label + " cancelled." : problem.localizedDescription
          if self.home != nil { self.refresh(localOnly: true) }
        case .failure(let problem):
          self.record(label + " failed")
          self.log.error("Workspace operation failed")
          if let failed {
            failed(problem.localizedDescription)
          } else {
            self.error = problem.localizedDescription
          }
        }
      }
    }
  }
  func open(_ url: URL, successMessage: String = "", reviewShare: Bool = false) {
    guard !busy, url == home || allowDiscard() else { return }
    if TeamRepo.isRepository(url) && (url != home || repo == nil) {
      trustRequest = TrustRequest(url: url, message: successMessage, share: reviewShare)
      return
    }
    loadWorkspace(
      url, successMessage: successMessage, reviewShare: reviewShare,
      enableGit: repo != nil && url == home)
  }

  func openWithoutGit(_ request: TrustRequest) {
    trustRequest = nil
    loadWorkspace(
      request.url, successMessage: request.message, reviewShare: false, enableGit: false)
  }

  func trust(_ request: TrustRequest) {
    trustRequest = nil
    log.info("Git Sync approved for current workspace")
    loadWorkspace(
      request.url, successMessage: request.message, reviewShare: request.share, enableGit: true)
  }

  private func loadWorkspace(
    _ url: URL, successMessage: String, reviewShare: Bool, enableGit: Bool, localOnly: Bool = false
  ) {
    if url != home || !enableGit {
      cancelFetch()
      activeFetch = nil
      fetching = false
    }
    let recent = fetched[url.path].map { Date().timeIntervalSince($0) < 300 } ?? false
    let fetch = url != home || !recent
    retryFolder = nil
    run(
      {
        var repo: TeamRepo.Status?
        var problem: String?
        if TeamRepo.isRepository(url) {
          if enableGit {
            do {
              try TeamRepo.connect(url)
              repo = try TeamRepo.status(url)
            } catch { problem = error.localizedDescription }
          } else {
            problem = Self.gitSyncOffMessage
          }
        }
        let rows = try discover(home: url)
        let library = try Library(home: url).state()
        let context = try discoverContext(home: url, installations: rows)
        return (rows, library, context, repo, problem)
      }, label: "Workspace scan",
      failed: { problem in
        self.retryFolder = url
        self.error = problem
      },
      done: { rows, state, context, repo, problem in
        if self.home != url {
          self.previousIndex = nil
          self.pendingRefresh?.cancel()
          self.monitor = WorkspaceMonitor(url) { [weak owner = self] skills in
            Task { @MainActor in owner?.scheduleRefresh(url, skills: skills) }
          }
          if self.monitor == nil { self.log.error("File monitoring unavailable") }
          self.message = successMessage
          self.contextTool = nil
        }
        if AppInfo.isInstalledApp && self.demo != url
          && UserDefaults.standard.bool(forKey: Self.resumeKey)
        {
          UserDefaults.standard.set(url.path, forKey: Self.lastKey)
        }
        self.home = url
        self.installations = rows
        self.library = state
        self.context = context
        self.contextVersion += 1
        self.repo = repo
        self.repoProblem = problem
        if let repo {
          if reviewShare {
            if let issue = repo.shareBlocker {
              self.message = issue
            } else {
              self.sharingWithTeam = true
            }
          }
          self.remember(url)
          if fetch && !localOnly { self.fetchTeam(quiet: true) }
        }
      })
  }

  // Do not clear Undo, reopen editors, request trust or initiate network traffic.
  private func scheduleRefresh(_ url: URL, skills: Bool = true) {
    guard home == url else { return }
    skillsChanged = skillsChanged || skills
    pendingRefresh?.cancel()
    pendingRefresh = Task { [weak self] in
      do {
        repeat {
          try await Task.sleep(for: .milliseconds(300))
        } while self?.busy == true || self?.scanning == true
        guard let self, self.home == url else { return }
        self.scanChanges(url)
      } catch {}
    }
  }

  private func scanChanges(_ url: URL) {
    scanning = true
    let prior = skillsChanged ? nil : context
    let savedRows = installations
    skillsChanged = false
    let version = contextVersion
    let trusted = repo != nil
    let timing = Self.timing
    worker.async {
      let interval = timing.beginInterval("External refresh", id: timing.makeSignpostID())
      defer { timing.endInterval("External refresh", interval) }
      let result = Result {
        let rows = prior == nil ? try discover(home: url) : savedRows
        return (
          rows, try discoverContext(home: url, installations: rows, reusingFoldersFrom: prior),
          try Library(home: url).state()
        )
      }
      let status = trusted ? Result { try TeamRepo.status(url) } : nil
      DispatchQueue.main.async {
        self.scanning = false
        guard self.home == url else { return }
        guard self.contextVersion == version, !self.busy else {
          self.scheduleRefresh(url)
          return
        }
        do {
          let (rows, context, library) = try result.get()
          self.installations = rows
          self.context = context
          self.library = library
          if let status {
            do { self.repo = try status.get() } catch {
              self.repoProblem = error.localizedDescription
            }
          }
          self.contextVersion += 1
        } catch {
          self.skillsChanged = true
          self.log.error("External refresh failed")
          self.message = "Automatic refresh failed. Refresh the folder to retry."
        }
      }
    }
  }

  // MARK: Team repository

  func remember(_ url: URL) {
    let path = url.standardizedFileURL.path
    repos = [path] + repos.filter { $0 != path }.prefix(11)
    UserDefaults.standard.set(repos, forKey: Self.reposKey)
  }
  func forget(_ path: String) {
    repos.removeAll { $0 == path }
    UserDefaults.standard.set(repos, forKey: Self.reposKey)
  }
  /// Opens a folder chosen as a clone, which must be a repository's top folder.
  func openClone(_ url: URL, reviewShare: Bool = false) {
    guard TeamRepo.isRepository(url) else {
      error =
        "\(url.lastPathComponent) isn't the top folder of a Git clone. Choose the folder that holds the repository's files and its .git folder."
      return
    }
    open(url, reviewShare: reviewShare)
  }

  /// Runs a pull, push, share or clone that Cancel can stop.
  func runGit<T: Sendable>(
    _ label: String,
    _ operation: @escaping @Sendable (GitCancellation) throws -> T,
    failed: (@MainActor @Sendable (String) -> Void)? = nil,
    done: @escaping @MainActor @Sendable (T) -> Void
  ) {
    let token = GitCancellation()
    run({ try operation(token) }, label: label, cancellation: token, failed: failed, done: done)
  }
  /// Stops the running pull, push, share or clone. Local steps that follow a
  /// download, such as committing or fast-forwarding, finish first.
  func cancelOperation() {
    guard let cancellable, !cancelRequested else { return }
    cancelRequested = true
    cancellable.cancel()
  }
  func cancelFetch() {
    if activeFetch != nil { record("Git fetch cancelled") }
    activeFetch?.cancel()
  }
  func fetchTeam(quiet: Bool = false) {
    guard let home, let current = repo, current.remote != nil, !busy, !fetching else { return }
    fetching = true
    let token = GitCancellation()
    activeFetch = token
    let timing = Self.timing
    network.async {
      let interval = timing.beginInterval("Git fetch", id: timing.makeSignpostID())
      defer { timing.endInterval("Git fetch", interval) }
      let result = Result { () throws -> TeamRepo.Status in
        try TeamRepo.fetch(home, cancellation: token)
        return try TeamRepo.status(home, cancellation: token)
      }
      DispatchQueue.main.async {
        guard self.activeFetch === token else { return }
        self.activeFetch = nil
        self.fetching = false
        guard self.home == home, !token.isCancelled else { return }
        switch result {
        case .success(let status):
          let changed = self.repo?.files != status.files || self.repo?.incoming != status.incoming
          self.repo = status
          if changed { self.contextVersion += 1 }
          self.repoProblem = nil
          self.record("Git fetch completed")
          self.fetched[home.path] = Date()
          if !quiet {
            self.message =
              status.incoming.isEmpty
              ? "No team updates to agent files."
              : plural(status.incoming.count, "agent file") + " changed by the team."
          }
        case .failure(let problem):
          self.record("Git fetch failed")
          self.log.error("Git refresh failed")
          let text = "Couldn't check for team updates. " + problem.localizedDescription
          self.repoProblem = text
          if !quiet { self.error = text }
        }
      }
    }
  }
  func pullTeam() {
    guard !fetching else {
      message = "Wait for the fetch to finish or cancel it first."
      return
    }
    guard let home, let count = repo?.incoming.count else { return }
    runGit("Git pull") { token in
      try TeamRepo.pull(home, cancellation: token)
    } done: {
      self.message =
        count == 0
        ? "Pulled the team's latest commits."
        : "Pulled \(plural(count, "agent file")) from the team."
      self.refresh()
    }
  }
  func pushTeam() {
    guard !fetching else {
      message = "Wait for the fetch to finish or cancel it first."
      return
    }
    guard let home, let branch = repo?.branch else { return }
    runGit("Git push") { token in
      try TeamRepo.push(home, cancellation: token)
      return Git(root: home).remoteURL().flatMap {
        TeamRepo.pullRequestURL(remote: $0, branch: branch)
      }
    } failed: { problem in
      self.error = problem
      self.refresh()
    } done: { link in
      self.message = "Pushed \(branch)."
      if let link { NSWorkspace.shared.open(link) }
      self.refresh()
    }
  }
  func shareWithTeam(_ paths: [String], message text: String, branch: String) {
    guard !fetching else {
      message = "Wait for the fetch to finish or cancel it first."
      return
    }
    guard let home else { return }
    sharingWithTeam = false
    runGit("Git share") { token in
      try TeamRepo.share(home, paths: paths, message: text, branch: branch, cancellation: token)
    } failed: { problem in
      self.error = problem
      self.refresh()
    } done: { link in
      self.message =
        "Shared \(plural(paths.count, "file")) on \(branch). "
        + (link == nil
          ? "Open a pull request for it on your Git host."
          : "Finish the pull request in your browser.")
      if let link { NSWorkspace.shared.open(link) }
      self.refresh()
    }
  }
  func switchBranch(to branch: String) {
    guard !fetching else {
      message = "Wait for the fetch to finish or cancel it first."
      return
    }
    guard let home else { return }
    run {
      try TeamRepo.switchBranch(home, to: branch)
    } done: {
      self.message = "Switched to \(branch)."
      self.fetched[home.path] = nil
      self.refresh()
    }
  }
  func cloneRepo(_ address: String, to destination: URL) {
    cloning = false
    message = "Cloning \(destination.lastPathComponent)…"
    runGit("Git clone") { token in
      try TeamRepo.clone(address, to: destination, cancellation: token)
    } failed: { problem in
      self.message = ""
      self.error = problem
    } done: {
      self.message = ""
      self.open(
        destination,
        successMessage: "Cloned into " + (destination.path as NSString).abbreviatingWithTildeInPath
          + ".")
    }
  }

  // MARK: Editing context files

  func editFile(_ path: String, creating: Bool = false) {
    guard let home else { return }
    run {
      let text = try ContextShare.read(home: home, path: path)
      if creating && text != nil {
        throw HubError("This file already exists. Refresh and choose Edit.")
      }
      if !creating && text == nil { throw HubError("This file is missing. Refresh the workspace.") }
      return text
    } done: { text in
      self.fileProblem = nil
      self.fileEditor = FileEditor(path: path, before: text, text: text ?? "")
    }
  }
  func saveFile(_ item: FileEditor, text: String) {
    guard let home else { return }
    fileProblem = nil
    run {
      let output =
        item.promptOnly
        ? try Templates.replacingPrompt(in: item.before ?? "", path: item.path, with: text) : text
      return try ContextShare.save(home: home, path: item.path, before: item.before, text: output)
    } failed: { problem in
      self.fileProblem = problem
    } done: { kept in
      self.fileEditor = nil
      self.message =
        "Saved \(item.path)." + (kept.map { " The previous version is in \($0)." } ?? "")
      self.refresh()
    }
  }
  func checkForCriticalUpdates() {
    Task {
      let result = await UpdateCheck().check(current: AppInfo.version)
      guard !checkingForUpdates, update == nil else { return }
      update = result.launchNotice
    }
  }
  func checkForUpdates() {
    guard !checkingForUpdates else { return }
    checkingForUpdates = true
    Task {
      update = await UpdateCheck().check(current: AppInfo.version)
      checkingForUpdates = false
    }
  }
  func share(_ item: ContextItem, to target: ContextShare.Target) {
    guard let home else { return }
    run {
      try ContextShare.plan(home: home, item: item, target: target)
    } done: {
      self.sharePlan = $0
    }
  }
  func applyShare(_ plan: ContextShare.Plan) {
    guard let home else { return }
    sharePlan = nil
    run {
      try ContextShare.apply(home: home, plan: plan)
    } done: { kept in
      self.message =
        (plan.before == nil ? "Created " : "Updated ") + plan.target.path + "."
        + (kept.map { " The previous version is in " + $0 + "." } ?? "")
      self.refresh()
    }
  }
  func refresh(localOnly: Bool = false) {
    guard let home else { return }
    loadWorkspace(
      home, successMessage: "", reviewShare: false, enableGit: repo != nil, localOnly: localOnly)
  }
  func plan(
    _ names: [String], _ harness: Harness, _ deploy: Bool, source: SkillRoot? = nil,
    allowNewRoot: Bool = false
  ) {
    guard let home else { return }
    run {
      let lib = try Library(home: home)
      var plans = [Plan]()
      var issues = [String]()
      for name in names {
        do {
          plans.append(
            try lib.preview(
              name: name, harness: harness, deploy: deploy, source: source,
              allowNewRoot: allowNewRoot))
        } catch {
          if !deploy { throw error }
          issues.append(name + " · " + error.localizedDescription)
        }
      }
      return Review(plans: plans, issues: issues)
    } done: {
      self.review = $0
    }
  }
  func apply(_ plans: [Plan], confirmOverlap: Bool) {
    guard let home else { return }
    review = nil
    run {
      let lib = try Library(home: home)
      for (index, plan) in plans.enumerated() {
        do { try lib.apply(plan, confirmOverlap: confirmOverlap) } catch {
          throw NSError(
            domain: "Harnexit", code: 1,
            userInfo: [
              NSLocalizedDescriptionKey:
                "\(index) of \(plans.count) completed. \(error.localizedDescription)"
            ])
        }
      }
    } failed: { problem in
      // Earlier skills in a batch may already have been installed.
      self.error = problem
      self.refresh()
    } done: {
      self.message = "Applied \(plans.count) reviewed change(s)."
      self.refresh()
    }
  }
  func edit(_ name: String) {
    guard let home else { return }
    run {
      try Library(home: home).document(name: name)
    } done: {
      self.fileProblem = nil
      self.editor = Editor(name: name, baseline: $0.0, text: $0.1)
    }
  }
  func save(_ item: Editor, text: String) {
    guard let home else { return }
    run {
      try Library(home: home).edit(name: item.name, baseline: item.baseline, text: text)
    } failed: { problem in
      self.fileProblem = problem
    } done: { target in
      self.editor = nil
      self.message =
        target == item.name
        ? "Revision saved to the library."
        : "Renamed to " + target + ". Tracked folders renamed. Sync other edits separately."
      self.refresh()
    }
  }
  func restore(_ asset: Asset, _ digest: String) {
    guard let home else { return }
    run {
      try Library(home: home).restore(name: asset.name, baseline: asset.current, to: digest)
    } done: {
      self.message = "Library revision restored."
      self.refresh()
    }
  }
  func saveProject(
    _ name: String, _ assets: Set<UUID>, expected: [UUID]?,
    saved: @escaping @MainActor @Sendable () -> Void
  ) {
    guard let home else { return }
    run {
      try Library(home: home).saveProfile(name, assets: Array(assets), expected: expected)
    } failed: { problem in
      self.fileProblem = problem
    } done: {
      saved()
      self.message = "Project saved."
      self.refresh()
    }
  }
  func changeLibrary(
    done message: String = "Library updated.",
    _ action: @escaping @Sendable (Library) throws -> Void
  ) {
    guard let home else { return }
    run {
      try action(Library(home: home))
    } done: {
      self.message = message
      self.refresh()
    }
  }
  func moveToTrash(_ asset: Asset) {
    guard let home else { return }
    run {
      try Library(home: home).moveToTrash(asset)
    } done: {
      self.message = "Moved \(asset.name) to Trash."
      self.refresh()
      // After refresh, because starting any operation clears the Undo offer.
      self.undoTrash = asset.id
    }
  }
  func restoreFromTrash(_ id: UUID) {
    let name = library?.trash?.first { $0.id == id }?.asset.name ?? "The skill"
    changeLibrary(done: "Restored \(name) to your library.") { try $0.restoreFromTrash(id) }
  }
  func deleteFromTrash(_ item: TrashedSkill) {
    changeLibrary(done: "Deleted \(item.asset.name) permanently.") {
      try $0.deleteFromTrash(item.id)
    }
  }
  func emptyTrash(expected: [UUID], servers: [TrashedServer]) {
    changeLibrary(done: "Trash emptied.") {
      try $0.emptyTrash(expected: expected, servers: servers)
    }
  }
}
