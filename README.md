# CarPlay v8.5 QCA for Tesla INFOZ (2026.26.200.11)

Tesla Model 3 MCU（INFOZ 2026.26.200.11）上的
QCA6595 独立热点 CarPlay 接收端（版本 1.0.2+qca.8.5），`/var` 布局 + bind，不改只读根分区。

## 8.4 → 8.5 改动

从 8.4 升级：WebApp 启动 URL 改为 `?v=8.5`，接收端更新为 `1.0.2+qca.8.5`。

- **热点已出现但手机未加入**：`AppState::restart_supervisors` 在车机模式下改记为
  `BT_RECOVERING` 重试并继续主动 iAP2 引导；不再仅凭热点参数相同就跳过。
  QCA 建热点失败或蓝牙引导未就绪时按 4/8/16/30 秒退避。
- **手动重连**：`api_control` 把手动 restart 请求交给同一个轮询器串行处理；
  正常播放中拒绝重连，点一次即可，无需重启系统服务。
- **独立 AP 归属**：自建 `wlan1` 带临时 `ifalias` 标记；重启时核实接口索引、
  标记、热点身份与 supplicant 对象后释放遗留自有接口并重新建网，不落盘原密码。
  旧版热点无标记/驱动不支持/身份不明时不强制清理（记 `AP_BUSY`）。
- **网页**：区分本机 WebSocket 断线与 iPhone 无线会话中断；前台发现待命器返回
  `exited` 时，若本页由用户启动且曾进入就绪状态，额外尝试启动一次（不循环）。
  手动“重新连接”沿用 `/api/control` 的 restart 请求，限制连续点击。
  页面保留最近 80 条日志，接收端返回近期 32 个事件。
- 详见 `CHANGES.txt`、`tests/reconnect.log`、`tests/airlink.log`。

## 目录

- `README.txt` — 8.4 → 8.5 升级/回退/排查（用户向）
- `install.sh` — 升级安装器（支持 `install` / `rollback`，含 `before-85` 备份与校验）
- `exec/carplay-d` — 接收端（`1.0.2+qca.8.5`，SHA `64806c7d…`）
- `exec/carplay-wait` — 待命器（`1947219b…`）
- `exec/carplay-app/run`、`start.sh`、`check.sh`、`stop.sh`
- `web/http/index.html` — 网页（`a28b685f…`）
- `src/` — 8.5 改动的 Rust 源（`main.rs`、`gate.rs`、`Cargo.toml/lock`）
- `source/cars-build.tar.gz`、`source/receiver-8.2.1-to-8.5.diff`、`source/build.txt`
- `tests/` — 台架日志（`airlink.log`、`reconnect.log`、`web.log`、`upgrade.log`）
- `firewall.d/carplay.iptables` — 应用网络策略（WLAN1 的 TCP 7000/7011/7012、
  UDP 音频 7020:7027、语音上行 7028:7029、DHCP 67/68）
- `SHA256SUMS` — 包内核心文件校验（`sha256sum -c SHA256SUMS`）

## 关键校验值（8.5）

| 文件 | SHA-256 |
|---|---|
| `exec/carplay-d` | `64806c7dbc4b78ad4da0890f61b74b841913c1bfaf90ac20627d3685401bc00e` |
| `exec/carplay-wait` | `1947219bdbbfbf6fc6321db7d5a93fe9c27ed73d34fdc194fe45420822d40f21` |
| `exec/carplay-app/run` | `a6d2e54552f0210068857d6d249309405c468b82d4ae4b0d9ac5b9591d6b4fd6` |
| `start.sh` | `019ea75b92d727408ed0c583d6e8184d3e9c605f5c4d1708dcf3e01827b2e691` |
| `check.sh` | `d0fe5f48510cbc307c73ddd7e035a29283b859b80ee23d3f8de334801fd13e81` |
| `web/http/index.html` | `a28b685fa7b3dcd1f1e0e71f3fe986eb834f5b7e3f076e9871c632e30591be92` |

## 安装摘要

1. 驻车时彻底关闭旧 CarPlay 页面。
2. PC 上传：`scp -O -P 2222 -i $KEY -r .\carplay-8.5 "${T}:/var/car-menu/"`
3. 车端：`bash /var/car-menu/carplay-8.5/install.sh`
   看到 `CarPlay 8.5 installed. Close and reopen the app, then tap Start CarPlay.`
4. 检查：`/sbin/sv status /var/car-menu/carplay-v5/exec/carplay-app` 与
   `http://127.0.0.1:49530/api/status`（期望 `version=1.0.2+qca.8.5`）。
5. 回退：`bash /var/car-menu/carplay-8.5/install.sh rollback`
   （保留 `/var/car-menu/carplay-v5/run/before-85`）。

安装器会核对 8.4 前置（`carplay-wait` = `001725f3…`、`carplay-d` 为 8.2 `49b7ab96…`
或 8.2.1 `d6bb6742…`），备份到 `run/before-85`（含 `ORIGINALS`），
更新两份 config 的 `CHROMIUM_CONFIG_STARTING_URL` 到 `?v=8.5`，并重写
`start.sh`/`check.sh`/`carplay-app/run`/`carplay-wait`/两个 `index.html`。
备份约需 35 MB，建议预留 100 MB；不要修改 `SHA256SUMS` 或把执行文件改为 `bt` 所有。

## 历史版本

- 8.2.1（音乐无声修复，`d6bb6742…`，35,099,368 B）见提交 `727ddac` 与
  `docs/CarPlay-8.2.1-实车操作.txt`。
- 8.2（原车声道/原车音乐暂停）见 `README-v8.2-qca-user.md`。
- 8.1 起全量安装见 `README-v8.1-qca-full.md`。

## 说明

- 仅适用于 2026.26.200.11 INFOZ x86_64、前置蓝牙 BTQC6595（无 TCU）实车。
- 原厂 `/usr` 只读、`/var` noexec；`carplay-d` 经 `/var` 的 `bind + remount,bind,exec` 运行。
- 不提供任何服务端、第三方固件修改或联网功能；仅做本地无线 CarPlay 接收。
- 8.5 包不含个人身份文件（`identity.pk8` / `certificate.p7b` 需自备并放
  `/var/car-menu/carplay-d/data/offline-mfi/`）。

## 合作者

感谢合作者 仲昊 的贡献。
