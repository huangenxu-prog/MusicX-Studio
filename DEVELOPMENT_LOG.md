# MusicX Studio 开发记录

## 2026-11-29 — 首页定稿实现（待素材 / 待验收）

- 开发分支：`test`；正式分支：`main`（保持 0c54aa700ce5f26e5be192b6df432bcef278b2a9 不变）。
- 开发基准：`cleanup/lx-upstream-alignment` 的 205a11752d05b69d27284e39a85ba282416df92e，包含领先 main 的 17 个提交。保留旧分支历史，后续首页开发使用 test。
- 版本：2.0.3 / build 4（未构建，版本号未递增）。
- 设计依据：产品负责人本次上传的白底、蓝色选中、黑胶首卡、三列新歌、独立搜索胶囊的首页截图。此前旧概念稿不是依据。
- 修改：MusicX/Features/Home/ContentView.swift；MusicX/Features/Light/MusicXLightComponents.swift；MusicX/Assets.xcassets/studio_home_vinyl.imageset/Contents.json。
- 实现：浅色首页布局、横滑推荐卡、真实歌曲封面与队列播放、排行榜入口、悬浮 mini player、首页专属玻璃导航、现有设置入口与刷新逻辑。
- 保留：正式分支、服务器、音源路由、播放内核、其他页面 UI、已有山脉和其他共用资源。
- 素材：由产品负责人将 studio_home_vinyl.jpg 上传至 MusicX/Assets.xcassets/studio_home_vinyl.imageset/。第二卡复用 daily_recommend；真实歌曲封面来自数据接口。黑胶新图为参照设计稿重新制作。
- 未验收：素材尚未上传；未执行 Xcode 编译或 IPA 构建；需核对真机间距、玻璃材质、轮播第二卡文案、服务端各模块和离线回退路径。当前玻璃使用系统 ultraThinMaterial，非已验收的原生 Liquid Glass 实现。
- 约束：素材上传前不得触发构建；验收前不合并 main；不修改旧 MusicX / MusicXS2 仓库。

## 2026-11-29 — 设计基准更换

用户授权废止旧版设计稿及其 UI 代码，统一迁移至新版。更新 UI_DESIGN_FREEZE.md 和 UI_BASELINE.md，撤销旧冻结约束。确认银灰 Icon、横向渐变排行榜、十张场景歌单和六张分类素材、iOS 26 原生 Liquid Glass 及全局导航。旧视图按新页面替换进度清理，功能代码不得一并删除。本次仅更新规范，未删除 Swift 源码、未改版本配置、未构建。

## 2026-11-29 — 客户端播放架构清理

- test 分支提交 a49eda8fa853d03972ee9b8592b1f2f4adda74fc，8 个退役 Swift 文件删除；解析核心、旧供应库及构建规则共 13 个文件变更（3472 行删除、10 行新增）。
- 保留 Studio 服务端 URL 请求、缓存、失败后的重新请求、预取、四平台歌曲 ID 与元数据校验，以及 AVPlayer 直连播放。移除未使用的本地原生/镜像取链、跨平台备用解析、旧 VPS 客户端、本地脚本测试与管理 UI。
- 旧目录服务仍承担搜索和歌单等功能，不可整体删除；MiguNativeAudioProvider 仍被旧元数据搜索服务引用，暂保留。LX 兼容脚本和桥接源码供仓库现有独立测试/服务端资源使用，已排除在 iOS target 之外，构建规则改为验证 IPA 不包含 BundledLXSources.json。
- 未改阿里云部署、服务端文件、播放内核、已确认设计或正式分支。旧 UI 按逐页替换计划清理。未触发 Xcode 编译或 IPA 构建；已核对提交差异与静态调用关系，后续需编译验证。

## 2026-11-29 — 旧素材清理

- 删除仓库根目录旧 `MusicX-Light-Asset.zip`（447,972 字节），现有客户端资源目录及构建脚本不依赖该归档；历史版本仍可在 Git 中追溯。
- 保留当前视图和构建流程仍引用的封面、占位图、搜索分类 ZIP、旧 AppIcon 及 fallback 资源。新版素材上传、引用切换完成后再逐项删除旧图片和旧生成/导入脚本。
- 本次未修改 Swift、已确认素材、main 或服务器；未触发 IPA 构建。

## 新版首页实现
- 白底首页固定布局，三张横向渐变排行榜以 SwiftUI 绘制，场景和分类统一静态素材标识；使用已有 Studio feed 的新歌、推荐及歌手数据，不捏造榜单或歌手。
- 新增歌单 Tab，统一首页/搜索/歌单/音乐库及详情底部原生 Liquid Glass 导航和迷你播放器；最低 iOS 26，禁用旧主题切换。旧经典视图及内页仍有待后续逐页清理。
- 需上传根目录 MusicX-Studio-HomeAssets.zip，CI 解包并验证素材。未构建、未真机验收。完整场景内页排版另行处理，本次仅复用封面。

