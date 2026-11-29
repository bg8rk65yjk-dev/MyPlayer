import Foundation

// MARK: - 服务器配置

enum ServerKind: String, Codable, CaseIterable, Identifiable {
    case webdav
    case emby
    case jellyfin
    case guangya

    var id: String { rawValue }

    var title: String {
        switch self {
        case .webdav: return "WebDAV"
        case .emby: return "Emby"
        case .jellyfin: return "Jellyfin"
        case .guangya: return "光鸭云盘"
        }
    }

    var isEmbyFamily: Bool { self == .emby || self == .jellyfin }
    var isGuangYa: Bool { self == .guangya }

    /// 添加服务器时的地址示例
    var addressHint: String {
        switch self {
        case .webdav: return "http://192.168.1.10:5244/dav"
        case .emby: return "http://192.168.1.10:8096"
        case .jellyfin: return "http://192.168.1.10:8096"
        case .guangya: return "无需填写地址"
        }
    }
}

struct ServerConfig: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    /// 形如 https://alist.example.com 或 http://192.168.1.10:5244
    var baseURL: String
    var username: String
    var password: String
    var kind: ServerKind = .webdav
    /// Emby / Jellyfin 登录后拿到的 AccessToken
    var token: String = ""
    /// Emby / Jellyfin 的 UserId
    var userId: String = ""
    /// 光鸭云盘 refresh_token
    var refreshToken: String = ""
    /// 光鸭云盘设备 ID（32 位十六进制，本地生成）
    var deviceId: String = ""
    /// 光鸭云盘绑定手机号
    var phoneNumber: String = ""

    var rootPath: String { "/" }

    enum CodingKeys: String, CodingKey {
        case id, name, baseURL, username, password, kind, token, userId
        case refreshToken, deviceId, phoneNumber
    }

    init(id: UUID = UUID(),
         name: String,
         baseURL: String,
         username: String,
         password: String,
         kind: ServerKind = .webdav,
         token: String = "",
         userId: String = "",
         refreshToken: String = "",
         deviceId: String = "",
         phoneNumber: String = "") {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.username = username
        self.password = password
        self.kind = kind
        self.token = token
        self.userId = userId
        self.refreshToken = refreshToken
        self.deviceId = deviceId
        self.phoneNumber = phoneNumber
    }

    /// 老版本存档里没有 kind/token 字段，这里做兼容解码
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "服务器"
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        password = try c.decodeIfPresent(String.self, forKey: .password) ?? ""
        kind = try c.decodeIfPresent(ServerKind.self, forKey: .kind) ?? .webdav
        token = try c.decodeIfPresent(String.self, forKey: .token) ?? ""
        userId = try c.decodeIfPresent(String.self, forKey: .userId) ?? ""
        refreshToken = try c.decodeIfPresent(String.self, forKey: .refreshToken) ?? ""
        deviceId = try c.decodeIfPresent(String.self, forKey: .deviceId) ?? ""
        phoneNumber = try c.decodeIfPresent(String.self, forKey: .phoneNumber) ?? ""
    }
}

// MARK: - 目录项

struct WebDAVEntry: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var isDirectory: Bool
    var size: Int64
    var mimeType: String?
    var modified: Date?
    /// 相对服务器根目录的路径，例如 "/电影/xxx.mp4"；Emby 里存的是条目 Id
    var path: String
    /// Emby / Jellyfin 条目 Id（WebDAV 为 nil）
    var itemId: String? = nil
    /// Emby / Jellyfin 自带封面
    var imageURL: URL? = nil

    var fileExtension: String {
        (name as NSString).pathExtension.lowercased()
    }

    static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "ts", "m2ts",
        "flv", "wmv", "mpg", "mpeg", "rmvb", "iso", "strm"
    ]

    var isPlayableVideo: Bool {
        !isDirectory && Self.videoExtensions.contains(fileExtension)
    }

    var isSubtitle: Bool {
        !isDirectory && ["srt", "ass", "ssa", "vtt"].contains(fileExtension)
    }

    var sizeText: String {
        guard !isDirectory else { return "文件夹" }
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: size)
    }
}

// MARK: - 字幕

struct SubtitleCue: Identifiable {
    let id = UUID()
    var start: Double
    var end: Double
    var text: String
}

// MARK: - 弹幕

struct DanmakuItem: Identifiable {
    let id = UUID()
    var time: Double
    var text: String
    var color: UInt32
}

struct DanmakuAnime: Decodable {
    var animeId: Int
    var bangumiId: String
    var animeTitle: String
}

struct DanmakuSearchResponse: Decodable {
    var animes: [DanmakuAnime]
}

struct DanmakuEpisode: Decodable {
    var episodeId: Int
    var episodeTitle: String
}

struct DanmakuBangumi: Decodable {
    var episodes: [DanmakuEpisode]
}

struct DanmakuBangumiResponse: Decodable {
    var bangumi: DanmakuBangumi
}

// MARK: - 播放记录

struct PlayRecord: Codable {
    var position: Double
    var duration: Double
    var updatedAt: Date
}
