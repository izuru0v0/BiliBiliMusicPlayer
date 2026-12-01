import AVFoundation
import Foundation
import UniformTypeIdentifiers

final class AudioResourceLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate {
    private struct Transfer {
        let request: AVAssetResourceLoadingRequest
        var skip: Int64 = 0
    }

    private let url: URL
    private let referer: String
    private let queue = DispatchQueue(label: "dev.bilimusic.audio-loader")
    private var transfers: [Int: Transfer] = [:]
    private var tasks: [ObjectIdentifier: URLSessionDataTask] = [:]
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 3600
        let callbacks = OperationQueue()
        callbacks.maxConcurrentOperationCount = 1
        return URLSession(configuration: configuration, delegate: self, delegateQueue: callbacks)
    }()

    init(url: URL, videoID: String) {
        self.url = url
        referer = "https://www.bilibili.com/video/\(videoID)/"
    }

    func makeAsset() -> AVURLAsset {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.scheme = "bilimusic-audio"
        let asset = AVURLAsset(url: components.url!)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    func cancel() {
        queue.async { [self] in
            for transfer in transfers.values {
                transfer.request.finishLoading(with: URLError(.cancelled))
            }
            transfers.removeAll()
            tasks.values.forEach { $0.cancel() }
            tasks.removeAll()
            session.invalidateAndCancel()
        }
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        var request = URLRequest(url: url)
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue(BiliAPI.userAgent, forHTTPHeaderField: "User-Agent")
        let data = loadingRequest.dataRequest
        let start = max(data?.requestedOffset ?? 0, data?.currentOffset ?? 0)
        if let data, !data.requestsAllDataToEndOfResource, data.requestedLength > 0 {
            let length = min(Int64(data.requestedLength), Int64.max - start)
            request.setValue("bytes=\(start)-\(start + length - 1)", forHTTPHeaderField: "Range")
        } else {
            request.setValue("bytes=\(start)-", forHTTPHeaderField: "Range")
        }
        let task = session.dataTask(with: request)
        transfers[task.taskIdentifier] = Transfer(request: loadingRequest)
        tasks[ObjectIdentifier(loadingRequest)] = task
        task.resume()
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        if let task = tasks.removeValue(forKey: ObjectIdentifier(loadingRequest)) {
            transfers.removeValue(forKey: task.taskIdentifier)
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        queue.async { [self] in
            guard var transfer = transfers[dataTask.taskIdentifier],
                  let http = response as? HTTPURLResponse else {
                completionHandler(.cancel)
                return
            }
            guard http.statusCode == 200 || http.statusCode == 206 else {
                finish(dataTask, error: BiliAPIError.message("音轨请求失败（HTTP \(http.statusCode)）"))
                completionHandler(.cancel)
                return
            }
            let total = http.value(forHTTPHeaderField: "Content-Range")?
                .split(separator: "/").last.flatMap { Int64($0) }
            if let info = transfer.request.contentInformationRequest {
                info.contentType = response.mimeType.flatMap { UTType(mimeType: $0)?.identifier }
                    ?? UTType.mpeg4Audio.identifier
                if let total { info.contentLength = total }
                else if http.statusCode == 200 && response.expectedContentLength >= 0 {
                    info.contentLength = response.expectedContentLength
                }
                info.isByteRangeAccessSupported = http.statusCode == 206 ||
                    http.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() == "bytes"
            }
            if transfer.request.dataRequest == nil {
                finish(dataTask)
                completionHandler(.cancel)
                return
            }
            if http.statusCode == 200 {
                transfer.skip = max(transfer.request.dataRequest?.requestedOffset ?? 0,
                                    transfer.request.dataRequest?.currentOffset ?? 0)
            }
            transfers[dataTask.taskIdentifier] = transfer
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        queue.async { [self] in
            guard var transfer = transfers[dataTask.taskIdentifier],
                  let request = transfer.request.dataRequest else { return }
            let skipped = min(Int64(data.count), transfer.skip)
            transfer.skip -= skipped
            var available = data.dropFirst(Int(skipped))
            if !request.requestsAllDataToEndOfResource {
                let consumed = max(0, request.currentOffset - request.requestedOffset)
                let remaining = max(0, Int64(request.requestedLength) - consumed)
                available = available.prefix(Int(min(remaining, Int64(available.count))))
            }
            transfers[dataTask.taskIdentifier] = transfer
            if !available.isEmpty { request.respond(with: Data(available)) }
            if !request.requestsAllDataToEndOfResource &&
                request.currentOffset - request.requestedOffset >= Int64(request.requestedLength) {
                finish(dataTask)
                dataTask.cancel()
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        queue.async { [self] in finish(task, error: error) }
    }

    private func finish(_ task: URLSessionTask, error: Error? = nil) {
        guard let transfer = transfers.removeValue(forKey: task.taskIdentifier) else { return }
        tasks.removeValue(forKey: ObjectIdentifier(transfer.request))
        if let error { transfer.request.finishLoading(with: error) }
        else { transfer.request.finishLoading() }
    }
}
