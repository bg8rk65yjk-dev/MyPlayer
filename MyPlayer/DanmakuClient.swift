import Foundation

/// 兼容弹弹play 接口规范的弹幕服务（danmu_api / LogVar 等）
final class DanmakuClient {
    let base: String
    private let session: URLSession

    init(base: String) {
        var b = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while b.hasSuffix("/") { b.removeLast() }
        self.base = b
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.waitsForConnectivity = true
        self.session = URLSession(configuration: config,
                                  delegate: InsecureSessionDelegate(),
                                  delegateQueue: nil)
    }

    private func get(_ path: String) async throws -> Data {
        guard let url = URL(string: base + path) else { throw WebDAVError.badURL }
        var req = URLRequest(url: url)
        req.setValue("MyPlayer/1.0", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            if http.statusCode == 401 { throw WebDAVError.unauthorized }
            throw WebDAVError.server(http.statusCode)
        }
        return data
    }

    /// 按标题搜索番剧/影片
    func search(keyword: String) async throws -> [DanmakuAnime] {
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let data = try await get("/api/v2/search/anime?keyword=\(encoded)")
        if let resp = try? JSONDecoder().decode(DanmakuSearchResponse.self, from: data) {
            return resp.animes
        }
        return []
    }

    /// 取该条目的集数列表
    func episodes(bangumiId: String) async throws -> [DanmakuEpisode] {
        let encoded = bangumiId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? bangumiId
        let data = try await get("/api/v2/bangumi/\(encoded)")
        if let resp = try? JSONDecoder().decode(DanmakuBangumiResponse.self, from: data) {
            return resp.bangumi.episodes
        }
        return []
    }

    /// 取某一集的弹幕（XML）
    func comments(episodeId: Int) async throws -> [DanmakuItem] {
        let data = try await get("/api/v2/comment/\(episodeId)?withRelated=true&format=xml")
        return DanmakuXMLParser.parse(data)
    }

    /// 一站式：标题 + 集数序号 → 弹幕
    func fetch(title: String, episode: Int?) async throws -> [DanmakuItem] {
        let animes = try await search(keyword: title)
        guard let anime = animes.first else { return [] }
        let eps = try await episodes(bangumiId: anime.bangumiId)
        guard !eps.isEmpty else { return [] }
        var target = eps.first!
        if let episode, episode > 0, episode <= eps.count {
            target = eps[episode - 1]
        }
        return try await comments(episodeId: target.episodeId)
    }
}

// MARK: - XML 解析

final class DanmakuXMLParser: NSObject, XMLParserDelegate {
    private var items: [DanmakuItem] = []
    private var currentText = ""
    private var currentTime: Double = 0
    private var currentColor: UInt32 = 0xFFFFFF

    static func parse(_ data: Data) -> [DanmakuItem] {
        let p = DanmakuXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = p
        parser.parse()
        return p.items
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributes: [String: String] = [:]) {
        guard elementName.lowercased() == "d" else { return }
        currentText = ""
        currentTime = 0
        currentColor = 0xFFFFFF
        if let p = attributes["p"] {
            let f = p.components(separatedBy: ",")
            if f.count > 0, let t = Double(f[0]) { currentTime = t }
            if f.count > 3, let c = UInt32(f[3]) { currentColor = c }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        guard elementName.lowercased() == "d" else { return }
        let t = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        items.append(DanmakuItem(time: currentTime, text: t, color: currentColor))
    }
}
