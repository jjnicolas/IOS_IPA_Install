import Coquille
import Foundation
import Observation
import OSLog

private let logger = Logger(subsystem: "IOS IPA Installer", category: "Extension")

enum ProcessError: LocalizedError {
    case invalidECID(String)
    case cfgutilNotFound
    case invalidIPAFile
    case deviceNotFound
    case installationFailed(String)
    
    var errorDescription: String? {
        switch self {
        case .invalidECID(let ecid):
            return "Invalid ECID format: \(ecid). Expected format: 0x[16 hex digits]"
        case .cfgutilNotFound:
            return "cfgutil not found. Please install Apple Configurator 2 or ensure cfgutil is in PATH"
        case .invalidIPAFile:
            return "Invalid or corrupted IPA file"
        case .deviceNotFound:
            return "Device not found or not connected"
        case .installationFailed(let reason):
            return "Installation failed: \(reason)"
        }
    }
}

@MainActor
@Observable
class ProcessModel {
    var output: String = ""
    var isProcessing: Bool = false
    var lastError: ProcessError?
    var installationSucceeded: Bool = false

    nonisolated static let defaultCfgutilPaths = [
        "/usr/local/bin/cfgutil",
        "/usr/bin/cfgutil",
        "/opt/homebrew/bin/cfgutil",
        // Bundled locations, used when "Install Automation Tools" was never run
        "/Applications/Apple Configurator.app/Contents/MacOS/cfgutil",
        "/Applications/Apple Configurator 2.app/Contents/MacOS/cfgutil"
    ]

    private let cfgutilPaths: [String]

    init(cfgutilPaths: [String] = defaultCfgutilPaths) {
        self.cfgutilPaths = cfgutilPaths
    }

    @ObservationIgnored private var cancellationHandle: ProcessCancellationHandle?
    @ObservationIgnored private var isCancelled = false

    func process(url: URL, ecid: String) async {
        isProcessing = true
        isCancelled = false
        lastError = nil
        installationSucceeded = false
        output = "Preparing installation...\n\n"
        defer { isProcessing = false }

        do {
            try validateInputs(url: url, ecid: ecid)

            let cfgutilPath = try findCfgutil()
            updateOutput("Found cfgutil at: \(cfgutilPath)\n")
            updateOutput("Installing \(url.lastPathComponent) on device \(ecid)...\n\n")

            let status = await runInstallation(cfgutilPath: cfgutilPath, url: url, ecid: ecid)

            if status.isSuccess {
                installationSucceeded = true
                updateOutput("\n✅ Installation completed successfully!")
            } else if isCancelled {
                updateOutput("\nInstallation cancelled.\n")
            } else {
                let code = status.errorCode ?? 1
                throw ProcessError.installationFailed("cfgutil exited with code \(code). Check the log for details.")
            }
        } catch let error as ProcessError {
            handleError(error)
        } catch {
            handleError(.installationFailed(error.localizedDescription))
        }
    }

    /// Interrupts the running cfgutil process; `process` then returns without an error.
    func cancel() {
        guard isProcessing else { return }
        isCancelled = true
        cancellationHandle?.cancel()
    }

    private func validateInputs(url: URL, ecid: String) throws {
        guard isValidECID(ecid) else {
            throw ProcessError.invalidECID(ecid)
        }
        
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ProcessError.invalidIPAFile
        }
        
        guard url.pathExtension.lowercased() == "ipa" else {
            throw ProcessError.invalidIPAFile
        }
    }
    
    private func isValidECID(_ ecid: String) -> Bool {
        let trimmed = ecid.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = "^0x[0-9A-Fa-f]{13,16}$"
        return trimmed.range(of: pattern, options: .regularExpression) != nil
    }
    
    private func findCfgutil() throws -> String {
        for path in cfgutilPaths {
            if FileManager.default.fileExists(atPath: path) {
                return path
            }
        }
        
        throw ProcessError.cfgutilNotFound
    }

    /// A non-zero exit is reported through the returned status.
    private func runInstallation(cfgutilPath: String, url: URL, ecid: String) async -> Coquille.Process.Status {
        let path = url.path(percentEncoded: false)
        logger.info("Installing \(path) to device \(ecid)")

        // Coquille calls these handlers on background queues
        let appendOutput: @Sendable (String) -> Void = { text in
            Task { @MainActor in self.updateOutput(text) }
        }
        let process = Process(
            command: .init(cfgutilPath, arguments: ["--ecid", ecid, "install-app", path]),
            stdout: appendOutput,
            stderr: appendOutput
        )

        defer { cancellationHandle = nil }
        return await withCheckedContinuation { continuation in
            cancellationHandle = process.run { @Sendable status in
                continuation.resume(returning: status)
            }
        }
    }

    private func updateOutput(_ text: String) {
        output += text
    }

    private func handleError(_ error: ProcessError) {
        lastError = error
        output += "\n❌ \(error.localizedDescription)\n"
        logger.error("\(error.localizedDescription)")
    }
}
