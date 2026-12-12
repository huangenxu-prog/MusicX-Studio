import SwiftUI
import AVKit
import MediaPlayer
import UIKit

/// Reproduction of the 14-page MusicX reference: 04 player / 05 lyrics / 06 queue.
/// All playback actions operate on the existing shared PlayerStore.
struct MXReferencePlayer: View {
    let song: MXLightTrack?
    let queue: [MXLightTrack]
    let lyrics: [TimedLyrics.Line]
    let activeLyricIndex: Int
    let lyricsCanSeek: Bool
    let lyricsUnavailable: Bool
    let isPlaying: Bool
    let isLoading: Bool
    let currentTime: Double
    let duration: Double
    let repeatMode: Int
    let shuffle: Bool
    let isFavorite: Bool
    @Binding var mode: String
    let onClose: () -> Void
    let onPlayPause: () -> Void
    let onNext: () -> Void
    let onPrevious: () -> Void
    let onSeek: (Double) -> Void
    let onLyricSeek: (Double) -> Void
    let onRepeat: () -> Void
    let onShuffle: () -> Void
    let onFavorite: () -> Void
    let onQueuePlay: (Int) -> Void
    let onRemoveQueue: (Int) -> Void
    let onClearQueue: () -> Void
    let onMoveQueue: (IndexSet, Int) -> Void
    @Binding var sleepTimerDeadline: Double
    @Binding var sleepTimerPresented: Bool

    @State private var isScrubbing = false
    @State private var scrubPosition: Double = 0
    @State private var showingClearQueueConfirmation = false
    @State private var cover: UIImage?