## Studio 2.0 artwork-only cleanup
- Retired 87 old tracked files (4826778 bytes), including obsolete artwork, old category archive and legacy asset scripts/workflows.
- Kept uploaded MusicX-Studio-HomeAssets.zip unchanged. The approved favorites sunrise image remains byte-identical, moved from daily_recommend to studio_home_favorites. No approved visual changes.
- Remapped retired category assets to approved Studio covers, removed fake album artwork; missing imagery uses native placeholders. CI validates only 19 approved asset sets and reports IPA size.
- No change to playback, API, data or server. test only; build triggered by commit; not yet verified on device.

## Editorial home integration
- Uploaded ZIP Git blob 0c67846792ddad4e9f48fe33fcacba11646e24b1, 1,999,331 bytes; local archive verified against the same Git hash.
- Fixed home layout: 8 portrait 3:4 features at 434/709 screen width, all other shelves square at 283/709. 20pt inset, 12pt card gap, 38pt section gap. Approved section order, real remote song/artist artwork only; neutral missing-art placeholder.
- Featured entry actions reuse real local history/favorites, server home feed and existing catalog. Radio is a finite artist-matched queue with feed fallback, not a continuous recommendation service. Discover excludes locally known titles/artists; no invented content. Immersive detail and scroll-collapsing chrome remain separate follow-up work.
- Remove old ZIP and remaining old home images, validate only 28 editorial sets in CI. No server/playback engine changes. test branch only; compile/device validation pending.

## Immersive playlist and glass chrome
- Home editorial content, asset catalog and card geometry unchanged. Home and immersive detail now overlay the existing native glass chrome over scrollable content, with bottom clearance and direction-based collapse/expand when a track is active. Other tabs retain safe-area layout.
- Playlist/daily/favorite/category/chart detail uses existing fixed/remote artwork, full-width hero, derived dark background, white track list, play and shuffled queue, back and more controls; existing load/favorite/play services retained. No sharing/login or unsupported playlist-save action; no fabricated update time. Artist/album/grid views retain previous design. No server changes. Build and device validation pending.

## HD artwork phase 1
- User-uploaded 3,516,751-byte archive verified against local Git blob 2e4da70375447a7393ad6be72515091db89d3b40. Ten full asset sets replace prior JPEG sets at build time: daily, classic, three charts, morning, fitness, pop, light, western. Eight vector graphics and two native-resolution PNGs. No baked-in text in replacement artwork. Home-only labels are SwiftUI overlays; fixed detail images use named asset rendering to retain vector representation. Remaining 17 low-resolution covers and original icon retained pending replacement. No playback, parsing, server, or page geometry changes. Build/device acceptance pending.

## Immersive player
- Replaced presentation only: shared transport/timeline/volume/footer across artwork, lyric and inline queue modes. Existing PlayerStore callbacks, repeat, shuffle, favorites, quality, sleep timer, queue reorder/remove/clear retained. System volume and existing AirPlay picker used; no fake lossless label or playlist-save/share functionality.
- Artwork uses actual remote image; existing NetEase size parameter may request 1200px with original URL fallback. Low-resolution covers use contained square presentation, not stretched fullscreen; background alone blurred. No static asset required. Device rendering and build pending. No catalog/parser/server changes.

## HD artwork phase 2
- Part 2 upload confirmed byte-for-byte against local Git blob 25d8f034b253c61a40abc28dfa06c6525d63bb56 (372387 bytes). Four text-free scalable SVGs for favorites, shuffle, radio and discover. Installer validates both archives, disjoint replacement sets, manifests and remaining file inventory; 14 HD covers total, 13 legacy covers pending. Existing home hero already supplies its own SwiftUI text; no UI or playback changes. Build #167 succeeded before integration; next build pending.

## HD artwork phase 3 — complete catalog
- Verified the three local HD ZIP byte counts and Git blob hashes against test branch entries. Part 3: 13,928,550 bytes, blob 37f9d7ab51219f8fdab79db235f8b80b7be87d35. All ZIP CRCs checked locally; 18 SVGs retain vector representation and contain no SVG text nodes, 9 raster images decode successfully (minimum short edge 940px).
- Install all 27 existing named cover sets, explicitly checking the exact expected catalog and retaining the original AppIcon. Home scene/category shelves add the same SwiftUI brand overlay to all replacement covers; immersive views use bare artwork. No layout, player, parser, API or server changes. Six phase-three illustrations are vector alternatives to photography. Build #169 passed prior to phase three; full catalog IPA build and device acceptance pending.

