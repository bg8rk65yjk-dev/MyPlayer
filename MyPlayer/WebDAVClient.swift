import Foundation

enum WebDAVError: LocalizedError {
    case badURL
    case unauthorized
    case notFound
    case server(Int)
    case malformedXML

    var errorDescription: String? {
        switch self {
        case .badURL: return "服务器地址格式不对，需要形如 https://example.com 或 http://192.168.1.10:5244"
        case .unauthorized: return "账号或密码错误（401）"
        case .notFound: return "路径不存在（404）"
        case .server(let code): return "服务器返回错误码 \(code)"
        case .malformedXML: return "无法解析服务器返回的目录结构"
        }
    }
}

/// 允许自签证书（Alist 常用 https + 自签，或被反代证书不规范）
final class InsecureSessionDelegate: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

final class WebDAVClient {
    let server: ServerConfig
    private let session: URLSession

    init(server: ServerConfig) {
        self.server = server
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        config.waitsForConnectivity = true
        self.session = URLSession(configuration: config,
                                  delegate: InsecureSessionDelegate(),
                                  delegateQueue: nil)
    }

    // MARK: - URL 拼接

    var baseURL: URL? {
        var s = server.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.lowercased().hasPrefix("http") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        return URL(string: s)
    }

    func url(for path: String) -> URL? {
        guard let base = baseURL else { return nil }
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let encoded = trimmed
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        if encoded.isEmpty { return base }
        return URL(string: base.absoluteString + "/" + encoded)
    }

    private var authValue: String? {
        guard !server.username.isEmpty else { return nil }
        let raw = "\(server.username):\(server.password)"
        guard let data = raw.data(using: .utf8) else { return nil }
        return "Basic " + data.base64EncodedString()
    }

    private func applyAuth(_ req: inout URLRequest) {
        if let a = authValue { req.setValue(a, forHTTPHeaderField: "Authorization") }
        req.setValue("MyPlayer/1.0", forHTTPHeaderField: "User-Agent")
    }

    // MARK: - 列目录（WebDAV PROPFIND Depth 1）

    func list(path: String) async throws -> [WebDAVEntry] {
        guard let url = url(for: path) else { throw WebDAVError.badURL }

        var req = URLRequest(url: url)
        req.httpMethod = "PROPFIND"
        req.setValue("1", forHTTPHeaderField: "Depth")
        req.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        applyAuth(&req)

        let body = """
        <?xml version="1.0" encoding="utf-8"?>
        <d:propfind xmlns:d="DAV:">
          <d:prop>
            <d:displayname/>
            <d:getcontentlength/>
            <d:getcontenttype/>
            <d:getlastmodified/>
            <d:resourcetype/>
          </d:prop>
        </d:propfind>
        """.data(using: .utf8)
        req.httpBody = body

        let (data, response) = try await session.data(for: req)
        try Self.validate(response)

        let parser = WebDAVMultiStatusParser(basePath: Self.basePathComponent(of: server.baseURL),
                                             requestedPath: path)
        parser.parse(data)

        // 去掉自身条目
        let selfPath = path.hasSuffix("/") ? path : path + "/"
        return parser.entries
            .filter { !Self.normalize($0.path).hasSuffix(Self.normalize(selfPath)) || $0.isDirectory == false }
            .filter { $0.name != "" }
            .sorted { a, b in
                if a.isDirectory != b.isDirectory { return a.isDirectory }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }

    private static func normalize(_ p: String) -> String {
        var s = p
        while s.hasSuffix("/") && s.count > 1 { s.removeLast() }
        return s.isEmpty ? "/" : s
    }

    private static func basePathComponent(of base: String) -> String {
        guard let u = URL(string: base), !u.path.isEmpty, u.path != "/" else { return "" }
        var p = u.path
        while p.hasSuffix("/") { p.removeLast() }
        return p
    }

    // MARK: - 下载文本文件（字幕等）

    func fetchText(path: String) async throws -> String {
        guard let url = url(for: path) else { throw WebDAVError.badURL }
        var req = URLRequest(url: url)
        applyAuth(&req)
        let (data, response) = try await session.data(for: req)
        try Self.validate(response)
        // 字幕可能是 GBK
        if let s = String(data: data, encoding: .utf8) { return s }
        let gbk = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let s = String(data: data, encoding: String.Encoding(rawValue: gbk)) { return s }
        return String(data: data, encoding: .utf8) ?? ""
    }

    // MARK: - 播放请求头

    func playbackHeaders() -> [String: String] {
        var h: [String: String] = [:]
        if let a = authValue { h["Authorization"] = a }
        h["User-Agent"] = "MyPlayer/1.0"
        // 供 VLC 内核把账号内嵌到 URL（VLC 不走 Authorization 头）
        if !server.username.isEmpty {
            h["X-User"] = server.username
            h["X-Pass"] = server.password
        }
        return h
    }

    // MARK: - 校验

    static func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        switch http.statusCode {
        case 200..<300, 207: return
        case 401: throw WebDAVError.unauthorized
        case 404: throw WebDAVError.notFound
        default: throw WebDAVError.server(http.statusCode)
        }
    }
}

// MARK: - PROPFIND 解析

private final class WebDAVMultiStatusParser: NSObject, XMLParserDelegate {
    private let basePath: String
    private let requestedPath: String
    private(set) var entries: [WebDAVEntry] = []

    private var currentElement = ""
    private var currentHref = ""
    private var currentDisplayName = ""
    private var currentLength: Int64 = 0
    private var currentType: String?
    private var currentModified: Date?
    private var isCollection = false
    private var insideResponse = false

    init(basePath: String, requestedPath: String) {
        self.basePath = basePath
        self.requestedPath = requestedPath
    }

    func parse(_ data: Data) {
        let p = XMLParser(data: data)
        p.delegate = self
        p.parse()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        currentElement = elementName.lowercased()
        if currentElement == "response" {
            insideResponse = true
            currentHref = ""
            currentDisplayName = ""
            currentLength = 0
            currentType = nil
            currentModified = nil
            isCollection = false
        }
        if currentElement == "collection" { isCollection = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard insideResponse else { return }
        switch currentElement {
        case "href": currentHref += string
        case "displayname": currentDisplayName += string
        case "getcontentlength": currentLength = Int64(string.trimmingCharacters(in: .whitespacesAndNewlines)) ?? currentLength
        case "getcontenttype": currentType = string.trimmingCharacters(in: .whitespacesAndNewlines)
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        let name = elementName.lowercased()
        if name == "response" && insideResponse {
            insideResponse = false
            appendEntry()
        }
        currentElement = ""
    }

    private func appendEntry() {
        guard let decoded = currentHref.removingPercentEncoding else { return }
        guard var comps = URLComponents(string: decoded) else { return }
        var path = comps.path
        if path.isEmpty { path = "/" }

        // 去掉 baseURL 里自带的路径前缀（如 /dav）
        if !basePath.isEmpty, path.hasPrefix(basePath) {
            path.removeFirst(basePath.count)
        }
        if path.isEmpty { path = "/" }

        let name = currentDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = name.isEmpty
            ? (path as NSString).lastPathComponent
            : name

        var modified: Date?
        modified = nil
        _ = comps // 避免未使用警告

        entries.append(WebDAVEntry(
            name: finalName,
            isDirectory: isCollection,
            size: currentLength,
            mimeType: currentType,
            modified: modified,
            path: path
        ))
    }
}
