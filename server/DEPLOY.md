# MusicX Studio 在阿里云部署

脚本使用 systemd，可识别 Ubuntu/Debian 的 apt 和 Alibaba Cloud Linux 等 RPM 镜像的 dnf/yum。RPM 分支会选择 Python 3.9 以上版本并单独安装 Certbot。实际云镜像的软件源、域名签发和 SELinux 策略需在部署时验证。准备一个已解析到本机的域名，安全组允许 80、443，保留自己的 SSH 访问方式。API 只监听回环地址 8734。请先确认现有 Nginx 中没有相同域名或端口冲突。

手机 SSH 客户端每次仅执行一行。进入服务器后执行：

```sh
git clone --depth 1 --branch main https://github.com/huangenxu-prog/MusicX-Studio.git
```
```sh
cd MusicX-Studio && sudo bash server/deploy/install.sh
```

安装过程会询问域名、管理密码和证书签发信息，需要有交互式终端。若 SSH 客户端每条命令都开新会话，每次从仓库上级目录使用上面的完整命令。网页地址为 https://你的域名/admin，用户名 admin。首次同步可能需要几分钟。iPhone 系统设置 → App → MusicX → 内容服务器填写 https://你的域名，回到 App 即可。留空使用原首页。正式上机前先验证：

```sh
systemctl status musicxstudio --no-pager
```
```sh
systemctl list-timers musicxstudio-update.timer
```
```sh
curl -fsS http://127.0.0.1:8734/api/v1/home | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["revision"],[(s["name"],len(s["items"])) for s in d["sections"]])'
```

RPM 镜像若启用 SELinux 且反代返回 502，请查看审计日志并按主机策略允许 Nginx 连接本机服务。

API 和采集任务写 systemd journal，由系统 journal 轮转。Nginx 使用发行版自带 logrotate；检查证书续期定时器。内容数据库位于 /var/lib/musicxstudio/studio.db，每日在线备份到同目录 backups，保留 14 份。另行将备份复制到云盘快照或其他主机可应对整机丢失。生产密码散列保存在 root 可读的 /etc/musicxstudio.env。

暂停服务后恢复（将日期替换为实际备份日期）：

```sh
sudo systemctl stop musicxstudio-update.timer musicxstudio-update.service musicxstudio.service
```
```sh
cd /opt/musicxstudio && sudo -u musicxstudio env STUDIO_DB=/var/lib/musicxstudio/studio.db venv/bin/python -m server.worker restore /var/lib/musicxstudio/backups/studio-YYYYMMDD.db
```
```sh
sudo systemctl start musicxstudio.service musicxstudio-update.timer
```

## 内容语义

四个平台均以公开目录元数据为输入。网易、QQ、酷我取新歌与热歌榜，酷狗取 TOP500 的前 30 条。专辑候选来自热榜中的专辑，详情为上榜曲目。热门歌手、推荐歌单、分类及场景取网易公开目录。通勤使用网易的地铁分类，场景电台默认夜晚。分类详情使用该分类热门歌单的曲目。每日推荐、随心听和猜你喜欢使用多平台候选池；目前没有个人画像。平台频率随上游变化，后台可查看最近成功和失败。客户端 API 只读，歌曲和封面均不经 Studio 转发。

自动模式按来源榜内顺序交错融合。混合模式优先展示人工置顶、锁定、选用项，可排除；手动模式仅展示选择项。先保存草稿再发布，发布覆盖全部栏目；自动任务只读已发布配置。回滚同时还原内容和配置，自动栏目下次到期后继续更新。最多保留 32 个发布版本。
