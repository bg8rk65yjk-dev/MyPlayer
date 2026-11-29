import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: SettingsStore

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("显示弹幕", isOn: $store.danmakuEnabled)
                    TextField("弹幕 API 地址，例如 https://xxx.hf.space/你的TOKEN", text: $store.danmakuAPI)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote)
                } header: {
                    Text("弹幕")
                } footer: {
                    Text("地址需兼容弹弹play 接口（结尾要带 TOKEN，不要填 /api/v2/... 后缀）。留空则关闭弹幕搜索。")
                        .font(.caption2)
                }

                Section {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("字幕字号")
                            Spacer()
                            Text("\(Int(store.subtitleFontSize))")
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $store.subtitleFontSize, in: 12...40, step: 1)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("字幕距底部")
                            Spacer()
                            Text("\(Int(store.subtitleBottomInset))")
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $store.subtitleBottomInset, in: 10...200, step: 5)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("字幕延迟（秒）")
                            Spacer()
                            Text(String(format: "%.1f", store.subtitleDelay))
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $store.subtitleDelay, in: -10...10, step: 0.1)
                    }
                } header: {
                    Text("字幕")
                }

                Section {
                    TextField("TMDB API Key（v3）", text: $store.tmdbKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote)
                    TextField("API 镜像（可选，官方不通时填）", text: $store.tmdbBase)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote)
                    TextField("图片镜像（可选）", text: $store.tmdbImageBase)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote)
                } header: {
                    Text("海报墙 / 刮削")
                } footer: {
                    Text("先在 themoviedb.org 注册申请免费 v3 Key。如果官方 api.themoviedb.org 超时不通，可在镜像栏填你自己可用的 TMDB 代理地址；留空则用官方地址。")
                        .font(.caption2)
                }

                Section {
                    NavigationLink("关于播放格式") {
                        FormatSupportView()
                    }
                } header: {
                    Text("说明")
                }
            }
            .navigationTitle("设置")
        }
    }
}

struct FormatSupportView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("当前版本使用 iOS 原生 AVPlayer")
                    .font(.headline)

                Text("可以播放：MP4 / MOV / M4V / HLS(.m3u8) / TS，视频编码 H.264、HEVC，音频 AAC、AC3（部分）。")
                Text("不能播放：MKV、AVI、RMVB、蓝光 ISO，以及杜比视界 P7 这类特殊封装。")
                    .foregroundStyle(.orange)

                Divider()

                Text("已内置 VLC 内核开关")
                    .font(.headline)
                Text("工程里带 Podfile：执行 pod install 装上 MobileVLCKit 后重新编译，MKV / AVI / RMVB / TS 会自动切换到 VLC 播放，界面和字幕、弹幕都不用改。没装 pod 时只走 AVPlayer。")
                Text("代码里播放部分已经集中在 PlayerCore 一处，换内核时不需要改界面层。")
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .padding()
        }
        .navigationTitle("播放格式")
        .navigationBarTitleDisplayMode(.inline)
    }
}