    private var muted: Color { .white.opacity(0.65) }
    private var upNext: [MXLightTrack] { queue.filter { $0.id != song?.id } }
    private var isArtwork: Bool { mode != "lyrics" && mode != "queue" }
    private var highResolution: Bool {
        guard let cover else { return false }
        return min(cover.size.width * cover.scale, cover.size.height * cover.scale) >= 700
    }

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let gap = max(10, min(24, height * 0.032))
            ZStack(alignment: .top) {
                background.ignoresSafeArea()
                if isArtwork && highResolution, let cover {
                    Image(uiImage: cover).resizable().interpolation(.high).scaledToFill()
                        .frame(width: geometry.size.width, height: height * 0.61 + geometry.safeAreaInsets.top)
                        .clipped()
                        .mask {
                            LinearGradient(stops: [.init(color: .black, location: 0),
                                                   .init(color: .black, location: 0.68),
                                                   .init(color: .clear, location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                        .ignoresSafeArea(edges: .top)
                        .allowsHitTesting(false)
                }
                VStack(spacing: 0) {
                    Button(action: onClose) {
                        Capsule().fill(.white.opacity(0.72))
                            .frame(width: 60, height: 4)
                            .frame(maxWidth: .infinity).frame(height: 32)
                    }.buttonStyle(.plain).accessibilityLabel("关闭播放器")
                    Group {
                        if isArtwork {
                            VStack(spacing: 0) {
                                if !highResolution {
                                    GeometryReader { proxy in
                                        let side = min(proxy.size.width, proxy.size.height)
                                        coverView(size: max(0, side)).frame(maxWidth: .infinity, maxHeight: .infinity)
                                    }.padding(.vertical, 12)
                                } else { Spacer(minLength: 0) }
                                trackHeader(compact: false)
                            }
                        } else {
                            VStack(spacing: 12) {
                                trackHeader(compact: true)
                                if mode == "lyrics" { lyricContent }
                                else { queueContent }
                            }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    VStack(spacing: gap) {
                        timeline
                        transport
                        volume
                        footer
                    }.padding(.top, gap).padding(.bottom, 12)
                }.padding(.horizontal, 30)
            }
        }
        .environment(\.colorScheme, .dark)
        .task(id: (song?.song?.id ?? String(song?.id ?? 0)) + "|" + (song?.artworkURL?.absoluteString ?? "")) { await fetchCover() }
        .onChange(of: song?.id) { _, _ in isScrubbing = false }
        .confirmationDialog("清空待播队列？", isPresented: $showingClearQueueConfirmation,
                            titleVisibility: .visible) {
            Button("清空待播歌曲", role: .destructive, action: onClearQueue)
            Button("取消", role: .cancel) {}
        } message: { Text("当前歌曲会继续播放；仅清除接下来的歌曲。") }
        .simultaneousGesture(
            DragGesture(minimumDistance: 24, coordinateSpace: .global).onEnded { gesture in
                let dx = gesture.translation.width, dy = gesture.translation.height
                if gesture.startLocation.x <= 24 && dx > 85 && dx > abs(dy) * 1.3 {
                    if isArtwork { onClose() } else { switchMode("artwork") }
                } else if gesture.startLocation.y <= 140 && dy > 110 && dy > abs(dx) * 1.35 {
                    onClose()
                }
            }
        )
        .overlay {
            if sleepTimerPresented {
                ZStack {
                    Color.black.opacity(0.32).ignoresSafeArea()
                        .onTapGesture { sleepTimerPresented = false }
                    MXLightSleepTimer(deadline: $sleepTimerDeadline, onClose: { sleepTimerPresented = false })
                        .padding(.horizontal, 40)
                }
                .transition(.opacity)
            }
        }
    }

    private var background: some View {
        GeometryReader { proxy in
            ZStack {
                Color(red: 0.16, green: 0.16, blue: 0.18)
                if let cover {
                    Image(uiImage: cover).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped().blur(radius: 52).scaleEffect(1.2)
                }
                LinearGradient(colors: [.black.opacity(0.30), .black.opacity(0.63)],
                               startPoint: .top, endPoint: .bottom)
            }.frame(width: proxy.size.width, height: proxy.size.height).clipped()
        }
    }

    private func coverView(size: CGFloat) -> some View {
        Group {
            if let cover { Image(uiImage: cover).resizable().interpolation(.high).scaledToFill() }
            else {
                MXStudioPlaceholder(kind: .song, variant: 1)
            }
        }.frame(width: size, height: size).clipped()
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func trackHeader(compact: Bool) -> some View {
        HStack(spacing: 12) {
            if compact { coverView(size: 72) }
            VStack(alignment: .leading, spacing: 3) {
                Text(song?.title ?? "尚未播放")
                    .font(.system(size: compact ? 17 : 21, weight: .bold))
                    .foregroundStyle(.white).lineLimit(1)
                HStack(spacing: 6) {
                    Text(song?.artist ?? "")
                        .font(.system(size: compact ? 15 : 19))
                        .foregroundStyle(muted).lineLimit(1)
                    MXStudioSourceMark(source: song?.source, tint: muted)
                }
            }
            Spacer(minLength: 2)
            Button(action: onFavorite) {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(isFavorite ? Color.red : Color.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .disabled(song == nil)
                .accessibilityLabel(isFavorite ? "取消收藏" : "收藏歌曲")
                .accessibilityAddTraits(isFavorite ? .isSelected : [])
        }.padding(.vertical, 7)
    }

    private var repeatLabel: String {
        PlaybackOrder(stored: repeatMode).title
    }

    private var timeline: some View {
        VStack(spacing: 2) {
            Slider(value: Binding(get: {
                isScrubbing ? scrubPosition : min(max(currentTime, 0), max(duration, 1))
            }, set: { scrubPosition = $0 }), in: 0...max(1, duration), onEditingChanged: { editing in
                if editing { scrubPosition = min(max(currentTime, 0), max(duration, 1)); isScrubbing = true }
                else { isScrubbing = false; onSeek(scrubPosition) }
            }).tint(.white.opacity(0.85)).disabled(duration <= 0)
                .accessibilityLabel("播放进度")
            HStack {
                Text(time(isScrubbing ? scrubPosition : currentTime))
                Spacer()
                Text("-" + time(max(0, duration - (isScrubbing ? scrubPosition : currentTime))))
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(muted).monospacedDigit()
        }
    }

    private var transport: some View {
        HStack {
            Button(action: onPrevious) {
                Image(systemName: "backward.fill").font(.system(size: 38, weight: .semibold))
                    .frame(width: 68, height: 62)
            }.accessibilityLabel("上一首")
            Spacer()
            Button(action: onPlayPause) {
                Group {
                    if isLoading { ProgressView().tint(.white) }
                    else { Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 47, weight: .semibold)) }
                }.frame(width: 76, height: 68)
            }.disabled(song == nil).accessibilityLabel(isPlaying ? "暂停" : "播放")
            Spacer()
            Button(action: onNext) {
                Image(systemName: "forward.fill").font(.system(size: 38, weight: .semibold))
                    .frame(width: 68, height: 62)
            }.accessibilityLabel("下一首")
        }.buttonStyle(.plain).foregroundStyle(.white).padding(.horizontal, 20)
    }

    private var volume: some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.fill").font(.system(size: 12))
            MXStudioSystemVolume().frame(height: 26)
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 15))
        }.foregroundStyle(muted)
    }

    private var footer: some View {
        HStack(spacing: 0) {
            footerOrderButton(icon: "shuffle", label: "随机播放", active: shuffle, action: onShuffle)
            modeButton("lyrics", label: "歌词", icon: "quote.bubble")
                .frame(maxWidth: .infinity)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = max(0, Int(ceil(sleepTimerDeadline - context.date.timeIntervalSince1970)))
                let active = seconds > 0
                Button { sleepTimerPresented = true } label: {
                    VStack(spacing: 2) {
                        Image(systemName: active ? "moon.zzz.fill" : "moon.zzz")
                            .font(.system(size: 23, weight: .medium))
                            .frame(height: 30)
                        Text(active ? time(Double(seconds)) : " ")
                            .font(.system(size: 10, weight: .medium)).monospacedDigit()
                            .opacity(active ? 1 : 0)
                    }.foregroundStyle(active ? Color.white : muted)
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(active ? "睡眠定时，剩余 " + time(Double(seconds)) : "睡眠定时")
            }.frame(maxWidth: .infinity)
            modeButton("queue", label: "播放队列", icon: "list.bullet")
                .frame(maxWidth: .infinity)
            footerOrderButton(icon: repeatMode == 2 ? "repeat.1" : "repeat",
                              label: repeatMode == 2 ? "单曲循环" : "列表循环",
                              active: repeatMode == 1 || repeatMode == 2, action: onRepeat)
        }.frame(height: 52)
    }

    private func footerOrderButton(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 23, weight: .medium))
                .foregroundStyle(active ? Color.white : muted)
                .frame(maxWidth: .infinity).frame(height: 44)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func modeButton(_ value: String, label: String, icon: String) -> some View {
        Button { switchMode(mode == value ? "artwork" : value) } label: {
            Image(systemName: icon).font(.system(size: 23, weight: .medium))
                .foregroundStyle(mode == value ? Color.black.opacity(0.78) : muted)
                .frame(width: 44, height: 44)
                .background(mode == value ? Color.white.opacity(0.78) : .clear, in: Circle())
        }.buttonStyle(.plain).accessibilityLabel(label)
            .accessibilityAddTraits(mode == value ? .isSelected : [])
    }

    private func switchMode(_ value: String) {
        withAnimation(.easeInOut(duration: 0.23)) { mode = value }
    }

    private var lyricContent: some View {
        ScrollViewReader { reader in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if lyrics.isEmpty {
                        Text(lyricsUnavailable ? "暂时没有找到歌词" : "正在获取歌词…")
                            .font(.system(size: 17)).foregroundStyle(muted)
                    } else {
                        ForEach(Array(lyrics.enumerated()), id: \.offset) { index, line in
                            Button { onLyricSeek(line.time) } label: {
                                Text(line.text)
                                    .font(.system(size: 30, weight: .bold))
                                    .foregroundStyle(.white.opacity(index == activeLyricIndex ? 1 : 0.36))
                                    .blur(radius: index == activeLyricIndex ? 0 : 0.65)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!lyricsCanSeek || TimedLyrics.seekTarget(line.time, duration: duration) == nil)
                            .accessibilityHint("跳到这句歌词")
                            .id(index)
                        }
                    }
                }.padding(.vertical, 30)
            }
            .onAppear {
                if lyrics.indices.contains(activeLyricIndex) { reader.scrollTo(activeLyricIndex, anchor: .center) }
            }
            .onChange(of: activeLyricIndex) { _, index in
                guard lyrics.indices.contains(index) else { return }
                withAnimation(.easeInOut(duration: 0.25)) { reader.scrollTo(index, anchor: .center) }
            }
        }
    }

    private var queueContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("继续播放").font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                    Text("接下来 \(upNext.count) 首").font(.system(size: 13)).foregroundStyle(muted)
                }
                Spacer()
                Button("清空") { showingClearQueueConfirmation = true }
                    .font(.system(size: 14)).foregroundStyle(muted).disabled(upNext.isEmpty)
                    .accessibilityLabel("清空待播队列")
            }.padding(.top, 4)
            if upNext.isEmpty {
                Text("待播队列为空").font(.system(size: 15)).foregroundStyle(muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(upNext) { track in
                        HStack(spacing: 8) {
                            Button { onQueuePlay(track.id) } label: {
                                HStack(spacing: 10) {
                                    MXStudioRemoteCover(url: track.artworkURL, song: track.song)
                                        .frame(width: 44, height: 44).clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 5))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(track.title).font(.system(size: 16, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                                        HStack(spacing: 5) {
                                            Text(track.artist).font(.system(size: 13)).foregroundStyle(muted).lineLimit(1)
                                            MXStudioSourceMark(source: track.source, tint: muted)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Menu {
                                Button("立即播放", systemImage: "play.fill") { onQueuePlay(track.id) }
                                Button("从队列移除", systemImage: "trash", role: .destructive) { onRemoveQueue(track.id) }
                            } label: {
                                Image(systemName: "ellipsis").foregroundStyle(muted).frame(width: 28, height: 44)
                            }
                        }.listRowBackground(Color.clear).listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("移除", role: .destructive) { onRemoveQueue(track.id) }
                            }
                    }.onMove(perform: onMoveQueue)
                }.listStyle(.plain).scrollContentBackground(.hidden)
                    .environment(\.editMode, .constant(.active))
            }
        }
    }

    private func queueModeButton(_ label: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon).font(.system(size: 13, weight: .medium))
                .foregroundStyle(active ? Color.black : .white)
                .frame(maxWidth: .infinity).frame(height: 39)
                .background(active ? Color.white.opacity(0.86) : .white.opacity(0.14), in: Capsule())
        }.buttonStyle(.plain)
    }

    @MainActor private func fetchCover() async {
        cover = nil
        if let music = song?.song {
            if let data = await StudioArtworkRepository.shared.data(for: music, priority: true),
               !Task.isCancelled, let image = UIImage(data: data) { cover = image }
            return
        }
        guard let url = song?.artworkURL, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        // Only request a larger size on the known NetEase image CDN when a
        // size parameter is already present. Keep the unmodified URL fallback.
        var candidates = [url]
        if let host = url.host?.lowercased(), host.hasSuffix(".music.126.net"),
           var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let items = parts.queryItems, items.contains(where: { $0.name == "param" }) {
            parts.queryItems = items.map { $0.name == "param" ? URLQueryItem(name: "param", value: "1200y1200") : $0 }
            if let larger = parts.url, larger != url { candidates.insert(larger, at: 0) }
        }
        for candidate in candidates {
            if let data = await StudioArtworkRepository.shared.data(for: candidate),
               let image = UIImage(data: data), !Task.isCancelled {
                cover = image
                return
            }
            if Task.isCancelled { return }
        }
    }

    private func time(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return "0:00" }
        let n = Int(value)
        return String(format: "%d:%02d", n / 60, n % 60)
    }
}

private struct MXStudioSystemVolume: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
        view.tintColor = UIColor.white.withAlphaComponent(0.72)
        return view
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct MXReferencePill: ButtonStyle {
    let isPrimary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(isPrimary ? .white : MXLight.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 43)
            .background(isPrimary ? MXLight.red : MXLight.cream, in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct MXLightAirPlayPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: .zero)
        picker.tintColor = UIColor.white.withAlphaComponent(0.65)
        picker.activeTintColor = .white
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
