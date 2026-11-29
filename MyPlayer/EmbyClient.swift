import Foundation

// MARK: - 返回模型

struct EmbyAuthResult: Decodable {
    let AccessToken: String
    let User: EmbyUser
}

struct EmbyUser: Decodable {
    let Id: String
    let Name: String
}

struct EmbyItemsResponse: Decodable {
    let Items: [EmbyItem]
}

struct EmbyMediaStream: Decodable, Identifiable {
    let Index: Int
    let mediaKind: String?
    let Codec: String?
    let Language: String?
    let DisplayTitle: String?
    let IsExternal: Bool?
    let IsTextSubtitleStream: Bool?
    let DeliveryUrl: String?

    var id: Int { Index }
    var isSubtitle: Bool { (mediaKind ?? "").lowercased() == "subtitle" }

    enum CodingKeys: String, CodingKey {
        case Index, Codec, Language, DisplayTitle
        case IsExternal, IsTextSubtitleStream, DeliveryUrl
        case mediaKind = "Type"
    }
}

struct EmbyMediaSource: Decodable {
    let Id: String
    let Container: String?
    let MediaStreams: [EmbyMediaStream]?
}

struct EmbyItem: Decodable, Identifiable {
    let Id: String
    let Name: String
    let itemType: String?
    let CollectionType: String?
    let ImageTags: [String: String]?
    let RunTimeTicks: Int64?
    let Container: String?
    let SeriesName: String?
    let IndexNumber: Int?
    let ParentIndexNumber: Int?
    let MediaSources: [EmbyMediaSource]?

    var id: String { Id }

    enum CodingKeys: String, CodingKey {
        case Id, Name, CollectionType, ImageTags, RunTimeTicks
        case Container, SeriesName, IndexNumber, ParentIndexNumber, MediaSources
        case itemType = "Type"
    }

    var isFolder: Bool {
        guard let type = itemType else { return false }
        return ["Folder", "CollectionFolder", "BoxSet", "Season", "Series", "PhotoAlbum"].contains(type)
    }

    var isPlayable: Bool {
        guard let type = itemType else { return false }
        return ["Movie", "Episode", "Video", "MusicVideo", "Trailer", "Clip"].contains(type)
    }

    var duration: Double {
        Double(RunTimeTicks ?? 0) / 10_000_000.0
    }

    /// 用于显示 + 弹幕猜名的标题
    var displayName: String {
        if let series = SeriesName, !series.isEmpty,
           let s = ParentIndexNumber, let e = IndexNumber {
            return String(format: "%@ S%02dE%02d %@", series, s, e, Name)
        }
        return Name
    }
}

// MARK: - 错误

enum EmbyError: LocalizedError {
    case badURL
    case unauthorized
    case notFound
    case server(Int)
    case decode

    var errorDescription: String? {
        switch self {
        case .badURL: return "服务器地址格式不对"
        case .unauthorized: return "账号或密码错误，或 Token 已失效"
        case .notFound: return "服务器上找不到这个资源（404）"
        case .server(let code): return "服务器返回错误码 \(code)"
        case .decode: return "服务器返回的数据无法解析"
        }
    }
}

// MARK: - Token 缓存（同一次运行内不用重复登录）

actor EmbySessionCache {
    static let shared = EmbySessionCache()
    private var store: [String: EmbyAuthResult] = [:]

    func value(for key: String) -> EmbyAuthResult? { store[key] }
    func set(_ v: EmbyAuthResult, for key: String) { store[key] = v }
    func clear(_ key: String) { store.removeValue(forKey: key) }
}

// MARK: - 客户端

final class EmbyClient {
    let server: ServerConfig
    private let session: URLSession
    private(set) var token: String
    private(set) var userId: String
    private(set) var userName: String = ""

    init(server: ServerConfig) {
        self.server = server
        self.token = server.token
        self.userId = server.userId
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        self.session = URLSession(configuration: config,
                                  delegate: InsecureSessionDelegate(),
                                  delegateQueue: nil)
    }

    // MARK: 基础

    private var cacheKey: String { "\(server.baseURL)|\(server.username)" }

