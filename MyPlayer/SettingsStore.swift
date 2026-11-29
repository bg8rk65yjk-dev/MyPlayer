import Foundation
import Combine

@MainActor
final class SettingsStore: ObservableObject {

    @Published var servers: [ServerConfig] = [] { didSet { saveServers() } }

    /// 弹幕 API 根地址，例如 https://xxx.hf.space/你的TOKEN
    @Published var danmakuAPI: String = "" { didSet { defaults.set(danmakuAPI, forKey: Keys.danmaku) } }

    @Published var danmakuEnabled: Bool = true { didSet { defaults.set(danmakuEnabled, forKey: Keys.danmakuOn) } }

    @Published var subtitleFontSize: Double = 18 { didSet { defaults.set(subtitleFontSize, forKey: Keys.fontSize) } }

    @Published var subtitleBottomInset: Double = 60 { didSet { defaults.set(subtitleBottomInset, forKey: Keys.subInset) } }

    @Published var subtitleDelay: Double = 0 { didSet { defaults.set(subtitleDelay, forKey: Keys.subDelay) } }

    /// TMDB v3 API Key（海报墙用）
    @Published var tmdbKey: String = "" { didSet { defaults.set(tmdbKey, forKey: "mp.tmdb.key") } }

    /// TMDB API 镜像地址（官方不通时填代理）
    @Published var tmdbBase: String = "" { didSet { defaults.set(tmdbBase, forKey: "mp.tmdb.base") } }

    /// TMDB 图片镜像地址
    @Published var tmdbImageBase: String = "" { didSet { defaults.set(tmdbImageBase, forKey: "mp.tmdb.imagebase") } }

    /// 局域网直连地址（用于“本地/直链”播放）
    @Published var preferDirectURL: Bool = true

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let servers = "mp.servers"
        static let danmaku = "mp.danmaku.api"
        static let danmakuOn = "mp.danmaku.on"
        static let fontSize = "mp.sub.font"
        static let subInset = "mp.sub.inset"
        static let subDelay = "mp.sub.delay"
        static let records = "mp.records"
    }

    init() {
        load()
    }

    // MARK: 服务器

    private func saveServers() {
        guard let data = try? JSONEncoder().encode(servers) else { return }
        defaults.set(data, forKey: Keys.servers)
    }

    private func load() {
        if let data = defaults.data(forKey: Keys.servers),
           let list = try? JSONDecoder().decode([ServerConfig].self, from: data) {
            servers = list
        }
        danmakuAPI = defaults.string(forKey: Keys.danmaku) ?? ""
        tmdbKey = defaults.string(forKey: "mp.tmdb.key") ?? ""
        tmdbBase = defaults.string(forKey: "mp.tmdb.base") ?? ""
        tmdbImageBase = defaults.string(forKey: "mp.tmdb.imagebase") ?? ""
        if defaults.object(forKey: Keys.danmakuOn) != nil {
            danmakuEnabled = defaults.bool(forKey: Keys.danmakuOn)
        }
        if let v = defaults.object(forKey: Keys.fontSize) as? Double { subtitleFontSize = v }
        if let v = defaults.object(forKey: Keys.subInset) as? Double { subtitleBottomInset = v }
        if let v = defaults.object(forKey: Keys.subDelay) as? Double { subtitleDelay = v }
    }

    // MARK: 播放记录

    func saveRecord(key: String, position: Double, duration: Double) {
        var all = allRecords()
        all[key] = PlayRecord(position: position, duration: duration, updatedAt: Date())
        if let data = try? JSONEncoder().encode(all) {
            defaults.set(data, forKey: Keys.records)
        }
    }

    func record(for key: String) -> PlayRecord? {
        allRecords()[key]
    }

    func clearRecord(for key: String) {
        var all = allRecords()
        all.removeValue(forKey: key)
        if let data = try? JSONEncoder().encode(all) {
            defaults.set(data, forKey: Keys.records)
        }
    }

    private func allRecords() -> [String: PlayRecord] {
        guard let data = defaults.data(forKey: Keys.records),
              let dict = try? JSONDecoder().decode([String: PlayRecord].self, from: data) else {
            return [:]
        }
        return dict
    }
}
