import SwiftUI

struct ServerListView: View {
    @EnvironmentObject var store: SettingsStore
    @State private var editing: ServerConfig?
    @State private var showingAdd = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.servers) { s in
                        Button {
                            editing = s
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: s.kind.isGuangYa ? "cloud.fill" : (s.kind.isEmbyFamily ? "play.tv.fill" : "server.rack"))
                                    .foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.name).font(.headline).foregroundStyle(.primary)
                                    Text("\(s.kind.title) · \(s.kind.isGuangYa ? "令牌/验证码登录" : s.baseURL)")
                                        .font(.caption).foregroundStyle(.secondary)
                                    if !s.username.isEmpty && !s.kind.isGuangYa {
                                        Text("账号：\(s.username)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { indexSet in
                        store.servers.remove(atOffsets: indexSet)
                    }
                } header: {
                    Text("已添加")
                } footer: {
                    Text("支持 WebDAV（Alist / 群晖 / 坚果云）、Emby / Jellyfin、光鸭云盘。")
                        .font(.caption2)
                }

                Section {
                    Button {
                        showingAdd = true
                    } label: {
                        Label("添加服务器", systemImage: "plus.circle.fill")
                    }
                }
            }
            .navigationTitle("服务器")
            .sheet(isPresented: $showingAdd) {
                ServerEditView(server: nil) { newValue in
                    store.servers.append(newValue)
                }
            }
            .sheet(item: $editing) { s in
                ServerEditView(server: s) { newValue in
                    if let idx = store.servers.firstIndex(where: { $0.id == s.id }) {
                        store.servers[idx] = newValue
                    }
                }
            }
        }
    }
}

// MARK: - 新增 / 编辑

struct ServerEditView: View {
    let server: ServerConfig?
    let onSave: (ServerConfig) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var kind: ServerKind = .webdav
    @State private var name: String = ""
    @State private var baseURL: String = ""
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var token: String = ""
    @State private var userId: String = ""
    @State private var refreshToken: String = ""
    @State private var deviceId: String = ""
    @State private var phone: String = ""

    // 光鸭验证码登录
    @State private var loginMode: String = "sms"
    @State private var verifyCode: String = ""
    @State private var verificationId: String = ""
    @State private var sendingCode = false
    @State private var codeCooldown = 0

    @State private var testing = false
    @State private var testResult: String?
    @State private var testOK = false

