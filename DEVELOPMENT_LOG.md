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
