import Darwin
import Foundation

protocol FileDownloading: Sendable {
    func fetch(_ url: URL, transfer: Transfer, progress: @escaping @Sendable (TransferProgress) -> Void) async throws -> URL
    func checkTorBoxFile(_ url: URL, expectedSize: Int64) async throws
}

/// Files stream into the selected directory. Only a complete, validated file gets a visible name.
struct FileDownload: FileDownloading {
    var configuration: @Sendable () -> URLSessionConfiguration = { HTTP.configuration(timeout: 90) }

    /// Verify an existing transfer without starting a full download or opening its partial file.
    func checkTorBoxFile(_ url: URL, expectedSize: Int64) async throws {
        guard TorBoxFileLink.accepts(url) else { throw SpoolError("Spool blocked an unrecognized file server.") }
        let session = URLSession(configuration: configuration(), delegate: LinkCheckRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        // Read only the response headers. Some CDNs reject HEAD even when a GET is valid.
        let (_, response) = try await session.bytes(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, [200, 206].contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw SpoolError("TorBox’s file server declined the link check (HTTP \(status)).")
        }
        try Self.validateMedia(http)
        var size = http.expectedContentLength
        if http.statusCode == 206 {
            guard let range = http.value(forHTTPHeaderField: "Content-Range"), range.hasPrefix("bytes 0-0/"),
                  let total = Int64(range.dropFirst("bytes 0-0/".count)) else {
                throw SpoolError("The file server didn’t confirm the size of this file.")
            }
            size = total
        }
        guard size > 0, expectedSize <= 0 || size == expectedSize else {
            throw SpoolError("The file size differs from the source. Check the selected file on TorBox.")
        }
    }

    static func validateMedia(_ response: HTTPURLResponse) throws {
        guard !["text/html", "application/json", "application/problem+json", "application/xhtml+xml"].contains(response.mimeType ?? "") else {
            throw SpoolError("The server returned a page instead of a media file.")
        }
    }

    func fetch(_ url: URL, transfer: Transfer, progress: @escaping @Sendable (TransferProgress) -> Void) async throws -> URL {
        guard url.isWebLink, url.scheme == "https" else { throw SpoolError("Downloads require HTTPS.") }
        if transfer.origin != nil, !TorBoxFileLink.accepts(url) {
            throw SpoolError("Spool blocked a download outside TorBox’s file servers.")
        }
        guard transfer.filename.isVideo || transfer.filename.isSubtitle else {
            throw SpoolError("Only video and subtitle files can be saved.")
        }
        let manager = FileManager.default
        try manager.createDirectory(at: transfer.folder, withIntermediateDirectories: true)
        let fd = open(transfer.temporary.path, O_WRONLY | O_CREAT | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw SpoolError("Can’t write to the download folder. Check its permissions in Settings.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else {
            try? handle.close()
            throw SpoolError("The partial download is not a regular file. Remove the transfer and try again.")
        }
        var offset = info.st_size
        if offset > 0 && transfer.expectedSize > 0 && offset >= transfer.expectedSize {
            try handle.truncate(atOffset: 0)
            offset = 0
        }
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        let taskBox = CancellableRequest()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let receiver = FileReceiver(file: handle, offset: offset, expected: transfer.expectedSize, torBox: transfer.origin != nil,
                                            progress: progress, completion: continuation)
                let session = URLSession(configuration: configuration(), delegate: receiver, delegateQueue: nil)
                taskBox.start(session.dataTask(with: request))
            }
        } onCancel: { taskBox.cancel() }
        try Task.checkCancellation()
        return try Self.finish(transfer)
    }

    static func redirected(_ request: URLRequest, torBox: Bool) -> URLRequest? {
        guard let url = request.url, url.isWebLink, url.scheme?.lowercased() == "https",
              !torBox || TorBoxFileLink.accepts(url) else { return nil }
        var next = request
        for field in ["Referer", "Authorization", "Proxy-Authorization", "Cookie"] {
            next.setValue(nil, forHTTPHeaderField: field)
        }
        return next
    }

