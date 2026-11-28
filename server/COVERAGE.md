# 平台采集覆盖

2026-11-28 在开发环境对下列匿名接口发起实际请求，检查返回字段、原始资源 ID、内容条数和详情。可访问性取决于地区和上游服务。平台不保证接口持续开放。

| 内容 | 网易云 | QQ 音乐 | 酷我 | 酷狗 |
|---|---|---|---|---|
| 新歌候选 | 新歌榜 100 条 | 巅峰榜·新歌 100 条 | 酷我新歌榜 100 条 | ACG 新歌榜前 30 条，限该曲风 |
| 热门候选 | 热歌榜 100 条 | 巅峰榜·热歌 100 条 | 酷我热歌榜 100 条 | TOP500 前 30 条 |
| 榜单 | 新歌、热歌 | 新歌、热歌 | 新歌、热歌 | TOP500、ACG 新歌 |
| 热门专辑 | 热榜曲目所属专辑 | 同左 | 同左 | 同左 |
| 热门歌手 | 热门歌手目录 30 位 | 未启用 | 未启用 | 歌手目录“热门”组 8 位 |
| 推荐歌单 | 个性化歌单目录 20 份 | HotRecommendServer 12 份 | 推荐目录 20 份 | 当前接口拒绝返回目录 |
| 音乐分类 | 平台标签 70 项 | 旧分类 RPC 返回业务错误 500005 | 已支持可取详情的标签 67 项 | 平台榜单目录存在的 8 个音乐流派榜 |
| 驾车、通勤及场景 | 驾车、地铁、夜晚、学习、运动 | 未启用 | 开车、通勤、睡眠、学习、运动 | 未启用 |
| 每日候选 | 首个推荐歌单 | 首个推荐歌单 | 可勾选首个推荐歌单 | 未启用 |

专辑按热榜曲目的出现次序提取，详情展示上榜歌曲。本项目没有声称平台发布了独立的畅销专辑榜。分类详情取网易或酷我标签下第一份热门歌单；酷狗取对应流派榜。原生播放标识分别为网易歌曲 ID、QQ mid、酷我数字 ID、酷狗 audio_id。酷狗另存文件 hash。不同表演版本保留完整标题和专辑名称，跨平台合并还需要歌手一致、各版本时长相差不超过两秒。

网易读取 music.163.com 的 playlist/detail、personalized/playlist、playlist/list、playlist/catalogue、artist/top 和 artist/{id}。QQ 读取 c.y.qq.com 的 fcg_v8_toplist_cp，以及 u.y.qq.com 的 HotRecommendServer 与 aiDissInfo。酷我读取 kbangserver.kuwo.cn、wapi.kuwo.cn 的分类歌单目录和 nplserver.kuwo.cn 的歌单详情。酷狗读取 mobileservice.kugou.com 的 rank/list、rank/song、singer/list、singer/song。

旧酷狗移动页即使 HTTP 200 也可能只返回下载引导；其 special/list、special/recommend 和 newsong/list 在本次验证中返回拒绝访问文本。酷狗专辑目录可读取，但缺少充分依据将它解释为热门专辑榜。酷我网页详情返回业务拒绝时采用已验证的公开歌单目录接口。读取失败不会用固定搜索或示例曲目补齐。接口参考来自客户端基准 45e8ebc 的 PlatformCollectionCatalog.swift 和公开的 lyswhut/lx-music-mobile 目录实现。
