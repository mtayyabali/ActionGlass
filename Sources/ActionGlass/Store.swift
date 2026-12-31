import ActionGlassCore
import Foundation
import Observation

@Observable
final class Store {
    let settings: Settings
    private(set) var login: String?
    private(set) var repos: [Repo] = []
    private(set) var runsByRepo: [String: [WorkflowRun]] = [:]
    private(set) var jobs: [String: [Job]] = [:]
    private(set) var jobErrors: [String: String] = [:]
    private(set) var error: String?
    private(set) var actionError: String?
    private(set) var lastUpdate: Date?
    private(set) var isRefreshing = false
    private(set) var remaining: Int?
    private(set) var lastViewed: Date

    @ObservationIgnored var onEvent: ((WorkflowRun, RunPhase) -> Void)?
    @ObservationIgnored private let client: GitHubClient
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var nap: Task<Void, Never>?
    @ObservationIgnored private var kicked = false
    @ObservationIgnored private var lastSweep = Date.distantPast
    @ObservationIgnored private var lastRepoList = Date.distantPast
    @ObservationIgnored private var liveRepos: Set<String> = []
    @ObservationIgnored private var generation = 0

    init(settings: Settings) {
        self.settings = settings
        client = GitHubClient(tokenProvider: Auth.provider(for: settings.prefs.authMode))
        lastViewed = UserDefaults.standard.object(forKey: "lastViewed") as? Date ?? Date()
        loadSnapshot()
    }

    // MARK: Derived lists

    var watched: [String] {
        let p = settings.prefs
        switch p.repoMode {
        case .selected: return p.pickedRepos.sorted()
        case .automatic:
            return repos.filter { $0.archived != true && !p.hiddenRepos.contains($0.fullName) }
                .prefix(p.automaticCount).map(\.fullName)
        }
    }

    var runs: [WorkflowRun] {
        let p = settings.prefs
        let cutoff = Date().addingTimeInterval(-Double(p.historyDays) * 86400)
        return watched.flatMap { runsByRepo[$0] ?? [] }
            .filter { $0.phase.isActive || $0.updatedAt > cutoff }
            .filter { !p.onlyMine || login == nil || $0.actor?.login == login }
            .sorted { $0.startedAt > $1.startedAt }
    }

    func jobs(for run: WorkflowRun) -> [Job] { jobs[run.attemptKey] ?? [] }

    func progress(of run: WorkflowRun, at now: Date) -> RunProgress {
        .estimate(run: run, jobs: jobs(for: run), history: runsByRepo[run.repo] ?? [], now: now)
    }

