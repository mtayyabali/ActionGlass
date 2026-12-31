import Foundation

public struct Account: Codable, Sendable, Hashable {
    public var login: String
}

public struct Repo: Codable, Sendable, Hashable, Identifiable {
    public var id: Int
    public var fullName: String
    public var `private`: Bool
    public var archived: Bool?
    public var pushedAt: Date?
}

public enum RunPhase: String, Sendable, Codable {
    case queued, waiting, running, success, failure, cancelled

    public init(status: String?, conclusion: String?) {
        switch status {
        case "completed":
            switch conclusion {
            case "success": self = .success
            case "failure", "timed_out", "startup_failure", "action_required": self = .failure
            default: self = .cancelled // cancelled, skipped, neutral, stale
            }
        case "in_progress": self = .running
        case "waiting": self = .waiting // held by an environment approval
        default: self = .queued // queued, requested, pending
        }
    }

    public var isActive: Bool { self == .queued || self == .waiting || self == .running }
}

public struct WorkflowRun: Codable, Sendable, Hashable, Identifiable {
    public struct RepoRef: Codable, Sendable, Hashable { public var fullName: String }

    public var id: Int
    public var name: String?
    public var displayTitle: String?
    public var status: String?
    public var conclusion: String?
    public var event: String?
    public var headBranch: String?
    public var headSha: String?
    public var runNumber: Int
    public var runAttempt: Int?
    public var workflowId: Int
    public var htmlUrl: String
    public var createdAt: Date
    public var runStartedAt: Date?
    public var updatedAt: Date
    public var actor: Account?
    public var repository: RepoRef

    public var phase: RunPhase { RunPhase(status: status, conclusion: conclusion) }
    public var repo: String { repository.fullName }
    public var repoShort: String { repo.split(separator: "/").last.map(String.init) ?? repo }
    public var workflow: String { name ?? "Workflow" }
    public var title: String { displayTitle ?? workflow }
    public var startedAt: Date { runStartedAt ?? createdAt }
    /// Identifies one attempt: a re-run keeps the id and bumps the attempt.
    public var attemptKey: String { "\(id)-\(runAttempt ?? 1)" }

    public func duration(at now: Date) -> TimeInterval {
        max(0, (phase.isActive ? now : updatedAt).timeIntervalSince(startedAt))
    }
}

public struct Step: Codable, Sendable, Hashable {
    public var name: String
    public var status: String?
    public var conclusion: String?
    public var number: Int
    public var startedAt: Date?
    public var completedAt: Date?
    public var phase: RunPhase { RunPhase(status: status, conclusion: conclusion) }
}

public struct Job: Codable, Sendable, Hashable, Identifiable {
    public var id: Int
    public var name: String
    public var status: String?
    public var conclusion: String?
    public var startedAt: Date?
    public var completedAt: Date?
    public var htmlUrl: String?
    public var steps: [Step]?

    public var phase: RunPhase { RunPhase(status: status, conclusion: conclusion) }

    /// Position is the index in the list: GitHub's step numbers have gaps.
    public var currentStep: (name: String, position: Int, total: Int)? {
        guard let steps, !steps.isEmpty, phase == .running else { return nil }
        let index = steps.firstIndex { $0.phase == .running } ?? steps.firstIndex { $0.phase.isActive }
        guard let index else { return nil }
        return (steps[index].name, index + 1, steps.count)
    }

    public var failedStep: Step? { steps?.first { $0.phase == .failure } }
}

public enum GitHubJSON {
    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date(text, strategy: .iso8601) { return date }
            // Some step timestamps carry fractional seconds.
            if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(text)"))
        }
        return d
    }

    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        e.dateEncodingStrategy = .iso8601
        return e
    }
}
