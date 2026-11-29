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
                                    Text("\(s.kind.title) · \(s.kind.isGuangYa ? "令牌登录" : s.baseURL)")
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

    @State private var testing = false
    @State private var testResult: String?
    @State private var testOK = false

    private var canSave: Bool {
        if kind.isGuangYa { return !token.isEmpty || !refreshToken.isEmpty }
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
                        SecureField("access_token", text: $token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("refresh_token", text: $refreshToken)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text("光鸭令牌")
                    } footer: {
                        Text("两个令牌从光鸭云盘网页版或第三方工具里获取；只填 refresh_token 也会自动换新 access_token。")
                            .font(.caption2)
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
                            deviceId: deviceId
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
            }
        }
    }

    @MainActor private func test() async {
        testing = true
        testResult = nil
        defer { testing = false }

        let draft = ServerConfig(
            id: UUID(),
            name: name,
            baseURL: kind.isGuangYa ? "" : baseURL,
            username: username,
            password: password,
            kind: kind,
            token: token,
            userId: userId,
            refreshToken: refreshToken,
            deviceId: deviceId
        )

        do {
            if kind.isGuangYa {
                let client = GuangYaClient(server: draft)
                let me = try await client.me()
                token = client.currentAccessToken
                refreshToken = client.currentRefreshToken
                deviceId = client.deviceId
                testOK = true
                testResult = "登录成功 \(me)"
            } else if kind.isEmbyFamily {
                let client = EmbyClient(server: draft)
                let auth = try await client.login()
                testOK = true
                testResult = "登录成功（\(auth.User.Name)），媒体库连接正常"
            } else {
                let client = WebDAVClient(server: draft)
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
