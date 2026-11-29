import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

/// A JSON document that can be exported using the iOS Files/share system.
private struct MusicXBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    static var writableContentTypes: [UTType] { [.json] }
    var contents: Data

    init(contents: Data) { self.contents = contents }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        contents = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: contents)
    }
}

private enum MainTab: String, CaseIterable {
    case home = "首页"
    case playlists = "歌单"
    case search = "搜索"
    case library = "音乐库"

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .playlists: "music.note"
        case .search: "magnifyingglass"
        case .library: "music.note"
        }
    }
}

private struct AppSong: Identifiable, Equatable {
    let id: Int
    let title: String
    let artist: String
    let album: String
    let tint: Color
    let onlineSong: MusicSong?

    init(id: Int, title: String, artist: String, album: String, tint: Color, onlineSong: MusicSong? = nil) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.tint = tint
        self.onlineSong = onlineSong
    }
}

private struct LibraryArtist: Identifiable {
    let artist: String
    let song: AppSong
    let count: Int
    var id: String { artist }
}

private struct LibraryAlbum: Identifiable {
    let title: String
    let artist: String
    let song: AppSong
    let count: Int
    var id: String { "\(title)-\(artist)" }
}

private enum LibraryFilter: String, CaseIterable {
    case recent = "最近播放"
    case favorites = "收藏歌曲"
}

private enum LibraryContentType: String, CaseIterable {
    case songs = "歌曲"
    case playlists = "歌单"
    case albums = "专辑"
    case artists = "歌手"
}

private enum PlayerDisplayMode: CaseIterable, Hashable {
    case artwork
    case lyrics
    case queue

    var title: String {
        switch self {
        case .artwork: "封面"
        case .lyrics: "歌词"
        case .queue: "播放队列"
        }
    }

    var symbol: String {
        switch self {
        case .artwork: "square"
        case .lyrics: "quote.bubble"
        case .queue: "list.bullet"
        }
    }

    var next: PlayerDisplayMode {
        let modes = Self.allCases
        let index = modes.firstIndex(of: self) ?? 0
        return modes[(index + 1) % modes.count]
    }

    var previous: PlayerDisplayMode {
        let modes = Self.allCases
        let index = modes.firstIndex(of: self) ?? 0
        return modes[(index - 1 + modes.count) % modes.count]
    }
}

private struct MusicXPageBackground: View {
    var body: some View {
        Color(red: 10/255, green: 14/255, blue: 31/255)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

struct ContentView: View {
    @AppStorage("studioServer") private var studioAddress = StudioServer.defaultAddress
    @State private var studioFeed: StudioFeed?
    @State private var homeChromeCollapsed = false
    @State private var detailChromeCollapsed = false

    private var studioImmersiveActive: Bool {
        guard appearanceMode == "light", !isPlayerPresented, let route = discoveryRoute else { return false }
        return MXReferenceDetail.usesImmersive(route)
    }
    @State private var studioOrigin: URL?
    @State private var studioRefreshToken: UUID?

    @State private var selectedTab: MainTab = .home
    @State private var appearanceMode = "light"
    @State private var lightLibrarySegment = "playlists"
    @State private var lightSearchPlaylistResults: [MusicPlaylist] = []
    @State private var isLightSettingsPresented = false
    @State private var isLightQualityPickerPresented = false
    @State private var isLightSleepTimerPresented = false
    @AppStorage("musicx.sleepTimerDeadline.v1") private var sleepTimerDeadline: Double = 0
    @State private var sleepTimerTask: Task<Void, Never>?
    @State private var isLightPlaylistImportPresented = false
    @State private var lightPlaylistLink = ""
    @State private var lightPlaylistMessage: String?
    @State private var lightPlaylistPreview: ImportedPlaylistSnapshot?
    @State private var isLightPlaylistLoading = false
    @State private var isLightSourceAuthPresented = false
    @State private var isLightLXSourcePresented = false
    @Namespace private var tabSelectionNamespace
    @State private var searchText = ""
    @State private var searchSuggestions = ["十年", "突然好想你", "晴天", "青花瓷"]
    @FocusState private var searchFieldFocused: Bool
    @State private var libraryFilter: LibraryFilter = .recent
    @State private var libraryContentType: LibraryContentType = .songs
    @State private var isLocalMusicAlertPresented = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var restoredPosition: TimeInterval?
    @State private var didRestorePlayback = false
    @State private var lastSavedPlaybackSecond = -1
    @State private var showAllCollections = false
    @State private var currentSong: AppSong?
    @State private var isSeekingProgress = false
    @State private var seekPreviewTime: TimeInterval = 0
    @StateObject private var playerStore = PlayerStore()
    @State private var onlineResults: [AppSong] = []
    @State private var searchResultsBySource: [MusicSource: [AppSong]] = [:]
    @State private var searchErrorsBySource: [MusicSource: String] = [:]
    @State private var isSearching = false
    @State private var searchRequestID = UUID()
    @State private var searchError: String?
    @State private var isPlayerPresented = false
    @State private var playbackRequestID = UUID()
    @State private var playbackTask: Task<Void, Never>?
    @State private var playbackPrefetchTask: Task<Void, Never>?
    @State private var playbackQueueSongs: [AppSong] = []
    @State private var shuffleHistory: [Int] = []
    @State private var shuffleForwardHistory: [Int] = []
    @State private var hasCustomPlaybackQueue = false
    @State private var isResolvingSong = false
    @State private var failedPlaybackSongIDs: Set<Int> = []
    @State private var playbackRetryCounts: [Int: Int] = [:]
    @State private var vpsResolvedSongID: Int?
    @State private var vpsResolvedSource: String?
    @State private var vpsResolvedTrackID: String?
    @State private var vpsResolvedTrackMID: String?
    @AppStorage("musicx.favoriteIDs") private var favoriteIDs = "1,3"
    @AppStorage("musicx.recentIDs") private var recentIDs = ""
    @AppStorage("musicx.recentSongs") private var recentSongsJSON = "[]"
    @AppStorage("musicx.favoriteSongs") private var favoriteSongsJSON = "[]"
    @AppStorage("musicx.importedPlaylists.v1") private var importedPlaylistsJSON = "[]"
    @State private var backupDocument: MusicXBackupDocument?
    @State private var isBackupExportPresented = false
    @State private var isBackupImportPresented = false
    @State private var isBackupNoticePresented = false
    @State private var backupNotice = ""
    @AppStorage("musicx.playbackQuality") private var playbackQualityRaw = MusicQuality.standard.rawValue

    private var selectedMusicQuality: MusicQuality {
        .standard
    }

    private var favorites: Set<Int> {
        Set(favoriteIDs.split(separator: ",").compactMap { Int($0) })
    }

    private func isLibraryEligible(_ song: AppSong) -> Bool {
        song.onlineSong?.source != .kuwo
    }

    private var recentSongs: [AppSong] {
        let stored = decodeLibrarySongs(recentSongsJSON)
            .filter { $0.source != .kuwo }
            .map { appSong(from: $0) }
        var available = stored
        available.append(contentsOf: songs)
        available.append(contentsOf: onlineResults)
        available.append(contentsOf: playbackQueueSongs)
        if let currentSong { available.append(currentSong) }
        available = uniqueLibrarySongs(available).filter(isLibraryEligible)
        let ids = recentIDs.split(separator: ",").compactMap { Int($0) }
        let ordered = ids.compactMap { id in available.first { $0.id == id } }
        return ordered.isEmpty ? stored : ordered
    }

    private var favoriteSongs: [AppSong] {
        let stored = decodeLibrarySongs(favoriteSongsJSON)
            .filter { $0.source != .kuwo }
            .map { appSong(from: $0) }
        var available = stored
        available.append(contentsOf: songs)
        available.append(contentsOf: onlineResults)
        available.append(contentsOf: playbackQueueSongs)
        if let currentSong { available.append(currentSong) }
        available = uniqueLibrarySongs(available).filter(isLibraryEligible)
        let ids = favorites
        let current = available.filter { ids.contains($0.id) }
        return uniqueLibrarySongs(stored + current).filter { ids.contains($0.id) }
    }

    private func decodeLibrarySongs(_ raw: String) -> [MusicSong] {
        guard let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([MusicSong].self, from: data) else { return [] }
        return decoded
    }

    private func uniqueLibrarySongs(_ items: [AppSong]) -> [AppSong] {
        var seen = Set<Int>()
        return items.filter { seen.insert($0.id).inserted }
    }

    private func appSong(from song: MusicSong) -> AppSong {
        AppSong(id: stableSongID(song), title: song.title, artist: song.artist,
                album: song.album ?? "", tint: MusicXTheme.blue, onlineSong: song)
    }

    private func encodedLibrarySongs(_ items: [MusicSong]) -> String {
        guard let data = try? JSONEncoder().encode(items),
              let value = String(data: data, encoding: .utf8) else { return "[]" }
        return value
    }

    @State private var songs: [AppSong] = []
    @State private var homeOfficialCollections: [MusicPlaylist] = []
    // Limit initial all-collection grid work; append more as the user scrolls.
    @State private var visibleCollectionCount = 18
    @State private var isLoadingOfficialCollections = false
    @State private var officialCollectionsError: String?
    @State private var isLoadingHomeSongs = false
    @State private var globalCatalogRefreshTask: Task<Void, Never>?
    @State private var homeLoadError: String?
    @State private var discoveryRoute: MusicDiscoveryRoute?
    @State private var lightRouteHistory: [MusicDiscoveryRoute] = []
    @State private var studioZoom: MXStudioZoomContext?
    @State private var studioZoomViewport: CGRect = .zero
    @Environment(\.accessibilityReduceMotion) private var studioReduceMotion
    @State private var isDiscoveryPopping = false
    @State private var isSettingsAlertPresented = false
    @State private var isLXSourceTestPresented = false
    @State private var isSourceAccessPromptPresented = false
    @State private var sourceAccessPhrase = ""
    @State private var isSourceAccessDeniedPresented = false
    @State private var isSourceAccessGrantedPresented = false

    private var filteredSongs: [AppSong] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return songs }
        return onlineResults
    }

    private var libraryArtists: [LibraryArtist] {
        let grouped = Dictionary(grouping: librarySongs) { $0.artist.trimmingCharacters(in: .whitespacesAndNewlines) }
        return grouped.keys.filter { !$0.isEmpty }.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.compactMap { artist in
            guard let tracks = grouped[artist], let first = tracks.first else { return nil }
            return LibraryArtist(artist: artist, song: first, count: tracks.count)
        }
    }

    private var librarySongs: [AppSong] {
        switch libraryFilter {
        case .favorites: favoriteSongs
        case .recent: recentSongs
        }
    }

    private var libraryAlbums: [LibraryAlbum] {
        let grouped = Dictionary(grouping: librarySongs) { song in
            let album = song.album.trimmingCharacters(in: .whitespacesAndNewlines)
            return album.isEmpty ? song.title : album
        }
        return grouped.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.compactMap { title in
            guard let tracks = grouped[title], let first = tracks.first else { return nil }
            return LibraryAlbum(title: title, artist: first.artist, song: first, count: tracks.count)
        }
    }

    var body: some View {
        finalAppView
            .preferredColorScheme(isPlayerPresented || studioImmersiveActive || appearanceMode != "light" ? .dark : .light)
    }

    private var finalAppView: some View {
        lightPresentedView
            .task(id: studioAddress + (scenePhase == .active ? "#active" : "#inactive")) {
                guard scenePhase == .active else { return }
                guard let server = StudioServer(studioAddress) else {
                    studioOrigin = nil
                    studioFeed = nil
                    studioRefreshToken = nil
                    async let a: Void = loadHomeSongs()
                    async let b: Void = loadOfficialCollections()
                    _ = await (a,b)
                    return
                }
                if studioOrigin != server.base {
                    studioOrigin = server.base
                    studioRefreshToken = nil
                    studioFeed = server.cached()
                }
                while !Task.isCancelled {
                    await refreshStudio(server)
                    if studioFeed == nil && !Task.isCancelled {
                        async let a: Void = loadHomeSongs()
                        async let b: Void = loadOfficialCollections()
                        _ = await (a,b)
                    }
                    do { try await Task.sleep(for: .seconds(300)) } catch { return }
                }
            }
    }

    private var lightPresentedView: some View {
        lifecycleView
            .sheet(isPresented: $isLightSettingsPresented) {
                MXLightSettings(
                    onSources: { isLightSettingsPresented = false; isLightSourceAuthPresented = true },
                    onBackup: { isLightSettingsPresented = false; exportMusicBackup() },
                    onRestore: { isLightSettingsPresented = false; isBackupImportPresented = true })
            }
            .sheet(isPresented: $isLightPlaylistImportPresented) {
                lightPlaylistImportSheet
            }
            .sheet(isPresented: $isLightQualityPickerPresented) {
                MXLightQualityPicker(selectedQualityRaw: $playbackQualityRaw)
                    .presentationDetents([.height(405)])
                    .presentationDragIndicator(.hidden)
            }
            .sheet(isPresented: $isLightSleepTimerPresented) {
                MXLightSleepTimer(deadline: $sleepTimerDeadline)
                    .presentationDetents([.height(430)])
                    .presentationDragIndicator(.hidden)
            }
            .alert("音源管理", isPresented: $isLightSourceAuthPresented) {
                SecureField("输入暗号", text: $sourceAccessPhrase)
                Button("取消", role: .cancel) { sourceAccessPhrase = "" }
                Button("验证") {
                    if sourceAccessPhrase == "qianxiao" {
                        isLightLXSourcePresented = true
                    } else {
                        backupNotice = "别闹，暗号不对。"
                        isBackupNoticePresented = true
                    }
                    sourceAccessPhrase = ""
                }
            } message: {
                Text("音源管理需要验证暗号")
            }
            .sheet(isPresented: $isLightLXSourcePresented) {
                Text("音源由 Studio 服务端统一管理，客户端本地音源已禁用。").padding()
                    .preferredColorScheme(.light)
            }
    }

