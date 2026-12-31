import ActionGlassCore
import Foundation
import Security

nonisolated enum Auth {
    static func provider(for mode: AuthMode) -> GitHubClient.TokenProvider {
        switch mode {
        case .cli: { try await cliToken() }
        case .token: {
            guard let token = savedToken() else { throw GitHubError.noToken("Add a personal access token in Account settings.") }
            return token
        }
        }
    }

    private static func cliToken() async throws -> String {
        try await Task.detached {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/opt/local/bin/gh", "\(home)/.local/bin/gh"]
            guard let gh = candidates.first(where: FileManager.default.isExecutableFile) else {
                throw GitHubError.noToken("GitHub CLI was not found. Install it, or use a personal access token.")
            }
            let process = Process(), out = Pipe()
            process.executableURL = URL(fileURLWithPath: gh)
            process.arguments = ["auth", "token", "--hostname", "github.com"]
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            try process.run()
            let watchdog = DispatchWorkItem { process.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: watchdog)
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            watchdog.cancel()
            let token = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard process.terminationStatus == 0, !token.isEmpty else {
                throw GitHubError.noToken("GitHub CLI is not signed in. Run “gh auth login” in Terminal.")
            }
            return token
        }.value
    }

    // MARK: Keychain

    private static var query: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.mtayyabali.ActionGlass",
        kSecAttrAccount as String: "github-token",
    ] }

    static func savedToken() -> String? {
        var item: CFTypeRef?
        let read = query.merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(read as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(token: String) -> Bool {
        SecItemDelete(query as CFDictionary)
        guard !token.isEmpty else { return true }
        let add = query.merging([kSecValueData as String: Data(token.utf8)]) { $1 }
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
