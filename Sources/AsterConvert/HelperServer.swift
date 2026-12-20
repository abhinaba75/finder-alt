import Foundation
import AsterCore

/// Thread-safe cancel flag for one running job.
final class CancelFlag {
    private let lock = NSLock()
    private var value = false

    func cancel() {
        lock.lock()
        value = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

/// Reads JSON line requests from standard input and runs conversions on a
/// worker queue. Never exits on bad input or a failed conversion; every job
/// gets a result line.
final class HelperServer {
    private let writer: JSONLineWriter
    private let workerQueue = DispatchQueue(label: "aster.convert.worker", attributes: .concurrent)
    private let stateLock = NSLock()
    private var cancelFlags: [String: CancelFlag] = [:]

    init(writer: JSONLineWriter) {
        self.writer = writer
    }

    func run() {
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            handle(line: trimmed)
        }
    }

    private func handle(line: String) {
        guard let data = line.data(using: .utf8),
              let request = try? JSONDecoder().decode(ConversionHelperRequest.self, from: data) else {
            writer.send(ConversionHelperEvent(
                type: .result,
                id: "unknown",
                status: .failed,
                error: "The request is not valid JSON.",
                code: ConversionErrorCode.invalid.rawValue
            ))
            return
        }

        switch request.type {
        case ConversionHelperRequest.Kind.cancel.rawValue:
            stateLock.lock()
            let flag = cancelFlags[request.id]
            stateLock.unlock()
            flag?.cancel()
        case ConversionHelperRequest.Kind.convert.rawValue:
            start(request)
        default:
            writer.send(ConversionHelperEvent(
                type: .result,
                id: request.id,
                status: .failed,
                error: "The request type “\(request.type)” is not supported.",
                code: ConversionErrorCode.invalid.rawValue
            ))
        }
    }

    private func start(_ request: ConversionHelperRequest) {
        guard let source = request.source, !source.isEmpty,
              let target = request.target, !target.isEmpty,
              let output = request.output, !output.isEmpty else {
            writer.send(ConversionHelperEvent(
                type: .result,
                id: request.id,
                status: .failed,
                error: "The job is missing a source, target or output path.",
                code: ConversionErrorCode.invalid.rawValue
            ))
            return
        }

        let flag = CancelFlag()
        stateLock.lock()
        cancelFlags[request.id] = flag
        stateLock.unlock()

        workerQueue.async { [weak self] in
            self?.runJob(id: request.id, source: source, target: target, output: output, flag: flag)
        }
    }

    private func runJob(id: String, source: String, target: String, output: String, flag: CancelFlag) {
        defer {
            stateLock.lock()
            cancelFlags[id] = nil
            stateLock.unlock()
        }

        writer.send(ConversionHelperEvent(type: .progress, id: id, fraction: 0, message: "Preparing…"))
        let result = ConversionEngine.convert(
            source: URL(fileURLWithPath: source),
            targetFormatID: target,
            output: URL(fileURLWithPath: output),
            progress: { [weak self] fraction, message in
                self?.writer.send(ConversionHelperEvent(type: .progress, id: id, fraction: fraction, message: message))
            },
            isCancelled: { flag.isCancelled }
        )

        switch result {
        case .success(let url):
            writer.send(ConversionHelperEvent(
                type: .result,
                id: id,
                status: .succeeded,
                output: url.path
            ))
        case .failure(let error):
            if error.code == ConversionErrorCode.cancelled.rawValue {
                writer.send(ConversionHelperEvent(type: .result, id: id, status: .cancelled))
            } else {
                writer.send(ConversionHelperEvent(
                    type: .result,
                    id: id,
                    status: .failed,
                    error: error.message,
                    code: error.code
                ))
            }
        }
    }
}
