import Foundation

// MARK: - 光鸭云盘（迅雷）客户端
// 端点参考 alist 开源驱动 drivers/guangyapan：
//   account: https://account.guangyapan.com
//   api:     https://api.guangyapan.com

enum GuangYaError: LocalizedError {
    case emptyToken
    case http(Int)
    case api(String)
    case decode
    case emptyURL

    var errorDescription: String? {
        switch self {
        case .emptyToken: return "缺少 access_token / refresh_token"
        case .http(let c): return "服务器返回错误码 \(c)"
        case .api(let m): return m
        case .decode: return "服务器返回的数据无法解析"
        case .emptyURL: return "下载直链为空"
        }
    }
}

struct GuangYaTask: Identifiable, Decodable {
    let taskId: String
    let fileName: String
    let totalSize: Int64?
    let status: Int?
    let createTime: Int64?
    let res: String?
    let progress: Int?
    let fileId: String?

    var id: String { taskId }

    var statusText: String {
        switch status ?? 0 {
        case 0: return "排队中"
        case 1: return "下载中"
        case 2: return "已完成"
        case 3: return "失败"
        case 4: return "已取消"
        default: return "状态 \(status ?? 0)"
        }
    }
}

final class GuangYaClient {

    private static let accountBase = "https://account.guangyapan.com"
    private static let apiBase = "https://api.guangyapan.com"
    private static let clientID = "aMe-8VSlkrbQXpUR"

    let server: ServerConfig
    var deviceId: String { devID }
    var currentAccessToken: String { accessToken }
    var currentRefreshToken: String { refreshToken }
    private let session: URLSession
    private var accessToken: String
    private var refreshToken: String
    private let devID: String
    private var captchaToken: String = ""

    /// 刷新后回写新 token 到本地配置
    var onTokensUpdate: ((String, String) -> Void)?

    init(server: ServerConfig) {
        self.server = server
        self.accessToken = server.token
        self.refreshToken = server.refreshToken
        var dev = server.deviceId
        if dev.isEmpty {
            dev = Self.makeDeviceID()
        }
        self.devID = dev
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        self.session = URLSession(configuration: config,
                                  delegate: InsecureSessionDelegate(),
                                  delegateQueue: nil)
    }

    private static func makeDeviceID() -> String {
        let key = "mp.gy.deviceid"
        if let v = UserDefaults.standard.string(forKey: key), v.count == 32 { return v }
        let v = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        UserDefaults.standard.set(v, forKey: key)
        return v
    }

    // MARK: - 请求