    private var base: URL? {
        var s = server.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if !s.lowercased().hasPrefix("http") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        return URL(string: s)
    }

    private static let deviceId: String = {
        let key = "mp.emby.deviceid"
        if let v = UserDefaults.standard.string(forKey: key) { return v }
        let v = UUID().uuidString
        UserDefaults.standard.set(v, forKey: key)
        return v
    }()

    private var authHeader: String {
        "MediaBrowser Client=\"MyPlayer\", Device=\"iPhone\", DeviceId=\"\(Self.deviceId)\", Version=\"1.0.0\""
    }

    private func makeRequest(_ path: String, method: String = "GET", query: [URLQueryItem] = []) throws -> URLRequest {
        guard let base else { throw EmbyError.badURL }
        var url = base
        for comp in path.split(separator: "/") {
            url.appendPathComponent(String(comp))
        }
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var items = query
        if !token.isEmpty { items.append(URLQueryItem(name: "api_key", value: token)) }
        comps?.queryItems = items.isEmpty ? nil : items

        guard let final = comps?.url else { throw EmbyError.badURL }
        var req = URLRequest(url: final)
        req.httpMethod = method
        req.setValue(authHeader, forHTTPHeaderField: "X-Emby-Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if !token.isEmpty { req.setValue(token, forHTTPHeaderField: "X-Emby-Token") }
        return req
    }

    private func send(_ req: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { return data }
        switch http.statusCode {
        case 200..<300:
            return data
        case 401, 403:
            throw EmbyError.unauthorized
        case 404:
            throw EmbyError.notFound
        default:
            throw EmbyError.server(http.statusCode)
        }
    }

    // MARK: 登录

    @discardableResult
    func ensureAuth() async throws -> EmbyAuthResult {
        if !token.isEmpty, !userId.isEmpty {
            return EmbyAuthResult(AccessToken: token, User: EmbyUser(Id: userId, Name: userName))
        }
        if let cached = await EmbySessionCache.shared.value(for: cacheKey),
           !cached.AccessToken.isEmpty {
            token = cached.AccessToken
            userId = cached.User.Id
            userName = cached.User.Name
            return cached
        }
        return try await login()
    }

    @discardableResult
    func login() async throws -> EmbyAuthResult {
        var req = try makeRequest("Users/AuthenticateByName", method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["Username": server.username, "Pw": server.password]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data = try await send(req)
        guard let result = try? JSONDecoder().decode(EmbyAuthResult.self, from: data) else {
            throw EmbyError.decode
        }
        token = result.AccessToken
        userId = result.User.Id
        userName = result.User.Name
        await EmbySessionCache.shared.set(result, for: cacheKey)
        return result
    }

    // MARK: 列表

    /// 媒体库（电影 / 剧集 / 合集等）
    func libraries() async throws -> [EmbyItem] {
        try await ensureAuth()
        let data = try await send(try makeRequest("Users/\(userId)/Views"))
        guard let resp = try? JSONDecoder().decode(EmbyItemsResponse.self, from: data) else {
            throw EmbyError.decode
        }
        return resp.Items
    }

    /// 某个节点的子项（按 ParentId 逐级浏览）
    func children(of parentId: String) async throws -> [EmbyItem] {
        try await ensureAuth()
        let types = "Movie,Series,Season,Episode,Video,MusicVideo,BoxSet,Folder,CollectionFolder,Trailer,Clip"
        let fields = "PrimaryImageAspectRatio,MediaSources,MediaStreams,Overview,Path"
        let query = [
            URLQueryItem(name: "ParentId", value: parentId),
            URLQueryItem(name: "IncludeItemTypes", value: types),
            URLQueryItem(name: "Recursive", value: "false"),
            URLQueryItem(name: "SortBy", value: "SortName"),
            URLQueryItem(name: "SortOrder", value: "Ascending"),
            URLQueryItem(name: "Fields", value: fields),
            URLQueryItem(name: "Limit", value: "500")
        ]
        let data = try await send(try makeRequest("Users/\(userId)/Items", query: query))
        guard let resp = try? JSONDecoder().decode(EmbyItemsResponse.self, from: data) else {
            throw EmbyError.decode
        }
        return resp.Items
    }

    func detail(id: String) async throws -> EmbyItem {
        try await ensureAuth()
        let query = [URLQueryItem(name: "Fields", value: "MediaSources,MediaStreams,Overview,Path")]
        let data = try await send(try makeRequest("Users/\(userId)/Items/\(id)", query: query))
        guard let item = try? JSONDecoder().decode(EmbyItem.self, from: data) else {
            throw EmbyError.decode
        }
        return item
    }

    // MARK: 封面

    func imageURL(for item: EmbyItem, width: Int = 400) -> URL? {
        guard let base else { return nil }
        guard let tag = item.ImageTags?["Primary"] else { return nil }
        var comps = URLComponents(url: base
            .appendingPathComponent("Items")
            .appendingPathComponent(item.Id)
            .appendingPathComponent("Images")
            .appendingPathComponent("Primary"), resolvingAgainstBaseURL: false)
        var qs = [
            URLQueryItem(name: "maxWidth", value: "\(width)"),
            URLQueryItem(name: "quality", value: "90"),
            URLQueryItem(name: "tag", value: tag)
        ]
        if !token.isEmpty { qs.append(URLQueryItem(name: "api_key", value: token)) }
        comps?.queryItems = qs
        return comps?.url
    }

    // MARK: 播放地址

    /// 原始码流直连（static=true，不转码）。适合 VLC / AVPlayer 直接播。
    func streamURL(for item: EmbyItem, source: EmbyMediaSource?) -> URL? {
        guard let base else { return nil }
        var comps = URLComponents(url: base
            .appendingPathComponent("Videos")
            .appendingPathComponent(item.Id)
            .appendingPathComponent("stream"), resolvingAgainstBaseURL: false)
        var qs = [URLQueryItem(name: "static", value: "true")]
        if let source { qs.append(URLQueryItem(name: "MediaSourceId", value: source.Id)) }
        if !token.isEmpty { qs.append(URLQueryItem(name: "api_key", value: token)) }
        comps?.queryItems = qs
        return comps?.url
    }

    func playbackHeaders() -> [String: String] {
        var h = ["User-Agent": "MyPlayer/1.0"]
        if !token.isEmpty { h["X-Emby-Token"] = token }
        return h
    }

    /// 文本字幕（Emby 会把内嵌字幕也转成 srt 提供）
    func subtitleURL(videoId: String, sourceId: String?, streamIndex: Int) -> URL? {
        guard let base else { return nil }
        var comps = URLComponents(url: base
            .appendingPathComponent("Videos")
            .appendingPathComponent(videoId)
            .appendingPathComponent(sourceId ?? videoId)
            .appendingPathComponent("Subtitles")
            .appendingPathComponent("\(streamIndex)")
            .appendingPathComponent("Stream.srt"), resolvingAgainstBaseURL: false)
        if !token.isEmpty { comps?.queryItems = [URLQueryItem(name: "api_key", value: token)] }
        return comps?.url
    }

    func fetchSubtitleText(_ url: URL) async throws -> String {
        var req = URLRequest(url: url)
        req.setValue(authHeader, forHTTPHeaderField: "X-Emby-Authorization")
        if !token.isEmpty { req.setValue(token, forHTTPHeaderField: "X-Emby-Token") }
        let data = try await send(req)
        if let s = String(data: data, encoding: .utf8) { return s }
        let gbk = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let s = String(data: data, encoding: String.Encoding(rawValue: gbk)) { return s }
        return ""
    }

    // MARK: 转成 App 内统一条目

    func entry(for item: EmbyItem) -> WebDAVEntry {
        var name = item.displayName
        if (name as NSString).pathExtension.isEmpty {
            let ext = (item.MediaSources?.first?.Container ?? item.Container ?? "").lowercased()
            if !ext.isEmpty { name += ".\(ext)" }
        }
        return WebDAVEntry(name: name,
                           isDirectory: item.isFolder,
                           size: 0,
                           mimeType: nil,
                           modified: nil,
                           path: item.Id,
                           itemId: item.Id,
                           imageURL: imageURL(for: item, width: 300))
    }
}