    private var lifecycleView: some View {
        backupPresentedView
            .onChange(of: discoveryRoute?.id) { oldValue, newValue in
                if oldValue == nil && newValue != nil { isDiscoveryPopping = false }
            }
            .onAppear {
                restorePlaybackSession()
                playerStore.setRepeatOneEnabled(repeatMode == 2)
                scheduleSleepTimer()
            }
            // Shared metadata task: both the classic and the light player read
            // lyricLines from here. Previously only the classic player loaded them.
            .task(id: currentSong?.onlineSong?.id) {
                await loadPlayerMetadata()
            }
            .onChange(of: repeatMode) { _, newValue in
                playerStore.setRepeatOneEnabled(newValue == 2)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    savePlaybackSession()
                } else {
                    scheduleSleepTimer()
                    // The foreground catalogue task handles both Studio and legacy refresh.
                }
            }
            .onChange(of: sleepTimerDeadline) { _, _ in
                scheduleSleepTimer()
            }
            .onChange(of: playerStore.currentTime) { _, time in
                guard time.isFinite else { return }
                let second = Int(time)
                if second / 5 != lastSavedPlaybackSecond / 5 {
                    savePlaybackSession()
                    lastSavedPlaybackSecond = second
                }
            }
            .onChange(of: playerStore.isPlaying) { _, _ in savePlaybackSession() }
            .onChange(of: playbackQueueSongs.map(\.id)) { _, _ in savePlaybackSession() }
    }

    private var backupPresentedView: some View {
        presentationView
            
            .fileExporter(isPresented: $isBackupExportPresented,
                          document: backupDocument,
                          contentType: .json,
                          defaultFilename: "MusicXS2-Backup") { result in
                if case .failure(let error) = result {
                    backupNotice = "导出失败：\(error.localizedDescription)"
                    isBackupNoticePresented = true
                }
            }
            .fileImporter(isPresented: $isBackupImportPresented,
                          allowedContentTypes: [.json],
                          allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    let accessible = url.startAccessingSecurityScopedResource()
                    defer { if accessible { url.stopAccessingSecurityScopedResource() } }
                    do {
                        try restoreMusicBackup(Data(contentsOf: url))
                    } catch {
                        backupNotice = "恢复失败：\(error.localizedDescription)"
                        isBackupNoticePresented = true
                    }
                case .failure(let error):
                    backupNotice = "文件选择失败：\(error.localizedDescription)"
                    isBackupNoticePresented = true
                }
            }
            .alert("音乐数据备份", isPresented: $isBackupNoticePresented) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(backupNotice)
            }
    }

    private var presentationView: some View {
        playbackView
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                studioZoomViewport = frame
            }
            .environment(\.mxStudioZoomAction, openStudioZoom)
            // Keep each transition scoped to its own overlay. Applying multiple
            // animations to the entire playback tree also animates unrelated
            // player-progress, artwork and list updates during navigation.
            .overlay {
                allCollectionsOverlay
                    .animation(.easeInOut(duration: 0.28), value: showAllCollections)
            }
            .overlay {
                discoveryOverlay
                    .animation(studioNavigationAnimation, value: discoveryRoute?.id)
            }
            .overlay {
                playerOverlay
                    .animation(.easeInOut(duration: 0.28), value: isPlayerPresented)
            }
    }

    private var playbackView: some View {
        appContent
            .preferredColorScheme(isPlayerPresented || studioImmersiveActive || appearanceMode != "light" ? .dark : .light)
            .confirmationDialog("播放设置", isPresented: $isSettingsAlertPresented, titleVisibility: .visible) {
                Button("标准音质 · 128 kbps") { playbackQualityRaw = MusicQuality.standard.rawValue }
                Button("取消", role: .cancel) { }
            } message: {
                Text("当前音质：\(qualityDisplayName(selectedMusicQuality))。Studio 当前仅支持标准音质。")
            }
            .onReceive(NotificationCenter.default.publisher(for: .musicXRemoteNextTrack)) { _ in
                stepSong(by: 1)
            }
            .onReceive(NotificationCenter.default.publisher(for: .musicXRemotePreviousTrack)) { _ in
                stepSong(by: -1)
            }
            .onReceive(NotificationCenter.default.publisher(for: .musicXPlaybackDidFinish)) { _ in
                playNextAfterNaturalFinish()
            }
            .onReceive(NotificationCenter.default.publisher(for: .musicXPlaybackFailed)) { notification in
                guard let failedItem = notification.object as? AVPlayerItem,
                      playerStore.isCurrentItem(failedItem) else { return }
                // QQ must follow the same per-provider retry path as other
                // platforms. Imported LX scripts and cross-platform fallback
                // would otherwise never run after AVPlayer rejects a QQ stream.
                retryCurrentSongWithFreshURL()
            }
    }

    private var appContent: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            lightRootPage
                .id(selectedTab.rawValue)
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.20), value: selectedTab)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selectedTab != .home && !(selectedTab == .search && searchFieldFocused) {
                lightChrome
            }
        }
        .overlay(alignment: .bottom) {
            if selectedTab == .home { lightChrome }
        }
        .onChange(of: selectedTab) { _, _ in homeChromeCollapsed = false }
    }

    @ViewBuilder
    private var allCollectionsOverlay: some View {
        if showAllCollections {
            allCollectionsPage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MusicXTheme.background)
                .transition(.asymmetric(insertion: .move(edge: .trailing),
                                        removal: .move(edge: .trailing)))
                .zIndex(25)
        }

    }

    @ViewBuilder
    private var discoveryOverlay: some View {
        if let route = discoveryRoute {
            Group {
                if appearanceMode == "light" {
                    MXReferenceDetail(
                        route: route,
                        favorites: favoriteSongs.compactMap(\.onlineSong),
                        onBack: popLightRoute,
                        onPlay: { song, tracks in playCollectionTrack(song, in: tracks) },
                        onOpen: pushLightRoute,
                        isFavorite: { track in favorites.contains(stableSongID(track)) },
                        onFavorite: { track in toggleFavorite(appSong(from: track)) },
                        currentTrackID: currentSong?.id,
                        isPlaying: playerStore.isPlaying,
                        onChromeScroll: { collapsed in
                            withAnimation(.easeInOut(duration: 0.22)) { detailChromeCollapsed = collapsed }
                        }
                    )
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if !MXReferenceDetail.usesImmersive(route) {
                            studioChrome(selection: selectedTab.rawValue, fromDetail: true)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if MXReferenceDetail.usesImmersive(route) {
                            studioChrome(selection: selectedTab.rawValue, fromDetail: true)
                                .environment(\.colorScheme, .dark)
                        }
                    }
                    .onAppear { detailChromeCollapsed = false }
                } else {
                    MusicDiscoveryPage(
                route: route,
                featuredAlbums: [],
                selectedMainTab: selectedTab.rawValue,
                onSelectMainTab: { title in
                    isDiscoveryPopping = true
                    withAnimation(.easeInOut(duration: 0.28)) {
                        selectedTab = MainTab.allCases.first(where: { $0.rawValue == title }) ?? .home
                        discoveryRoute = nil
                    }
                },
                onClose: { _ in
                    isDiscoveryPopping = true
                    withAnimation(.easeInOut(duration: 0.28)) { discoveryRoute = nil }
                },
                onPlay: { playDiscoverySong($0) },
                favoriteTracks: favoriteSongs.compactMap(\.onlineSong),
                isFavorite: { song in favorites.contains(stableSongID(song)) },
                onToggleFavorite: { song in
                    let item = AppSong(id: stableSongID(song), title: song.title, artist: song.artist,
                                       album: song.album ?? "", tint: MusicXTheme.blue, onlineSong: song)
                    toggleFavorite(item)
                },
                currentSong: currentSong?.onlineSong,
                isPlaying: playerStore.isPlaying,
                onTogglePlayback: { toggleCurrentPlayback() },
                onOpenPlayer: { isPlayerPresented = true },
                onPrevious: { stepSong(by: -1) },
                onNext: { stepSong(by: 1) },
                onOpenQueue: { playerDisplayMode = .queue; isPlayerPresented = true },
                onQueueChanged: installDiscoveryQueue,
                onPlayCollectionTrack: playCollectionTrack,
                currentTime: playerStore.currentTime,
                duration: playerStore.duration,
                onOpenPlaylist: { playlistID in
                    isDiscoveryPopping = false
                    withAnimation(.easeInOut(duration: 0.28)) { discoveryRoute = .playlistByID(playlistID) }
                },
                onOpenPlaylistKeyword: { keyword in
                    isDiscoveryPopping = false
                    withAnimation(.easeInOut(duration: 0.28)) { discoveryRoute = .playlist(keyword) }
                },
                onOpenFeaturedPick: {
                    isDiscoveryPopping = false
                    withAnimation(.easeInOut(duration: 0.28)) { discoveryRoute = .featuredPick }
                },
                onOpenAlbum: { title, artist in
                    isDiscoveryPopping = false
                    withAnimation(.easeInOut(duration: 0.28)) { discoveryRoute = .album(title: title, artist: artist) }
                },
                onSelectChart: { chart in
                    isDiscoveryPopping = false
                    withAnimation(.easeInOut(duration: 0.28)) { discoveryRoute = .chart(chart) }
                }
            )
                }
            }
            .id(route.id)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(appearanceMode == "light" ? MXLight.background : MusicXTheme.background)
            // Navigation direction is fixed: push enters from the right,
            // pop exits to the right. A transient back-navigation flag must
            // not reverse a newly inserted page during the same animation.
            .transition(studioDetailTransition(route))
            .zIndex(30)
        }
    }

    @ViewBuilder
    private var playerOverlay: some View {
        if isPlayerPresented {
            Group {
                if appearanceMode == "light" {
                    lightNowPlaying
                } else {
                    nowPlayingPage
                }
            }
                .transition(.asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .trailing)))
                .zIndex(40)
        }
    }


    private var studioNavigationAnimation: Animation? {
        if studioReduceMotion { return nil }
        return studioZoom != nil ? .smooth(duration: 0.42) : .easeInOut(duration: 0.28)
    }

    private func studioDetailTransition(_ route: MusicDiscoveryRoute) -> AnyTransition {
        if studioReduceMotion { return .identity }
        if appearanceMode == "light", lightRouteHistory.isEmpty,
           let zoom = studioZoom, zoom.routeID == route.id {
            return .studioCoverZoom(zoom)
        }
        return .asymmetric(
            insertion: .move(edge: appearanceMode == "light" && isDiscoveryPopping ? .leading : .trailing),
            removal: .move(edge: appearanceMode == "light" && !isDiscoveryPopping ? .leading : .trailing)
        )
    }

    private func openStudioZoom(_ source: CGRect, _ action: () -> Void) {
        guard discoveryRoute == nil, appearanceMode == "light", !studioReduceMotion else {
            action()
            return
        }
        let viewport = studioZoomViewport
        let visible = source.intersection(viewport)
        withAnimation(.smooth(duration: 0.42)) {
            action()
            if let route = discoveryRoute, !visible.isNull, !visible.isEmpty,
               visible.width > 12, visible.height > 12,
               viewport.width > 100, viewport.height > 100 {
                studioZoom = MXStudioZoomContext(routeID: route.id, source: visible, viewport: viewport)
            } else {
                studioZoom = nil
            }
        }
    }

    private func pushLightRoute(_ next: MusicDiscoveryRoute) {
        isDiscoveryPopping = false
        if let current = discoveryRoute { lightRouteHistory.append(current) }
        withAnimation(.easeInOut(duration: 0.28)) {
            discoveryRoute = next
        }
    }

    private func popLightRoute() {
        isDiscoveryPopping = true
        let closingZoomID = studioZoom?.routeID
        withAnimation(studioNavigationAnimation, completionCriteria: .removed) {
            if let previous = lightRouteHistory.popLast() {
                discoveryRoute = previous
            } else {
                discoveryRoute = nil
            }
        } completion: {
            if discoveryRoute == nil, studioZoom?.routeID == closingZoomID {
                studioZoom = nil
            }
        }
    }

    // Warm-light views are fed by the SAME store and song queue as classic mode.
    private func lightSong(_ track: AppSong) -> MXLightTrack {
        MXLightTrack(id: track.id, title: track.title, artist: track.artist,
                     album: track.album, artworkURL: track.onlineSong?.artworkURL,
                     duration: track.onlineSong?.duration,
                     source: track.onlineSong?.source)
    }

    private func lightPlaylist(_ item: MusicPlaylist) -> MXLightCollection {
        MXLightCollection(id: item.id, name: item.name, count: item.trackCount,
                          artworkURL: item.artworkURL, source: item.source)
    }

    private var lightImportedPlaylists: [ImportedPlaylistSnapshot] {
        guard let data = importedPlaylistsJSON.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([ImportedPlaylistSnapshot].self, from: data)) ?? []
    }

    private func openLightPlaylist(_ id: String) {
        if let imported = lightImportedPlaylists.first(where: { $0.id == id }) {
            discoveryRoute = .playlistByID(imported.displayPlaylist)
        } else if let official = homeOfficialCollections.first(where: { $0.id == id }) {
            discoveryRoute = .playlistByID(official)
        }
    }

    private func openLightArtist(_ name: String) {
        discoveryRoute = .musicCategory(title: name, subtitle: "歌手",
                                         artwork: "", keyword: name)
    }

    private func moveLightQueue(_ indices: IndexSet, _ destination: Int) {
        // The visual queue excludes the playing track; keep that item active.
        var next = playbackQueue.filter { $0.id != currentSong?.id }
        guard !next.isEmpty else { return }
        next.move(fromOffsets: indices, toOffset: destination)
        playbackQueueSongs = (currentSong.map { [$0] } ?? []) + next
        hasCustomPlaybackQueue = true
        resetShuffleHistory()
    }

    private func openLightScene(_ keyword: String) {
        discoveryRoute = .musicCategory(title: keyword, subtitle: "音乐分类",
                                         artwork: "", keyword: keyword)
    }

    private func playLightHomeSong(_ id: Int) {
        guard let tapped = songs.first(where: { $0.id == id }),
              let track = tapped.onlineSong else { return }
        playCollectionTrack(track, in: songs.compactMap(\.onlineSong))
    }

    private func playLightLibrarySong(_ id: Int, section: String) {
        let displayed = section == "favorites" ? favoriteSongs : recentSongs
        libraryFilter = section == "favorites" ? .favorites : .recent
        guard let index = displayed.firstIndex(where: { $0.id == id }) else { return }
        playLibrarySong(in: displayed, at: index)
    }

    private func lightSearchSong(_ id: Int) -> AppSong? {
        filteredSongs.first(where: { $0.id == id })
            ?? (searchResultsBySource[.qq] ?? []).first(where: { $0.id == id })
            ?? (searchResultsBySource[.netease] ?? []).first(where: { $0.id == id })
    }

    private func playLightSearchResult(_ id: Int, from selectedSource: String) {
        let queue: [AppSong]
        switch selectedSource {
        case "QQ 音乐": queue = searchResultsBySource[.qq] ?? []
        case "网易云": queue = searchResultsBySource[.netease] ?? []
        default: queue = filteredSongs
        }
        guard let found = queue.first(where: { $0.id == id })
                ?? lightSearchSong(id) else { return }
        playbackQueueSongs = queue.contains(where: { $0.id == found.id })
            ? queue : [found] + queue
        hasCustomPlaybackQueue = true
        resetShuffleHistory()
        select(found)
    }

    @ViewBuilder private var lightRootPage: some View {
        switch selectedTab {
        case .home:
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 38) {
                    HStack {
                        Text("首页").font(.system(size: 36, weight: .bold))
                        Spacer()
                        Button { isLightSettingsPresented = true } label: {
                            Image(systemName: "gearshape")
                                .font(.system(size: 22, weight: .medium))
                                .frame(width: 44, height: 44)
                                .glassEffect(.regular, in: .circle)
                        }.buttonStyle(.plain).accessibilityLabel("设置")
                    }.padding(.horizontal, MXStudioEditorialMetrics.inset)
                    studioHomeSections
                }.padding(.top, 12).padding(.bottom, 160)
            }
            .onScrollGeometryChange(for: Int.self) { geometry in
                Int(max(0, geometry.contentOffset.y + geometry.contentInsets.top) / 12)
            } action: { old, new in
                let collapse = new >= 4 && new > old
                if collapse || new < old || new <= 1 {
                    withAnimation(.easeInOut(duration: 0.22)) { homeChromeCollapsed = collapse }
                }
            }
            .refreshable { await refreshGlobalCatalog() }
            .background(Color.white)
        case .playlists:
            MXStudioPlaylistPage(
                serverItems: StudioServer(studioAddress) != nil
                    ? (studioFeed?.sections.filter { $0.type == "playlists" }.flatMap(\.items) ?? [])
                    : [],
                fallbackPlaylists: homeOfficialCollections,
                onOpenTheme: { title, asset, keyword in
                    pushLightRoute(.musicCategory(title: title, subtitle: "场景歌单",
                                                   artwork: asset, keyword: keyword))
                },
                onOpenStudio: { item in
                    if let server = StudioServer(studioAddress) {
                        pushLightRoute(.studio(StudioDestination(item: item, server: server)))
                    }
                },
                onOpenPlaylist: { playlist in pushLightRoute(.playlistByID(playlist)) }
            )
        case .search:
            MXLightSearch(
                searchText: $searchText, songs: filteredSongs.map(lightSong),
                playlists: lightSearchPlaylistResults.map(lightPlaylist),
                currentTrackID: currentSong?.id, isPlaying: playerStore.isPlaying,
                isLoading: isSearching, onScene: openLightScene,
                onSong: { id in
                    playLightSearchResult(id, from: "全部来源")
                },
                isFavorite: { id in favorites.contains(id) },
                onFavorite: { id in
                    if let found = lightSearchSong(id) {
                        toggleFavorite(found)
                    }
                },
                onAlbum: { title, artist in discoveryRoute = .album(title: title, artist: artist) },
                onArtist: openLightArtist,
                onPlaylist: { id in
                    if let playlist = lightSearchPlaylistResults.first(where: { $0.id == id }) {
                        discoveryRoute = .playlistByID(playlist)
                    }
                })
            .task(id: searchText) {
                let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                if keyword.isEmpty {
                    onlineResults = []
                    searchResultsBySource = [:]
                    searchErrorsBySource = [:]
                    lightSearchPlaylistResults = []
                    searchError = nil
                } else {
                    try? await Task.sleep(for: .milliseconds(450))
                    guard !Task.isCancelled else { return }
                    async let playlistSearch = MusicCatalogSearchEngine().searchPlaylists(
                        keyword: keyword, count: 10)
                    await searchOnline(keyword)
                    let playlists = (try? await playlistSearch) ?? []
                    guard !Task.isCancelled,
                          searchText.trimmingCharacters(in: .whitespacesAndNewlines) == keyword else { return }
                    lightSearchPlaylistResults = playlists
                }
            }
        case .library:
            MXLightLibrary(
                segment: $lightLibrarySegment, recent: recentSongs.map(lightSong),
                favorites: favoriteSongs.map(lightSong),
                playlists: lightImportedPlaylists.map { lightPlaylist($0.displayPlaylist) },
                currentTrackID: currentSong?.id, isPlaying: playerStore.isPlaying,
                onSong: playLightLibrarySong,
                onFavorite: { id in
                    if let song = (favoriteSongs + recentSongs).first(where: { $0.id == id }) {
                        toggleFavorite(song)
                    }
                },
                onPlaylist: openLightPlaylist,
                onImport: { isLightPlaylistImportPresented = true },
                onSettings: { isLightSettingsPresented = true })
        }
    }

    private var lightChrome: some View {
        studioChrome(selection: selectedTab.rawValue, fromDetail: false)
    }

    private func studioChrome(selection: String, fromDetail: Bool) -> some View {
        MXStudioHomeChrome(
            selectedTab: selection,
            onTab: { name in
                guard let tab = MainTab(rawValue: name) else { return }
                if fromDetail {
                    lightRouteHistory.removeAll()
                    isDiscoveryPopping = true
                    studioZoom = nil
                    discoveryRoute = nil
                }
                selectedTab = tab
            },
            now: currentSong.map(lightSong),
            isPlaying: playerStore.isPlaying,
            isResolving: isResolvingSong || playerStore.isBuffering,
            onPlayer: { isPlayerPresented = true },
            onPlayPause: { toggleCurrentPlayback() },
            onNext: { stepSong(by: 1) },
            collapsed: fromDetail ? detailChromeCollapsed : (selectedTab == .home && homeChromeCollapsed),
            onExpand: {
                withAnimation(.easeInOut(duration: 0.22)) {
                    if fromDetail { detailChromeCollapsed = false } else { homeChromeCollapsed = false }
                }
            }
        )
    }

    private var lightNowPlaying: some View {
        MXReferencePlayer(
            song: currentSong.map(lightSong), queue: playbackQueue.map(lightSong),
            lyrics: lyricLines.map(\.text), activeLyricIndex: activeLyricIndex,
            lyricsUnavailable: lyricsUnavailable,
            isPlaying: playerStore.isPlaying,
            isLoading: isResolvingSong || playerStore.isBuffering,
            currentTime: playerStore.currentTime, duration: playerStore.duration,
            repeatMode: repeatMode, shuffle: isShuffleEnabled,
            isFavorite: currentSong.map { favorites.contains($0.id) } ?? false,
            mode: Binding(
                get: {
                    switch playerDisplayMode {
                    case .artwork: "artwork"
                    case .lyrics: "lyrics"
                    case .queue: "queue"
                    }
                },
                set: { name in
                    switch name {
                    case "lyrics": playerDisplayMode = .lyrics
                    case "queue": playerDisplayMode = .queue
                    default: playerDisplayMode = .artwork
                    }
                }
            ),
            onClose: { isPlayerPresented = false },
            onPlayPause: { toggleCurrentPlayback() },
            onNext: { stepSong(by: 1) },
            onPrevious: { stepSong(by: -1) },
            onSeek: { playerStore.seek(to: $0) },
            onRepeat: { repeatMode = (repeatMode + 1) % 3 },
            onShuffle: { isShuffleEnabled.toggle(); resetShuffleHistory() },
            onFavorite: { if let song = currentSong { toggleFavorite(song) } },
            onQueuePlay: { id in
                if let song = playbackQueue.first(where: { $0.id == id }) { selectManually(song) }
            },
            onRemoveQueue: { id in
                if let song = playbackQueue.first(where: { $0.id == id }) { removeFromQueue(song) }
            },
            onClearQueue: clearQueue,
            onMoveQueue: moveLightQueue,
            onQuality: { isLightQualityPickerPresented = true },
            onSleepTimer: { isLightSleepTimerPresented = true }
        )
    }

    // The timer is owned by the common player state, not the presented
    // player view. It survives closing the player and persists the deadline.
    // The active-scene recheck handles timers deferred by iOS suspension.
    @MainActor private func scheduleSleepTimer() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        let deadline = sleepTimerDeadline
        guard deadline > 0 else { return }
        let secondsLeft = deadline - Date().timeIntervalSince1970
        if secondsLeft <= 0 {
            playerStore.pause()
            sleepTimerDeadline = 0
            return
        }
        sleepTimerTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(secondsLeft))
            } catch {
                return
            }
            guard !Task.isCancelled,
                  sleepTimerDeadline == deadline,
                  Date().timeIntervalSince1970 >= deadline else { return }
            playerStore.pause()
            sleepTimerDeadline = 0
        }
    }

    @MainActor private func previewLightImport() async {
        lightPlaylistMessage = nil
        lightPlaylistPreview = nil
        isLightPlaylistLoading = true
        defer { isLightPlaylistLoading = false }
        do {
            let result = try await PlatformCollectionCatalog().importSharedPlaylist(shareText: lightPlaylistLink)
            lightPlaylistPreview = ImportedPlaylistSnapshot(playlist: result.playlist, songs: result.songs)
        } catch {
            lightPlaylistMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    private func saveLightImport() {
        guard let preview = lightPlaylistPreview else { return }
        var rows = lightImportedPlaylists
        rows.removeAll { $0.id == preview.id }
        rows.append(preview)
        guard let data = try? JSONEncoder().encode(rows),
              let json = String(data: data, encoding: .utf8) else { return }
        importedPlaylistsJSON = json
        isLightPlaylistImportPresented = false
        lightPlaylistPreview = nil
        lightPlaylistLink = ""
    }

    private var lightPlaylistImportSheet: some View {
        MXReferencePlaylistImport(
            shareLink: $lightPlaylistLink,
            isLoading: isLightPlaylistLoading,
            errorText: lightPlaylistMessage,
            preview: lightPlaylistPreview.map {
                MXLightCollection(
                    id: $0.id, name: $0.displayName,
                    count: $0.songs.count, artworkURL: $0.playlist.artworkURL,
                    source: $0.playlist.source
                )
            },
            onBack: { isLightPlaylistImportPresented = false },
            onParse: { Task { await previewLightImport() } },
            onSave: saveLightImport
        )
    }

    private var homePage: some View {
        ZStack(alignment: .top) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 15) {
                    if studioFeed != nil {
                        heroHeader
                        publishedSections(light: false)
                    } else {
                        heroAndRecommendation
                        chartSection
                        newMusicSection
                        featuredCollectionSection
                    }
                }
                .padding(.top, 0)
                .padding(.bottom, 8)
            }
            .scrollBounceBehavior(.always)
            .refreshable { await refreshGlobalCatalog() }
        }
        .background {
            let navy = Color(red: 10/255, green: 14/255, blue: 31/255)

            LinearGradient(
                stops: [
                    .init(color: Color(red: 30/255,  green: 42/255,  blue: 107/255), location: 0.00),
                    .init(color: Color(red: 75/255,  green: 52/255,  blue: 144/255), location: 0.25),
                    .init(color: Color(red: 154/255, green: 79/255,  blue: 143/255), location: 0.45),
                    .init(color: Color(red: 232/255, green: 112/255, blue: 138/255), location: 0.64),
                    .init(color: Color(red: 248/255, green: 176/255, blue: 104/255), location: 0.75),
                    .init(color: Color(red: 122/255, green: 74/255,  blue: 120/255), location: 0.85),
                    .init(color: navy,                                               location: 1.00)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 200)
            .frame(maxWidth: .infinity)
            .frame(maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        }
        .ignoresSafeArea(edges: .top)
    }

    private func openStudioCover(_ cover: MXStudioCover) {
        pushLightRoute(.musicCategory(title: cover.title,
                                       subtitle: cover.isScene ? "场景歌单" : "音乐分类",
                                       artwork: cover.asset, keyword: cover.keyword))
    }

    private func studioChart(_ chart: MXStudioChart, play: Bool) {
        if let server = StudioServer(studioAddress),
           let section = studioFeed?.sections.first(where: { $0.type == "charts" }),
           let item = section.items.first(where: { $0.title.contains(chart.match) }) {
            let dest = StudioDestination(item: item, server: server, localArtwork: "studio_chart_" + chart.rawValue)
            if play {
                Task { @MainActor in
                    let tracks = (try? await dest.load()) ?? []
                    if let first = tracks.first { playCollectionTrack(first, in: tracks) }
                    else { discoveryRoute = .studio(dest) }
                }
            } else { discoveryRoute = .studio(dest) }
        } else if play {
            Task { @MainActor in
                let tracks = (try? await MusicCatalogSearchEngine().toplist(chart.route, count: 50)) ?? []
                if let first = tracks.first { playCollectionTrack(first, in: tracks) }
                else { discoveryRoute = .chart(chart.route) }
            }
        } else { discoveryRoute = .chart(chart.route) }
    }

    private func openStudioFeatured(_ item: MXStudioFeatured) {
        let sections = studioFeed?.sections ?? []
        let daily = sections.first { $0.type == "daily" }
        let favorite = favoriteSongs.compactMap(\.onlineSong)
        let recent = recentSongs.compactMap(\.onlineSong)
        let suggested = sections.first { $0.type == "guess" }?.items.compactMap(\.song) ?? []
        let fresh = sections.first { $0.type == "new" }?.items.compactMap(\.song) ?? []
        let dailyTracks = daily?.items.compactMap(\.song) ?? []
        func unique(_ tracks: [MusicSong]) -> [MusicSong] {
            var seen = Set<String>()
            return tracks.filter { seen.insert($0.source.rawValue + ":" + $0.id).inserted }
        }
        func local(_ tracks: [MusicSong]) {
            guard let server = StudioServer(studioAddress) ?? StudioServer(StudioServer.defaultAddress) else { return }
            pushLightRoute(.studio(StudioDestination(localID: "featured-" + item.id, title: item.title,
                artwork: item.asset, tracks: Array(unique(tracks).prefix(100)), server: server)))
        }
        switch item {
        case .daily:
            if let daily, let server = StudioServer(studioAddress) {
                pushLightRoute(.studio(StudioDestination(section: daily, server: server, localArtwork: item.asset)))
            } else { pushLightRoute(.daily) }
        case .favorites:
            pushLightRoute(.featuredPick)
        case .shuffle:
            local(unique(favorite + recent + dailyTracks + suggested).shuffled())
        case .memories:
            local(recent)
        case .chinese_hits:
            pushLightRoute(.musicCategory(title: item.title, subtitle: "场景歌单", artwork: item.asset, keyword: "华语经典金曲"))
        case .radio:
            let artists = Set((favorite + recent).map { $0.artist.lowercased() })
            let candidates = unique(suggested + dailyTracks + fresh)
            let matched = candidates.filter { artists.contains($0.artist.lowercased()) }
            local((matched.isEmpty ? candidates : matched).shuffled())
        case .instrumental:
            pushLightRoute(.musicCategory(title: item.title, subtitle: "场景歌单", artwork: item.asset, keyword: "纯音乐 钢琴"))
        case .discover:
            let known = Set((favorite + recent).map { $0.title.lowercased() + "|" + $0.artist.lowercased() })
            local(unique(suggested + fresh + dailyTracks).filter {
                !known.contains($0.title.lowercased() + "|" + $0.artist.lowercased())
            })
        }
    }

    @ViewBuilder
    private var studioHomeSections: some View {
        let sections = studioFeed?.sections ?? []
        let new = sections.first { $0.type == "new" }
        let guess = sections.first { $0.type == "guess" }
        let artists = sections.first { $0.type == "artists" }
        let server = StudioServer(studioAddress)
        let newTracks = new?.items.compactMap(\.song) ?? []
        let guessTracks = guess?.items.compactMap(\.song) ?? []
        MXStudioHomeHero(onOpen: openStudioFeatured)
        MXStudioChartStrip(onMore: { discoveryRoute = .charts }, onChart: studioChart)
        MXStudioCoverGrid(title: "此刻心情", covers: MXStudioCover.scenes, onOpen: openStudioCover,
                          onMore: { selectedTab = .playlists }, horizontal: true)
        MXStudioHomeSongs(title: "新歌速递",
                          songs: Array(newTracks.prefix(12)).map { lightSong(appSong(from: $0)) },
                          onMore: {
                              if let new, let server { discoveryRoute = .studio(StudioDestination(section: new, server: server)) }
                              else { discoveryRoute = .newReleases }
                          },
                          onSong: { id in
                              if let song = newTracks.first(where: { stableSongID($0) == id }) { playCollectionTrack(song, in: newTracks) }
                          })
        if let artists, let server, !artists.items.isEmpty {
            MXStudioArtistStrip(items: artists.items) { item in
                discoveryRoute = .studio(StudioDestination(item: item, server: server))
            }
        }
        MXStudioCoverGrid(title: "音乐风格", covers: MXStudioCover.categories, onOpen: openStudioCover,
                          onMore: { selectedTab = .playlists }, horizontal: true)
        MXStudioHomeSongs(title: "为你推荐",
                          songs: Array(guessTracks.prefix(12)).map { lightSong(appSong(from: $0)) },
                          onMore: {
                              if let guess, let server { discoveryRoute = .studio(StudioDestination(section: guess, server: server)) }
                          },
                          onSong: { id in
                              if let song = guessTracks.first(where: { stableSongID($0) == id }) { playCollectionTrack(song, in: guessTracks) }
                          })
    }

    @ViewBuilder
    private func publishedSections(light: Bool) -> some View {
        if let feed = studioFeed, let server = StudioServer(studioAddress) {
            let sections = feed.sections.filter { !$0.items.isEmpty }
            ForEach(StudioSectionGroup.groups(sections, light: light)) { group in
                if light && group.isScenes {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 9) {
                            ForEach(group.sections) { section in
                                Menu {
                                    ForEach(section.items) { item in
                                        Button(item.title) { discoveryRoute = .studio(StudioDestination(item: item, server: server)) }
                                    }
                                } label: {
                                    Text(section.name).font(.system(size: 14)).foregroundStyle(MXLight.ink)
                                        .padding(.horizontal, 17).frame(height: 40).background(MXLight.cream, in: Capsule())
                                }
                            }
                        }
                    }.padding(.top, 18)
                } else {
                    ForEach(group.sections) { section in
                        publishedSection(section, server: server, light: light)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func publishedSection(_ section: StudioSection, server: StudioServer, light: Bool) -> some View {
        let tracks = section.items.compactMap(\.song)
        let route = MusicDiscoveryRoute.studio(StudioDestination(section: section, server: server))
        if section.type == "radio" {
            StudioRadioCard(title: section.name, light: light) {
                let queue = tracks.shuffled()
                if let first = queue.first { playCollectionTrack(first, in: queue) }
            }.padding(.horizontal, light ? 0 : 16)
        } else if section.type == "daily" && !light {
            recommendationCards(name: section.name, target: route)
        } else if section.type == "daily" && light {
            Button { discoveryRoute = route } label: {
                VStack(alignment: .leading, spacing: 7) {
                    Text(section.name).font(.system(size: 17, weight: .bold))
                    Text("\(tracks.count) 首 · 每日更新").font(.system(size: 11))
                }.foregroundStyle(MXLight.ink).frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 97).padding(.horizontal, 14)
                    .background(MXLight.ochre, in: RoundedRectangle(cornerRadius: 18))
            }.buttonStyle(.plain).padding(.top, 18)
        } else {
            VStack(alignment: .leading, spacing: light ? 13 : 10) {
                if light {
                    MXLightSectionTitle(title: section.name, onMore: tracks.isEmpty ? nil : { discoveryRoute = route }, moreLabel: "全部")
                } else {
                    homeSectionTitle(section.name, action: tracks.isEmpty ? nil : { discoveryRoute = route })
                }
                if !tracks.isEmpty {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                        let song = appSong(from: track)
                        if light {
                            MXLightTrackRow(track: lightSong(song), index: index,
                                            onPlay: { playCollectionTrack(track, in: tracks) },
                                            onFavorite: { toggleFavorite(song) }, favorite: favorites.contains(song.id),
                                            isCurrent: currentSong?.id == song.id, isPlaying: playerStore.isPlaying)
                        } else {
                            homeNewMusicRow(song) { playCollectionTrack(track, in: tracks) }
                        }
                    }
                } else if section.type == "playlists" {
                    let cols = light ? 2 : 3
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: cols), spacing: 14) {
                        ForEach(Array(section.items.enumerated()), id: \.element.id) { index, item in
                            publishedCard(item, server: server, light: light, index: index,
                                          width: max(1, (UIScreen.main.bounds.width - (light ? 48 : 28) - CGFloat(cols-1)*12) / CGFloat(cols)))
                        }
                    }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(Array(section.items.enumerated()), id: \.element.id) { index, item in
                                if !light && section.type == "charts" {
                                    chartTile(item.title, subtitle: section.name, rank: String(format: "%02d", index+1),
                                              icon: "waveform", color: [.orange,.purple,.cyan][index % 3], width: 110,
                                              route: .studio(StudioDestination(item: item, server: server)))
                                } else {
                                    publishedCard(item, server: server, light: light, index: index,
                                                  width: item.kind == "artist" ? 73 : 142)
                                }
                            }
                        }
                    }
                }
            }.padding(.horizontal, light ? 0 : 14).padding(.top, light ? 26 : 0)
        }
    }

    private func publishedCard(_ item: StudioItem, server: StudioServer, light: Bool, index: Int, width: CGFloat) -> some View {
        Button { discoveryRoute = .studio(StudioDestination(item: item, server: server)) } label: {
            VStack(alignment: .leading, spacing: 7) {
                Group {
                    if light { MXLightArtwork(url: item.artworkURL, size: width, variant: index) }
                    else {
                        AsyncImage(url: item.artworkURL) { phase in
                            if let image = phase.image { image.resizable().scaledToFill() }
                            else { artworkFallback(tint: MusicXTheme.blue) }
                        }
                    }
                }.frame(width: width, height: width).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: item.kind == "artist" ? width/2 : 15))
                Text(item.title).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(light ? MXLight.ink : .white).lineLimit(2)
                if !item.artist.isEmpty {
                    Text(item.artist).font(.caption).foregroundStyle(light ? MXLight.muted : MusicXTheme.muted).lineLimit(1)
                }
            }.frame(width: width, alignment: .leading)
        }.buttonStyle(.plain)
    }

    private var heroAndRecommendation: some View {
        VStack(alignment: .leading, spacing: 10) { heroHeader; recommendationSection }
    }

    // DESIGN LOCK: fixed vinyl-record hero artwork from the approved home reference.
    // Home hero follows the supplied gradient-header reference.
    private var heroHeader: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                Text("发现音乐")
                    .font(.system(size: 34, weight: .bold))
                    .tracking(0.1)
                    .foregroundStyle(.white)
                Text("— 好音乐，总在心里 —")
                    .font(.system(size: 13, weight: .medium))
                    .tracking(1.25)
                    .foregroundStyle(.white.opacity(0.90))
            }
            Spacer(minLength: 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 122, alignment: .bottom)
        .padding(.horizontal, 20)
        .padding(.top, 56)
        .offset(y: -63)
    }

    // Two rectangular gradient entry cards, matching the supplied home reference.
    private var recommendationSection: some View { recommendationCards() }

    private func recommendationCards(name: String = "每日推荐", target: MusicDiscoveryRoute = .daily) -> some View {
        GeometryReader { proxy in
            let gap: CGFloat = 12
            let width = max(0, (proxy.size.width - gap) / 2)
            HStack(spacing: gap) {
                recommendationTile(
                    title: name, subtitle: "每日更新", icon: "play.fill",
                    colors: [Color(red: 0.98, green: 0.61, blue: 0.36), Color(red: 0.70, green: 0.25, blue: 0.48)],
                    route: target, width: width
                )
                recommendationTile(
                    title: "我喜欢", subtitle: "好音乐总在心里", icon: "heart.fill",
                    colors: [Color(red: 0.52, green: 0.36, blue: 0.91), Color(red: 0.22, green: 0.12, blue: 0.55)],
                    route: .featuredPick, width: width
                )
            }
        }
        .frame(height: 84)
        .padding(.horizontal, 16)
    }

    private func recommendationTile(title: String, subtitle: String, icon: String, colors: [Color], route: MusicDiscoveryRoute, width: CGFloat) -> some View {
        return Button { discoveryRoute = route } label: {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(LinearGradient(colors: colors + [colors.last!.opacity(0.52)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Circle()
                    .fill(.white.opacity(0.18))
                    .frame(width: 76, height: 76)
                    .blur(radius: 22)
                    .offset(x: width * 0.58, y: -23)
                VStack(alignment: .leading, spacing: 0) {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 27, height: 27)
                        .background(.white.opacity(0.22), in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.22), lineWidth: 0.8))
                    Spacer(minLength: 0)
                    Text(title).font(.system(size: 17, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                    Text(subtitle).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.86))
                        .lineLimit(1).minimumScaleFactor(0.75).padding(.top, 2)
                }.padding(.leading, 15).padding(.vertical, 10)
            }
            .frame(width: width, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(0.26), lineWidth: 0.9))
            .shadow(color: colors.first?.opacity(0.20) ?? .clear, radius: 10, y: 4)
        }.buttonStyle(MusicCardPressStyle())
    }

    private func featuredCard(title: String, subtitle: String, route: MusicDiscoveryRoute, variant: Int) -> some View {
        Button { discoveryRoute = route } label: {
            ZStack(alignment: .bottomLeading) {
                MountainBackdrop(variant: variant + 1)
                LinearGradient(colors: [.clear, Color.black.opacity(0.48)], startPoint: .center, endPoint: .bottom)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).font(.system(size: 25, weight: .bold))
                        Text(subtitle).font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                    }
                    Spacer()
                    Image(systemName: "play.fill")
                        .font(.system(size: 23, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 58, height: 58)
                        .background(.white.opacity(0.18), in: Circle())
                }
                .padding(20)
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.16), lineWidth: 1))
        }
        .buttonStyle(MusicCardPressStyle())
    }

    private var newMusicSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            homeSectionTitle("新歌速递", action: { discoveryRoute = .newReleases }).padding(.horizontal, 14)
            if isLoadingHomeSongs && songs.isEmpty {
                MusicSongLoadingPlaceholder()
                    .padding(.horizontal, 20)
            } else if let homeLoadError, songs.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.white.opacity(0.65))
                    Text(homeLoadError)
                        .font(.system(size: 13)).foregroundStyle(MusicXTheme.muted)
                        .multilineTextAlignment(.center)
                    Button { Task { await loadHomeSongs() } } label: {
                        Label("重新加载", systemImage: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(.white.opacity(0.09), in: Capsule())
                    }
                    .buttonStyle(MusicCardPressStyle())
                }
                .frame(maxWidth: .infinity).padding(.vertical, 24)
                .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 18))
                .padding(.horizontal, 20)
            } else {
                VStack(spacing: 5) {
                    ForEach(0..<min(songs.count, 5), id: \.self) { index in
                        let song = songs[index]
                        homeNewMusicRow(song)
                        if song.id != songs.prefix(5).last?.id {
                            Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5)
                        }
                    }
                }.padding(.horizontal, 20)
            }
        }
    }

    @ViewBuilder
    private var featuredCollectionSection: some View {
        // Keep the section out of the interface until real platform playlists arrive.
        // Loading state and backend/provider details are intentionally not exposed.
        if !homeOfficialCollections.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Capsule().fill(MusicXTheme.blue).frame(width: 3, height: 21)
                    Text("推荐歌单").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                    Spacer()
                    Button { withAnimation(.easeInOut(duration: 0.28)) { showAllCollections = true } } label: {
                        HStack(spacing: 6) {
                            Text("查看全部")
                            Image(systemName: "chevron.right")
                        }.font(.system(size: 13)).foregroundStyle(MusicXTheme.muted)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 14)

                // Use the grid's intrinsic height rather than a fixed GeometryReader
                // allocation, which left an empty block below the third row.
                let gap: CGFloat = 12
                let width = max(0, (UIScreen.main.bounds.width - 28 - gap * 2) / 3)
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: gap, alignment: .top), count: 3),
                    alignment: .center,
                    spacing: 14
                ) {
                    ForEach(Array(homeOfficialCollections.prefix(9))) { collection in
                        officialCollectionTile(collection: collection, width: width)
                    }
                }
                .padding(.horizontal, 14)
            }
        }
    }

    private var allCollectionsPage: some View {
        GeometryReader { geometry in
            let tileWidth = max(0, (geometry.size.width - 56) / 3)
            ZStack(alignment: .top) {
                MusicXTheme.background.ignoresSafeArea()
                LinearGradient(
                    stops: [
                        .init(color: Color(red: 0.15, green: 0.11, blue: 0.29), location: 0),
                        .init(color: Color(red: 0.27, green: 0.15, blue: 0.40), location: 0.28),
                        .init(color: MusicXTheme.background, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 540)
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea(edges: .top)
                RadialGradient(
                    colors: [Color(red: 0.62, green: 0.27, blue: 0.55).opacity(0.52), .clear],
                    center: .topTrailing,
                    startRadius: 0,
                    endRadius: 385
                )
                .frame(height: 510)
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea(edges: .top)
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        allCollectionsHeader
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3),
                            spacing: 20
                        ) {
                            ForEach(Array(homeOfficialCollections.prefix(visibleCollectionCount))) { collection in
                                officialCollectionTile(collection: collection, width: tileWidth)
                                    .onAppear {
                                        // Render more rows before the user reaches the end.
                                        guard let index = homeOfficialCollections.firstIndex(where: { $0.id == collection.id }),
                                              index >= visibleCollectionCount - 6,
                                              visibleCollectionCount < homeOfficialCollections.count else { return }
                                        visibleCollectionCount = min(visibleCollectionCount + 12, homeOfficialCollections.count)
                                    }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 18)
                        .padding(.bottom, 32)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 36).onEnded { value in
                        if value.startLocation.x < 38 &&
                           value.translation.width > 100 &&
                           abs(value.translation.height) < 65 {
                            showAllCollections = false
                        }
                    }
                )
            }
        }
        .preferredColorScheme(.dark)
    }

    private var allCollectionsHeader: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            .overlay(alignment: .bottom) {
                // A subtle ambient wave, matching the violet MusicX home palette.
                GeometryReader { proxy in
                    Path { path in
                        let width = proxy.size.width
                        let height = proxy.size.height
                        path.move(to: CGPoint(x: 0, y: height * 0.80))
                        path.addCurve(
                            to: CGPoint(x: width, y: height * 0.76),
                            control1: CGPoint(x: width * 0.35, y: height * 1.08),
                            control2: CGPoint(x: width * 0.75, y: height * 0.47)
                        )
                    }
                    .stroke(
                        LinearGradient(
                            colors: [.clear, Color(red: 0.78, green: 0.47, blue: 0.95).opacity(0.8), .white.opacity(0.4)],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        lineWidth: 1.4
                    )
                    .shadow(color: Color.purple.opacity(0.6), radius: 9)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    showAllCollections = false
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .background(.white.opacity(0.11), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回首页")
                .padding(.bottom, 19)

                HStack(alignment: .center, spacing: 12) {
                    Text("全部推荐歌单")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach([13.0, 23.0, 34.0, 19.0], id: \.self) { height in
                            Capsule()
                                .fill(Color(red: 0.81, green: 0.46, blue: 0.97))
                                .frame(width: 5, height: height)
                        }
                    }
                    .accessibilityHidden(true)
                }
                .minimumScaleFactor(0.8)
                .lineLimit(1)
                .padding(.bottom, 10)

                HStack(spacing: 4) {
                    Text("已为你整理")
                        .foregroundStyle(.white.opacity(0.83))
                    Text("\(homeOfficialCollections.count)")
                        .foregroundStyle(Color(red: 1, green: 0.68, blue: 0.81))
                    Text("份精选歌单")
                        .foregroundStyle(.white.opacity(0.83))
                }
                .font(.system(size: 14, weight: .medium))
            }
            .padding(.horizontal, 20)
            .padding(.top, 15)
            .padding(.bottom, 36)
        }
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func officialCollectionTile(collection: MusicPlaylist, width: CGFloat) -> some View {
        Button {
            showAllCollections = false
            discoveryRoute = .playlistByID(collection)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                Group {
                    if let url = collection.artworkURL {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else {
                                MusicArtworkPlaceholder(seed: collection.id, tint: searchTint(for: collection.source))
                            }
                        }
                    } else {
                        MusicArtworkPlaceholder(seed: collection.id, tint: searchTint(for: collection.source))
                    }
                }
                .frame(width: width, height: width)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(.white.opacity(0.16), lineWidth: 0.8))

                Text(collection.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @MainActor
    private func loadOfficialCollections(forceRefresh: Bool = false) async {
        guard !isLoadingOfficialCollections else {
            if forceRefresh { MusicSourceDiagnostics.shared.record(event: "home-refresh", source: "home", provider: "recommended-collections", duration: 0, result: "skipped-in-flight") }
            return
        }
        isLoadingOfficialCollections = true
        officialCollectionsError = nil
        defer { isLoadingOfficialCollections = false }

        do {
            // Fetch every collection returned by both recommendation endpoints.
            // Each provider keeps its own playlist ID; no cross-platform merging.
            let collections = try await PlatformCollectionCatalog().remainingRecommendedCollections(forceRefresh: forceRefresh)
            guard !Task.isCancelled else { return }
            guard !collections.isEmpty else { return }
            visibleCollectionCount = 18
            homeOfficialCollections = collections.map { item in
                MusicPlaylist(
                    source: item.provider == .qq ? .qq : .netease,
                    sourceID: item.sourceID,
                    name: item.name,
                    creator: nil,
                    description: nil,
                    artworkURL: item.artworkURL,
                    trackCount: nil,
                    provenance: .platformRecommended
                )
            }
            if homeOfficialCollections.isEmpty {
                officialCollectionsError = "暂时没有可展示的推荐歌单"
            }
        } catch {
            guard !Task.isCancelled else { return }
            officialCollectionsError = "推荐歌单暂时无法加载"
        }
    }

    private var chartSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            homeSectionTitle("排行榜", action: nil).padding(.horizontal, 14)
            GeometryReader { proxy in
                let gap: CGFloat = 10
                let horizontalInset: CGFloat = 16
                let width = max(0, (proxy.size.width - horizontalInset * 2 - gap * 2) / 3)
                HStack(spacing: gap) {
                    chartTile("热歌榜", subtitle: "Top 50", rank: "01", icon: "crown.fill", color: Color(red: 0.98, green: 0.48, blue: 0.34), width: width)
                    chartTile("飙升榜", subtitle: "热度上升", rank: "02", icon: "flame.fill", color: Color(red: 0.60, green: 0.37, blue: 0.98), width: width)
                    chartTile("新歌榜", subtitle: "最新 50 首", rank: "03", icon: "waveform", color: Color(red: 0.08, green: 0.72, blue: 0.88), width: width)
                }.padding(.horizontal, horizontalInset)
            }.frame(height: 104)
        }
        // The reference design leaves a distinct breathing space before New Releases.
        .padding(.bottom, 18)
    }

    private func albumArtwork(_ song: MusicSong?, tint: Color, width: CGFloat, height: CGFloat) -> some View {
        Group {
            if let url = song?.artworkURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { artworkFallback(tint: tint) }
                }
            } else { artworkFallback(tint: tint) }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var searchPage: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    pageHeader("搜索", subtitle: "搜索歌曲、歌手或专辑")
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 21, weight: .medium))
                            .foregroundStyle(Color(red: 0.69, green: 0.73, blue: 0.84))
                        TextField("输入歌曲、歌手或专辑", text: $searchText)
                            .font(.system(size: 16))
                            .tint(MusicXTheme.blue)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .focused($searchFieldFocused)
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(MusicXTheme.muted)
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .frame(height: 48)
                    .background(Color(red: 0.075, green: 0.09, blue: 0.17), in: Capsule())
                    .overlay(Capsule().stroke(Color(red: 0.19, green: 0.23, blue: 0.43), lineWidth: 1))
                    .shadow(color: Color(red: 0.16, green: 0.22, blue: 0.55).opacity(0.10), radius: 12, y: 4)

                    if searchText.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 10) {
                                Capsule().fill(MusicXTheme.blue).frame(width: 4, height: 20)
                                Text("热门搜索").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 9) {
                                    ForEach(Array(searchSuggestions.enumerated()), id: \.element) { index, title in
                                        Button {
                                            searchText = title
                                            searchFieldFocused = false
                                        } label: {
                                            Text(title)
                                                .font(.system(size: 14, weight: .medium))
                                                .foregroundStyle(index == 0 ? Color(red: 0.035, green: 0.055, blue: 0.12) : .white)
                                                .padding(.horizontal, 17)
                                                .frame(height: 40)
                                                .background(index == 0 ? MusicXTheme.blue : Color(red: 0.085, green: 0.105, blue: 0.20), in: Capsule())
                                                .overlay(Capsule().stroke(index == 0 ? .white.opacity(0.12) : Color(red: 0.16, green: 0.19, blue: 0.34), lineWidth: 1))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 10) {
                                Capsule().fill(MusicXTheme.blue).frame(width: 4, height: 20)
                                Text("音乐分类").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                            }
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                                SearchCategoryCard(title: "华语流行", subtitle: "精选华语流行", asset: "studio_category_pop", symbol: "circle.fill", tint: Color(red: 0.10, green: 0.43, blue: 0.88)) { discoveryRoute = .musicCategory(title: "华语流行", subtitle: "精选华语流行", artwork: "studio_category_pop", keyword: "华语流行") }
                                SearchCategoryCard(title: "经典老歌", subtitle: "时代金曲回忆", asset: "studio_category_classic", symbol: "mic.fill", tint: Color(red: 0.73, green: 0.20, blue: 0.53)) { discoveryRoute = .musicCategory(title: "经典老歌", subtitle: "时代金曲回忆", artwork: "studio_category_classic", keyword: "经典老歌") }
                                SearchCategoryCard(title: "轻音乐", subtitle: "舒缓 · 放松", asset: "studio_category_light", symbol: "leaf.fill", tint: Color(red: 0.08, green: 0.55, blue: 0.43)) { discoveryRoute = .musicCategory(title: "轻音乐", subtitle: "舒缓 · 放松", artwork: "studio_category_light", keyword: "轻音乐") }
                                SearchCategoryCard(title: "纯音乐", subtitle: "器乐 · 演奏", asset: "studio_category_instrumental", symbol: "square.fill", tint: Color(red: 0.48, green: 0.23, blue: 0.80)) { discoveryRoute = .musicCategory(title: "纯音乐", subtitle: "器乐 · 演奏", artwork: "studio_category_instrumental", keyword: "纯音乐") }
                                SearchCategoryCard(title: "摇滚", subtitle: "激情 · 力量", asset: "studio_category_rock", symbol: "bolt.fill", tint: Color(red: 0.82, green: 0.30, blue: 0.10)) { discoveryRoute = .musicCategory(title: "摇滚", subtitle: "激情 · 力量", artwork: "studio_category_rock", keyword: "摇滚") }
                                SearchCategoryCard(title: "欧美音乐", subtitle: "欧美流行精选", asset: "studio_category_western", symbol: "headphones", tint: Color(red: 0.05, green: 0.52, blue: 0.75)) { discoveryRoute = .musicCategory(title: "欧美音乐", subtitle: "欧美流行精选", artwork: "studio_category_western", keyword: "欧美音乐") }
                            }
                        }
                        Text("选择分类，发现更多音乐")
                            .font(.system(size: 14))
                            .foregroundStyle(MusicXTheme.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 1)
                    } else {
                        HStack {
                            Text("搜索结果").font(.system(size: 19, weight: .bold)).id("searchResults")
                            Spacer()
                            Text(isSearching ? "搜索中…" : "\(filteredSongs.count) 首")
                                .font(.system(size: 13)).foregroundStyle(MusicXTheme.muted)
                        }
                        if filteredSongs.isEmpty {
                            emptyState(icon: "music.note.list", title: searchError == nil ? "正在搜索在线音源" : "暂时没有搜索结果", detail: searchError ?? "请稍候")
                        } else {
                            VStack(spacing: 17) {
                                ForEach(filteredSongs) { song in songRow(song, startsSearchQueue: true) }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 70)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: searchFieldFocused) { _, focused in
                guard focused else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("searchResults", anchor: .top) }
                }
            }
            .task(id: searchText) {
                let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !keyword.isEmpty else { onlineResults = []; searchError = nil; return }
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                await searchOnline(keyword)
            }
        }
    }

    private var libraryPage: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("音乐库")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text("最近听过的音乐与喜欢的歌曲")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(MusicXTheme.muted)
                    }
                    Spacer()
                    Button {
                        selectedTab = .search
                        searchFieldFocused = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 21, weight: .medium))
                            .foregroundStyle(.white.opacity(0.92))
                            .frame(width: 44, height: 44)
                            .background(Color(red: 0.075, green: 0.09, blue: 0.17), in: Circle())
                            .overlay(Circle().stroke(Color(red: 0.19, green: 0.23, blue: 0.43), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("搜索音乐")
                    Menu {
                        Button {
                            sourceAccessPhrase = ""
                            isSourceAccessPromptPresented = true
                        } label: {
                            Label("音源管理", systemImage: "puzzlepiece.extension")
                        }
                        Divider()
                        Button {
                            exportMusicBackup()
                        } label: {
                            Label("导出音乐收藏", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            isBackupImportPresented = true
                        } label: {
                            Label("恢复音乐收藏", systemImage: "square.and.arrow.down")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .frame(width: 44, height: 44)
                            .background(Color(red: 0.075, green: 0.09, blue: 0.17), in: Circle())
                            .overlay(Circle().stroke(Color(red: 0.19, green: 0.23, blue: 0.43), lineWidth: 1))
                    }
                    .accessibilityLabel("更多选项")
                    .alert("嘘……这里是浅笑的秘密基地。", isPresented: $isSourceAccessPromptPresented) {
                        SecureField("输入暗号", text: $sourceAccessPhrase)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("取消", role: .cancel) {
                            sourceAccessPhrase = ""
                        }
                        Button("验证暗号") {
                            if sourceAccessPhrase == "qianxiao" {
                                isSourceAccessGrantedPresented = true
                            } else {
                                isSourceAccessDeniedPresented = true
                            }
                            sourceAccessPhrase = ""
                        }
                    } message: {
                        Text("请对暗号，才能进入音源管理。")
                    }
                    .alert("别闹🙄，你又不是浅笑。", isPresented: $isSourceAccessDeniedPresented) {
                        Button("好吧", role: .cancel) {}
                    }
                    .alert("暗号对上了，自己人，请进。", isPresented: $isSourceAccessGrantedPresented) {
                        Button("进去看看") {
                            isLXSourceTestPresented = true
                        }
                    }
                    .sheet(isPresented: $isLXSourceTestPresented) {
                        Text("音源由 Studio 服务端统一管理，客户端本地音源已禁用。").padding()
                            .preferredColorScheme(.dark)
                    }
                }

                HStack(spacing: 8) {
                    ForEach([LibraryContentType.songs, .artists], id: \.self) { type in
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) { libraryContentType = type }
                        } label: {
                            Text(type.rawValue)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(libraryContentType == type ? Color(red: 0.035, green: 0.045, blue: 0.11) : .white.opacity(0.88))
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(libraryContentType == type ? MusicXTheme.blue : Color(red: 0.085, green: 0.105, blue: 0.20), in: Capsule())
                                .overlay(Capsule().stroke(libraryContentType == type ? .white.opacity(0.14) : Color(red: 0.16, green: 0.19, blue: 0.34), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if libraryContentType == .songs {
                    let displayedSongs = librarySongs
                    HStack(spacing: 9) {
                        ForEach(LibraryFilter.allCases, id: \.self) { filter in
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) { libraryFilter = filter }
                            } label: {
                                Text(filter.rawValue)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(libraryFilter == filter ? MusicXTheme.blue.opacity(0.98) : .white.opacity(0.88))
                                    .padding(.horizontal, 15)
                                    .frame(height: 38)
                                    .background(libraryFilter == filter ? Color(red: 0.10, green: 0.15, blue: 0.29) : Color(red: 0.085, green: 0.105, blue: 0.20), in: Capsule())
                                    .overlay(Capsule().stroke(libraryFilter == filter ? MusicXTheme.blue : Color(red: 0.16, green: 0.19, blue: 0.34), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        Text("\(displayedSongs.count) 首")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(MusicXTheme.muted)
                    }
                    .padding(.top, 2)

                    if displayedSongs.isEmpty {
                        emptyState(
                            icon: libraryFilter == .favorites ? "heart" : "clock.arrow.circlepath",
                            title: libraryFilter == .favorites ? "还没有收藏歌曲" : "暂无最近播放",
                            detail: libraryFilter == .favorites ? "在歌曲列表中点亮爱心，收藏的歌曲会显示在这里" : "播放过的歌曲会自动保存在这里"
                        )
                        .frame(maxWidth: .infinity, minHeight: 300)
                    } else {
                        VStack(spacing: 3) {
                            ForEach(Array(displayedSongs.enumerated()), id: \.element.id) { index, song in
                                HStack(spacing: 12) {
                                    Button { playLibrarySong(in: displayedSongs, at: index) } label: {
                                        songArtwork(song.onlineSong, tint: song.tint, size: 48)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    Button { playLibrarySong(in: displayedSongs, at: index) } label: {
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(song.title)
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(currentSong?.id == song.id ? MusicXTheme.blue : .white)
                                                .lineLimit(1)
                                            Text(song.artist)
                                                .font(.system(size: 12))
                                                .foregroundStyle(MusicXTheme.muted)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("library-title-\(index)")
                                    Button { toggleFavorite(song) } label: {
                                        Image(systemName: favorites.contains(song.id) ? "heart.fill" : "heart")
                                            .font(.system(size: 19, weight: .medium))
                                            .foregroundStyle(favorites.contains(song.id) ? MusicXTheme.blue : MusicXTheme.muted)
                                            .frame(width: 30, height: 48)
                                    }
                                    .buttonStyle(.plain)
                                    Button { playLibrarySong(in: displayedSongs, at: index) } label: {
                                        Image(systemName: currentSong?.id == song.id && playerStore.isPlaying ? "pause.circle" : "play.circle")
                                            .font(.system(size: 25, weight: .regular))
                                            .foregroundStyle(.white.opacity(0.92))
                                            .frame(width: 34, height: 48)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(currentSong?.id == song.id ? Color(red: 0.10, green: 0.15, blue: 0.29) : Color.white.opacity(0.012), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                                .overlay(alignment: .bottom) {
                                    if currentSong?.id != song.id {
                                        Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5).padding(.leading, 10)
                                    }
                                }
                            }
                        }
                        .padding(.top, 2)
                        .padding(.bottom, 24)
                    }
                } else {
                    HStack {
                        Text("歌手")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        Text("\(libraryArtists.count) 位")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(MusicXTheme.muted)
                    }
                    if libraryArtists.isEmpty {
                        emptyState(icon: "person.2", title: "暂无歌手", detail: "最近播放或收藏歌曲后，歌手会自动整理在这里")
                            .frame(maxWidth: .infinity, minHeight: 300)
                    } else {
                        VStack(spacing: 3) {
                            ForEach(libraryArtists) { item in
                                Button {
                                    searchText = item.artist
                                    selectedTab = .search
                                } label: {
                                    HStack(spacing: 14) {
                                        songArtwork(item.song.onlineSong, tint: item.song.tint, size: 48)
                                            .clipShape(Circle())
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(item.artist).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                                            Text("\(item.count) 首歌曲").font(.system(size: 12)).foregroundStyle(MusicXTheme.muted)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(MusicXTheme.muted)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 0)
            .padding(.bottom, 20)
        }
    }

    private func libraryShortcutCard(
        title: String,
        count: String,
        symbol: String,
        colors: [Color],
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .center)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(count).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 94)
            .padding(.horizontal, 6)
            .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(.white.opacity(0.25), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func pageHeader(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 34, weight: .bold, design: .rounded))
            Text(subtitle).font(.system(size: 14)).foregroundStyle(MusicXTheme.muted)
        }
    }

    private func emptyState(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 76, height: 76)
                .background(
                    LinearGradient(colors: [Color.purple.opacity(0.25), Color.pink.opacity(0.08)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 25, style: .continuous)
                )
                .overlay(RoundedRectangle(cornerRadius: 25).stroke(.white.opacity(0.09), lineWidth: 1))
            Text(title).font(.system(size: 17, weight: .semibold))
            Text(detail).font(.system(size: 13)).foregroundStyle(MusicXTheme.muted)
                .multilineTextAlignment(.center).lineSpacing(4).padding(.horizontal, 28)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 48)
    }

    private func sectionTitle(_ title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 23, weight: .bold))
            Spacer()
            Text(detail).font(.system(size: 12, weight: .medium)).foregroundStyle(MusicXTheme.muted)
        }
    }

    @ViewBuilder
    private func homeSectionTitle(_ title: String, action: (() -> Void)?, actionTitle: String = "查看全部") -> some View {
        if let action {
            Button(action: action) {
                HStack(spacing: 10) {
                    Capsule().fill(MusicXTheme.blue).frame(width: 3, height: 21)
                    Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                    Spacer()
                    Text(actionTitle).font(.system(size: 12, weight: .medium)).foregroundStyle(MusicXTheme.muted)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(MusicXTheme.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            HStack(spacing: 10) {
                Capsule().fill(MusicXTheme.blue).frame(width: 3, height: 21)
                Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                Spacer()
            }
            .contentShape(Rectangle())
        }
    }

    private func homeNewMusicRow(_ song: AppSong, onPlay: (() -> Void)? = nil) -> some View {
        Button {
            if let onPlay { onPlay() } else { selectManually(song) }
        } label: {
            HStack(spacing: 12) {
                songArtwork(song.onlineSong, tint: song.tint, size: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1).truncationMode(.tail)
                    Text(song.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(MusicXTheme.muted)
                        .lineLimit(1).truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                songRowTime(song)
            }
            .contentShape(Rectangle())
            .padding(.vertical, 7)
        }
        .buttonStyle(.plain)
    }

    private func homeSongRow(_ song: AppSong, artworkName: String? = nil) -> some View {
        HStack(spacing: 12) {
            Button { selectManually(song) } label: {
                HStack(spacing: 12) {
                    songArtwork(song.onlineSong, tint: song.tint, size: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(song.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1).truncationMode(.tail)
                        Text(song.artist)
                            .font(.system(size: 12))
                            .foregroundStyle(MusicXTheme.muted)
                            .lineLimit(1).truncationMode(.tail)
                    }
                    .frame(maxWidth: 175, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            songRowTime(song)
            songRowMenu(song)
        }
        .padding(.vertical, 7)
    }

    private func songRowTime(_ song: AppSong) -> some View {
        HStack(spacing: 4) {
            if currentSong?.id == song.id && playerStore.isPlaying {
                Image(systemName: "waveform")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MusicXTheme.blue)
            }
            if let duration = song.onlineSong?.duration, duration.isFinite, duration > 0 {
                Text(playerTime(duration))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(MusicXTheme.muted)
            }
        }
        .frame(width: 65, alignment: .trailing)
    }

    private func songRowMenu(_ song: AppSong) -> some View {
        Menu {
            Button {
                toggleFavorite(song)
            } label: {
                Label(favorites.contains(song.id) ? "取消收藏" : "收藏歌曲",
                      systemImage: favorites.contains(song.id) ? "heart.slash" : "heart")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(MusicXTheme.muted.opacity(0.8))
                .frame(width: 34, height: 42)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("更多操作")
    }

    @ViewBuilder
    private func songArtwork(_ song: MusicSong?, tint: Color, size: CGFloat) -> some View {
        if let song {
            SongArtworkView(song: song, tint: tint, size: size)
        } else {
            artworkFallback(tint: tint).frame(width: size, height: size)
        }
    }

    private func artworkFallback(tint: Color) -> some View {
        MusicArtworkPlaceholder(seed: "musicx-default", tint: tint)
    }

    private func songRow(_ song: AppSong, number: String? = nil, startsSearchQueue: Bool = false) -> some View {
        HStack(spacing: 12) {
            Button { startsSearchQueue ? playSearchResult(song) : selectManually(song) } label: {
                HStack(spacing: 12) {
                    songArtwork(song.onlineSong, tint: song.tint, size: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(song.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1).truncationMode(.tail)
                        HStack(spacing: 6) {
                            Text(song.artist)
                                .font(.system(size: 12))
                                .foregroundStyle(MusicXTheme.muted)
                                .lineLimit(1).truncationMode(.tail)
                            if let source = song.onlineSong?.source,
                               source == .spotify || source == .youtube || source == .youtubeMusic {
                                sourceIcon(source)
                            }
                        }
                    }
                    .frame(maxWidth: 175, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            songRowTime(song)
            songRowMenu(song)
        }
    }

    private func albumTile(song: MusicSong) -> some View {
        Button { discoveryRoute = .album(title: song.album?.isEmpty == false ? song.album! : song.title, artist: song.artist) } label: {
            ZStack(alignment: .bottomLeading) {
                songArtwork(song, tint: MusicXTheme.blue, size: 132)
                LinearGradient(colors: [.clear, .black.opacity(0.76)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.album?.isEmpty == false ? song.album! : song.title).font(.system(size: 13, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                    Text(song.artist).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.82)).lineLimit(1)
                }.padding(.leading, 9).padding(.bottom, 9)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 24, height: 24).background(.black.opacity(0.36), in: Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(7)
            }.frame(width: 132, height: 132)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(.white.opacity(0.18), lineWidth: 1))
        }.buttonStyle(MusicCardPressStyle())
    }

    private func chartTile(_ title: String, subtitle: String, rank: String, icon: String, color: Color, width: CGFloat, route: MusicDiscoveryRoute? = nil) -> some View {
        return Button { discoveryRoute = route ?? .chart(title) } label: {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color(red: 0.12, green: 0.13, blue: 0.23), location: 0.0),
                                .init(color: Color(red: 0.075, green: 0.09, blue: 0.17), location: 0.62),
                                .init(color: Color(red: 0.035, green: 0.05, blue: 0.11), location: 1.0)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                RadialGradient(
                    colors: [color.opacity(0.88), color.opacity(0.36), .clear],
                    center: UnitPoint(x: 0.82, y: 0.18),
                    startRadius: 1,
                    endRadius: width * 0.82
                )
                LinearGradient(
                    colors: [.clear, Color(red: 0.025, green: 0.035, blue: 0.085).opacity(0.78)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                VStack(alignment: .leading, spacing: 5) {
                    Text(rank).font(.system(size: 27, weight: .medium, design: .rounded)).foregroundStyle(.white)
                    Spacer(minLength: 0)
                    Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                    Text(subtitle).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.82)).lineLimit(1).minimumScaleFactor(0.72)
                }.padding(12)
            }
            .frame(width: width, height: 104)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(color.opacity(0.48), lineWidth: 0.9))
            .shadow(color: color.opacity(0.16), radius: 10, y: 4)
        }.buttonStyle(.plain)
    }

    private var miniPlayer: some View {
        HStack(spacing: 10) {
            Button { if currentSong != nil { isPlayerPresented = true } } label: {
                HStack(spacing: 10) {
                    Group {
                        if currentSong == nil {
                            HomeArtwork(name: "").frame(width: 40, height: 40)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        } else {
                            songArtwork(currentSong?.onlineSong, tint: currentSong?.tint ?? MusicXTheme.blue, size: 40)
                        }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(currentSong?.title ?? "尚未播放")
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        Text(currentSong?.artist ?? "选择一首歌曲开始聆听")
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            .accessibilityIdentifier("mini-open-player")
            Button { stepSong(by: -1) } label: {
                Image(systemName: "backward.end.fill").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92)).frame(width: 30, height: 46)
            }.buttonStyle(.plain).disabled(playbackQueue.isEmpty)
            Button { if currentSong != nil { toggleCurrentPlayback() } } label: {
                Group {
                    if isResolvingSong || playerStore.isBuffering { ProgressView().tint(.white) }
                    else { Image(systemName: playerStore.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 19, weight: .bold)).foregroundStyle(.white) }
                }
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.22), in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.30), lineWidth: 1))
            }.buttonStyle(.plain).disabled(currentSong == nil)
            Button { stepSong(by: 1) } label: {
                Image(systemName: "forward.end.fill").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92)).frame(width: 30, height: 46)
            }.buttonStyle(.plain).disabled(playbackQueue.isEmpty)
        }
        .padding(.horizontal, 14)
        .frame(height: 68)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(red: 0.10, green: 0.12, blue: 0.27).opacity(0.72))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.40, green: 0.31, blue: 0.66).opacity(0.34), Color(red: 0.08, green: 0.11, blue: 0.25).opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
        }
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.30), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.30), radius: 16, y: 7)
        .padding(.horizontal, 12)
    }

        private var progressFraction: CGFloat {
        guard playerStore.duration > 0 else { return 0 }
        return CGFloat(min(max(playerStore.currentTime / playerStore.duration, 0), 1))
    }

    @State private var playerDisplayMode: PlayerDisplayMode = .artwork
    @State private var isShuffleEnabled = false
    @AppStorage("musicx.repeatMode") private var repeatMode = 0
    @State private var resolvedArtworkURL: URL?
    @State private var lyricLines: [PlayerLyricLine] = []
    @State private var lyricsUnavailable = false

    private var nowPlayingPage: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                    // Fixed top navigation.
                    HStack {
                        Button { isPlayerPresented = false } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 19, weight: .semibold))
                        }
                        Spacer()
                        Text("正在播放").font(.system(size: 18, weight: .semibold))
                        Spacer()
                        Menu {
                            Button("播放队列", systemImage: "list.bullet") { playerDisplayMode = .queue }
                            Button("歌词", systemImage: "quote.bubble") { playerDisplayMode = .lyrics }
                            Button("封面", systemImage: "square") { playerDisplayMode = .artwork }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 20, weight: .semibold))
                                .frame(width: 28, height: 28)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 26)
                    .padding(.top, 8)

                    // The entire middle region is reserved for artwork or lyrics.
                    // Artwork stays square and centered; lyrics use the full available region.
                    GeometryReader { contentGeometry in
                        if playerDisplayMode != .artwork {
                            playerVisualContent
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            let artworkSize = min(contentGeometry.size.width - 48, contentGeometry.size.height - 20)
                            playerVisualContent
                                .frame(width: max(0, artworkSize), height: max(0, artworkSize))
                                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                                .shadow(color: (currentSong?.tint ?? MusicXTheme.blue).opacity(0.28), radius: 30, y: 14)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 18)
                    .contentShape(Rectangle())

                    // Fixed lower controls: track information, timeline and transport.
                    HStack(alignment: .center, spacing: 14) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(currentSong?.title ?? "尚未选择歌曲")
                                .font(.system(size: 27, weight: .bold))
                                .foregroundStyle(.white).lineLimit(1)
                            Text(currentSong?.artist ?? "选择一首歌曲开始聆听")
                                .font(.system(size: 16)).foregroundStyle(MusicXTheme.muted).lineLimit(1)
                            if let album = currentSong?.album, !album.isEmpty {
                                Button {
                                    if let song = currentSong?.onlineSong {
                                        isPlayerPresented = false
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                            discoveryRoute = .album(title: song.album?.isEmpty == false ? song.album! : song.title, artist: song.artist)
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(album).lineLimit(1)
                                        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold))
                                    }
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.58))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Spacer(minLength: 4)
                        Button { if let currentSong { toggleFavorite(currentSong) } } label: {
                            Image(systemName: currentSong.map { favorites.contains($0.id) } == true ? "heart.fill" : "heart")
                                .font(.system(size: 24, weight: .medium))
                                .foregroundStyle(currentSong.map { favorites.contains($0.id) } == true ? MusicXTheme.blue : .white.opacity(0.82))
                        }
                        .disabled(currentSong == nil)
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 10)

                    VStack(spacing: 5) {
                        Slider(
                            value: Binding(
                                get: {
                                    isSeekingProgress
                                        ? seekPreviewTime
                                        : (playerStore.duration > 0 ? min(playerStore.currentTime, playerStore.duration) : 0)
                                },
                                set: { seekPreviewTime = $0 }
                            ),
                            in: 0...max(playerStore.duration, 1),
                            onEditingChanged: { editing in
                                if editing {
                                    // Start the preview thumb at the actual playback position.
                                    seekPreviewTime = min(playerStore.currentTime, playerStore.duration)
                                    isSeekingProgress = true
                                } else {
                                    isSeekingProgress = false
                                    playerStore.seek(to: seekPreviewTime)
                                }
                            }
                        )
                        .tint(MusicXTheme.blue)
                        .disabled(playerStore.duration <= 0)
                        HStack {
                            Text(playerTime(isSeekingProgress ? seekPreviewTime : playerStore.currentTime))
                            Spacer()
                            Text(playerTime(playerStore.duration))
                        }
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(MusicXTheme.muted)
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 8)

                    HStack(spacing: 0) {
                        Button { stepSong(by: -1) } label: {
                            Image(systemName: "backward.end.fill").font(.system(size: 27))
                                .foregroundStyle(.white).frame(maxWidth: .infinity)
                        }
                        Button { if currentSong != nil { toggleCurrentPlayback() } } label: {
                            Group {
                                if isResolvingSong || playerStore.isBuffering {
                                    ProgressView().tint(MusicXTheme.background)
                                } else {
                                    Image(systemName: playerStore.isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 28, weight: .bold)).foregroundStyle(MusicXTheme.background)
                                }
                            }
                            .frame(width: 74, height: 74).background(.white, in: Circle())
                        }
                        .frame(maxWidth: .infinity)
                        Button { stepSong(by: 1) } label: {
                            Image(systemName: "forward.end.fill").font(.system(size: 27))
                                .foregroundStyle(.white).frame(maxWidth: .infinity)
                        }
                    }
                    .frame(width: geometry.size.width - 56, alignment: .center)
                    .padding(.top, 10)

                    HStack {
                        Button {
                            isShuffleEnabled.toggle()
                            resetShuffleHistory()
                        } label: {
                            Image(systemName: "shuffle")
                                .foregroundStyle(isShuffleEnabled ? MusicXTheme.blue : .white.opacity(0.65))
                        }
                        Spacer()
                        HStack(spacing: 30) {
                            ForEach(PlayerDisplayMode.allCases, id: \.self) { mode in
                                Button {
                                    withAnimation(.easeInOut(duration: 0.22)) {
                                        playerDisplayMode = mode
                                    }
                                } label: {
                                    VStack(spacing: 11) {
                                        Text(mode.title)
                                            .font(.system(size: 15, weight: playerDisplayMode == mode ? .semibold : .medium))
                                            .foregroundStyle(playerDisplayMode == mode ? .white : MusicXTheme.muted)
                                        Rectangle()
                                            .fill(playerDisplayMode == mode ? MusicXTheme.blue : .clear)
                                            .frame(width: 60, height: 2.5)
                                    }
                                    .frame(minWidth: 48)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(mode.title)
                                .accessibilityIdentifier(mode == .queue ? "player-open-queue" : mode.title)
                                .accessibilityAddTraits(playerDisplayMode == mode ? .isSelected : [])
                            }
                        }
                        Spacer()
                        Button { repeatMode = (repeatMode + 1) % 3 } label: {
                            Image(systemName: repeatMode == 2 ? "repeat.1" : "repeat")
                                .foregroundStyle(repeatMode == 0 ? .white.opacity(0.65) : MusicXTheme.blue)
                        }
                    }
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 34)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
                }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .center)
                .simultaneousGesture(DragGesture(minimumDistance: 24, coordinateSpace: .global).onEnded { value in
                    let horizontal = value.translation.width
                    let vertical = value.translation.height
                    if value.startLocation.y <= 120,
                       vertical > 110,
                       vertical > abs(horizontal) * 1.25 {
                        withAnimation(.easeInOut(duration: 0.28)) {
                            isPlayerPresented = false
                        }
                        return
                    }
                    guard value.startLocation.x <= 28,
                          horizontal > 80,
                          horizontal > abs(vertical) * 1.25 else { return }
                    withAnimation(.easeInOut(duration: 0.28)) {
                        isPlayerPresented = false
                    }
                })
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .center)
            .background {
                playerArtwork
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .blur(radius: 65)
                    .overlay(MusicXTheme.background.opacity(0.56))
                    .ignoresSafeArea()
            }
        }
        .preferredColorScheme(.dark)
    }

    private var activeLyricIndex: Int {
        guard !lyricLines.isEmpty else { return 0 }
        return lyricLines.lastIndex(where: { $0.time <= playerStore.currentTime }) ?? 0
    }

    @MainActor
    private func loadPlayerMetadata() async {
        guard let song = currentSong?.onlineSong else {
            resolvedArtworkURL = nil
            lyricLines = []
            lyricsUnavailable = true
            return
        }
        resolvedArtworkURL = song.artworkURL
        lyricLines = []
        lyricsUnavailable = false
        let service = GDStudioMetadataService()
        async let artwork = try? service.artworkURL(for: song)
        async let lyrics = try? service.lyrics(for: song)
        // Publish lyrics as soon as their own request finishes: a slower artwork
        // endpoint must not keep an already-fetched lyric page empty.
        let lyricsResult = await lyrics
        guard !Task.isCancelled, currentSong?.onlineSong?.id == song.id else { return }
        if let lyricsResult {
            lyricLines = parseLyrics(lyricsResult.original)
        }
        lyricsUnavailable = lyricLines.isEmpty
        let artworkResult = await artwork
        guard !Task.isCancelled, currentSong?.onlineSong?.id == song.id else { return }
        if let artworkResult { resolvedArtworkURL = artworkResult }
    }

    private func parseLyrics(_ raw: String) -> [PlayerLyricLine] {
        raw.components(separatedBy: .newlines).compactMap { line in
            guard let close = line.firstIndex(of: "]"),
                  let open = line.firstIndex(of: "[") else { return nil }
            let stamp = String(line[line.index(after: open)..<close])
            let parts = stamp.split(separator: ":")
            guard parts.count == 2,
                  let minutes = Double(parts[0]),
                  let seconds = Double(parts[1]) else { return nil }
            let text = String(line[line.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            return PlayerLyricLine(time: minutes * 60 + seconds, text: text)
        }.sorted { $0.time < $1.time }
    }

    private var playerQueueContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("播放队列").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                Spacer()
                Text("\(playbackQueue.count) 首").font(.system(size: 12, weight: .medium)).foregroundStyle(MusicXTheme.muted)
                Button("清空") { clearQueue() }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(MusicXTheme.muted)
                    .disabled(playbackQueue.isEmpty || (playbackQueue.count == 1 && currentSong != nil))
            }
            .padding(.horizontal, 6)
            if playbackQueue.isEmpty {
                Spacer()
                Text("播放队列为空").font(.system(size: 15)).foregroundStyle(MusicXTheme.muted).frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 8) {
                        ForEach(playbackQueue) { song in
                            let active = song.id == currentSong?.id
                            HStack(spacing: 8) {
                                Button { selectManually(song) } label: {
                                    HStack(spacing: 12) {
                                        songArtwork(song.onlineSong, tint: song.tint, size: 42)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(song.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(active ? MusicXTheme.blue : .white).lineLimit(1)
                                            Text(song.artist).font(.system(size: 11)).foregroundStyle(MusicXTheme.muted).lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                        if active { Image(systemName: playerStore.isPlaying ? "waveform" : "pause.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(MusicXTheme.blue) }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("queue-row-\(song.title)")
                                Button { removeFromQueue(song) } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(MusicXTheme.muted)
                                        .frame(width: 30, height: 38)
                                }
                                .buttonStyle(.plain)
                                .disabled(active)
                                .opacity(active ? 0.25 : 1)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 9)
                            .background(active ? MusicXTheme.blue.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(MusicXTheme.surface.opacity(0.28), in: RoundedRectangle(cornerRadius: 22))
    }
    @ViewBuilder
    private var playerVisualContent: some View {
        switch playerDisplayMode {
        case .queue:
            playerQueueContent
        case .lyrics:
            if lyricLines.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "quote.bubble").font(.system(size: 34, weight: .light)).foregroundStyle(MusicXTheme.blue)
                    Text(lyricsUnavailable ? "暂时没有找到歌词" : "正在获取歌词").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                    Text(lyricsUnavailable ? "当前音源没有提供可用的歌词数据。" : "请稍候，正在读取歌词。").font(.system(size: 12)).foregroundStyle(MusicXTheme.muted).multilineTextAlignment(.center)
                }
                .padding(22)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MusicXTheme.surface.opacity(0.42))
                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            } else {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 24) {
                            ForEach(Array(lyricLines.enumerated()), id: \.element.id) { index, line in
                                Text(line.text)
                                    .font(.system(size: index == activeLyricIndex ? 22 : 16, weight: index == activeLyricIndex ? .bold : .medium))
                                    .foregroundStyle(index == activeLyricIndex ? .white : MusicXTheme.muted)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                                    .id(line.id)
                            }
                        }
                        .padding(.horizontal, 26)
                        .padding(.vertical, 34)
                    }
                    .onChange(of: activeLyricIndex) { _, index in
                        guard lyricLines.indices.contains(index) else { return }
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(lyricLines[index].id, anchor: .center)
                        }
                    }
                    .onAppear {
                        guard lyricLines.indices.contains(activeLyricIndex) else { return }
                        proxy.scrollTo(lyricLines[activeLyricIndex].id, anchor: .center)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MusicXTheme.surface.opacity(0.42))
                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            }
        case .artwork:
            playerArtwork
        }
    }

    @ViewBuilder
    private var playerArtwork: some View {
        if let url = resolvedArtworkURL ?? currentSong?.onlineSong?.artworkURL {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    artworkPlaceholder
                }
            }
        } else {
            artworkPlaceholder
        }
    }

    private var artworkPlaceholder: some View {
        RoundedRectangle(cornerRadius: 34, style: .continuous)
            .fill(LinearGradient(
                colors: [currentSong?.tint ?? MusicXTheme.blue, Color(red: 0.025, green: 0.045, blue: 0.075)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .overlay(Image(systemName: "waveform").font(.system(size: 76, weight: .ultraLight)).foregroundStyle(.white.opacity(0.85)))
    }

    private var playbackQueue: [AppSong] {
        if hasCustomPlaybackQueue && playbackQueueSongs.isEmpty { return [] }
        var items = hasCustomPlaybackQueue ? playbackQueueSongs : (songs + onlineResults)
        if let currentSong, !items.contains(where: { $0.id == currentSong.id }) {
            items.insert(currentSong, at: 0)
        }
        var seen = Set<Int>()
        return items.filter { seen.insert($0.id).inserted }
    }

    private func qualityDisplayName(_ quality: MusicQuality) -> String {
        switch quality {
        case .standard: "标准音质"
        case .high: "高音质"
        case .lossless: "无损音质"
        case .hires: "Hi-Res"
        }
    }

    private func playerTime(_ time: TimeInterval) -> String {
        guard time.isFinite, time >= 0 else { return "0:00" }
        let seconds = Int(time)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func stepSong(by offset: Int) {
        let queue = playbackQueue
        guard !queue.isEmpty, offset == -1 || offset == 1 else { return }
        let index = queue.firstIndex(where: { $0.id == currentSong?.id }) ?? 0
        if isShuffleEnabled && queue.count > 1 {
            if offset < 0 {
                guard let previousID = shuffleHistory.popLast(),
                      let previous = queue.first(where: { $0.id == previousID }),
                      let currentSong else { return }
                shuffleForwardHistory.insert(currentSong.id, at: 0)
                select(previous)
            } else if !shuffleForwardHistory.isEmpty {
                guard let nextID = shuffleForwardHistory.first,
                      let next = queue.first(where: { $0.id == nextID }),
                      let currentSong else { return }
                shuffleForwardHistory.removeFirst()
                shuffleHistory.append(currentSong.id)
                select(next)
            } else {
                selectRandomNextTrack(from: queue)
            }
            return
        }

        let nextIndex = index + offset
        if queue.indices.contains(nextIndex) {
            select(queue[nextIndex])
        } else if repeatMode == 1 {
            select(offset > 0 ? queue[0] : queue[queue.count - 1])
        }
    }

    private func selectRandomNextTrack(from queue: [AppSong]) {
        guard let currentSong else { return }
        let candidates = queue.filter { $0.id != currentSong.id }
        guard let next = candidates.randomElement() else { return }
        shuffleHistory.append(currentSong.id)
        shuffleForwardHistory.removeAll()
        select(next)
    }

    /// Resolve the next two queue entries in the background so their URLs are
    /// already cached when the user skips. Prefetch never blocks the active track.
    private func prefetchUpcomingTracks(after song: AppSong) {
        playbackPrefetchTask?.cancel()
        guard !isShuffleEnabled else { return }
        let queue = playbackQueue
        guard let index = queue.firstIndex(where: { $0.id == song.id }) else { return }
        let upcoming = Array(queue.dropFirst(index + 1).prefix(2)).compactMap(\.onlineSong)
        guard !upcoming.isEmpty else { return }
        let quality = selectedMusicQuality
        playbackPrefetchTask = Task {
            let resolver = LXMusicURLResolver()
            for nextSong in upcoming {
                guard !Task.isCancelled else { return }
                _ = try? await resolver.resolve(song: nextSong, quality: quality)
            }
        }
    }

    /// If AVPlayer rejects a resolved stream, invalidate it and continue through
    /// providers not yet tried for this track before advancing the queue.
    private func retryCurrentSongWithFreshURL() {
        guard let song = currentSong, let onlineSong = song.onlineSong else {
            playerStore.stop()
            searchError = "当前歌曲暂不可播放"
            return
        }
        let retryCount = playbackRetryCounts[song.id, default: 0]
        // Imported LX scripts are independent candidates in addition to the
        // built-in providers. Permit bounded retries across distinct scripts.
        guard retryCount < 8 else {
            playerStore.stop()
            searchError = "当前歌曲暂不可播放，请手动选择其他歌曲"
            return
        }
        playbackRetryCounts[song.id] = retryCount + 1
        playbackTask?.cancel()
        playbackRequestID = UUID()
        let requestID = playbackRequestID
        let retryStartedAt = Date()
        let retryDiagnosticID = requestID.uuidString
        MusicSourceDiagnostics.shared.record(
            event: "playback-retry-click", source: onlineSong.source.rawValue,
            provider: "playback-pipeline", duration: 0,
            result: "started", detail: "playback_id=\(retryDiagnosticID)"
        )
        playerStore.pauseForTrackChange()
        isResolvingSong = true
        playbackTask = Task {
            defer {
                if playbackRequestID == requestID { isResolvingSong = false }
            }
            do {
                let resolver = LXMusicURLResolver()
                let url: URL
                do {
                    url = try await resolver.resolveFresh(song: onlineSong, quality: selectedMusicQuality)
                } catch {
                    try Task.checkCancellation()
                    // The resolver already exhausts the permitted native/pyncmd
                    // providers. Do not bypass source policy through the VPS.
                    throw error
                }
                try Task.checkCancellation()
                guard playbackRequestID == requestID else { return }
                MusicSourceDiagnostics.shared.record(
                    event: "playback-retry-url-ready", source: onlineSong.source.rawValue,
                    provider: "studio-server", duration: Date().timeIntervalSince(retryStartedAt),
                    result: "success", detail: "playback_id=\(retryDiagnosticID)"
                )
                playerStore.play(url: url, title: onlineSong.title, artist: onlineSong.artist,
                                 album: onlineSong.album, artworkURL: onlineSong.artworkURL,
                                 artworkSong: onlineSong, diagnosticID: retryDiagnosticID,
                                 requestedAt: retryStartedAt, diagnosticSource: onlineSong.source.rawValue)
                prefetchUpcomingTracks(after: song)
            } catch is CancellationError {
                return
            } catch {
                guard playbackRequestID == requestID else { return }
                MusicSourceDiagnostics.shared.record(
                    event: "playback-retry-url-failed", source: onlineSong.source.rawValue,
                    provider: "playback-pipeline", duration: Date().timeIntervalSince(retryStartedAt),
                    result: "failed",
                    detail: "playback_id=\(retryDiagnosticID); error=\(error.localizedDescription)"
                )
                searchError = "重新获取播放地址失败：\(error.localizedDescription)"
                playerStore.stop()
            }
        }
    }

    /// Skip a track that failed after selection or during AVPlayer playback.
    /// Each track is attempted at most once per user-initiated playback selection.
    private func advanceAfterPlaybackFailure() {
        guard let failedSong = currentSong else { return }
        failedPlaybackSongIDs.insert(failedSong.id)
        let queue = playbackQueue
        guard failedPlaybackSongIDs.count < queue.count,
              let currentIndex = queue.firstIndex(where: { $0.id == failedSong.id }) else {
            searchError = "队列中的歌曲均无法播放，请更换音源或稍后重试"
            return
        }

        let remaining = queue.filter { !failedPlaybackSongIDs.contains($0.id) }
        guard !remaining.isEmpty else {
            searchError = "队列中的歌曲均无法播放，请更换音源或稍后重试"
            return
        }

        // A failed track breaks the shuffle forward path. Keep the successful
        // backward history, but do not let Next return to a failed selection path.
        if isShuffleEnabled {
            shuffleHistory.removeAll { failedPlaybackSongIDs.contains($0) }
            shuffleForwardHistory.removeAll()
        }

        let next: AppSong
        if isShuffleEnabled, let random = remaining.randomElement() {
            next = random
        } else {
            let ordered = Array(queue.dropFirst(currentIndex + 1)) + Array(queue.prefix(currentIndex))
            guard let candidate = ordered.first(where: { !failedPlaybackSongIDs.contains($0.id) }) else {
                searchError = "队列中的歌曲均无法播放，请更换音源或稍后重试"
                return
            }
            next = candidate
        }
        select(next, isFailureFallback: true)
    }

    private func playNextAfterNaturalFinish() {
        guard let currentSong else { return }
        // Repeat-one must work even for a standalone song with an empty queue.
        if repeatMode == 2 {
            if !playerStore.replayCurrentTrack() {
                retryCurrentSongWithFreshURL()
            }
            return
        }
        let queue = playbackQueue
        guard !queue.isEmpty else { return }
        guard let index = queue.firstIndex(where: { $0.id == currentSong.id }) else { return }
        if isShuffleEnabled && queue.count > 1 {
            selectRandomNextTrack(from: queue)
            return
        }
        if let next = LibraryQueue.successor(in: queue, after: index, loops: repeatMode == 1) {
            select(next)
        }
    }

    private func resetShuffleHistory() {
        shuffleHistory.removeAll()
        shuffleForwardHistory.removeAll()
    }

    private func removeFromQueue(_ song: AppSong) {
        if !hasCustomPlaybackQueue {
            playbackQueueSongs = playbackQueue
            hasCustomPlaybackQueue = true
        }
        playbackQueueSongs.removeAll { $0.id == song.id }
        let remainingIDs = Set(playbackQueue.map(\.id))
        shuffleHistory.removeAll { !remainingIDs.contains($0) }
        shuffleForwardHistory.removeAll { !remainingIDs.contains($0) }
    }

    private func clearQueue() {
        hasCustomPlaybackQueue = true
        playbackQueueSongs = currentSong.map { [$0] } ?? []
        resetShuffleHistory()
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(MainTab.allCases, id: \.self) { tab in
                Button {
                    if tab == .search && selectedTab != .search {
                        searchSuggestions = ["十年", "突然好想你", "晴天", "青花瓷", "稻香", "后来", "演员", "夜曲", "富士山下", "海阔天空"].shuffled().prefix(4).map { $0 }
                    }
                    withAnimation(.easeInOut(duration: 0.20)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 25, weight: .medium))
                            .frame(height: 29)
                            .shadow(color: selectedTab == tab ? Color(red: 0.28, green: 0.58, blue: 1).opacity(0.72) : .clear,
                                    radius: selectedTab == tab ? 9 : 0, y: 0)
                        Text(tab.rawValue)
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(selectedTab == tab
                        ? Color(red: 0.36, green: 0.66, blue: 1)
                        : .white.opacity(0.78))
                    .frame(maxWidth: .infinity)
                    .frame(height: 66)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.rawValue)
                .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background {
            Color(red: 0.045, green: 0.055, blue: 0.12).opacity(0.96)
                .overlay(alignment: .top) {
                    Rectangle().fill(.white.opacity(0.12)).frame(height: 0.8)
                }
        }
    }

    private func playSearchResult(_ song: AppSong) {
        // A search result selection replaces the active queue with this exact
        // result set, keeping the tapped song at its natural position.
        playbackQueueSongs = filteredSongs
        hasCustomPlaybackQueue = true
        resetShuffleHistory()
        select(song)
    }

    private func playDiscoverySong(_ song: MusicSong) {
        // Keep the discovery route mounted while playback starts.
        let appSong = AppSong(id: stableSongID(song), title: song.title, artist: song.artist,
                              album: song.album ?? "", tint: MusicXTheme.blue, onlineSong: song)
        selectManually(appSong)
    }

    private struct PlaybackSession: Codable {
        let song: MusicSong
        let queue: [MusicSong]
        let position: TimeInterval
    }

    private func restorePlaybackSession() {
        guard !didRestorePlayback else { return }
        didRestorePlayback = true
        guard currentSong == nil,
              let data = UserDefaults.standard.data(forKey: "musicx.playback-session.v1"),
              let saved = try? JSONDecoder().decode(PlaybackSession.self, from: data) else { return }
        func appSong(_ song: MusicSong) -> AppSong {
            AppSong(id: stableSongID(song), title: song.title, artist: song.artist,
                    album: song.album ?? "", tint: MusicXTheme.blue, onlineSong: song)
        }
        currentSong = appSong(saved.song)
        playbackQueueSongs = saved.queue.map(appSong)
        hasCustomPlaybackQueue = true
        restoredPosition = saved.position.isFinite ? max(0, saved.position) : 0
    }

    private func savePlaybackSession() {
        guard didRestorePlayback, !isResolvingSong, !playerStore.isBuffering,
              playerStore.errorMessage == nil, let song = currentSong?.onlineSong else { return }
        let time = restoredPosition ?? playerStore.currentTime
        let snapshot = PlaybackSession(song: song, queue: playbackQueue.compactMap(\.onlineSong),
                                       position: time.isFinite ? max(0, time) : 0)
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: "musicx.playback-session.v1")
        }
    }

    private func toggleCurrentPlayback() {
        guard let song = currentSong, !isResolvingSong else { return }
        if restoredPosition != nil { select(song) }
        else { playerStore.togglePlayback() }
    }

    private func installDiscoveryQueue(_ tracks: [MusicSong]) {
        playbackQueueSongs = tracks.map { appSong(from: $0) }
        hasCustomPlaybackQueue = true
        resetShuffleHistory()
    }

    private func playCollectionTrack(_ song: MusicSong, in tracks: [MusicSong]) {
        installDiscoveryQueue(tracks)
        playDiscoverySong(song)
    }

    private func playLibrarySong(in displayed: [AppSong], at index: Int) {
        let song = displayed[index]
        // Both Favorites and Recent Plays are playable ordered lists.
        // An empty standalone queue made Recent Plays stop after one song.
        if let track = song.onlineSong {
            playCollectionTrack(track, in: displayed.compactMap(\.onlineSong))
            return
        }
        // Only legacy rows without an online track are standalone.
        installDiscoveryQueue([])
        if currentSong?.id == song.id && (playerStore.isPlaying || isResolvingSong)
            && playerStore.errorMessage == nil && restoredPosition == nil { return }
        select(song)
    }

    private func selectManually(_ song: AppSong) {
        // Tapping the current track only toggles playback; it must not discard
        // the user's shuffle back/forward navigation path.
        if currentSong?.id != song.id {
            resetShuffleHistory()
        }
        select(song)
    }

    private func select(_ song: AppSong, isFailureFallback: Bool = false) {
        if !isFailureFallback {
            failedPlaybackSongIDs.removeAll()
            playbackRetryCounts.removeAll()
        }
        let resumePosition = currentSong?.id == song.id ? (restoredPosition ?? 0) : 0
        let needsRestore = restoredPosition != nil
        if currentSong?.id == song.id && playerStore.errorMessage == nil && !needsRestore {
            if playerStore.isPlaying { playerStore.pause() }
            else if isResolvingSong { return }
            else { playerStore.resume() }
        } else if let onlineSong = song.onlineSong {
            // Cancel both stale URL lookups and background prefetch for the previous queue position.
            playbackPrefetchTask?.cancel()
            playbackTask?.cancel()
            playbackRequestID = UUID()
            let requestID = playbackRequestID
            let playbackStartedAt = Date()
            let playbackDiagnosticID = requestID.uuidString
            MusicSourceDiagnostics.shared.record(
                event: "playback-click", source: onlineSong.source.rawValue,
                provider: "playback-pipeline", duration: 0,
                result: "started", detail: "playback_id=\(playbackDiagnosticID)"
            )
            // Pause the old stream but retain its AVPlayer item and Now Playing
            // ownership while the next stream URL resolves.
            playerStore.pauseForTrackChange()
            currentSong = song
            restoredPosition = nil
            isResolvingSong = true
            playbackTask = Task {
                defer {
                    if playbackRequestID == requestID { isResolvingSong = false }
                }
                do {
                    let resolver = LXMusicURLResolver()
                    if !isFailureFallback {
                        await resolver.resetPlaybackFallbackState(
                            for: onlineSong,
                            quality: selectedMusicQuality
                        )
                    }
                    let url: URL
                    do {
                        url = try await resolver.resolve(song: onlineSong, quality: selectedMusicQuality)
                    } catch {
                        try Task.checkCancellation()
                        // Never substitute an unrelated platform via the VPS.
                        throw error
                    }
                    try Task.checkCancellation()
                    guard playbackRequestID == requestID else { return }
                    let resolutionDuration = Date().timeIntervalSince(playbackStartedAt)
                    MusicSourceDiagnostics.shared.record(
                        event: "playback-url-ready", source: onlineSong.source.rawValue,
                        provider: "studio-server", duration: resolutionDuration,
                        result: "success", detail: "playback_id=\(playbackDiagnosticID)"
                    )
                    currentSong = song
                    playerStore.play(url: url, title: onlineSong.title, artist: onlineSong.artist,
                                     album: onlineSong.album, artworkURL: onlineSong.artworkURL,
                                     artworkSong: onlineSong, diagnosticID: playbackDiagnosticID,
                                     requestedAt: playbackStartedAt, diagnosticSource: onlineSong.source.rawValue,
                                     startAt: resumePosition)
                    prefetchUpcomingTracks(after: song)
                } catch is CancellationError {
                    return
                } catch {
                    guard playbackRequestID == requestID else { return }
                    MusicSourceDiagnostics.shared.record(
                        event: "playback-url-failed", source: onlineSong.source.rawValue,
                        provider: "playback-pipeline",
                        duration: Date().timeIntervalSince(playbackStartedAt),
                        result: "failed",
                        detail: "playback_id=\(playbackDiagnosticID); error=\(error.localizedDescription)"
                    )
                    isResolvingSong = false
                    searchError = error.localizedDescription
                    playerStore.stop()
                }
            }
        } else {
            currentSong = song
        }
        var ids = recentIDs.split(separator: ",").compactMap { Int($0) }
        ids.removeAll { $0 == song.id }
        ids.insert(song.id, at: 0)
        recentIDs = ids.prefix(30).map { String($0) }.joined(separator: ",")
        if let onlineSong = song.onlineSong {
            var stored = decodeLibrarySongs(recentSongsJSON)
            stored.removeAll { stableSongID($0) == song.id }
            stored.insert(onlineSong, at: 0)
            recentSongsJSON = encodedLibrarySongs(Array(stored.prefix(50)))
        }
    }

    @MainActor
    private func searchOnline(_ keyword: String) async {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { onlineResults = []; searchError = nil; return }
        let requestID = UUID()
        searchRequestID = requestID
        isSearching = true
        searchError = nil
        onlineResults = []
        searchResultsBySource = [:]
        searchErrorsBySource = [:]
        defer {
            if searchRequestID == requestID { isSearching = false }
        }

        var received: [[MusicSong]] = []
        var failedSources: [String] = []
        let searchStream = MusicCatalogSearchEngine().search(
            keyword: query,
            sources: [.netease, .qq]
        )
        for await response in searchStream {
            let source = response.source
            let rows = response.songs
            if let errorMessage = response.errorMessage {
                failedSources.append("\(source.displayName)：\(errorMessage)")
            }
            guard !Task.isCancelled,
                  searchRequestID == requestID,
                  searchText.trimmingCharacters(in: .whitespacesAndNewlines) == query else { continue }
            if let errorMessage = response.errorMessage {
                searchErrorsBySource[source] = errorMessage
            } else {
                searchErrorsBySource.removeValue(forKey: source)
            }
            // Preserve every provider's own result before global de-duplication;
            // the QQ and NetEase tabs must never be filtered from 'all sources'.
            var providerIDs = Set<String>()
            searchResultsBySource[source] = rows.filter { providerIDs.insert($0.id).inserted }
                .map { item in
                    AppSong(id: stableSongID(item), title: item.title, artist: item.artist,
                            album: item.album ?? "", tint: searchTint(for: item.source),
                            onlineSong: item)
                }
            if !rows.isEmpty {
                received.append(rows)
                var merged: [MusicSong] = []
                let maxCount = received.map(\.count).max() ?? 0
                for index in 0..<maxCount {
                    for sourceResults in received where sourceResults.indices.contains(index) {
                        merged.append(sourceResults[index])
                    }
                }
                var seen = Set<String>()
                let uniqueResults = merged.filter { item in
                    let title = normalizedSearchKey(item.title)
                    let artist = normalizedArtistSearchKey(item.artist)
                    guard !title.isEmpty, !artist.isEmpty else { return true }
                    let version = searchVersionMarkers(item)
                    let durationKey = item.duration.map { String(Int($0.rounded())) } ?? "unknown"
                    return seen.insert("\(title)|\(artist)|\(version)|\(durationKey)").inserted
                }
                onlineResults = Array(uniqueResults.prefix(100)).map { item in
                    AppSong(id: stableSongID(item), title: item.title, artist: item.artist,
                            album: item.album ?? "", tint: searchTint(for: item.source), onlineSong: item)
                }
            }
        }
        guard !Task.isCancelled,
              searchRequestID == requestID,
              searchText.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
        if onlineResults.isEmpty {
            searchError = failedSources.isEmpty ? "当前音源暂未返回结果" : "搜索失败：\(failedSources.joined(separator: "；"))"
        }
    }

    @MainActor
    private func refreshStudio(_ server: StudioServer) async {
        guard studioRefreshToken == nil else { return }
        let token = UUID()
        studioRefreshToken = token
        defer { if studioRefreshToken == token { studioRefreshToken = nil } }
        if let fresh = try? await server.refresh(previous: studioFeed),
           !Task.isCancelled, studioOrigin == server.base, studioRefreshToken == token {
            studioFeed = fresh
        }
    }

    @MainActor
    private func refreshGlobalCatalog() async {
        if let server = StudioServer(studioAddress), studioOrigin == server.base {
            await refreshStudio(server)
            if studioFeed != nil { return }
        }
        if let running = globalCatalogRefreshTask {
            await running.value
            return
        }
        // SwiftUI owns the refreshable action and can cancel it on view updates.
        // Keep the actual catalog work in a separately owned, coalesced task.
        let worker = Task { @MainActor in
            defer { globalCatalogRefreshTask = nil }
            await performGlobalCatalogRefresh()
        }
        globalCatalogRefreshTask = worker
        await worker.value
    }

    @MainActor
    private func performGlobalCatalogRefresh() async {
        let started = Date()
        MusicSourceDiagnostics.shared.record(event: "home-refresh", source: "home", provider: appearanceMode, duration: 0, result: "start")
        defer {
            MusicSourceDiagnostics.shared.record(event: "home-refresh", source: "home", provider: appearanceMode, duration: Date().timeIntervalSince(started), result: Task.isCancelled ? "cancelled" : "finished")
        }
        await MusicCatalogStore.shared.invalidateHomeContent()
        async let home: Void = loadHomeSongs(forceRefresh: true)
        async let collections: Void = loadOfficialCollections(forceRefresh: true)
        async let daily: [MusicSong]? = try? await PlatformCollectionCatalog().firstTwoPlatformRecommendations(count: 50, forceRefresh: true)
        async let hot: [MusicSong]? = try? await MusicCatalogSearchEngine().toplist("热歌榜", count: 50, forceRefresh: true)
        async let rising: [MusicSong]? = try? await MusicCatalogSearchEngine().toplist("飙升榜", count: 50, forceRefresh: true)
        _ = await (home, collections, daily, hot, rising)
    }

    private func loadHomeSongs(forceRefresh: Bool = false) async {
        guard !isLoadingHomeSongs else {
            if forceRefresh { MusicSourceDiagnostics.shared.record(event: "home-refresh", source: "home", provider: "new-releases", duration: 0, result: "skipped-in-flight") }
            return
        }
        isLoadingHomeSongs = true
        homeLoadError = nil
        defer { isLoadingHomeSongs = false }

        do {
            let latestTracks = try await MusicCatalogSearchEngine().toplist("新歌榜", count: 50, forceRefresh: forceRefresh)
            guard !Task.isCancelled else { return }
            guard !latestTracks.isEmpty else { return }
            songs = latestTracks.map { item in
                AppSong(
                    id: stableSongID(item),
                    title: item.title,
                    artist: item.artist,
                    album: item.album ?? "",
                    tint: MusicXTheme.blue,
                    onlineSong: item
                )
            }
            homeLoadError = nil
        } catch {
            guard !Task.isCancelled else { return }
            if songs.isEmpty { homeLoadError = "内容暂时无法加载，请稍后重试" }
        }
    }

    private func openSearch(query: String) {
        searchText = query
        onlineResults = []
        selectedTab = .search
        searchFieldFocused = false
    }

    @ViewBuilder
    private func sourceIcon(_ source: MusicSource) -> some View {
        switch source {
        case .spotify:
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(red: 0.12, green: 0.78, blue: 0.36))
                .accessibilityLabel("Spotify")
        case .youtube:
            Image(systemName: "play.rectangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(red: 1.0, green: 0.12, blue: 0.12))
                .accessibilityLabel("YouTube")
        case .youtubeMusic:
            Image(systemName: "music.note")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color(red: 1.0, green: 0.18, blue: 0.22))
                .accessibilityLabel("YouTube Music")
        default:
            EmptyView()
        }
    }

    private func searchTint(for source: MusicSource) -> Color {
        switch source {
        case .netease: MusicXTheme.blue
        case .qq: .purple
        case .kuwo: .teal
        case .kugou: .orange
        case .migu: .pink
        case .qishui, .youtubeMusic, .youtube, .spotify: MusicXTheme.muted
        }
    }

    private func normalizedSearchKey(_ value: String) -> String {
        value.lowercased()
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
            .filter { $0.isLetter || $0.isNumber }
    }

    private func normalizedArtistSearchKey(_ value: String) -> String {
        value.split(whereSeparator: { $0 == "/" || $0 == "、" || $0 == "," || $0 == "，" })
            .map { normalizedSearchKey(String($0)) }
            .filter { !$0.isEmpty }
            .sorted()
            .joined(separator: "+")
    }

    private func searchVersionMarkers(_ song: MusicSong) -> String {
        let text = "\(song.title) \(song.album ?? "")".lowercased()
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
        let markers = [
            "live", "remix", "instrumental", "伴奏", "纯音乐", "现场", "演唱会",
            "翻唱", "cover", "acoustic", "不插电", "demo", "示范", "合唱",
            "remaster", "重制", "sped up", "slowed", "加速", "降速", "dj"
        ]
        return markers.filter { text.contains($0) }.sorted().joined(separator: ",")
    }

    private func stableSongID(_ song: MusicSong) -> Int {
        let hash = song.id.utf8.reduce(UInt64(14695981039346656037)) {
            ($0 ^ UInt64($1)) &* 1099511628211
        }
        return Int(hash & 0x7FFFFFFFFFFFFFFF)
    }

    private func exportMusicBackup() {
        let storedFavorites = decodeLibrarySongs(favoriteSongsJSON)
        let savedPlaylists = (try? JSONDecoder().decode(
            [ImportedPlaylistSnapshot].self,
            from: Data(importedPlaylistsJSON.utf8)
        )) ?? []
        let backup = MusicXBackup(
            format: "MusicXS2.music-backup", version: 1, createdAt: Date(),
            favoriteSongs: storedFavorites, importedPlaylists: savedPlaylists
        )
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            backupDocument = MusicXBackupDocument(contents: try encoder.encode(backup))
            isBackupExportPresented = true
        } catch {
            backupNotice = "导出失败：\(error.localizedDescription)"
            isBackupNoticePresented = true
        }
    }

    private func restoreMusicBackup(_ data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(MusicXBackup.self, from: data)
        guard backup.format == "MusicXS2.music-backup", backup.version == 1 else {
            throw MusicSourceError.invalidResponse("不是兼容的 MusicXS2 备份文件")
        }
        // Prepare BOTH merged values before changing either stored key.
        var seenSongIDs = Set<String>()
        let existingSongs = decodeLibrarySongs(favoriteSongsJSON)
        let restoredSongs = (existingSongs + backup.favoriteSongs).filter {
            seenSongIDs.insert($0.id).inserted
        }
        var playlists = (try? JSONDecoder().decode(
            [ImportedPlaylistSnapshot].self,
            from: Data(importedPlaylistsJSON.utf8)
        )) ?? []
        for item in backup.importedPlaylists where !playlists.contains(where: { $0.id == item.id }) {
            playlists.append(item)
        }
        let newFavorites = try JSONEncoder().encode(restoredSongs)
        let newPlaylists = try JSONEncoder().encode(playlists)
        guard let favoriteText = String(data: newFavorites, encoding: .utf8),
              let playlistText = String(data: newPlaylists, encoding: .utf8) else {
            throw MusicSourceError.invalidResponse("备份内容无法编码")
        }
        var restoredIDs = favorites
        for song in restoredSongs { restoredIDs.insert(stableSongID(song)) }
        favoriteSongsJSON = favoriteText
        favoriteIDs = restoredIDs.sorted().map(String.init).joined(separator: ",")
        importedPlaylistsJSON = playlistText
        backupNotice = "恢复完成：当前共 \(restoredSongs.count) 首收藏歌曲、\(playlists.count) 个导入歌单。原有数据已保留。"
        isBackupNoticePresented = true
    }

    private func toggleFavorite(_ song: AppSong) {
        var ids = favorites
        var stored = decodeLibrarySongs(favoriteSongsJSON)
        if ids.contains(song.id) {
            ids.remove(song.id)
            stored.removeAll { stableSongID($0) == song.id }
        } else {
            ids.insert(song.id)
            if let onlineSong = song.onlineSong, !stored.contains(where: { stableSongID($0) == song.id }) {
                stored.insert(onlineSong, at: 0)
            }
        }
        favoriteIDs = ids.sorted().map { String($0) }.joined(separator: ",")
        favoriteSongsJSON = encodedLibrarySongs(stored)
    }

}

