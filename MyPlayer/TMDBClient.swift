import Foundation
import UIKit

// MARK: - 错误类型

enum TMDBClientError: LocalizedError {
    case notConfigured
    case requestFailed(String)
    case decode

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "未填写 TMDB API Key（设置 → 海报墙）"
        case .requestFailed(let s): return "接口请求失败：\(s)"
        case .decode: return "返回数据解析失败"
        }
    }
}

// MARK: - TMDB 客户端

struct TMDBItem: Decodable {
    var mediaType: String?
    var title: String?
    var name: String?
    var originalTitle: String?
    var originalName: String?
    var overview: String?
    var posterPath: String?
    var backdropPath: String?
    var releaseDate: String?
    var firstAirDate: String?
    var voteAverage: Double?

    enum CodingKeys: String, CodingKey {
        case mediaType = "media_type"
        case title
        case name
        case originalTitle = "original_title"
        case originalName = "original_name"
        case overview
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case releaseDate = "release_date"
        case firstAirDate = "first_air_date"
        case voteAverage = "vote_average"
    }

    var displayTitle: String? { title ?? name }
    var originalDisplay: String? { originalTitle ?? originalName }
    var year: String? {
        let d = releaseDate ?? firstAirDate
        guard let d, d.count >= 4 else { return nil }
        return String(d.prefix(4))
    }
}

struct TMDBSearchResponse: Decodable {
    var results: [TMDBItem]
}

final class TMDBClient {
    static let shared = TMDBClient()

    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()

    private var key: String {
        UserDefaults.standard.string(forKey: "mp.tmdb.key") ?? ""
    }

    private var apiBase: String {
        let v = (UserDefaults.standard.string(forKey: "mp.tmdb.base") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? "https://api.themoviedb.org" : v
    }

    private var imageBase: String {
        let v = (UserDefaults.standard.string(forKey: "mp.tmdb.imagebase") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? "https://image.tmdb.org" : v
    }

    func apiKey() -> String { key }
    func isConfigured() -> Bool { !key.isEmpty }

    static func imageURL(_ path: String, width: Int = 342) -> URL? {
        let base = (UserDefaults.standard.string(forKey: "mp.tmdb.imagebase") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let b = base.isEmpty ? "https://image.tmdb.org" : base
        return URL(string: "\(b)/p/w\(width)\(path)")
    }

    // MARK: 搜索

    /// 按关键词搜索，返回候选列表（供手动挑选）
    func searchResults(query: String) async throws -> [MediaMeta] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard isConfigured() else { throw TMDBClientError.notConfigured }
        guard var comps = URLComponents(string: "\(apiBase)/3/search/multi") else {
            throw TMDBClientError.requestFailed("地址无效")
        }
        comps.queryItems = [
            .init(name: "api_key", value: key),
            .init(name: "language", value: "zh-CN"),
            .init(name: "include_adult", value: "false"),
            .init(name: "query", value: trimmed)
        ]
        guard let url = comps.url else { throw TMDBClientError.requestFailed("地址无效") }

        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await session.data(from: url)
        } catch {
            throw TMDBClientError.requestFailed(error.localizedDescription)
        }

        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw TMDBClientError.requestFailed("HTTP \(code)")
        }

        guard let decoded = try? JSONDecoder().decode(TMDBSearchResponse.self, from: data) else {
            throw TMDBClientError.decode
        }

        return decoded.results.enumerated().compactMap { idx, item in
            guard item.displayTitle != nil else { return nil }
            return Self.map(item, id: "tmdb-\(idx)")
        }
    }

    /// 自动刮削：优先取带海报的第一条
    func searchMeta(query: String) async throws -> MediaMeta? {
        let results = try await searchResults(query: query)
        if let withPoster = results.first(where: { $0.posterPath != nil }) {
            return withPoster
        }
        return results.first
    }

    private static func map(_ item: TMDBItem, id: String) -> MediaMeta {
        var m = MediaMeta(id: id, title: item.displayTitle ?? "未命名")
        m.originalTitle = item.originalDisplay ?? ""
        m.year = item.year ?? ""
        m.overview = item.overview ?? ""
        m.rating = item.voteAverage
        m.posterPath = item.posterPath
        m.backdropPath = item.backdropPath
        return m
    }
}

// MARK: - 海报缓存（内存 + 磁盘）

final class PosterCache {
    static let shared = PosterCache()

    private let memory = NSCache<NSString, UIImage>()
    private let dir: URL

    private init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("Posters", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        memory.countLimit = 200
    }

    func image(urlString: String) async -> UIImage? {
        let key = urlString as NSString
        if let cached = memory.object(forKey: key) { return cached }

        let fileName = String(urlString.hashValue) + ".jpg"
        let fileURL = dir.appendingPathComponent(fileName)

        if let data = try? Data(contentsOf: fileURL), let img = UIImage(data: data) {
            memory.setObject(img, forKey: key)
            return img
        }

        guard let url = URL(string: urlString) else { return nil }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let img = UIImage(data: data) else { return nil }

        memory.setObject(img, forKey: key)
        try? data.write(to: fileURL)
        return img
    }
}
