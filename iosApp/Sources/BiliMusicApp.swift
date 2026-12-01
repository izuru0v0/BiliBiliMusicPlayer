import SwiftUI
import UIKit
import WebKit

@main
@MainActor
struct BiliMusicApp: App {
    @StateObject private var player = MusicPlayerModel()

    var body: some Scene {
        WindowGroup {
            MusicRootView().environmentObject(player).preferredColorScheme(.dark)
        }
    }
}

private struct MusicColors {
    let accent: Color
    let background: Color
    let surface: Color

    init(_ theme: String) {
        switch theme {
        case "墨绿色":
            accent = Color(red: 0.58, green: 0.85, blue: 0.69)
            background = Color(red: 0.05, green: 0.09, blue: 0.08)
            surface = Color(red: 0.09, green: 0.15, blue: 0.12)
        case "墨蓝色":
            accent = Color(red: 0.56, green: 0.76, blue: 0.96)
            background = Color(red: 0.05, green: 0.09, blue: 0.14)
            surface = Color(red: 0.09, green: 0.15, blue: 0.21)
        default:
            accent = Color(red: 0.97, green: 0.83, blue: 0.28)
            background = Color(white: 0.06)
            surface = Color(white: 0.12)
        }
    }
}

private struct MusicRootView: View {
    @EnvironmentObject private var player: MusicPlayerModel
    @AppStorage("theme") private var theme = "黄黑色"
    @State private var query = ""
    @State private var showPlayer = false
    private var colors: MusicColors { MusicColors(theme) }

    var body: some View {
        TabView {
            page("B站音乐播放器") { home }
                .tabItem { Label("首页", systemImage: "house") }
            page("本机收藏") {
                List {
                    if player.library.isEmpty { empty("还没有收藏音乐", icon: "heart") }
                    else {
                        Button {
                            player.mode = 2
                            if let track = player.library.randomElement() { player.play(track, in: player.library) }
                        } label: { Label("随机播放", systemImage: "shuffle") }
                        ForEach(player.library) { track in
                            MusicRow(track: track) { player.play(track, in: player.library) }
                        }
                        .onDelete { offsets in
                            let selected = offsets.map { player.library[$0] }
                            selected.forEach { player.toggleSaved($0) }
                        }
                    }
                }
            }.tabItem { Label("收藏", systemImage: "heart") }
            page("最近播放") {
                List {
                    if player.recentTracks.isEmpty { empty("还没有播放记录", icon: "clock") }
                    ForEach(player.recentTracks) { track in
                        MusicRow(track: track) { player.play(track, in: player.recentTracks) }
                    }
                }
            }.tabItem { Label("最近", systemImage: "clock") }
            page("设置") {
                List {
                    Picker("主题", selection: $theme) {
                        ForEach(["黄黑色", "墨绿色", "墨蓝色"], id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(colors.surface)
                }
            }.tabItem { Label("设置", systemImage: "gearshape") }
        }
        .tint(colors.accent)
        .sheet(isPresented: $showPlayer) {
            PlayerSheet().environmentObject(player).tint(colors.accent)
        }
        .onOpenURL { player.openInput($0.absoluteString) }
    }

    private var home: some View {
        List {
            Section {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(colors.accent)
                    TextField("搜索音乐，或粘贴 BV 链接", text: $query)
                        .submitLabel(.search)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { player.openInput(query) }
                    Button { player.openInput(query) } label: {
                        Image(systemName: "arrow.right.circle.fill").font(.title2)
                    }.disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.vertical, 8)
                Button {
                    if let text = UIPasteboard.general.string { query = text; player.openInput(text) }
                } label: { Label("粘贴链接并播放", systemImage: "doc.on.clipboard") }
            }
            .listRowBackground(colors.surface)

            if !player.searchError.isEmpty {
                Section {
                    Text(player.searchError).foregroundStyle(.secondary)
                    Button("重新加载") { player.openInput(query) }
                }.listRowBackground(colors.surface)
            }
            if !player.results.isEmpty {
                Section("搜索结果") {
                    ForEach(player.results) { track in
                        MusicRow(track: track) { player.play(track, in: player.results) }
                            .onAppear {
                                if track.id == player.results.last?.id && player.searchError.isEmpty { player.loadMore() }
                            }
                    }
                }
            } else if !player.searching && player.searchError.isEmpty {
                empty(player.hasSearched ? "暂无搜索结果" : "搜索一首想听的音乐", icon: "music.note")
            }
            if player.searching {
                HStack { Spacer(); ProgressView(); Spacer() }
                    .listRowBackground(Color.clear)
            }
        }
    }

    private func page<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content().scrollContentBackground(.hidden)
                .background(colors.background)
                .navigationTitle(title)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let track = player.current {
                        HStack(spacing: 12) {
                            Button { showPlayer = true } label: {
                                HStack(spacing: 10) {
                                    CoverView(url: track.cover).frame(width: 42, height: 42)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(track.title).font(.subheadline.bold()).lineLimit(1)
                                        Text(track.creator).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            if player.isLoading { ProgressView().frame(width: 26) }
                            else {
                                Button { player.togglePlayback() } label: {
                                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").frame(width: 26)
                                }
                            }
                            Button { player.next() } label: {
                                Image(systemName: "forward.end.fill").frame(width: 26)
                            }
                        }
                        .padding(12)
                        .background(colors.surface)
                    }
                }
        }
    }

    private func empty(_ title: String, icon: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: icon).font(.largeTitle).foregroundStyle(colors.accent)
            Text(title).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 180)
        .listRowBackground(Color.clear)
    }
}