    private var canSave: Bool {
        if kind.isGuangYa {
            if loginMode == "sms" { return !phone.isEmpty && !verifyCode.isEmpty }
            return !token.isEmpty || !refreshToken.isEmpty
        }
        return !baseURL.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("类型", selection: $kind) {
                        ForEach(ServerKind.allCases) { k in
                            Text(k.title).tag(k)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField("名称，例如 家里 NAS", text: $name)

                    if !kind.isGuangYa {
                        TextField("地址，例如 \(kind.addressHint)", text: $baseURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }

                if kind.isGuangYa {
                    Section {
                        Picker("登录方式", selection: $loginMode) {
                            Text("验证码登录").tag("sms")
                            Text("Token 登录").tag("token")
                        }
                        .pickerStyle(.segmented)
                    }

                    if loginMode == "sms" {
                        Section {
                            TextField("手机号", text: $phone)
                                .keyboardType(.phonePad)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            HStack {
                                TextField("短信验证码", text: $verifyCode)
                                    .keyboardType(.numberPad)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                Button {
                                    Task { await sendCode() }
                                } label: {
                                    Text(sendingCode ? "发送中…" : (codeCooldown > 0 ? "\(codeCooldown)s" : "获取验证码"))
                                }
                                .disabled(sendingCode || codeCooldown > 0 || phone.isEmpty)
                            }
                        } header: {
                            Text("验证码登录")
                        } footer: {
                            Text("国内手机号直接填 11 位；验证码 5 分钟内有效，登录成功后令牌自动保存。")
                                .font(.caption2)
                        }
                    } else {
                        Section {
                            SecureField("access_token", text: $token)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            TextField("refresh_token", text: $refreshToken)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } header: {
                            Text("Token 登录")
                        } footer: {
                            Text("两个令牌从光鸭网页版或第三方工具里获取；只填 refresh_token 也会自动换新 access_token。")
                                .font(.caption2)
                        }
                    }
                } else {
                    Section {
                        TextField("用户名", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("密码", text: $password)
                    } header: {
                        Text(kind == .webdav ? "认证（可留空）" : "登录账号")
                    }
                }

                Section {
                    Button {
                        Task { await test() }
                    } label: {
                        HStack {
                            if testing { ProgressView().padding(.trailing, 4) }
                            Text(testing ? "正在连接…" : "测试连接")
                        }
                    }
                    .disabled(!canSave || testing)

                    if let testResult {
                        Label(testResult, systemImage: testOK ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .font(.footnote)
                            .foregroundStyle(testOK ? .green : .red)
                    }
                } footer: {
                    Text(kind == .webdav
                         ? "如果 Alist 是 https 自签证书，本 App 会自动信任；Alist 的地址结尾要带 /dav。"
                         : kind.isGuangYa
                         ? "令牌填好后点测试连接，成功就说明可以浏览和播放。"
                         : "地址填 \(kind.title) 的根地址，不要带 /web 之类的后缀；账号密码就是网页版登录用的那一套。")
                    .font(.caption2)
                }
            }
            .navigationTitle(server == nil ? "添加服务器" : "编辑服务器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let s = ServerConfig(
                            id: server?.id ?? UUID(),
                            name: name.isEmpty ? (URL(string: baseURL)?.host ?? kind.title) : name,
                            baseURL: kind.isGuangYa ? "" : baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                            username: username,
                            password: password,
                            kind: kind,
                            token: token,
                            userId: userId,
                            refreshToken: refreshToken,
                            deviceId: deviceId,
                            phoneNumber: phone
                        )
                        onSave(s)
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
            .onAppear {
                guard let server else { return }
                kind = server.kind
                name = server.name
                baseURL = server.baseURL
                username = server.username
                password = server.password
                token = server.token
                userId = server.userId
                refreshToken = server.refreshToken
                deviceId = server.deviceId
                phone = server.phoneNumber
                loginMode = server.token.isEmpty && server.refreshToken.isEmpty ? "sms" : "token"
            }
            .onAppear {
                // 倒计时
                Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in
                    if codeCooldown > 0 { codeCooldown -= 1 } else { t.invalidate() }
                }
            }
        }
    }

    private func draftConfig() -> ServerConfig {
        ServerConfig(
            id: UUID(),
            name: name,
            baseURL: kind.isGuangYa ? "" : baseURL,
            username: username,
            password: password,
            kind: kind,
            token: token,
            userId: userId,
            refreshToken: refreshToken,
            deviceId: deviceId,
            phoneNumber: phone
        )
    }

    @MainActor private func sendCode() async {
        sendingCode = true
        testResult = nil
        defer { sendingCode = false }
        let client = GuangYaClient(server: draftConfig())
        do {
            verificationId = try await client.sendVerificationCode(phone: phone)
            testOK = true
            testResult = "验证码已发送，注意查收短信"
            codeCooldown = 60
        } catch {
            testOK = false
            testResult = error.localizedDescription
        }
    }

    @MainActor private func test() async {
        testing = true
        testResult = nil
        defer { testing = false }

        do {
            if kind.isGuangYa {
                let client = GuangYaClient(server: draftConfig())
                if loginMode == "sms" {
                    let pair = try await client.loginWithSMS(phone: phone, code: verifyCode, verificationId: verificationId)
                    token = pair.access
                    refreshToken = pair.refresh
                    deviceId = client.deviceId
                    testOK = true
                    testResult = "登录成功，可以浏览网盘了"
                } else {
                    let me = try await client.me()
                    token = client.currentAccessToken
                    refreshToken = client.currentRefreshToken
                    deviceId = client.deviceId
                    testOK = true
                    testResult = "登录成功 \(me)"
                }
            } else if kind.isEmbyFamily {
                let client = EmbyClient(server: draftConfig())
                let auth = try await client.login()
                testOK = true
                testResult = "登录成功（\(auth.User.Name)），媒体库连接正常"
            } else {
                let client = WebDAVClient(server: draftConfig())
                let list = try await client.list(path: "/")
                testOK = true
                testResult = "连接成功，根目录 \(list.count) 项"
            }
        } catch {
            testOK = false
            testResult = error.localizedDescription
        }
    }
}