struct SongArtworkView: View {
    let song: MusicSong
    let tint: Color
    let size: CGFloat
    @State private var resolvedURL: URL?

    var body: some View {
        Group {
            if let url = resolvedURL ?? song.artworkURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        fallback
                    }
                }
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task(id: song.id) {
            // Prefer the provider-normalized artwork URL when an image ID exists;
            // retain the original NetEase picUrl as a fallback if metadata lookup fails.
            guard song.pictureID?.isEmpty == false else {
                resolvedURL = song.artworkURL
                return
            }
            if let metadataURL = try? await GDStudioMetadataService().artworkURL(for: song, size: size <= 72 ? 200 : 500) {
                resolvedURL = metadataURL
            }
        }
    }

    private var fallback: some View {
        MusicArtworkPlaceholder(seed: song.id, tint: tint)
    }
}

/// Branded fallback artwork used only when a remote album cover is absent or unavailable.
private struct MusicArtworkPlaceholder: View {
    let seed: String
    let tint: Color

    private let palettes: [[Color]] = [
        [Color(red: 0.12, green: 0.36, blue: 0.68), Color(red: 0.035, green: 0.10, blue: 0.25), Color(red: 0.34, green: 0.72, blue: 0.98)],
        [Color(red: 0.34, green: 0.25, blue: 0.62), Color(red: 0.10, green: 0.08, blue: 0.28), Color(red: 0.68, green: 0.50, blue: 0.96)],
        [Color(red: 0.08, green: 0.42, blue: 0.48), Color(red: 0.025, green: 0.13, blue: 0.22), Color(red: 0.30, green: 0.82, blue: 0.78)],
        [Color(red: 0.42, green: 0.25, blue: 0.38), Color(red: 0.16, green: 0.07, blue: 0.20), Color(red: 0.94, green: 0.52, blue: 0.66)]
    ]

