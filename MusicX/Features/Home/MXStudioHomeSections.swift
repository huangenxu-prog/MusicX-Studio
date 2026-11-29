import SwiftUI
import UIKit

struct MXStudioCover: Identifiable {
    let title: String
    let asset: String
    let keyword: String
    let isScene: Bool
    var id: String { asset }

    static let scenes: [Self] = [
        .init(title: "清晨醒脑", asset: "studio_scene_morning", keyword: "清晨醒脑", isScene: true),
        .init(title: "午后咖啡", asset: "studio_scene_coffee", keyword: "午后咖啡", isScene: true),
        .init(title: "夜读时光", asset: "studio_scene_reading", keyword: "夜读时光", isScene: true),
        .init(title: "海边漫听", asset: "studio_scene_seaside", keyword: "海边漫听", isScene: true),
        .init(title: "山野远行", asset: "studio_scene_mountain", keyword: "山野远行", isScene: true),
        .init(title: "雨天听歌", asset: "studio_scene_rain", keyword: "雨天听歌", isScene: true),
        .init(title: "深夜助眠", asset: "studio_scene_sleep", keyword: "深夜助眠", isScene: true),
        .init(title: "运动健身", asset: "studio_scene_fitness", keyword: "运动健身", isScene: true),
        .init(title: "工作专注", asset: "studio_scene_focus", keyword: "工作专注", isScene: true),
        .init(title: "驾车随听", asset: "studio_scene_drive", keyword: "驾车随听", isScene: true)
    ]
    static let categories: [Self] = [
        .init(title: "华语流行", asset: "studio_category_pop", keyword: "华语流行", isScene: false),
        .init(title: "经典老歌", asset: "studio_category_classic", keyword: "经典老歌", isScene: false),
        .init(title: "轻音乐", asset: "studio_category_light", keyword: "轻音乐", isScene: false),
        .init(title: "纯音乐", asset: "studio_category_instrumental", keyword: "纯音乐", isScene: false),
        .init(title: "摇滚", asset: "studio_category_rock", keyword: "摇滚", isScene: false),
        .init(title: "欧美", asset: "studio_category_western", keyword: "欧美音乐", isScene: false)
    ]
}

struct MXStudioCoverGrid: View {
    let title: String
    let covers: [MXStudioCover]
    let onOpen: (MXStudioCover) -> Void
    var onMore: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MXStudioHomeTitle(title: title, onMore: onMore)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 12) {
                ForEach(covers) { cover in
                    Button { onOpen(cover) } label: {
                        GeometryReader { proxy in
                            ZStack(alignment: .bottomLeading) {
                                Image(cover.asset).resizable().scaledToFill()
                                    .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                                LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .center, endPoint: .bottom)
                                Text(cover.title).font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.white).padding(12)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }.aspectRatio(1.55, contentMode: .fit)
                    }.buttonStyle(.plain).accessibilityLabel(cover.title)
                }
            }
        }.padding(.horizontal, 18)
    }
}

enum MXStudioChart: String, CaseIterable, Identifiable {
    case hot, new, rising
    var id: String { rawValue }
    var title: String { switch self { case .hot: "热榜"; case .new: "新歌"; case .rising: "飙升" } }
    var subtitle: String { switch self { case .hot: "最受欢迎的歌曲"; case .new: "最新发布的音乐"; case .rising: "热度快速上升" } }
    var route: String { switch self { case .hot: "热歌榜"; case .new: "新歌榜"; case .rising: "飙升榜" } }
    var match: String { switch self { case .hot: "热"; case .new: "新歌"; case .rising: "飙升" } }
    var colors: [Color] { switch self {
        case .hot: [Color(red: 1, green: 0.29, blue: 0.32), Color(red: 0.75, green: 0.02, blue: 0.23)]
        case .new: [Color(red: 0.28, green: 0.61, blue: 0.98), Color(red: 0.04, green: 0.24, blue: 0.72)]
        case .rising: [Color(red: 0.57, green: 0.36, blue: 0.84), Color(red: 0.31, green: 0.11, blue: 0.58)]
    } }
}

struct MXStudioChartStrip: View {
    let onMore: () -> Void
    let onChart: (MXStudioChart, Bool) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MXStudioHomeTitle(title: "排行榜", onMore: onMore)
            HStack(spacing: 7) {
                ForEach(MXStudioChart.allCases) { chart in
                    ZStack(alignment: .bottomTrailing) {
                        Button { onChart(chart, false) } label: {
                            ZStack(alignment: .topLeading) {
                                LinearGradient(colors: chart.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                                Canvas { ctx, size in
                                    for i in 0..<2 {
                                        let offset = CGFloat(i) * 13
                                        var p = Path()
                                        p.move(to: CGPoint(x: 0, y: size.height * 0.74 + offset))
                                        p.addCurve(to: CGPoint(x: size.width, y: size.height * 0.38 + offset),
                                                   control1: CGPoint(x: size.width * 0.43, y: size.height * 0.35 + offset),
                                                   control2: CGPoint(x: size.width * 0.50, y: size.height * 0.96 + offset))
                                        p.addLine(to: CGPoint(x: size.width, y: size.height))
                                        p.addLine(to: CGPoint(x: 0, y: size.height))
                                        p.closeSubpath()
                                        ctx.fill(p, with: .linearGradient(Gradient(colors: [.white.opacity(0.30), .white.opacity(0.04)]),
                                                                           startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
                                    }
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(chart.title).font(.system(size: 17, weight: .bold))
                                    Text(chart.subtitle).font(.system(size: 9, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
                                }.foregroundStyle(.white).padding(10)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Button { onChart(chart, true) } label: {
                            Image(systemName: "play.fill").font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white).frame(width: 24, height: 24)
                                .background(.white.opacity(0.25), in: Circle())
                        }.buttonStyle(.plain).padding(7).accessibilityLabel("播放" + chart.title)
                    }.frame(maxWidth: .infinity).frame(height: 81)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }.padding(.horizontal, 18)
    }
}

struct MXStudioArtistStrip: View {
    let items: [StudioItem]
    let onOpen: (StudioItem) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MXStudioHomeTitle(title: "热门歌手").padding(.horizontal, 18)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(items.prefix(12)) { artist in
                        Button { onOpen(artist) } label: {
                            VStack(spacing: 6) {
                                AsyncImage(url: artist.artworkURL) { phase in
                                    if let image = phase.image { image.resizable().scaledToFill() }
                                    else { Circle().fill(Color(uiColor: .systemGray5)).overlay(Image(systemName: "person.fill").foregroundStyle(.secondary)) }
                                }.frame(width: 72, height: 72).clipShape(Circle())
                                Text(artist.title).font(.system(size: 12)).lineLimit(1)
                            }.frame(width: 76).foregroundStyle(.primary)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 18)
            }
        }
    }
}
