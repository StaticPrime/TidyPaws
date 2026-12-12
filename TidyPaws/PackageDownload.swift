import CryptoKit
import Foundation

/// Downloads an update's installer package, reporting how much has arrived, and checks it's the file the release
/// describes before it's used.
nonisolated final class PackageDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let source: URL
    private let destination: URL
    private let size: Int64
    private let sha256: String
    private let progress: @MainActor (Int64) -> Void
    private let completion: @MainActor (Result<URL, Error>) -> Void
    private var session: URLSession?
    private var lastReport = Date.distantPast
    /// Set once, by whichever ends it first: the download (on its queue) or Cancel (on the main thread).
    private let lock = NSLock()
    private var finished = false

    init(from source: URL, to destination: URL, size: Int64, sha256: String,
         progress: @escaping @MainActor (Int64) -> Void, completion: @escaping @MainActor (Result<URL, Error>) -> Void) {
        self.source = source
        self.destination = destination
        self.size = size
        self.sha256 = sha256
        self.progress = progress
        self.completion = completion
    }

    func start() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60 * 60
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        self.session = session
        session.downloadTask(with: source).resume()
    }

    func cancel() {
        lock.withLock { finished = true }
        session?.invalidateAndCancel()
    }

    /// The file at `url` is the package described: the right size, with the right checksum.
    static func matches(_ url: URL, size: Int64, sha256: String) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attributes[.size] as? NSNumber)?.int64Value == size,
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined() == sha256.lowercased()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let now = Date()
        guard now.timeIntervalSince(lastReport) > 0.05 else { return }
        lastReport = now
        let progress = progress
        DispatchQueue.main.async { progress(totalBytesWritten) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            finish(.failure(DownloadProblem("GitHub answered with an error (HTTP \(status)).")))
            return
        }
        // The file at `location` goes when this returns, so it's moved first.
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            finish(.failure(error))
            return
        }
        let progress = progress, size = size
        DispatchQueue.main.async { progress(size) }
        if Self.matches(destination, size: size, sha256: sha256) {
            finish(.success(destination))
        } else {
            try? FileManager.default.removeItem(at: destination)
            finish(.failure(DownloadProblem("The download wasn’t the file it should have been.")))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error { finish(.failure(error)) }
        session.finishTasksAndInvalidate()
    }

    private func finish(_ result: Result<URL, Error>) {
        let first = lock.withLock {
            defer { finished = true }
            return !finished
        }
        guard first else { return }
        let completion = completion
        DispatchQueue.main.async { completion(result) }
    }

    struct DownloadProblem: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