    // MARK: Lifecycle

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.tick()
                if self.kicked { self.kicked = false; continue }
                let hasActive = self.runs.contains { $0.phase.isActive }
                let wait = hasActive ? self.settings.prefs.activeInterval : self.settings.prefs.idleInterval
                let nap = Task { _ = try? await Task.sleep(for: .seconds(wait)) }
                self.nap = nap
                await nap.value
                self.kicked = false
            }
        }
    }

    /// Checks every repository now instead of at the next interval.
    func refresh(repoList: Bool = false) {
        lastSweep = .distantPast
        if repoList { lastRepoList = .distantPast }
        kicked = true
        nap?.cancel()
    }

    func markViewed() {
        lastViewed = Date()
        UserDefaults.standard.set(lastViewed, forKey: "lastViewed")
    }

    func reconnect() {
        generation += 1
        login = nil
        repos = []
        runsByRepo = [:]
        jobs = [:]
        liveRepos = []
        error = nil
        lastUpdate = nil
        let provider = Auth.provider(for: settings.prefs.authMode)
        Task {
            await client.reset(tokenProvider: provider)
            refresh(repoList: true)
        }
    }

    // MARK: Polling

    private func tick() async {
        let turn = generation
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            if login == nil {
                let account = try await client.account()
                guard turn == generation else { return }
                login = account.login
            }
            if Date().timeIntervalSince(lastRepoList) > 120 {
                let list = try await client.repos()
                guard turn == generation else { return }
                repos = list
                lastRepoList = Date()
            }
        } catch {
            // Keep whatever is already on screen; only say that it is stale.
            if turn == generation { self.error = error.localizedDescription }
            return
        }

        // Every repository on the idle interval, and only the busy ones in between.
        let fullSweep = Date().timeIntervalSince(lastSweep) >= settings.prefs.idleInterval - 1
        let names = fullSweep ? watched : watched.filter { runsByRepo[$0]?.contains { $0.phase.isActive } == true }
        if fullSweep { lastSweep = Date() }

        let client = client
        var failure: String?
        await withTaskGroup(of: RepoFetch.self) { group in
            // Six requests at a time: each finished one starts the next.
            for name in names.prefix(6) { group.addTask { await RepoFetch.load(name, with: client) } }
            var started = min(6, names.count)
            while let fetch = await group.next() {
                if turn == generation {
                    if let runs = fetch.runs { apply(runs, to: fetch.repo) }
                    if let message = fetch.failure { failure = message }
                }
                if started < names.count {
                    let name = names[started]
                    started += 1
                    group.addTask { await RepoFetch.load(name, with: client) }
                }
            }
        }
        guard turn == generation else { return }

        let current = runs
        let failed = current.filter { $0.phase == .failure }.prefix(10).filter { jobs[$0.attemptKey] == nil }
        for run in current.filter(\.phase.isActive) + failed { await loadJobs(run) }
        guard turn == generation else { return }

        remaining = await client.remaining
        error = failure
        if failure == nil { lastUpdate = Date() }
        pruneJobs()
        saveSnapshot()
    }

    private func apply(_ fresh: [WorkflowRun], to repo: String) {
        let old = Dictionary((runsByRepo[repo] ?? []).map { ($0.attemptKey, $0.phase) }, uniquingKeysWith: { a, _ in a })
        // The first live load after launch is the baseline: old results must not notify.
        if liveRepos.contains(repo) {
            for run in fresh where settings.prefs.onlyMine == false || run.actor?.login == login {
                let before = old[run.attemptKey]
                guard before != run.phase, !(before == nil && old.isEmpty == false && isOlder(run, than: repo)) else { continue }
                if run.phase == .running || !run.phase.isActive { onEvent?(run, run.phase) }
                if !run.phase.isActive { jobs[run.attemptKey] = nil } // reload the final step results
            }
        }
        liveRepos.insert(repo)
        if runsByRepo[repo] != fresh { runsByRepo[repo] = fresh }
    }

    /// Deleting runs on GitHub pulls older ones into the page; those are not news.
    private func isOlder(_ run: WorkflowRun, than repo: String) -> Bool {
        guard let newest = runsByRepo[repo]?.map(\.startedAt).max() else { return false }
        return run.startedAt < newest && !run.phase.isActive && run.updatedAt < lastSweep.addingTimeInterval(-300)
    }

    func loadJobs(_ run: WorkflowRun) async {
        let turn = generation
        do {
            let list = try await client.jobs(repo: run.repo, run: run.id)
            guard turn == generation else { return }
            if jobs[run.attemptKey] != list { jobs[run.attemptKey] = list }
            jobErrors[run.attemptKey] = nil
        } catch {
            if turn == generation { jobErrors[run.attemptKey] = error.localizedDescription }
        }
    }

    private func pruneJobs() {
        guard jobs.count > 200 else { return }
        let keep = Set(runsByRepo.values.joined().map(\.attemptKey))
        jobs = jobs.filter { keep.contains($0.key) }
    }

    func perform(_ action: GitHubClient.RunAction, on run: WorkflowRun) {
        Task {
            do {
                try await client.perform(action, repo: run.repo, run: run.id)
                actionError = nil
                try? await Task.sleep(for: .seconds(1.5)) // GitHub needs a moment before the list shows it
                refresh()
            } catch { actionError = error.localizedDescription }
        }
    }

    func dismissActionError() { actionError = nil }

    // MARK: Snapshot, so the list is there the moment the app launches

    private struct Snapshot: Codable {
        var repos: [Repo]
        var runs: [[WorkflowRun]]
        var savedAt: Date
    }

    private static let snapshotURL = URL.cachesDirectory.appending(path: "com.mtayyabali.ActionGlass/snapshot.json")

    private func loadSnapshot() {
        guard let data = try? Data(contentsOf: Self.snapshotURL),
              let saved = try? GitHubJSON.decoder().decode(Snapshot.self, from: data) else { return }
        repos = saved.repos
        for runs in saved.runs { if let repo = runs.first?.repo { runsByRepo[repo] = runs } }
        lastUpdate = saved.savedAt
    }

    private func saveSnapshot() {
        let snapshot = Snapshot(repos: repos, runs: Array(runsByRepo.values), savedAt: Date())
        guard let data = try? GitHubJSON.encoder().encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: Self.snapshotURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.snapshotURL, options: .atomic)
    }
}

private nonisolated struct RepoFetch: Sendable {
    var repo: String
    var runs: [WorkflowRun]?
    var failure: String?

    static func load(_ repo: String, with client: GitHubClient) async -> RepoFetch {
        do { return RepoFetch(repo: repo, runs: try await client.runs(repo: repo)) }
        catch { return RepoFetch(repo: repo, failure: error.localizedDescription) }
    }
}
