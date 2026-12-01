import AVFoundation
import BiliMusicCore
import Combine
import MediaPlayer

@MainActor
final class MusicPlayerModel: ObservableObject {
    @Published private(set) var library: [MusicTrack] = []
    @Published private(set) var recentIDs: [String] = []
    @Published private(set) var current: MusicTrack?
    @Published private(set) var parts: [VideoPart] = []
    @Published private(set) var queue: [MusicTrack] = []
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false
    @Published private(set) var position = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var results: [MusicTrack] = []
    @Published private(set) var searching = false
    @Published private(set) var hasSearched = false
    @Published private(set) var hasMore = false
    @Published var message = ""
    @Published var searchError = ""
    @Published var mode = 0

    private let api = BiliAPI()
    private let player = AVPlayer()
    private var catalog: [String: MusicTrack] = [:]
    private var playTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var loader: AudioResourceLoader?
    private var itemObservation: NSKeyValueObservation?
    private var playbackObservation: NSKeyValueObservation?
    private var progressObserver: Any?
    private var observers: [NSObjectProtocol] = []
    private var commandTargets: [(MPRemoteCommand, Any)] = []
    private var keyword = ""
    private var searchPage = 1
    private var resolvingLink = false
    private var generation = UUID()
    private var userPaused = false
    private var seeking = false
    private var resumeAfterInterruption = false
    private var visited = Set<String>()

    init() {
        let defaults = UserDefaults.standard
        library = Self.decode([MusicTrack].self, defaults.data(forKey: "library")) ?? []
        recentIDs = Self.decode([String].self, defaults.data(forKey: "recent")) ?? []
        let known = Self.decode([MusicTrack].self, defaults.data(forKey: "catalog")) ?? library
        catalog = Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        library.forEach { catalog[$0.id] = $0 }
        observePlayback()
        configureRemoteCommands()
    }

    var recentTracks: [MusicTrack] { recentIDs.compactMap { catalog[$0] } }