    private var paletteIndex: Int {
        Int(seed.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 } % UInt64(palettes.count))
    }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let palette = palettes[paletteIndex]
            ZStack {
                LinearGradient(colors: [palette[0], palette[1]], startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle()
                    .fill(palette[2].opacity(0.34))
                    .frame(width: side * 0.72, height: side * 0.72)
                    .blur(radius: side * 0.12)
                    .offset(x: side * 0.18, y: -side * 0.20)
                Circle()
                    .stroke(.white.opacity(0.13), lineWidth: max(1, side * 0.008))
                    .frame(width: side * 0.72, height: side * 0.72)
                Circle()
                    .stroke(.white.opacity(0.10), lineWidth: max(1, side * 0.006))
                    .frame(width: side * 0.54, height: side * 0.54)
                Circle()
                    .fill(.white.opacity(0.07))
                    .frame(width: side * 0.30, height: side * 0.30)
                Image(systemName: "waveform")
                    .font(.system(size: side * 0.27, weight: .light))
                    .foregroundStyle(.white.opacity(0.90))
                    .shadow(color: palette[2].opacity(0.45), radius: side * 0.08)
                HStack(spacing: max(2, side * 0.018)) {
                    ForEach(Array([0.30, 0.52, 0.76, 0.46, 0.64, 0.36].enumerated()), id: \.offset) { _, height in
                        Capsule().fill(.white.opacity(0.46)).frame(width: max(2, side * 0.018), height: side * height * 0.10)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(side * 0.10)
                LinearGradient(colors: [.white.opacity(0.10), .clear, .black.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .background(tint.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityLabel("MusicX 默认专辑封面")
    }
}

private struct MountainBackdrop: View {
    let variant: Int

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                LinearGradient(
                    colors: variant.isMultiple(of: 2)
                        ? [Color(red: 0.27, green: 0.39, blue: 0.61), Color(red: 0.10, green: 0.17, blue: 0.30), Color(red: 0.035, green: 0.07, blue: 0.13)]
                        : [Color(red: 0.47, green: 0.31, blue: 0.42), Color(red: 0.14, green: 0.20, blue: 0.34), Color(red: 0.035, green: 0.07, blue: 0.13)],
                    startPoint: .top, endPoint: .bottom
                )
                Circle()
                    .fill(Color(red: 1.0, green: 0.72, blue: 0.48).opacity(0.78))
                    .frame(width: size.width * 0.15)
                    .blur(radius: 15)
                    .position(x: size.width * 0.52, y: size.height * 0.48)
                Circle()
                    .fill(Color(red: 1.0, green: 0.77, blue: 0.53).opacity(0.62))
                    .frame(width: size.width * 0.075)
                    .position(x: size.width * 0.52, y: size.height * 0.48)
                MountainRidge(points: [0.62, 0.45, 0.58, 0.34, 0.55, 0.40, 0.64, 0.42, 0.60, 0.38, 0.68])
                    .fill(Color(red: 0.18, green: 0.27, blue: 0.43).opacity(0.86))
                MountainRidge(points: [0.75, 0.56, 0.70, 0.47, 0.72, 0.52, 0.78, 0.49, 0.71, 0.57, 0.82])
                    .fill(Color(red: 0.10, green: 0.19, blue: 0.32).opacity(0.94))
                MountainRidge(points: [0.88, 0.70, 0.82, 0.63, 0.89, 0.66, 0.80, 0.62, 0.86, 0.71, 0.94])
                    .fill(Color(red: 0.035, green: 0.09, blue: 0.16))
                LinearGradient(colors: [.clear, Color.black.opacity(0.42)], startPoint: .center, endPoint: .bottom)
            }
            .frame(width: size.width, height: size.height)
        }
    }
}

private struct MountainRidge: Shape {
    let points: [CGFloat]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard points.count >= 2 else { return path }
        path.move(to: CGPoint(x: 0, y: rect.height * points[0]))
        for index in 1..<points.count {
            let x = rect.width * CGFloat(index) / CGFloat(points.count - 1)
            path.addLine(to: CGPoint(x: x, y: rect.height * points[index]))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private struct PlayerLyricLine: Identifiable {
    let id = UUID()
    let time: TimeInterval
    let text: String
}

private struct SearchCategoryCard: View {
    let title: String
    let subtitle: String
    let asset: String
    let symbol: String
    let tint: Color
    let action: () -> Void

    private var designGradient: [Color] {
        switch title {
        case "华语流行":
            [Color(red: 0.12, green: 0.41, blue: 0.84), Color(red: 0.07, green: 0.25, blue: 0.53), Color(red: 0.04, green: 0.11, blue: 0.25)]
        case "经典老歌":
            [Color(red: 0.73, green: 0.22, blue: 0.55), Color(red: 0.45, green: 0.13, blue: 0.38), Color(red: 0.14, green: 0.07, blue: 0.19)]
        case "轻音乐":
            [Color(red: 0.11, green: 0.62, blue: 0.50), Color(red: 0.07, green: 0.38, blue: 0.34), Color(red: 0.04, green: 0.13, blue: 0.18)]
        case "纯音乐":
            [Color(red: 0.50, green: 0.25, blue: 0.83), Color(red: 0.29, green: 0.14, blue: 0.51), Color(red: 0.09, green: 0.07, blue: 0.21)]
        case "摇滚":
            [Color(red: 0.83, green: 0.35, blue: 0.11), Color(red: 0.50, green: 0.20, blue: 0.07), Color(red: 0.15, green: 0.09, blue: 0.11)]
        default:
            [Color(red: 0.12, green: 0.57, blue: 0.77), Color(red: 0.07, green: 0.33, blue: 0.48), Color(red: 0.04, green: 0.11, blue: 0.21)]
        }
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: designGradient, startPoint: .topLeading, endPoint: .bottomTrailing))
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.25), in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: 0.8))
                    Spacer(minLength: 0)
                    Text(title)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 100)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(tint.opacity(0.82), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

private struct FlowTags: View {
    let tags: [String]
    var body: some View {
        HStack(spacing: 9) {
            ForEach(tags, id: \.self) { tag in
                Text(tag).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(MusicXTheme.muted)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(MusicXTheme.surface, in: Capsule())
            }
        }
    }
}

/// Small tactile response for discovery cards; honors Reduce Motion.
private struct MusicCardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

private struct MusicSongLoadingPlaceholder: View {
    var body: some View {
        VStack(spacing: 12) {
            ForEach(0..<6, id: \.self) { index in
                HStack(spacing: 13) {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(.white.opacity(0.08)).frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 9) {
                        Capsule().fill(.white.opacity(0.11))
                            .frame(width: index.isMultiple(of: 2) ? 142 : 112, height: 11)
                        Capsule().fill(.white.opacity(0.06)).frame(width: 76, height: 8)
                    }
                    Spacer()
                    Circle().stroke(.white.opacity(0.08), lineWidth: 1).frame(width: 24, height: 24)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载新歌")
    }
}
