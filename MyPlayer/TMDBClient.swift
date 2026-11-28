import Foundation
import UIKit

// MARK: - TMDB 客户端

struct TMDBItem: Decodable {
    var mediaType: String?
    var title: String?
    var name: String?
    var posterPath: String?
    var releaseDate: String?
    var firstAirDate: String?
    var voteAverage: Double?

    enum CodingKeys: String, CodingKey {
        case mediaType = "media_type"
        case title
        case name
        case posterPath = "poster_path"
        case releaseDate = "release_date"
        case firstAirDate = "first_air_date"
        case voteAverage = "vote_average"
    }

    var displayTitle: String? { title ?? name }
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
        c.timeoutIntervalForRequest = 15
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