    func openInput(_ text: String) {
        let range = text.range(of: "BV[0-9A-Za-z]{10}", options: .regularExpression)
        let input = range.map { String(text[$0]) } ?? text
        if let track = VideoLibrary.shared.track(input: input, title: "") {
            play(MusicTrack(id: track.id, title: track.title))
        } else if let range = text.range(of: #"https://b23\.tv/[A-Za-z0-9]+"#, options: .regularExpression),
                  let url = URL(string: String(text[range])) {
            searchTask?.cancel()
            resolvingLink = true
            searching = true
            searchError = ""
            searchTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let id = try await api.resolveShortLink(url)
                    try Task.checkCancellation()
                    searching = false
                    resolvingLink = false
                    play(MusicTrack(id: id, title: id))
                } catch {
                    guard !Task.isCancelled else { return }
                    searching = false
                    resolvingLink = false
                    searchError = error.localizedDescription
                }
            }
        } else {
            search(text)
        }
    }

    func search(_ value: String) {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        searchTask?.cancel()
        resolvingLink = false
        keyword = value
        hasSearched = true
        searchPage = 1
        results = []
        hasMore = true
        searching = false
        loadMore()
    }

    func loadMore() {
        guard !searching, hasMore, !keyword.isEmpty else { return }
        let query = keyword
        let page = searchPage
        searching = true
        searchError = ""
        searchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let response = try await api.search(query, page: page)
                try Task.checkCancellation()
                guard keyword == query else { return }
                var ids = Set(results.map(\.id))
                results.append(contentsOf: response.tracks.filter { ids.insert($0.id).inserted })
                searchPage += 1
                hasMore = response.hasMore
                searching = false
            } catch {
                guard !Task.isCancelled, keyword == query else { return }
                searching = false
                searchError = error.localizedDescription
            }
        }
    }

    func play(_ track: MusicTrack, in source: [MusicTrack]? = nil) {
        if resolvingLink {
            searchTask?.cancel()
            searching = false
            resolvingLink = false
        }
        if let source {
            var ids = Set<String>()
            queue = source.filter { ids.insert($0.id).inserted }
            visited.removeAll()
        } else if !queue.contains(where: { $0.id == track.id }) {
            queue = [track]
            visited.removeAll()
        }
        playTask?.cancel()
        loader?.cancel()
        loader = nil
        itemObservation = nil
        generation = UUID()
        let token = generation
        current = track
        isLoading = true
        isPlaying = false
        userPaused = false
        message = ""
        parts = []
        position = 0
        seeking = false
        duration = 0
        visited.insert(track.id)
        player.replaceCurrentItem(with: nil)
        updateNowPlaying()
        playTask = Task { [weak self] in
            guard let self else { return }
            do {
                let details = try await api.details(track.id)
                try Task.checkCancellation()
                guard token == generation else { return }
                let selected = details.parts.first { $0.page == track.page } ?? details.parts[0]
                let url = try await api.audio(id: track.id, part: selected)
                try Task.checkCancellation()
                guard token == generation else { return }
                let audio = AVAudioSession.sharedInstance()
                try audio.setCategory(.playback, mode: .default)
                try audio.setActive(true)
                parts = details.parts
                var resolved = details.track
                resolved.page = selected.page
                if parts.count > 1 { resolved.title = selected.title }
                current = resolved
                duration = Double(selected.duration)
                catalog[track.id] = details.track
                if let index = library.firstIndex(where: { $0.id == track.id }) {
                    library[index] = details.track
                }
                recentIDs = VideoLibrary.shared.recent(ids: recentIDs, id: track.id)
                persist()
                let stream = AudioResourceLoader(url: url, videoID: track.id)
                loader = stream
                let item = AVPlayerItem(asset: stream.makeAsset())
                itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                    Task { @MainActor in
                        guard let self, token == self.generation else { return }
                        if item.status == .failed {
                            self.isLoading = false
                            self.isPlaying = false
                            self.message = item.error?.localizedDescription ?? "音轨加载失败，请重试或使用内嵌播放器"
                            self.updateNowPlaying()
                        }
                    }
                }
                player.replaceCurrentItem(with: item)
                if !userPaused { player.play() }
                updateNowPlaying()
            } catch {
                guard !Task.isCancelled, token == generation else { return }
                isLoading = false
                message = error.localizedDescription
            }
        }
    }

    func togglePlayback() {
        if isPlaying || (isLoading && !userPaused) { pause() } else { resume() }
    }

    func pause() {
        userPaused = true
        player.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func resume() {
        userPaused = false
        if isLoading && player.currentItem == nil { return }
        if player.currentItem == nil {
            if let current { play(current) }
        } else {
            do {
                try AVAudioSession.sharedInstance().setActive(true)
                player.play()
            } catch { message = error.localizedDescription }
        }
    }

    func seek(to value: Double) {
        guard duration > 0, value.isFinite else { return }
        let seconds = min(max(value, 0), duration)
        let token = generation
        seeking = true
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, token == self.generation else { return }
                self.seeking = false
            }
        }
        position = seconds
        updateNowPlaying()
    }

    func next(automatic: Bool = false) {
        guard let current else { return }
        if automatic && mode == 1 { play(current); return }
        if mode == 2 {
            var candidates = queue.filter { !visited.contains($0.id) }
            if candidates.isEmpty {
                visited.removeAll()
                candidates = queue.filter { $0.id != current.id }
            }
            if let next = candidates.randomElement() { play(next) }
            else if let first = queue.first { play(first) }
            return
        }
        if let part = parts.first(where: { $0.page > current.page }) {
            var track = current
            track.page = part.page
            play(track)
        } else if let index = queue.firstIndex(where: { $0.id == current.id }), index + 1 < queue.count {
            play(queue[index + 1])
        }
    }

    func previous() {
        guard var track = current else { return }
        if track.page > 1 {
            track.page -= 1
            play(track)
        } else if let index = queue.firstIndex(where: { $0.id == track.id }), index > 0 {
            play(queue[index - 1])
        } else { seek(to: 0) }
    }

    func selectPart(_ part: VideoPart) {
        guard var track = current else { return }
        track.page = part.page
        play(track)
    }

    func isSaved(_ track: MusicTrack) -> Bool { library.contains { $0.id == track.id } }

    func toggleSaved(_ track: MusicTrack) {
        if isSaved(track) { library.removeAll { $0.id == track.id } }
        else { library.append(catalog[track.id] ?? track) }
        persist()
    }

    private func persist() {
        do {
            let defaults = UserDefaults.standard
            let keep = Set(recentIDs + library.map(\.id))
            catalog = catalog.filter { keep.contains($0.key) }
            defaults.set(try JSONEncoder().encode(library), forKey: "library")
            defaults.set(try JSONEncoder().encode(recentIDs), forKey: "recent")
            defaults.set(try JSONEncoder().encode(Array(catalog.values)), forKey: "catalog")
        } catch { message = "无法保存播放记录，请稍后重试" }
    }

    private func observePlayback() {
        playbackObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self, player.currentItem != nil else { return }
                self.isPlaying = player.timeControlStatus == .playing
                self.isLoading = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                self.updateNowPlaying()
            }
        }
        progressObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
                                                          queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                if !self.seeking && time.seconds.isFinite { self.position = max(time.seconds, 0) }
                if let duration = self.player.currentItem?.duration.seconds, duration.isFinite, duration > 0 {
                    self.duration = duration
                }
                self.updateNowPlaying()
            }
        }
        observers.append(NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                                 object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in
                guard let self, let item = note.object as? AVPlayerItem,
                      item === self.player.currentItem else { return }
                self.next(automatic: true)
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime,
                                                                 object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in
                guard let self, let item = note.object as? AVPlayerItem,
                      item === self.player.currentItem else { return }
                self.isLoading = false
                self.isPlaying = false
                self.message = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?
                    .localizedDescription ?? "播放中断，请重试或使用内嵌播放器"
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                                 object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in
                guard let self, let value = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: value) else { return }
                if type == .began {
                    self.resumeAfterInterruption = self.isPlaying || (self.isLoading && !self.userPaused)
                    self.player.pause()
                } else {
                    let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    if self.resumeAfterInterruption &&
                        AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) &&
                        !self.userPaused { self.resume() }
                    self.resumeAfterInterruption = false
                }
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                                 object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in
                if let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                   AVAudioSession.RouteChangeReason(rawValue: reason) == .oldDeviceUnavailable {
                    self?.pause()
                }
            }
        })
    }

    private func configureRemoteCommands() {
        let commands = MPRemoteCommandCenter.shared()
        commandTargets = [
            (commands.playCommand, commands.playCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.resume() }; return .success
            }),
            (commands.pauseCommand, commands.pauseCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.pause() }; return .success
            }),
            (commands.nextTrackCommand, commands.nextTrackCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.next() }; return .success
            }),
            (commands.previousTrackCommand, commands.previousTrackCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.previous() }; return .success
            }),
            (commands.changePlaybackPositionCommand, commands.changePlaybackPositionCommand.addTarget { [weak self] event in
                guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
                Task { @MainActor in self?.seek(to: event.positionTime) }; return .success
            })
        ]
    }

    private func updateNowPlaying() {
        guard let current else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: current.title,
            MPMediaItemPropertyArtist: current.creator,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    deinit {
        playTask?.cancel()
        searchTask?.cancel()
        loader?.cancel()
        if let progressObserver { player.removeTimeObserver(progressObserver) }
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        commandTargets.forEach { $0.0.removeTarget($0.1) }
    }
}