## Studio search presentation
- Search page adopts the approved white editorial visual language, fixed header and input, real recent history, existing six categories using the HD catalog and shared immersive route, grouped song/artist/album/playlist results, and existing source selection. Static terms are labelled suggestions, not live trending data. Artist names derived from existing results use neutral person icons rather than mislabelled album artwork.
- Parent focus binding hides shared floating glass chrome while typing and restores it on keyboard dismissal. Search results keep source-specific queue playback and favorites. Search requests, debounce, data services, parser, server, and other pages remain unchanged. Build/device acceptance pending.

## Search and library visual-only adjustment
- Per user feedback, restore the exact pre-search-redesign ContentView and search structure, source filter, history sheet, category actions and result grouping. Keep old positions, fonts, dimensions and interaction. Replace search category backgrounds with existing HD art and a contrast gradient, retain icons/text. Use white/neutral gray/blue palette for search and library only, including opt-in shared row and section-title colors. Library layout and existing shortcuts, import, favorites, history and playlist actions unchanged. No server or parsing changes. Build/device acceptance pending.

## Independent playlist discovery tab
- User approved the dedicated playlist editorial layout: large title, five category pills, wide featured theme card, two-column real playlist grid. Existing HD cover assets reused for editorial themes; real provider playlist covers and titles used for results. Recommended combines Studio playlist items, existing platform recommendations and existing official-collection fallback, deduplicating names and IDs. Other tabs query existing catalog provider using two relevant keywords, with six-hour durable snapshots, cancellation guards, retry and pull-to-refresh. Editorial feature opens existing keyword-backed immersive detail (not an invented provider playlist ID); each real card opens its exact Studio item or source-specific playlist ID. Source coverage depends on available provider results; no guarantee both platforms return results. No server/API/parser/playback engine or other-tab UI changes. Build and physical-device acceptance pending.

## Four-platform playlist discovery
- Expanded the independent playlist tab to QQ, NetEase, Kugou, Kuwo only. Dedicated per-source loads, max 24 each, round-robin interleaving, per-source six-hour snapshots and stale fallback. QQ/NetEase use existing native catalog methods; Kugou reuses existing direct recommendation/search; Kuwo uses existing server catalog endpoint contracts for recommendations, real tag IDs and playlist membership. Added missing Kuwo client membership case so actual source IDs reach the existing playback pipeline. Existing search tab, imports, daily recommendation and playback resolution untouched. No server deployment required. Dynamic tag availability and live four-platform response/playback coverage remain unverified. Underlying legacy QQ/NetEase caches can still serve cached results on pull-to-refresh.

## Unified source-neutral presentation
- Removed the source filter bar from existing search layout and kept the combined result queue. Replaced source names in playlist grid, search results, library cards and immersive details with a shared 15x14 monochrome source mark (Q/N/G/W, M for legacy imported Migu). Shared track rows, player header and queue use the same mark. Unknown or mixed Studio entries omit the mark rather than invent provenance; StudioItem decodes optional source from metadata. Accessibility retains full source name. No search provider, playback resolver, server, or import capability change. Settings/diagnostics may retain source names where needed. Build/device acceptance pending.

## IPA artwork size optimization
- Build #176 GitHub artifact: 226,543,662 bytes. Earlier #169: 118,022,327 bytes. Local inspection identified Assets.car as the overwhelming contributor. Preserve all 27 approved artwork names and original source archives. The build installer verifies source ZIP hashes and manifests as before, then renders the 18 SVGs into a single lossless PNG at the exact SVG intrinsic dimensions (1536x1536, 1536x2048 or 2048x2048); the nine original PNGs and AppIcon remain unchanged. Remove vector-preservation metadata in generated catalog only. Both workflows install librsvg; IPA audit reports compressed/raw asset and binary sizes. Local CairoSVG render check found 26,759,075 bytes for all 27 image files before asset compilation; actual Xcode output must be measured. Rasterization removes arbitrary vector scalability, not the approved pixel dimensions. No Swift UI, playback or server changes. Visual parity and final artifact size pending CI/device review.

## Cover-origin detail zoom transition
- User approved the Apple Music-style cover-to-detail animation after the #177 artwork-size acceptance. Kept the existing overlay navigation and view hierarchy; no NavigationStack migration. Added a shared button measuring the actual cover rectangle in global coordinates and a reversible uniform-scale / rounded crop transition. Home featured, charts, scene/style, artist cards, playlist feature and grid, search categories/album/playlist results and library playlist cards opt in. Root scroll views stay mounted; missing/offscreen origin, non-card routes and nested navigation retain existing behavior. Reduced Motion skips the transition. Existing edge-swipe still triggers return on gesture completion; this is not a native interactive percent-driven zoom. No image, audio, catalog or server changes. CI and device animation/scroll position acceptance pending.

