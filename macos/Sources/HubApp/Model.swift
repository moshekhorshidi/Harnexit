import SwiftUI
import OSLog
import HubKit

private let log = Logger(subsystem: "io.github.moshekhorshidi.harnesshub", category: "workspace")

struct Review: Identifiable {
    let id = UUID()
    let plans: [Plan]
}
struct Editor: Identifiable {
    let id = UUID()
    let name: String
    let baseline: String
    var text: String
}
@MainActor final class Model: ObservableObject {
    @Published var home: URL?
    @Published var installations: [Installation] = []
    @Published var library: LibraryState?
    @Published var busy = false
    @Published var message = ""
    @Published var error: String?
    @Published var review: Review?
    @Published var editor: Editor?
    private let worker = DispatchQueue(label: "HarnessHub.library", qos: .userInitiated)

    func run<T>(_ operation: @escaping () throws -> T, done: @escaping (T) -> Void) {
        guard !busy else { return }
        busy = true
        worker.async {
            let result = Result { try operation() }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .success(let value): done(value)
                case .failure(let problem):
                    log.error("Operation failed: \(problem.localizedDescription)")
                    self.error = problem.localizedDescription
                }
            }
        }
    }
    func open(_ url: URL) {
        let cli = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/harness")
        guard FileManager.default.isExecutableFile(atPath: cli.path) else { error = "The packaged inventory executable is missing."; return }
        run({
            let rows = try discover(home: url, executable: cli)
            let library = try Library(home: url).state()
            return (rows, library)
        }) { rows, state in
            self.home = url
            self.installations = rows
            self.library = state
        }
    }
    func refresh() { if let home { open(home) } }
    func plan(_ names: [String], _ harness: Harness, _ deploy: Bool) {
        guard let home else { return }
        run({
            let lib = try Library(home: home)
            return try names.map { try lib.preview(name: $0, harness: harness, deploy: deploy) }
        }) { self.review = Review(plans: $0) }
    }
    func apply(_ plans: [Plan]) {
        guard let home else { return }
        review = nil
        run({
            let lib = try Library(home: home)
            for (index, plan) in plans.enumerated() {
                do { try lib.apply(plan) } catch {
                    throw NSError(domain: "HarnessHub", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(index) of \(plans.count) completed. \(error.localizedDescription)"])
                }
            }
        }) { self.message = "Applied \(plans.count) reviewed change(s)."; self.refresh() }
    }
    func edit(_ name: String) {
        guard let home else { return }
        run({ try Library(home: home).document(name: name) }) {
            self.editor = Editor(name: name, baseline: $0.0, text: $0.1)
        }
    }
    func save(_ item: Editor) {
        guard let home else { return }
        run({ try Library(home: home).edit(name: item.name, baseline: item.baseline, text: item.text) }) {
            self.editor = nil
            self.message = "Revision saved to the library."
            self.refresh()
        }
    }
    func restore(_ asset: Asset, _ digest: String) {
        guard let home else { return }
        run({ try Library(home: home).restore(name: asset.name, baseline: asset.current, to: digest) }) {
            self.message = "Library revision restored."
            self.refresh()
        }
    }
    func profile(_ name: String, _ assets: Set<UUID>) {
        guard let home else { return }
        run({ try Library(home: home).saveProfile(name, assets: Array(assets)) }) {
            self.message = "Profile saved."
            self.refresh()
        }
    }
}
