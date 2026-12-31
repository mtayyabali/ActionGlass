import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum GitHubError: LocalizedError, Sendable, Equatable {
    case noToken(String)
    case unauthorized
    case rateLimited(until: Date)
    case http(Int, String)
    case network(String)
    case badResponse

    public var errorDescription: String? {
        switch self {
        case .noToken(let why): why
        case .unauthorized: "GitHub rejected the login. Check the Account settings."
        case .rateLimited(let until): "GitHub rate limit reached. Resuming at \(until.formatted(date: .omitted, time: .shortened))."
        case .http(let code, let message): "GitHub error \(code): \(message)"
        case .network(let message): message
        case .badResponse: "GitHub sent a reply the app could not read."
        }
    }
}

/// Talks to the GitHub REST API. GETs send the last ETag; a 304 does not count against the rate limit.
public actor GitHubClient {
    public typealias TokenProvider = @Sendable () async throws -> String

    private let session: URLSession
    private var tokenProvider: TokenProvider
    private var token: String?
    private var cache: [String: (etag: String, data: Data)] = [:]
    private var blockedUntil: Date?
    public private(set) var remaining: Int?

    public init(session: URLSession? = nil, tokenProvider: @escaping TokenProvider) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 30
            self.session = URLSession(configuration: config)
        }
        self.tokenProvider = tokenProvider
    }

    public func reset(tokenProvider: @escaping TokenProvider) {
        self.tokenProvider = tokenProvider
        token = nil
        cache = [:]
        blockedUntil = nil
    }

    // MARK: Endpoints

    public func account() async throws -> Account { try await get("/user") }

    public func repos() async throws -> [Repo] {
        var all: [Repo] = []
        for page in 1...3 {
            let batch: [Repo] = try await get("/user/repos?sort=pushed&per_page=100&page=\(page)")
            all += batch
            if batch.count < 100 { break }
        }
        return all
    }

    public func runs(repo: String) async throws -> [WorkflowRun] {
        struct Page: Decodable { var workflowRuns: [WorkflowRun] }
        do {
            let page: Page = try await get("/repos/\(repo)/actions/runs?per_page=30")
            return page.workflowRuns
        } catch GitHubError.http(404, _) {
            return [] // Actions is disabled, or the repository is gone
        }
    }

    public func jobs(repo: String, run: Int) async throws -> [Job] {
        struct Page: Decodable { var jobs: [Job] }
        let page: Page = try await get("/repos/\(repo)/actions/runs/\(run)/jobs?per_page=100")
        return page.jobs
    }

    public enum RunAction: String, Sendable {
        case cancel, rerun
        case rerunFailed = "rerun-failed-jobs"
    }

    public func perform(_ action: RunAction, repo: String, run: Int) async throws {
        _ = try await send("/repos/\(repo)/actions/runs/\(run)/\(action.rawValue)", method: "POST")
    }

    // MARK: Transport

    private func get<T: Decodable>(_ path: String) async throws -> T {
        let data = try await send(path, method: "GET")
        do { return try GitHubJSON.decoder().decode(T.self, from: data) } catch { throw GitHubError.badResponse }
    }

    private func send(_ path: String, method: String, isRetry: Bool = false) async throws -> Data {
        if let blockedUntil {
            if blockedUntil > Date() { throw GitHubError.rateLimited(until: blockedUntil) }
            self.blockedUntil = nil
        }
        let bearer: String
        if let token { bearer = token } else {
            bearer = try await tokenProvider()
            token = bearer
        }

        var request = URLRequest(url: URL(string: "https://api.github.com\(path)")!)
        request.httpMethod = method
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("ActionGlass", forHTTPHeaderField: "User-Agent")
        let cached = method == "GET" ? cache[path] : nil
        if let cached { request.setValue(cached.etag, forHTTPHeaderField: "If-None-Match") }

        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch {
            throw GitHubError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw GitHubError.badResponse }
        if let left = http.value(forHTTPHeaderField: "X-RateLimit-Remaining").flatMap(Int.init) { remaining = left }

        switch http.statusCode {
        case 304:
            if let cached { return cached.data }
            throw GitHubError.badResponse
        case 200..<300:
            if method == "GET", let etag = http.value(forHTTPHeaderField: "Etag") {
                if cache.count > 400 { cache.removeAll() }
                cache[path] = (etag, data)
            }
            return data
        case 401:
            // The token may have been rotated, for example by `gh auth refresh`. Read it again once.
            token = nil
            if isRetry { throw GitHubError.unauthorized }
            return try await send(path, method: method, isRetry: true)
        case 403, 429:
            if let wait = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) {
                return try block(until: Date().addingTimeInterval(wait))
            }
            if http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0",
               let reset = http.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(Double.init) {
                return try block(until: Date(timeIntervalSince1970: reset))
            }
            if http.statusCode == 429 { return try block(until: Date().addingTimeInterval(60)) }
            fallthrough
        default:
            struct Message: Decodable { var message: String? }
            let message = (try? JSONDecoder().decode(Message.self, from: data))?.message
            throw GitHubError.http(http.statusCode, message ?? "Request failed")
        }
    }

    private func block(until: Date) throws -> Data {
        blockedUntil = until
        throw GitHubError.rateLimited(until: until)
    }
}
