import Foundation
import UIKit

// MARK: - 影视元数据（刮削结果 + 手动编辑）

struct MediaMeta: Codable, Identifiable, Hashable {
    var id: String
    /// 展示片名（可手动改）
    var title: String
    var originalTitle: String = ""
    var year: String = ""
    var overview: String = ""
    var genres: [String] = []
    var rating: Double? = nil
    /// TMDB 海报路径 /abc.jpg
    var posterPath: String? = nil
    /// TMDB 背景图路径
    var backdropPath: String? = nil
    /// 本地自定义海报文件名（Documents/Covers 下）
    var posterFile: String? = nil
    /// 本地自定义背景图文件名
    var backdropFile: String? = nil
    /// 是否被手动编辑过（手动编辑后不再被自动刮削覆盖）
    var editedManually: Bool = false
    var scrapedAt: Date = Date()
    /// 剧集集数（S01E02 / 第X集 识别结果）
    var episode: Int? = nil

    enum CodingKeys: String, CodingKey {
        case id, title, originalTitle, year, overview, genres, rating
        case posterPath, backdropPath, posterFile, backdropFile
        case editedManually, scrapedAt, episode
    }

    init(id: String, title: String) {
        self.id = id
        self.title = title
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        originalTitle = try c.decodeIfPresent(String.self, forKey: .originalTitle) ?? ""
        year = try c.decodeIfPresent(String.self, forKey: .year) ?? ""
        overview = try c.decodeIfPresent(String.self, forKey: .overview) ?? ""
        genres = try c.decodeIfPresent([String].self, forKey: .genres) ?? []
        rating = try c.decodeIfPresent(Double.self, forKey: .rating)
        posterPath = try c.decodeIfPresent(String.self, forKey: .posterPath)
        backdropPath = try c.decodeIfPresent(String.self, forKey: .backdropPath)
        posterFile = try c.decodeIfPresent(String.self, forKey: .posterFile)
        backdropFile = try c.decodeIfPresent(String.self, forKey: .backdropFile)
        editedManually = try c.decodeIfPresent(Bool.self, forKey: .editedManually) ?? false
        scrapedAt = try c.decodeIfPresent(Date.self, forKey: .scrapedAt) ?? Date()
        episode = try c.decodeIfPresent(Int.self, forKey: .episode)
    }

    var genreText: String { genres.joined(separator: " / ") }

    var ratingText: String? {
        guard let r = rating, r > 0 else { return nil }
        return String(format: "%.1f", r)
    }

    var episodeText: String? {
        guard let ep = episode else { return nil }
        return "第 \(ep) 集"
    }
}

// MARK: - 元数据本地存储

@MainActor
final class MetaStore: ObservableObject {
    static let shared = MetaStore()

    @Published private var map: [String: MediaMeta] = [:]

    private let defaults = UserDefaults.standard
    private let key = "mp.media.meta"
    private let coversDir: URL

    init() {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        coversDir = base.appendingPathComponent("Covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: coversDir, withIntermediateDirectories: true)
        if let data = defaults.data(forKey: key),
           let dict = try? JSONDecoder().decode([String: MediaMeta].self, from: data) {
            map = dict
        }
    }

    // MARK: 键

    static func makeKey(server: ServerConfig, entry: WebDAVEntry) -> String {
        let ref = entry.itemId ?? entry.path
        return "\(server.id.uuidString)|\(ref)"
    }

    func meta(for server: ServerConfig, entry: WebDAVEntry) -> MediaMeta? {
        map[Self.makeKey(server: server, entry: entry)]
    }

    func save(_ meta: MediaMeta) {
        map[meta.id] = meta
        persist()
    }

    func remove(key: String) {
        map.removeValue(forKey: key)
        persist()
    }

    /// 清除自定义海报 / 背景，恢复成刮削默认图
    func clearPoster(key: String) {
        guard var m = map[key] else { return }
        if let f = m.posterFile { try? FileManager.default.removeItem(at: coverURL(f)) }
        m.posterFile = nil
        map[key] = m
        persist()
    }

    func clearBackdrop(key: String) {
        guard var m = map[key] else { return }
        if let f = m.backdropFile { try? FileManager.default.removeItem(at: coverURL(f)) }
        m.backdropFile = nil
        map[key] = m
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(map) {
            defaults.set(data, forKey: key)
        }
    }

    // MARK: 本地封面图

    private func coverURL(_ fileName: String) -> URL {
        coversDir.appendingPathComponent(fileName)
    }

    func loadImage(fileName: String?) -> UIImage? {
        guard let fileName else { return nil }
        guard let data = try? Data(contentsOf: coverURL(fileName)) else { return nil }
        return UIImage(data: data)
    }

    /// 保存图片（自动缩放到长边 720），返回文件名
    @discardableResult
    func saveImage(_ image: UIImage, role: String) -> String {
        let maxSide: CGFloat = 720
        var size = image.size
        if size.width > maxSide || size.height > maxSide {
            let scale = min(maxSide / size.width, maxSide / size.height)
            size = CGSize(width: size.width * scale, height: size.height * scale)
        }
        let renderer = UIGraphicsImageRenderer(size: size)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let data = resized.jpegData(compressionQuality: 0.8) else { return "" }
        let fileName = "\(role)-\(UUID().uuidString).jpg"
        try? data.write(to: coverURL(fileName))
        return fileName
    }

    // MARK: 批量刮削

    /// 遍历当前目录视频，按剧名刮削；手动编辑过的条目跳过。
    @MainActor
    static func scrapeAll(entries: [WebDAVEntry],
                          server: ServerConfig,
                          store: MetaStore) async -> (done: Int, missed: Int, error: String?) {
        var done = 0
        var missed = 0
        var lastError: String?
        for e in entries where e.isPlayableVideo {
            if let existing = store.meta(for: server, entry: e), existing.editedManually {
                continue
            }
            let guess = TitleGuesser.parse(e.name)
            do {
                guard let found = try await TMDBClient.shared.searchMeta(query: guess.title) else {
                    missed += 1
                    continue
                }
                var m = found
                m.id = makeKey(server: server, entry: e)
                m.episode = guess.episode
                store.save(m)
                done += 1
            } catch {
                lastError = error.localizedDescription
                missed += 1
            }
        }
        return (done, missed, lastError)
    }
}
