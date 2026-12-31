import Foundation
import Testing
@testable import ActionGlassCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func run(_ id: Int, status: String = "completed", conclusion: String? = "success", workflow: Int = 1,
                 start: TimeInterval = 0, length: TimeInterval = 100, attempt: Int = 1, branch: String = "main") -> WorkflowRun {
    WorkflowRun(id: id, name: "CI", displayTitle: "Change", status: status, conclusion: conclusion, event: "push",
                headBranch: branch, headSha: "abc", runNumber: id, runAttempt: attempt, workflowId: workflow,
                htmlUrl: "https://github.com/o/r/actions/runs/\(id)", createdAt: t0.addingTimeInterval(start),
                runStartedAt: t0.addingTimeInterval(start), updatedAt: t0.addingTimeInterval(start + length),
                actor: nil, repository: .init(fullName: "o/r"))
}

private func step(_ n: Int, _ status: String, _ conclusion: String? = nil) -> Step {
    Step(name: "Step \(n)", status: status, conclusion: conclusion, number: n)
}

private func job(_ steps: [Step], status: String = "in_progress", conclusion: String? = nil) -> Job {
    Job(id: 1, name: "build", status: status, conclusion: conclusion, steps: steps)
}

@Test func phases() {
    #expect(RunPhase(status: "in_progress", conclusion: nil) == .running)
    #expect(RunPhase(status: "pending", conclusion: nil) == .queued)
    #expect(RunPhase(status: "waiting", conclusion: nil) == .waiting)
    #expect(RunPhase(status: "completed", conclusion: "timed_out") == .failure)
    #expect(RunPhase(status: "completed", conclusion: "skipped") == .cancelled)
}

@Test func progressUsesMedianOfHistory() {
    let live = run(9, status: "in_progress", conclusion: nil, start: 1000)
    let history = [run(1, length: 100), run(2, length: 200), run(3, length: 900),
                   run(4, conclusion: "failure", length: 5), run(5, workflow: 2, length: 5), run(6, length: 5, attempt: 2)]
    let p = RunProgress.estimate(run: live, jobs: [], history: history, now: t0.addingTimeInterval(1050))
    #expect(p.basis == .history(samples: 3))
    #expect(p.fraction == 0.25)
    #expect(p.remaining == 150)
    #expect(!p.isOverdue)
}

@Test func overdueRunNeverReaches100() {
    let live = run(9, status: "in_progress", conclusion: nil, start: 1000)
    let p = RunProgress.estimate(run: live, jobs: [], history: [run(1)], now: t0.addingTimeInterval(5000))
    #expect(p.isOverdue && p.fraction == 0.97 && p.remaining == nil)
}

@Test func progressFallsBackToSteps() {
    let live = run(9, status: "in_progress", conclusion: nil)
    let jobs = [job([step(1, "completed", "success"), step(2, "in_progress"), step(3, "queued"), step(7, "queued")])]
    let p = RunProgress.estimate(run: live, jobs: jobs, history: [], now: t0)
    #expect(p.basis == .steps && p.fraction == 0.25 && p.stepsDone == 1 && p.stepsTotal == 4)
}

@Test func currentStepUsesPositionNotNumber() {
    let j = job([step(1, "completed", "success"), step(5, "completed", "success"), step(8, "in_progress"), step(9, "queued")])
    #expect(j.currentStep?.name == "Step 8")
    #expect(j.currentStep?.position == 3)
    #expect(j.currentStep?.total == 4)
    #expect(job([step(1, "completed", "success"), step(2, "pending")]).currentStep?.name == "Step 2")
}

@Test func laterSuccessResolvesFailure() {
    let failed = run(1, conclusion: "failure")
    #expect(Overview.unresolvedFailures(in: [failed], since: .distantPast).count == 1)
    #expect(Overview.unresolvedFailures(in: [failed, run(2, start: 500)], since: .distantPast).isEmpty)
    #expect(Overview.unresolvedFailures(in: [failed, run(2, start: 500, branch: "dev")], since: .distantPast).count == 1)
    #expect(Overview.unresolvedFailures(in: [failed], since: failed.updatedAt).isEmpty)
}

@Test func decodesGitHubPayloadAndRoundTrips() throws {
    let json = """
    {"id":7,"name":null,"display_title":"Fix","status":"in_progress","conclusion":null,"event":"push","head_branch":null,
     "head_sha":"a","run_number":3,"run_attempt":2,"workflow_id":4,"html_url":"https://x","created_at":"2026-12-31T00:00:00Z",
     "run_started_at":"2026-12-31T00:01:00Z","updated_at":"2026-12-31T00:02:00.123Z","actor":{"login":"me"},
     "repository":{"full_name":"o/r","id":1}}
    """
    let decoded = try GitHubJSON.decoder().decode(WorkflowRun.self, from: Data(json.utf8))
    #expect(decoded.phase == .running && decoded.workflow == "Workflow" && decoded.attemptKey == "7-2")
    let again = try GitHubJSON.decoder().decode(WorkflowRun.self, from: GitHubJSON.encoder().encode(decoded))
    #expect(again.id == 7 && again.htmlUrl == "https://x" && again.repo == "o/r" && again.startedAt == decoded.startedAt)
}

@Test func durations() {
    #expect(Format.duration(45) == "45s")
    #expect(Format.duration(125) == "2m 05s")
    #expect(Format.duration(3720) == "1h 02m")
    #expect(Format.duration(90000) == "1d 1h")
}
