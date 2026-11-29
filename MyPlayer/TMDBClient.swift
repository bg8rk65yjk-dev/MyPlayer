import Foundation
import UIKit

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

    func apiKey() -> String { key }
    func isConfigured() -> Bool { !key.isEmpty }

    /// 按标题搜索，返回海报路径（/abc.jpg）
    func posterPath(title: String) async -> (path: String, year: String?, score: Double?)? {
        guard isConfigured() else { return nil }
        guard var comps = URLComponents(string: "https://api.themoviedb.org/3/search/multi") else { return nil }
        comps.queryItems = [
            .init(name: "api_key", value: key),
            .init(name: "language", value: "zh-CN"),
            .init(name: "include_adult", value: "false"),
            .init(name: "query", value: title)
        ]
        guard let url = comps.url else { return nil }

        guard let (data, resp) = try? await session.data(from: url),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(TMDBSearchResponse.self, from: data) else {
            return nil
        }

        for item in decoded.results {
            if let p = item.posterPath {
                return (p, item.year, item.voteAverage)
            }
        }
        return nil
    }

    static func imageURL(_ path: String, width: Int = 342) -> URL? {
        URL(string: "https://image.tmdb.org/t/p/w\(width)\(path)")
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

// MARK: - 完整元数据刮削

extension TMDBClient {

    /// 按关键词搜索，返回候选列表（供手动挑选）
    func searchResults(query: String) async -> [MediaMeta] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isConfigured(), !trimmed.isEmpty else { return [] }
        guard var comps = URLComponents(string: "https://api.themoviedb.org/3/search/multi") else { return [] }
        comps.queryItems = [
            .init(name: "api_key", value: key),
            .init(name: "language", value: "zh-CN"),
            .init(name: "include_adult", value: "false"),
            .init(name: "query", value: trimmed)
        ]
        guard let url = comps.url else { return [] }

        guard let (data, resp) = try? await session.data(from: url),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(TMDBSearchResponse.self, from: data) else {
            return []
        }
        return decoded.results.enumerated().compactMap { idx, item in
            guard item.displayTitle != nil else { return nil }
            return Self.map(item, id: "tmdb-\(idx)")
        }
    }

    /// 自动刮削：优先取带海报的第一条
    func searchMeta(query: String) async -> MediaMeta? {
        let results = await searchResults(query: query)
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
