import Foundation
import Darwin

struct ProvisioningProcessResult: Sendable {
    let status: Int32
    let output: String
}

enum ProvisioningProcess {
    typealias Runner = @Sendable (
        URL, [String], URL, [String: String], @escaping @Sendable (Int) -> Void
    ) async throws -> ProvisioningProcessResult

    static let run = runner(captureDiagnostics: true)
    static let status = runner(captureDiagnostics: false)

    private static func runner(captureDiagnostics: Bool) -> Runner {
        { executable, arguments, directory, environment, progress in
            try await execute(executable, arguments, directory, environment, progress, captureDiagnostics: captureDiagnostics)
        }
    }

    private static func execute(
        _ executable: URL, _ arguments: [String], _ directory: URL, _ environment: [String: String],
        _ progress: @escaping @Sendable (Int) -> Void, captureDiagnostics: Bool
    ) async throws -> ProvisioningProcessResult {
        let control = ProcessControl()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        let process = Process()
                        let pipe = Pipe()
                        process.executableURL = executable
                        process.arguments = arguments
                        process.currentDirectoryURL = directory
                        process.environment = environment
                        process.standardInput = FileHandle.nullDevice
                        process.standardOutput = pipe
                        process.standardError = captureDiagnostics ? pipe : FileHandle.nullDevice
                        let output = ProcessOutput(progress: progress)
                        let reader = pipe.fileHandleForReading
                        reader.readabilityHandler = { handle in output.append(handle.availableData) }
                        try control.start(process)
                        try? pipe.fileHandleForWriting.close()
                        process.waitUntilExit()
                        reader.readabilityHandler = nil
                        // A descendant may still hold the write end after cancellation. Drain only
                        // pending bytes before closing our end.
                        let fd = reader.fileDescriptor
                        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
                        var buffer = [UInt8](repeating: 0, count: 4096)
                        while true {
                            let count = Darwin.read(fd, &buffer, buffer.count)
                            guard count > 0 else { break }
                            output.append(Data(buffer.prefix(count)))
                        }
                        try? reader.close()
                        continuation.resume(returning: ProvisioningProcessResult(
                            status: process.terminationStatus, output: output.text
                        ))
                    } catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: {
            control.cancel()
        }
    }
}

private final class ProcessControl: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func start(_ process: Process) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { throw CancellationError() }
        try process.run()
        self.process = process
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let process = process
        lock.unlock()
        guard let process, process.isRunning else { return }
        let pid = process.processIdentifier
        // Foundation may start the child in a dedicated group. Never signal our own group.
        let target = getpgid(pid) == pid ? -pid : pid
        _ = kill(target, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
            if process.isRunning { _ = kill(target, SIGKILL) }
        }
    }
}

private final class ProcessOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var previousPercent = -1
    private let progress: @Sendable (Int) -> Void

    init(progress: @escaping @Sendable (Int) -> Void) { self.progress = progress }

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        data.append(chunk)
        if data.count > 131_072 { data.removeFirst(data.count - 131_072) }
        if let range = String(decoding: chunk, as: UTF8.self)
            .range(of: #"Receiving objects:\s*\d{1,3}%"#, options: [.regularExpression]) {
            let string = String(decoding: chunk, as: UTF8.self)
            let value = Int(string[range].filter(\.isNumber)) ?? 0
            if value > previousPercent {
                previousPercent = value
                progress(min(value, 100))
            }
        }
        lock.unlock()
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }
}
