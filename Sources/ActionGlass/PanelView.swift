import ActionGlassCore
import AppKit
import SwiftUI

enum PanelFilter: String, CaseIterable, Identifiable {
    case all = "All", active = "Running", completed = "Completed", failed = "Failed"
    var id: Self { self }

    func includes(_ phase: RunPhase) -> Bool {
        switch self {
        case .all: true
        case .active: phase.isActive
        case .completed: phase == .success || phase == .cancelled
        case .failed: phase == .failure
        }
    }
}

struct PanelView: View {
    let store: Store
    let settings: Settings
    let close: () -> Void
    let openSettings: () -> Void
    let onHeight: (CGFloat) -> Void

    @State private var filter = PanelFilter.all
    @State private var expanded: Set<Int> = []
    @State private var listHeight: CGFloat = 100

    private struct Group: Identifiable {
        var title: String
        var runs: [WorkflowRun]
        var id: String { title }
    }

    private func groups(_ runs: [WorkflowRun]) -> [Group] {
        let active = runs.filter(\.phase.isActive)
        let finished = Array(runs.filter { !$0.phase.isActive }.prefix(settings.prefs.maxFinished))
        if settings.prefs.grouping == .repo {
            let shown = active + finished
            var order: [String] = []
            for run in shown where !order.contains(run.repo) { order.append(run.repo) }
            return order.map { repo in Group(title: repo, runs: shown.filter { $0.repo == repo }) }
        }
        return [
            Group(title: "In progress", runs: active),
            Group(title: "Failed", runs: finished.filter { $0.phase == .failure }),
            Group(title: "Completed", runs: finished.filter { $0.phase != .failure }),
        ].filter { !$0.runs.isEmpty }
    }

    var body: some View {
        let runs = store.runs
        let shown = runs.filter { filter.includes($0.phase) }
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                header(runs)
                FilterBar(selection: $filter) { option in option == .all ? 0 : runs.count { option.includes($0.phase) } }
                banners
            }
            .padding(14)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if shown.isEmpty { empty }
                    ForEach(groups(shown)) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 6)
                            ForEach(group.runs) { run in
                                RunRow(run: run, store: store, settings: settings, isExpanded: expanded.contains(run.id),
                                       showRepo: settings.prefs.grouping == .status, close: close) {
                                    withAnimation(.snappy(duration: 0.2)) {
                                        if expanded.remove(run.id) == nil { expanded.insert(run.id) }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(listHeight, settings.prefs.panelMaxHeight - 110))
        }
        .frame(width: settings.prefs.panelWidth)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func header(_ runs: [WorkflowRun]) -> some View {
        let running = runs.count { $0.phase == .running }
        let queued = runs.count { $0.phase == .queued || $0.phase == .waiting }
        let broken = Overview.unresolvedFailures(in: runs, since: .distantPast).count
        let title = running > 0 ? "\(running) running" : queued > 0 ? "\(queued) waiting" : broken > 0 ? "\(broken) failing" : "All clear"
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.title3.weight(.semibold))
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(updated(at: context.date)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Spacer()
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button("Refresh", systemImage: "arrow.clockwise") { store.refresh(repoList: true) }
                        .keyboardShortcut("r")
                        .help("Refresh now")
                    Button("Settings", systemImage: "gearshape", action: openSettings)
                        .keyboardShortcut(",")
                        .help("Settings")
                    Button("Quit", systemImage: "power") { NSApp.terminate(nil) }
                        .keyboardShortcut("q")
                        .help("Quit ActionGlass")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
            }
        }
    }

    private func updated(at now: Date) -> String {
        guard let last = store.lastUpdate else { return store.error == nil ? "Loading…" : "Not connected" }
        let age = now.timeIntervalSince(last)
        return age < 3 ? "Updated just now" : "Updated \(Format.duration(age)) ago"
    }

    @ViewBuilder private var banners: some View {
        if let message = store.actionError {
            banner(message, icon: "exclamationmark.triangle.fill", button: "Dismiss") { store.dismissActionError() }
        }
        if let message = store.error {
            banner(message, icon: "wifi.exclamationmark", button: "Settings", action: openSettings)
        }
    }

    private func banner(_ text: String, icon: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(.orange)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(button, action: action).controlSize(.small)
        }
        .padding(10)
        .background(.orange.opacity(0.14), in: .rect(cornerRadius: 12))
    }

    private var empty: some View {
        let loading = store.lastUpdate == nil && store.error == nil
        return VStack(spacing: 6) {
            if loading { ProgressView().controlSize(.small) }
            Text(loading ? "Loading runs from GitHub" : filter == .all ? "No runs in the last \(settings.prefs.historyDays) days" : "Nothing here")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 90)
    }
}