## Artist adaptive presentation and neutral placeholders
- Keep #178 transition architecture. Artist detail uses actual artist metadata, checks decoded pixel short edge, renders immersive only at >=1000 px, otherwise 148pt/104pt circular portrait; no song album masquerading as artist portrait. Full available artist list up to 30, play/shuffle, inferred-from-returned-track album shelf (not exhaustive discography) and matching actual playlist results below it. Dynamic immersive chrome tied to route ID. Shared SwiftUI procedural neutral placeholder for active song, album, playlist and artist cover surfaces (no new bundled images); old legacy song and imported playlist fallback also routed through it. Import screen retains dimensions and actions, switches from teal/yellow/red to blue/neutral and source mark in preview; supported source labels intentionally retained as import instructions. Native artist endpoint and image rendition availability, compilation and visual appearance remain unverified. No server change.

## Native SwiftUI navigation zoom
- Replaces #178 custom scale/offset/crop modifier entirely. Uses NavigationStack path entries (concrete route plus unique source UUID), matchedTransitionSource on actual cover views, and navigationTransition(.zoom) on destinations per Apple API. System owns reverse/interactive transition; remove old custom edge-drag to avoid double pops. Root scroll and nested details retained by stack; detail tab selection clears path, player stays separate overlay, existing route callbacks continue to work. Non-card/reduced-motion navigation uses automatic system navigation. Root/detail toolbar hidden to keep existing custom layout; native interactive gesture behavior and exact visual parity require device test. No change to #179 artist/placeholder/import styling or playback engine/server. Build pending.

## Native zoom consistency and artist rendering performance
- Based on the user's #181 device recording, replace per-view random source UUIDs with stable, unique content IDs, mark the hero's actual clipped cover explicitly, and keep the root color scheme stable during detail navigation (no global light/dark switch on each push or artist resolution). All existing cover entry points keep system .zoom; text-only entries retain automatic system navigation. Artist portrait loading prioritizes known catalog artwork before secondary artist search, shares a bounded decoded-image cache, decodes/downsamples up to 1800px and samples colors off the UI thread. Cold artist immersion is applied without competing animation after a 500ms minimum initial transition window; low-resolution fallback preserved. Make standard song list and artist collection shelves lazy. No custom scale transition or business logic changes. Root status bar appearance and real device frame pacing still need acceptance; 500ms is a transition guard, not a measured native completion signal.

## Reuse existing home music styles from Search
- User explicitly rejected adding any home category entrance. Home view, shelf layout and data sources stay unchanged. Search retains its six-card layout, but reads the existing MXStudioCover.categories catalog and invokes the exact same openStudioCover callback as Home, with identical title, keyword, artwork, immersive destination and native navigation. Removed duplicate artwork-empty search-only category route. Search scroll viewport clipping added to limit drawing outside its bounds; status-bar overlap requires device confirmation. No loading, parsing, server or playback changes. Existing category detail is reused, not a new separate screen.

- User clarified Search layout is already correct. Removed the extra scroll viewport clipping added in #183; retain shared Home category route only. No layout adjustment.

## Studio 2.0 architecture cutover (UI frozen)
- New cloud metadata gateway (/api/v1/content), separate from the existing server-only LX playback endpoint. Four-platform genre/scene/playlist discovery, search and chart operations with last-good SQLite snapshots, single-flight refresh and bounded provider fan-out. Real playlist membership is retrieved page-by-page or by ordered NetEase track IDs; incomplete or repeated pages must not overwrite a good snapshot. Explicit 10,000-track safety cap, not silent truncation.
- Client StudioContentAPI/StudioContentRepository/StudioPersistentStore separate metadata snapshots from transient address leases. Active catalog and playlist tab use cloud gateway; old direct metadata implementations remain for imported playlists and legacy artwork/lyrics until migration acceptance. Durable lyric and image caching; same visual placeholders/layout. Start-up home feed and editorial entries warmed without audio resolution. Cloud address actor replaces prior disk TTL/provider-exclusion logic, uses advertised expiration or 15-second provisional lease, retries fresh at most twice and resumes saved position. Direct AVPlayer-to-CDN unchanged.
- Server code and client must be deployed in order. Production service is not changed by this commit; new gateway requires server deployment. Live upstream schemas, actual playlist completeness, cache-clear entry wiring, retry behavior and complete launch warm-up need integration/device acceptance. No changes to navigation, colors, sizing, artwork assets or legacy repositories.

- Refactor validation follow-up: update standalone Swift fixture compilation for the new modules; same prewarm/detail cache keys and transport injection tested; prevent empty responses from overwriting usable snapshots. Cloud paths no longer use old per-feature TTLs. Prioritize metadata warm-up and bound cover fan-out; persist full playlist metadata without eagerly downloading thousands of unused images or lyrics. QQ native catalog search runs on server and preserves real media metadata. Server-side live availability remains to be verified after deployment.
