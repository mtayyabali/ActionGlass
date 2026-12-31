import Foundation

public struct RunProgress: Sendable, Equatable {
    public enum Basis: Sendable, Equatable { case history(samples: Int), steps, unknown }

    /// 0...1, nil when there is nothing to base an estimate on.
    public var fraction: Double?
    public var basis: Basis
    public var remaining: TimeInterval?
    /// Running longer than this workflow usually takes.
    public var isOverdue: Bool
    public var stepsDone: Int
    public var stepsTotal: Int

    /// Recent durations of the same workflow give the best estimate, because GitHub only lists
    /// jobs once they can start: step counts alone overstate multi-job runs. Steps are the fallback.
    public static func estimate(run: WorkflowRun, jobs: [Job], history: [WorkflowRun], now: Date) -> RunProgress {
        let steps = jobs.flatMap { $0.steps ?? [] }
        let done = steps.count { !$0.phase.isActive }
        var result = RunProgress(fraction: nil, basis: .unknown, remaining: nil, isOverdue: false,
                                 stepsDone: done, stepsTotal: steps.count)
        guard run.phase == .running else { return result }

        let samples = history
            .filter { $0.workflowId == run.workflowId && $0.id != run.id && $0.phase == .success && ($0.runAttempt ?? 1) == 1 }
            .sorted { $0.startedAt > $1.startedAt }
            .prefix(5)
            .map { $0.duration(at: now) }
            .filter { $0 > 0 }
            .sorted()

        if !samples.isEmpty {
            let mid = samples.count / 2
            let typical = samples.count.isMultiple(of: 2) ? (samples[mid - 1] + samples[mid]) / 2 : samples[mid]
            let elapsed = run.duration(at: now)
            result.basis = .history(samples: samples.count)
            result.isOverdue = elapsed > typical
            result.fraction = min(elapsed / typical, 0.97)
            result.remaining = result.isOverdue ? nil : typical - elapsed
        } else if !steps.isEmpty {
            result.basis = .steps
            result.fraction = min(Double(done) / Double(steps.count), 0.97)
        }
        return result
    }
}

public enum Overview {
    /// Failures finished after `since` that no later success of the same workflow and branch has fixed.
    public static func unresolvedFailures(in runs: [WorkflowRun], since: Date) -> [WorkflowRun] {
        runs.filter { failed in
            failed.phase == .failure && failed.updatedAt > since && !runs.contains {
                $0.phase == .success && $0.repo == failed.repo && $0.workflowId == failed.workflowId
                    && $0.headBranch == failed.headBranch && $0.startedAt > failed.startedAt
            }
        }
    }

    public static func latestFinished(in runs: [WorkflowRun]) -> WorkflowRun? {
        runs.filter { $0.phase == .success || $0.phase == .failure }.max { $0.updatedAt < $1.updatedAt }
    }
}

public enum Format {
    public static func duration(_ interval: TimeInterval) -> String {
        let s = Int(max(0, interval))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(pad(s % 60))s" }
        if s < 86400 { return "\(s / 3600)h \(pad(s % 3600 / 60))m" }
        return "\(s / 86400)d \(s % 86400 / 3600)h"
    }

    private static func pad(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
}