private struct MusicRow: View {
    @EnvironmentObject private var player: MusicPlayerModel
    let track: MusicTrack
    let play: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: play) {
                HStack(spacing: 12) {
                    CoverView(url: track.cover).frame(width: 58, height: 58)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                        HStack {
                            Text(track.creator).lineLimit(1)
                            if track.duration > 0 { Text(timeLabel(Double(track.duration))) }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button { player.toggleSaved(track) } label: {
                Image(systemName: player.isSaved(track) ? "heart.fill" : "heart")
                    .frame(width: 32, height: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(player.isSaved(track) ? "取消本机收藏" : "加入本机收藏")
        }
        .padding(.vertical, 4)
    }
}

private struct CoverView: View {
    let url: String

    var body: some View {
        AsyncImage(url: URL(string: url)) { image in image.resizable().scaledToFill() } placeholder: {
            ZStack {
                Color.white.opacity(0.08)
                Image(systemName: "music.note").foregroundStyle(.secondary)
            }
        }
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private struct PlayerSheet: View {
    @EnvironmentObject private var player: MusicPlayerModel
    @AppStorage("theme") private var theme = "黄黑色"
    @State private var slider = 0.0
    @State private var dragging = false
    @State private var showParts = false
    @State private var showQueue = false
    @State private var showWebPlayer = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    if let track = player.current {
                        CoverView(url: track.cover).aspectRatio(1, contentMode: .fit)
                            .frame(maxWidth: 320).padding(.top, 20)
                        VStack(spacing: 10) {
                            Text(track.title).font(.title2.bold()).multilineTextAlignment(.center)
                            Text(track.creator).foregroundStyle(.secondary)
                        }
                        VStack(spacing: 8) {
                            Slider(value: $slider, in: 0...max(player.duration, 1)) { editing in
                                dragging = editing
                                if !editing { player.seek(to: slider) }
                            }.disabled(player.duration <= 0)
                            HStack {
                                Text(timeLabel(dragging ? slider : player.position))
                                Spacer()
                                Text(timeLabel(player.duration))
                            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 36) {
                            Button { player.previous() } label: { Image(systemName: "backward.end.fill") }
                            Button { player.togglePlayback() } label: {
                                ZStack {
                                    Circle().fill(MusicColors(theme).accent).frame(width: 68, height: 68)
                                    if player.isLoading { ProgressView().tint(.black) }
                                    else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").foregroundStyle(.black) }
                                }
                            }
                            Button { player.next() } label: { Image(systemName: "forward.end.fill") }
                        }.font(.title2)
                        HStack {
                            Button { player.mode = (player.mode + 1) % 3 } label: {
                                Label(["顺序", "单曲循环", "随机"][player.mode],
                                      systemImage: ["repeat", "repeat.1", "shuffle"][player.mode])
                            }
                            Spacer()
                            Button("分 P") { showParts = true }.disabled(player.parts.count < 2)
                            Spacer()
                            Button("队列") { showQueue = true }
                            Spacer()
                            Button { player.toggleSaved(track) } label: {
                                Image(systemName: player.isSaved(track) ? "heart.fill" : "heart")
                            }
                        }.font(.subheadline)
                        if !player.message.isEmpty {
                            Text(player.message).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            HStack {
                                Button("重试") { player.play(track) }
                                Button("使用内嵌播放器") { player.pause(); showWebPlayer = true }
                            }.buttonStyle(.bordered)
                        }
                    }
                }.padding(24)
            }
            .background(MusicColors(theme).background)
            .navigationTitle("正在播放")
            .navigationBarTitleDisplayMode(.inline)
            .onReceive(player.$position) { value in if !dragging { slider = value } }
            .sheet(isPresented: $showParts) {
                NavigationStack {
                    List(player.parts) { part in
                        Button {
                            player.selectPart(part)
                            showParts = false
                        } label: {
                            HStack {
                                Text("P\(part.page) · \(part.title)")
                                Spacer()
                                if part.page == player.current?.page { Image(systemName: "speaker.wave.2.fill") }
                            }
                        }
                    }.navigationTitle("分 P 队列")
                }.presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showQueue) {
                NavigationStack {
                    List(player.queue) { track in
                        MusicRow(track: track) { player.play(track) }
                    }.navigationTitle("播放队列")
                }.presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showWebPlayer) {
                if let track = player.current { OfficialPlayer(track: track) }
            }
        }
        .presentationDragIndicator(.visible)
    }
}

private struct OfficialPlayer: View {
    let track: MusicTrack

    var body: some View {
        NavigationStack {
            EmbeddedPlayer(track: track)
                .navigationTitle("B 站播放器")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct EmbeddedPlayer: UIViewRepresentable {
    let track: MusicTrack

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: .zero, configuration: configuration)
        var url = URLComponents(string: "https://player.bilibili.com/player.html")!
        url.queryItems = [
            URLQueryItem(name: "bvid", value: track.id),
            URLQueryItem(name: "p", value: String(track.page)),
            URLQueryItem(name: "autoplay", value: "1"),
            URLQueryItem(name: "danmaku", value: "0")
        ]
        view.load(URLRequest(url: url.url!))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: ()) {
        view.pauseAllMediaPlayback(completionHandler: nil)
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
    }
}

private func timeLabel(_ value: Double) -> String {
    let seconds = value.isFinite ? max(0, Int(value)) : 0
    return String(format: "%02d:%02d", seconds / 60, seconds % 60)
}
