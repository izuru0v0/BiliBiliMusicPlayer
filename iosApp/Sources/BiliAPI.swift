import CryptoKit
import Foundation

struct MusicTrack: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var creator: String
    var cover: String
    var duration: Int
    var page: Int

    init(id: String, title: String, creator: String = "", cover: String = "",
         duration: Int = 0, page: Int = 1) {
        self.id = id
        self.title = title
        self.creator = creator
        self.cover = cover
        self.duration = duration
        self.page = page
    }

    private enum CodingKeys: String, CodingKey { case id, title, creator, cover, duration, page }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        creator = try values.decodeIfPresent(String.self, forKey: .creator) ?? ""
        cover = try values.decodeIfPresent(String.self, forKey: .cover) ?? ""
        duration = try values.decodeIfPresent(Int.self, forKey: .duration) ?? 0
        page = try values.decodeIfPresent(Int.self, forKey: .page) ?? 1
    }
}

struct VideoPart: Identifiable, Sendable {
    let id: Int64
    let page: Int
    let title: String
    let duration: Int
}

struct VideoDetails: Sendable {
    let track: MusicTrack
    let parts: [VideoPart]
}

struct MusicSearchPage: Sendable {
    let tracks: [MusicTrack]
    let hasMore: Bool
}

enum BiliAPIError: LocalizedError {
    case invalidResponse
    case message(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "B 站返回的数据不完整，请稍后重试"
        case .message(let text): return text
        }
    }
}