    private func buildRequest(base: String, path: String, method: String,
                              body: [String: Any]?, auth: Bool) throws -> URLRequest {
        guard let url = URL(string: base + path) else { throw GuangYaError.decode }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue(devID, forHTTPHeaderField: "Did")
        req.setValue("4", forHTTPHeaderField: "Dt")
        if base == Self.accountBase {
            req.setValue("chrome%2F147.0.0.0", forHTTPHeaderField: "X-Device-Model")
            req.setValue("PC-Chrome", forHTTPHeaderField: "X-Device-Name")
            req.setValue("wdi10." + devID + "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx", forHTTPHeaderField: "X-Device-Sign")
            req.setValue("NONE", forHTTPHeaderField: "X-Net-Work-Type")
            req.setValue("MacIntel", forHTTPHeaderField: "X-OS-Version")
            req.setValue("1", forHTTPHeaderField: "X-Platform-Version")
            req.setValue("301", forHTTPHeaderField: "X-Protocol-Version")
            req.setValue("NONE", forHTTPHeaderField: "X-Provider-Name")
            req.setValue("9.0.2", forHTTPHeaderField: "X-SDK-Version")
            req.setValue(Self.clientID, forHTTPHeaderField: "X-Client-Id")
            req.setValue("0.0.1", forHTTPHeaderField: "X-Client-Version")
            req.setValue(devID, forHTTPHeaderField: "X-Device-Id")
            if !captchaToken.isEmpty {
                req.setValue(captchaToken, forHTTPHeaderField: "X-Captcha-Token")
            }
        }
        if auth {
            req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    private func send<T: Decodable>(_ req: URLRequest, as type: T.Type) async throws -> T {
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw GuangYaError.decode }
        switch http.statusCode {
        case 200..<300: break
        case 401, 403: throw GuangYaError.http(http.statusCode)
        default: throw GuangYaError.http(http.statusCode)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw GuangYaError.decode
        }
    }

    // MARK: - 鉴权

    private func ensureToken() async throws {
        if !accessToken.isEmpty { return }
        if refreshToken.isEmpty { throw GuangYaError.emptyToken }
        try await refresh()
    }

    @discardableResult
    func refresh() async throws -> (access: String, refresh: String) {
        guard !refreshToken.isEmpty else { throw GuangYaError.emptyToken }
        let req = try buildRequest(base: Self.accountBase,
                                   path: "/v1/auth/token",
                                   method: "POST",
                                   body: ["client_id": Self.clientID,
                                          "grant_type": "refresh_token",
                                          "refresh_token": refreshToken],
                                   auth: false)
        let resp: GYTokenResp = try await send(req, as: GYTokenResp.self)
        guard let access = resp.access_token, !access.isEmpty else {
            throw GuangYaError.api(resp.error_description ?? resp.error ?? "刷新令牌失败")
        }
        accessToken = access
        if let r = resp.refresh_token, !r.isEmpty { refreshToken = r }
        onTokensUpdate?(accessToken, refreshToken)
        return (accessToken, refreshToken)
    }

    /// 测试连接：拉取当前用户
    func me() async throws -> String {
        try await ensureToken()
        let req = try buildRequest(base: Self.accountBase,
                                   path: "/v1/user/me",
                                   method: "GET", body: nil, auth: true)
        let resp: GYMe = try await send(req, as: GYMe.self)
        return resp.sub ?? "已登录"
    }

    // MARK: - 短信验证码登录

    static func normalizePhone(_ phone: String) -> String {
        let p = phone.replacingOccurrences(of: " ", with: "")
        if p.hasPrefix("+") { return p }
        let digits = p.filter { $0.isNumber }
        if digits.count == 11 { return "+86 " + digits }
        return p
    }

    private func ensureCaptcha(phone: String) async {
        do {
            let phone = Self.normalizePhone(phone)
            let req = try buildRequest(base: Self.accountBase,
                                       path: "/v1/shield/captcha/init",
                                       method: "POST",
                                       body: ["client_id": Self.clientID,
                                              "action": "POST:/v1/auth/verification",
                                              "device_id": devID,
                                              "meta": ["username": phone,
                                                       "phone_number": phone,
                                                       "VERIFICATION_PHONE": phone]],
                                       auth: false)
            let resp: GYCaptchaResp = try await send(req, as: GYCaptchaResp.self)
            if let t = resp.captcha_token, !t.isEmpty { captchaToken = t }
        } catch { /* 风控 init 失败不阻断，继续尝试发送 */ }
    }

    /// 发送短信验证码，返回 verification_id
    func sendVerificationCode(phone: String) async throws -> String {
        await ensureCaptcha(phone: phone)
        let req = try buildRequest(base: Self.accountBase,
                                   path: "/v1/auth/verification",
                                   method: "POST",
                                   body: ["phone_number": Self.normalizePhone(phone),
                                          "target": "ANY",
                                          "client_id": Self.clientID],
                                   auth: false)
        let resp: GYVerificationResp = try await send(req, as: GYVerificationResp.self)
        guard let vid = resp.verification_id, !vid.isEmpty else {
            throw GuangYaError.api(resp.error_description ?? resp.error ?? "获取验证码失败")
        }
        return vid
    }

    /// 验证码 + verification_id 登录，换 access/refresh token
    func loginWithSMS(phone: String, code: String, verificationId: String) async throws -> (access: String, refresh: String) {
        let vreq = try buildRequest(base: Self.accountBase,
                                    path: "/v1/auth/verification/verify",
                                    method: "POST",
                                    body: ["verification_id": verificationId,
                                           "verification_code": code,
                                           "client_id": Self.clientID],
                                    auth: false)
        let vresp: GYVerifyResp = try await send(vreq, as: GYVerifyResp.self)
        guard let vtoken = vresp.verification_token, !vtoken.isEmpty else {
            throw GuangYaError.api(vresp.error_description ?? vresp.error ?? "验证码错误或已过期")
        }
        let sreq = try buildRequest(base: Self.accountBase,
                                    path: "/v1/auth/signin",
                                    method: "POST",
                                    body: ["verification_code": code,
                                           "verification_token": vtoken,
                                           "username": Self.normalizePhone(phone),
                                           "client_id": Self.clientID],
                                    auth: false)
        let out: GYTokenResp = try await send(sreq, as: GYTokenResp.self)
        guard let access = out.access_token, !access.isEmpty else {
            throw GuangYaError.api(out.error_description ?? out.error ?? "登录失败")
        }
        accessToken = access
        if let r = out.refresh_token, !r.isEmpty { refreshToken = r }
        onTokensUpdate?(accessToken, refreshToken)
        return (accessToken, refreshToken)
    }

    // MARK: - 文件

    func list(parentId: String) async throws -> [WebDAVEntry] {
        try await ensureToken()
        let req = try buildRequest(base: Self.apiBase,
                                   path: "/userres/v1/file/get_file_list",
                                   method: "POST",
                                   body: ["parentId": parentId,
                                          "page": 0,
                                          "pageSize": 100,
                                          "orderBy": 3,
                                          "sortType": 1,
                                          "fileTypes": []],
                                   auth: true)
        let resp: GYListResp = try await send(req, as: GYListResp.self)
        let list = resp.data?.list ?? []
        return list.map { item in
            let isFolder = item.resType == 2
            let modified = item.utime.flatMap { Date(timeIntervalSince1970: TimeInterval($0)) }
            return WebDAVEntry(name: item.fileName,
                               isDirectory: isFolder,
                               size: item.fileSize ?? 0,
                               mimeType: nil,
                               modified: modified,
                               path: item.fileId,
                               itemId: item.fileId,
                               imageURL: nil)
        }
    }

    func downloadURL(fileId: String) async throws -> URL {
        try await ensureToken()
        let req = try buildRequest(base: Self.apiBase,
                                   path: "/nd.bizuserres.s/v1/get_res_download_url",
                                   method: "POST",
                                   body: ["fileId": fileId],
                                   auth: true)
        let resp: GYDownloadResp = try await send(req, as: GYDownloadResp.self)
        let raw = (resp.data?.signedURL ?? "").isEmpty
            ? (resp.data?.downloadUrl ?? "")
            : (resp.data?.signedURL ?? "")
        guard let url = URL(string: raw) else { throw GuangYaError.emptyURL }
        return url
    }

    // MARK: - 转存（复制到根目录）

    func copyToRoot(fileId: String) async throws {
        try await ensureToken()
        let req = try buildRequest(base: Self.apiBase,
                                   path: "/nd.bizuserres.s/v1/file/copy_file",
                                   method: "POST",
                                   body: ["fileIds": [fileId], "parentId": ""],
                                   auth: true)
        let resp: GYCommonResp = try await send(req, as: GYCommonResp.self)
        if let msg = resp.msg, !msg.isEmpty, msg.lowercased() != "success" {
            throw GuangYaError.api(msg)
        }
    }

    // MARK: - 离线下载

    func offlineAdd(link: String, name: String) async throws {
        try await ensureToken()
        let resolveReq = try buildRequest(base: Self.apiBase,
                                          path: "/cloudcollection/v1/resolve_res",
                                          method: "POST",
                                          body: ["url": link], auth: true)
        let resolved: GYResolveResp = try await send(resolveReq, as: GYResolveResp.self)
        if let msg = resolved.msg, !msg.isEmpty, msg.lowercased() != "success" {
            throw GuangYaError.api(msg)
        }
        let taskURL = resolved.data?.url ?? link
        let body: [String: Any] = ["url": taskURL, "parentId": "", "newName": name]
        let createReq = try buildRequest(base: Self.apiBase,
                                          path: "/cloudcollection/v1/create_task",
                                          method: "POST", body: body, auth: true)
        let resp: GYCommonResp = try await send(createReq, as: GYCommonResp.self)
        if let msg = resp.msg, !msg.isEmpty, msg.lowercased() != "success" {
            throw GuangYaError.api(msg)
        }
    }

    func offlineTasks() async throws -> [GuangYaTask] {
        try await ensureToken()
        let req = try buildRequest(base: Self.apiBase,
                                   path: "/cloudcollection/v1/list_task",
                                   method: "POST", body: ["pageSize": 50], auth: true)
        let resp: GYOfflineListResp = try await send(req, as: GYOfflineListResp.self)
        return resp.data?.list ?? []
    }

    func offlineDelete(taskIds: [String]) async throws {
        try await ensureToken()
        let req = try buildRequest(base: Self.apiBase,
                                   path: "/cloudcollection/v2/delete_task",
                                   method: "POST",
                                   body: ["taskIds": taskIds], auth: true)
        let resp: GYCommonResp = try await send(req, as: GYCommonResp.self)
        if let msg = resp.msg, !msg.isEmpty, msg.lowercased() != "success" {
            throw GuangYaError.api(msg)
        }
    }
}

// MARK: - 内部解码模型

private struct GYTokenResp: Decodable {
    let access_token: String?
    let refresh_token: String?
    let error: String?
    let error_description: String?
}

private struct GYMe: Decodable { let sub: String? }

private struct GYListResp: Decodable {
    let code: Int?
    let msg: String?
    let data: GYListData?
}

private struct GYListData: Decodable {
    let total: Int?
    let list: [GYFile]?
}

private struct GYFile: Decodable {
    let fileId: String
    let parentId: String?
    let fileName: String
    let fileSize: Int64?
    let resType: Int?
    let ctime: Int64?
    let utime: Int64?
}

private struct GYDownloadResp: Decodable {
    let data: GYDownloadData?
}

private struct GYDownloadData: Decodable {
    let signedURL: String?
    let downloadUrl: String?
}

private struct GYCommonResp: Decodable {
    let code: Int?
    let msg: String?
    let data: GYCommonData?
}

private struct GYCommonData: Decodable {
    let taskId: String?
    let taskIds: [String]?
}

private struct GYResolveResp: Decodable {
    let msg: String?
    let data: GYResolveData?
}

private struct GYResolveData: Decodable {
    let url: String?
}

private struct GYOfflineListResp: Decodable {
    let data: GYOfflineListData?
}

private struct GYOfflineListData: Decodable {
    let list: [GuangYaTask]?
}

// MARK: - 短信登录解码模型

private struct GYCaptchaResp: Decodable {
    let captcha_token: String?
    let error: String?
    let error_description: String?
}

private struct GYVerificationResp: Decodable {
    let verification_id: String?
    let error: String?
    let error_description: String?
}

private struct GYVerifyResp: Decodable {
    let verification_token: String?
    let error: String?
    let error_description: String?
}
