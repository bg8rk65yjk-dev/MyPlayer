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
                                Image(systemName: "server.rack")
                                    .foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.name).font(.headline).foregroundStyle(.primary)
                                    Text("\(s.kind.title) · \(s.baseURL)").font(.caption).foregroundStyle(.secondary)
                                    if !s.username.isEmpty {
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
                    Text("支持 WebDAV（Alist / 群晖 / 坚果云）和 Emby / Jellyfin 媒体服务器。Emby 会自动拿服务器上的海报、剧集和字幕。")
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

    @State private var testing = false
    @State private var testResult: String?
    @State private var testOK = false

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

                    TextField(kind == .webdav
                              ? "地址，例如 \(kind.addressHint)"
                              : "服务器地址，例如 \(kind.addressHint)",
                              text: $baseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section(kind == .webdav ? "认证（可留空）" : "登录账号") {
                    TextField("用户名", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密码", text: $password)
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
                    .disabled(baseURL.isEmpty || testing)

                    if let testResult {
                        Label(testResult, systemImage: testOK ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .font(.footnote)
                            .foregroundStyle(testOK ? .green : .red)
                    }
                } footer: {
                    Text(kind == .webdav
                         ? "如果 Alist 是 https 自签证书，本 App 会自动信任；Alist 的地址结尾要带 /dav。"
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
                            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                            username: username,
                            password: password,
                            kind: kind,
                            token: token,
                            userId: userId
                        )
                        onSave(s)
                        dismiss()
                    }
                    .disabled(baseURL.trimmingCharacters(in: .whitespaces).isEmpty)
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
            }
        }
    }

    @MainActor private func test() async {
        testing = true
        testResult = nil
        defer { testing = false }

        let s = ServerConfig(id: UUID(),
                             name: name.isEmpty ? "test" : name,
                             baseURL: baseURL,
                             username: username,
                             password: password,
                             kind: kind,
                             token: kind == .webdav ? "" : token,
                             userId: kind == .webdav ? "" : userId)
        do {
            if kind.isEmbyFamily {
                let client = EmbyClient(server: s)
                let auth = try await client.login()
                let libs = try await client.libraries()
                token = auth.AccessToken
                userId = auth.User.Id
                testOK = true
                testResult = "登录成功（\(auth.User.Name)），媒体库 \(libs.count) 个"
            } else {
                let client = WebDAVClient(server: s)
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