/// The system segmented picker can lay itself out wider than the panel when a count changes.
private struct FilterBar: View {
    @Binding var selection: PanelFilter
    let count: (PanelFilter) -> Int
    @Namespace private var space

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PanelFilter.allCases) { option in
                let number = count(option), isOn = option == selection
                Button {
                    withAnimation(.snappy(duration: 0.2)) { selection = option }
                } label: {
                    Text(number > 0 ? "\(option.rawValue) \(number)" : option.rawValue)
                        .font(.callout.weight(isOn ? .semibold : .regular))
                        .monospacedDigit()
                        .fixedSize() // long labels take the room they need; the others share the rest
                        .padding(.horizontal, 10)
                        .foregroundStyle(isOn ? .white : .primary)
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .background {
                            if isOn { Capsule().fill(.tint).matchedGeometryEffect(id: "selection", in: space) }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(2)
        .background(.primary.opacity(0.1), in: .capsule)
    }
}

struct RunRow: View {
    let run: WorkflowRun
    let store: Store
    let settings: Settings
    let isExpanded: Bool
    let showRepo: Bool
    let close: () -> Void
    let toggle: () -> Void
    @State private var hovering = false

    private var prefs: Preferences { settings.prefs }
    private var color: Color { phaseColor(run.phase, prefs) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: toggle) { summary.contentShape(.rect) }
                .buttonStyle(.plain)
                .accessibilityHint(isExpanded ? "Hides the steps" : "Shows the steps")
            if isExpanded { details }
        }
        .padding(10)
        .background(.primary.opacity(hovering || isExpanded ? 0.09 : 0.05), in: .rect(cornerRadius: 14))
        .onHover { hovering = $0 }
        .contextMenu { menu }
    }

    private var summary: some View {
        TimelineView(.periodic(from: .now, by: run.phase.isActive ? 1 : 30)) { context in
            let now = context.date
            let jobs = store.jobs(for: run)
            HStack(alignment: .top, spacing: 10) {
                PhaseIcon(phase: run.phase, color: color).padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(showRepo ? run.repoShort : run.workflow).fontWeight(.semibold).lineLimit(1)
                        if showRepo { Text(run.workflow).foregroundStyle(.secondary).lineLimit(1) }
                        Spacer(minLength: 4)
                        Text(Format.duration(run.duration(at: now))).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    }
                    Text(run.title).lineLimit(isExpanded ? 4 : 1).font(.callout)
                    if run.phase == .running { live(jobs, now) }
                    if run.phase == .failure, let job = jobs.first(where: { $0.phase == .failure }) {
                        Text("Failed at \(job.name)\(job.failedStep.map { " › \($0.name)" } ?? "")")
                            .font(.caption).foregroundStyle(color).lineLimit(2)
                    }
                    Text(meta(now)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder private func live(_ jobs: [Job], _ now: Date) -> some View {
        let progress = store.progress(of: run, at: now)
        let running = jobs.filter { $0.phase == .running }
        if let job = running.first {
            HStack(spacing: 4) {
                if let step = job.currentStep {
                    Text("\(job.name) › \(step.name)").lineLimit(1)
                    Spacer(minLength: 4)
                    Text("Step \(step.position) of \(step.total)").monospacedDigit().fixedSize()
                } else {
                    Text("\(job.name) is starting").lineLimit(1)
                }
            }
            .font(.caption)
            if running.count > 1 {
                Text("and \(running.count - 1) more \(running.count == 2 ? "job" : "jobs") in parallel").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text("Waiting for a runner").font(.caption)
        }
        if let fraction = progress.fraction {
            ProgressView(value: fraction).tint(color)
            HStack {
                Text("\(Int(fraction * 100))%")
                Spacer()
                if progress.isOverdue { Text("Taking longer than usual") }
                else if let left = progress.remaining { Text("About \(Format.duration(left)) left") }
            }
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            .help(basis(progress))
        } else {
            ProgressView().progressViewStyle(.linear).tint(color)
        }
    }

    private func basis(_ progress: RunProgress) -> String {
        switch progress.basis {
        case .history(let n): "Estimated from the last \(n) successful \(n == 1 ? "run" : "runs") of this workflow"
        case .steps: "\(progress.stepsDone) of \(progress.stepsTotal) steps done"
        case .unknown: ""
        }
    }

    private func meta(_ now: Date) -> String {
        var parts: [String] = []
        if run.phase == .queued { parts.append("Queued") }
        if run.phase == .waiting { parts.append("Waiting for approval") }
        if run.phase == .cancelled { parts.append((run.conclusion ?? "cancelled").capitalized) }
        if prefs.showStartTime {
            let sameDay = Calendar.current.isDate(run.startedAt, inSameDayAs: now)
            let time = run.startedAt.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened)
            parts.append("\(time) (\(Format.duration(now.timeIntervalSince(run.startedAt))) ago)")
        }
        if prefs.showBranch, let branch = run.headBranch { parts.append(branch) }
        if prefs.showActor, let actor = run.actor?.login { parts.append(actor) }
        if prefs.showEvent, let event = run.event { parts.append(event.replacingOccurrences(of: "_", with: " ")) }
        if prefs.showCommit, let sha = run.headSha { parts.append(String(sha.prefix(7))) }
        return parts.joined(separator: " · ")
    }

    private var details: some View {
        let jobs = store.jobs(for: run)
        return VStack(alignment: .leading, spacing: 10) {
            Divider()
            if jobs.isEmpty {
                if let message = store.jobErrors[run.attemptKey] {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                }
            }
            ForEach(jobs) { JobView(job: $0, prefs: prefs) }
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    Button("Open on GitHub") { openRun() }
                    if run.phase.isActive {
                        Button("Cancel run") { store.perform(.cancel, on: run) }
                    } else {
                        if run.phase == .failure { Button("Re-run failed jobs") { store.perform(.rerunFailed, on: run) } }
                        Button("Re-run all") { store.perform(.rerun, on: run) }
                    }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
        }
        .task(id: run.attemptKey) {
            if store.jobs(for: run).isEmpty { await store.loadJobs(run) }
        }
    }

    @ViewBuilder private var menu: some View {
        Button("Open on GitHub") { openRun() }
        Button("Copy Link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(run.htmlUrl, forType: .string)
        }
        Divider()
        Button("Stop Watching \(run.repoShort)") {
            settings.prefs.hiddenRepos.insert(run.repo)
            settings.prefs.pickedRepos.remove(run.repo)
        }
    }

    private func openRun() {
        if let url = URL(string: run.htmlUrl) { NSWorkspace.shared.open(url) }
        close()
    }
}

struct JobView: View {
    let job: Job
    let prefs: Preferences

    var body: some View {
        TimelineView(.periodic(from: .now, by: job.phase.isActive ? 1 : 60)) { context in
            VStack(alignment: .leading, spacing: 3) {
                line(job.name, job.phase, job.startedAt, job.completedAt, context.date).fontWeight(.medium)
                ForEach(job.steps ?? [], id: \.number) { step in
                    line(step.name, step.phase, step.startedAt, step.completedAt, context.date)
                        .foregroundStyle(step.phase == .running || step.phase == .failure ? .primary : .secondary)
                        .padding(.leading, 14)
                }
            }
            .font(.caption)
        }
    }

    private func line(_ name: String, _ phase: RunPhase, _ start: Date?, _ end: Date?, _ now: Date) -> some View {
        HStack(spacing: 6) {
            PhaseIcon(phase: phase, color: phaseColor(phase, prefs), small: true)
            Text(name).lineLimit(1)
            Spacer(minLength: 4)
            if let start, phase != .queued, phase != .waiting {
                Text(Format.duration((end ?? now).timeIntervalSince(start))).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}

struct PhaseIcon: View {
    let phase: RunPhase
    let color: Color
    var small = false

    var body: some View {
        let name = switch phase {
        case .queued: "circle.dotted"
        case .waiting: "pause.circle"
        case .running: "arrow.triangle.2.circlepath"
        case .success: "checkmark.circle.fill"
        case .failure: "xmark.circle.fill"
        case .cancelled: "slash.circle"
        }
        Group {
            if phase == .running {
                Spinner(color: NSColor(color), size: small ? 11 : 16).frame(width: small ? 11 : 16, height: small ? 11 : 16)
            } else {
                Image(systemName: name).foregroundStyle(color).font(small ? .caption : .title3)
            }
        }
            .frame(width: small ? 14 : 22)
            .accessibilityLabel(phase.rawValue)
    }
}

func phaseColor(_ phase: RunPhase, _ prefs: Preferences) -> Color {
    switch phase {
    case .running: Color(hex: prefs.runningColor)
    case .success: Color(hex: prefs.successColor)
    case .failure: Color(hex: prefs.failureColor)
    case .queued, .waiting, .cancelled: .secondary
    }
}

/// A turning arc. Core Animation runs it outside the app; the SwiftUI symbol effect redraws the
/// whole panel on every frame, which cost about 30% CPU for as long as an action ran.
struct Spinner: NSViewRepresentable {
    let color: NSColor
    let size: CGFloat

    func makeNSView(context: Context) -> SpinnerView { SpinnerView(size: size) }
    func updateNSView(_ view: SpinnerView, context: Context) { view.arc.strokeColor = color.cgColor }
}

final class SpinnerView: NSView {
    let arc = CAShapeLayer()

    init(size: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        arc.frame = bounds
        arc.path = CGPath(ellipseIn: bounds.insetBy(dx: 1.5, dy: 1.5), transform: nil)
        arc.fillColor = nil
        arc.lineWidth = size > 12 ? 2.2 : 1.6
        arc.lineCap = .round
        arc.strokeEnd = 0.72
        layer?.addSublayer(arc)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * Double.pi
        turn.duration = 1.4
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        arc.add(turn, forKey: "turn")
    }
}