    static func finish(_ transfer: Transfer) throws -> URL {
        let file = transfer.filename.cleanFilename
        let stem = (file as NSString).deletingPathExtension
        let ext = (file as NSString).pathExtension
        for number in 1...10_000 {
            let name = number == 1 ? file : "\(stem) (\(number)).\(ext)"
            let destination = transfer.folder.appendingPathComponent(name, isDirectory: false)
            // RENAME_EXCL makes name selection atomic even if another transfer finishes at the same time.
            if renamex_np(transfer.temporary.path, destination.path, UInt32(RENAME_EXCL)) == 0 {
                return destination
            }
            guard errno == EEXIST else { throw SpoolError("Couldn’t move the completed file into your download folder.") }
        }
        throw SpoolError("Too many files with this name. Choose another download folder.")
    }
}

private final class LinkCheckRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        var next = FileDownload.redirected(request, torBox: true)
        next?.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        completionHandler(next)
    }
}

/// Install the delegate and continuation before forwarding an early cancellation.
private final class CancellableRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var cancelled = false

    func start(_ newTask: URLSessionTask) {
        lock.withLock {
            task = newTask
            newTask.resume()
            if cancelled { newTask.cancel() }
        }
    }
    func cancel() {
        lock.withLock {
            cancelled = true
            task?.cancel()
        }
    }
}

/// URLSession invokes all delegate callbacks on its serial delegate queue.
private final class FileReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let file: FileHandle
    let torBox: Bool
    let report: @Sendable (TransferProgress) -> Void
    let completion: CheckedContinuation<Void, Error>
    var received: Int64
    var expected: Int64
    var lastCount: Int64
    var lastUpdate = Date.distantPast
    var failure: Error?
    var accepted = false

    init(file: FileHandle, offset: Int64, expected: Int64, torBox: Bool, progress: @escaping @Sendable (TransferProgress) -> Void,
         completion: CheckedContinuation<Void, Error>) {
        self.file = file
        self.torBox = torBox
        self.received = offset
        self.expected = max(0, expected)
        self.lastCount = offset
        self.report = progress
        self.completion = completion
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let next = FileDownload.redirected(request, torBox: torBox)
        if next == nil { failure = SpoolError("Spool blocked a redirect to an untrusted file server. Retry to get a new link.") }
        completionHandler(next)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        do {
            if let failure { throw failure }
            guard let http = response as? HTTPURLResponse, [200, 206].contains(http.statusCode) else {
                if (response as? HTTPURLResponse)?.statusCode == 416 { try file.truncate(atOffset: 0) }
                throw SpoolError("The file server rejected this download. Retry to request a new link.")
            }
            try FileDownload.validateMedia(http)
            let total: Int64
            if http.statusCode == 206 {
                let header = http.value(forHTTPHeaderField: "Content-Range") ?? ""
                let pieces = header.split(whereSeparator: { " -/".contains($0) })
                guard pieces.count == 4, pieces[0] == "bytes", Int64(pieces[1]) == received,
                      let size = Int64(pieces[3]), size > received, Int64(pieces[2]) == size - 1 else {
                    try file.truncate(atOffset: 0)
                    throw SpoolError("The server returned a different byte range. Retry to start over.")
                }
                total = size
            } else {
                try file.truncate(atOffset: 0)
                received = 0
                total = http.expectedContentLength
            }
            if expected > 0, total > 0, expected != total {
                throw SpoolError("The file size differs from the source. Refresh Downloads and check the selected file.")
            }
            if total > 0 { expected = total }
            try file.seek(toOffset: UInt64(received))
            lastCount = received
            lastUpdate = Date()
            report(TransferProgress(received: received, total: expected, speed: 0))
            accepted = true
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard accepted, failure == nil else { return }
        do {
            if expected > 0 && Int64(data.count) > expected - received {
                throw SpoolError("The server sent more data than expected. Try a different source.")
            }
            try file.write(contentsOf: data)
            received += Int64(data.count)
            let elapsed = -lastUpdate.timeIntervalSinceNow
            if elapsed > 0.25 {
                report(TransferProgress(received: received, total: expected, speed: Double(received - lastCount) / elapsed))
                lastCount = received
                lastUpdate = Date()
            }
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        do {
            try file.close()
            if let failure { throw failure }
            if let error { throw error }
            guard accepted, received > 0, expected <= 0 || received == expected else {
                throw SpoolError("The download ended early. Retry to resume from the saved part.")
            }
            report(TransferProgress(received: received, total: received, speed: 0))
            completion.resume()
        } catch { completion.resume(throwing: error) }
    }
}