actor BiliAPI {
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"
    private var cachedKey: (value: String, date: Date)?
    private var deviceID: String?
    private let session: URLSession
    private let mixinTable = [
        46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35,
        27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
        37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4,
        22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52
    ]

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        session = URLSession(configuration: configuration)
    }

    func search(_ keyword: String, page: Int) async throws -> MusicSearchPage {
        let query = try await signed([
            "search_type": "video", "keyword": keyword, "page": String(page),
            "order": "totalrank", "tids": "3"
        ])
        let response = try await request("/x/web-interface/wbi/search/type", query: query)
        guard let data = response["data"] as? [String: Any] else { throw BiliAPIError.invalidResponse }
        let items = data["result"] as? [[String: Any]] ?? []
        let tracks = items.compactMap { item -> MusicTrack? in
            guard let id = item["bvid"] as? String, !id.isEmpty else { return nil }
            return MusicTrack(
                id: id, title: Self.clean(item["title"] as? String ?? id),
                creator: item["author"] as? String ?? "",
                cover: Self.https(item["pic"] as? String ?? ""),
                duration: Self.seconds(item["duration"] as? String ?? "")
            )
        }
        let pages = data["numPages"] as? Int ?? 0
        return MusicSearchPage(tracks: tracks, hasMore: pages > 0 ? page < pages : tracks.count >= 20)
    }

    func resolveShortLink(_ url: URL) async throws -> String {
        guard url.scheme == "https", url.host == "b23.tv" else { throw BiliAPIError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (_, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let resolved = response.url, let host = resolved.host,
              host == "bilibili.com" || host.hasSuffix(".bilibili.com"),
              let range = resolved.absoluteString.range(of: "BV[0-9A-Za-z]{10}", options: .regularExpression) else {
            throw BiliAPIError.message("无法从分享链接读取视频，请尝试复制 BV 号")
        }
        return String(resolved.absoluteString[range])
    }

    func details(_ id: String) async throws -> VideoDetails {
        let response = try await request("/x/web-interface/view", query: ["bvid": id])
        guard let data = response["data"] as? [String: Any],
              let pages = data["pages"] as? [[String: Any]] else { throw BiliAPIError.invalidResponse }
        let owner = data["owner"] as? [String: Any] ?? [:]
        let track = MusicTrack(id: id, title: data["title"] as? String ?? id,
                               creator: owner["name"] as? String ?? "",
                               cover: Self.https(data["pic"] as? String ?? ""),
                               duration: data["duration"] as? Int ?? 0)
        let parts = pages.compactMap { item -> VideoPart? in
            guard let cid = item["cid"] as? NSNumber, let page = item["page"] as? Int else { return nil }
            return VideoPart(id: cid.int64Value, page: page,
                             title: item["part"] as? String ?? "P\(page)",
                             duration: item["duration"] as? Int ?? 0)
        }
        guard !parts.isEmpty else { throw BiliAPIError.invalidResponse }
        return VideoDetails(track: track, parts: parts)
    }

    func audio(id: String, part: VideoPart) async throws -> URL {
        let query = try await signed([
            "bvid": id, "cid": String(part.id), "fnval": "4048",
            "fnver": "0", "qn": "80", "fourk": "1"
        ])
        let response = try await request("/x/player/wbi/playurl", query: query)
        guard let data = response["data"] as? [String: Any],
              let dash = data["dash"] as? [String: Any],
              let audio = dash["audio"] as? [[String: Any]] else {
            throw BiliAPIError.message("没有可播放的音轨，可以尝试内嵌播放器")
        }
        let candidates = audio.filter { ($0["codecs"] as? String ?? "").hasPrefix("mp4a") }
            .sorted { ($0["bandwidth"] as? Int ?? 0) > ($1["bandwidth"] as? Int ?? 0) }
        for candidate in candidates {
            let value = candidate["baseUrl"] as? String ?? candidate["base_url"] as? String ?? ""
            if let url = URL(string: value), url.scheme == "https",
               let host = url.host,
               [".bilivideo.com", ".bilivideo.cn", ".hdslb.com", ".bilibili.com"].contains(where: host.hasSuffix) {
                return url
            }
        }
        throw BiliAPIError.message("暂时没有兼容的 AAC 音轨，可以尝试内嵌播放器")
    }

    private func signed(_ values: [String: String]) async throws -> [String: String] {
        let key: String
        if let cachedKey, Date().timeIntervalSince(cachedKey.date) < 600 {
            key = cachedKey.value
        } else {
            if deviceID == nil {
                let fingerprint = try await request("/x/frontend/finger/spi")
                deviceID = (fingerprint["data"] as? [String: Any])?["b_3"] as? String
            }
            let nav = try await request("/x/web-interface/nav", allowAnonymous: true)
            guard let data = nav["data"] as? [String: Any],
                  let images = data["wbi_img"] as? [String: String],
                  let image = images["img_url"].flatMap(URL.init(string:)),
                  let sub = images["sub_url"].flatMap(URL.init(string:)) else {
                throw BiliAPIError.invalidResponse
            }
            let source = Array(image.deletingPathExtension().lastPathComponent + sub.deletingPathExtension().lastPathComponent)
            guard source.count >= 64 else { throw BiliAPIError.invalidResponse }
            key = String(mixinTable.prefix(32).map { source[$0] })
            cachedKey = (key, Date())
        }
        var parameters = values.mapValues { $0.filter { !"!'()*".contains($0) } }
        parameters["wts"] = String(Int(Date().timeIntervalSince1970))
        let encoded = parameters.keys.sorted().map { Self.encode($0) + "=" + Self.encode(parameters[$0]!) }.joined(separator: "&")
        parameters["w_rid"] = Insecure.MD5.hash(data: Data((encoded + key).utf8))
            .map { String(format: "%02x", $0) }.joined()
        return parameters
    }

    private func request(_ path: String, query: [String: String] = [:],
                         allowAnonymous: Bool = false) async throws -> [String: Any] {
        try Task.checkCancellation()
        var components = URLComponents(string: "https://api.bilibili.com" + path)!
        components.percentEncodedQuery = query.keys.sorted().map { Self.encode($0) + "=" + Self.encode(query[$0]!) }.joined(separator: "&")
        var request = URLRequest(url: components.url!)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        if let deviceID { request.setValue("buvid3=\(deviceID)", forHTTPHeaderField: "Cookie") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BiliAPIError.invalidResponse }
        if http.statusCode == 412 { throw BiliAPIError.message("B 站暂时限制请求（412），请稍后重试") }
        guard http.statusCode == 200 else { throw BiliAPIError.message("B 站请求失败（HTTP \(http.statusCode)）") }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = json["code"] as? Int else { throw BiliAPIError.invalidResponse }
        guard code == 0 || (allowAnonymous && code == -101) else {
            if code == -412 { throw BiliAPIError.message("B 站暂时限制请求（412），请稍后重试") }
            throw BiliAPIError.message(json["message"] as? String ?? "B 站请求失败（\(code)）")
        }
        return json
    }

    private static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? ""
    }

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }

    private static func https(_ text: String) -> String { text.hasPrefix("//") ? "https:" + text : text }
    private static func seconds(_ text: String) -> Int {
        text.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }
}
