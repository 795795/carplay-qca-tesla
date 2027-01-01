CarPlay 8.5  |  QCA  |  从 8.4 升级

适用于 INFOZ 2026.26.200.11，已有 8.4、bluez-qca 和正常的 /var/car-menu/carplay-v5 布局。
8.4 配套的接收端可为 1.0.2+qca.8.2 或 8.2.1。本次接收端也更新，启动后显示 1.0.2+qca.8.5。
沿用现有 WebApp 目录、配对和身份文件。包内不含个人身份文件、固件或模拟器。

升级

驻车时彻底关闭旧 CarPlay 页面，保留原有挂载、上传目录和 carplay-v5 目录。安装会中断当前 CarPlay 会话。
电脑上先解压，在能看到 carplay-8.5 文件夹的位置打开 PowerShell。沿用原来的 $KEY 和 $T。

scp -O -P 2222 -i $KEY -r .\carplay-8.5 "${T}:/var/car-menu/"
ssh -p 2222 -i $KEY $T

在目标控制台执行

bash /var/car-menu/carplay-8.5/install.sh

看到 CarPlay 8.5 installed 后重新打开应用。右上角应为“连接日志 · 8.5”。
若提示 armed，表示程序在等应用打开。若出现错误，请保留第一条报错。不要修改 SHA256SUMS 或将执行文件改为 bt 所有。
安装器核对 8.4 版本、文件所有权和已生效的应用目录。备份需要额外约 35 MB，建议上传后预留 100 MB。
若页面仍显示旧版，先完全退出 WebApp 后重新进入，单独收起抽屉可能保留旧页面。

日常使用

打开应用，点击一次“启动 CarPlay”。同一接收端运行期间，手机离开再回来，车机蓝牙重新连上后自动尝试配网。
收起抽屉不主动终止无线会话。新开页面或系统重建 Chromium 网络空间后，可能需要再点一次启动。
在等待页点“重新连接”，可立即重新检查热点和蓝牙引导。正常播放时不提供这个操作。
若接收端意外退出，已启动的前台页面在待命服务报告 exited 后会额外尝试启动一次。
首次打开、启动失败、页面隐藏和普通待命都不会自动发起首次连接。

排查

右上角连接日志列出蓝牙、热点、身份确认、发送 Wi-Fi 配置、AirPlay 连接和画面阶段。
“热点地址服务已就绪”只表示分配地址的服务在运行。“已向 iPhone 发送 Wi-Fi 配置”只表示完成发送。
“热点正在使用中”表示已有接口无法核实归属。早于 8.5 的遗留热点可能没有标记，新版会保留它。
“网页与本机接收端的连接中断”只描述网页的本机通道。请同时查看后面的手机会话事件。
需要反馈时保持页面打开，可用下面两行只读检查。提供阶段码即可，无需提供地址、网络名或密码。

/sbin/sv status /var/car-menu/carplay-v5/exec/carplay-app
nsenter --net=/var/run/netns/chromium curl -q --noproxy '*' -fsS -m 3 http://127.0.0.1:49530/api/status | jq -c '{launcher,version,phase,last,ready:.mfi.ready,channel:.wifi_channel,frames:.video.frames_total,events:[.events[]?[1]]}'

回退

保留本包目录和 /var/car-menu/carplay-v5/run/before-85。驻车时退出页面，保留现有部署，运行下列命令。

bash /var/car-menu/carplay-8.5/install.sh rollback

回退恢复安装前的程序、启动脚本、两个页面及其启动地址。不会删除手机配对及个人数据。
只想停止本次运行时，可以执行下列命令。

bash /var/car-menu/carplay-v5/stop.sh

本包不新增挂载、开机项或对原厂系统文件的写入。断电后，原有临时挂载和进程消失，/var 里的文件与备份可继续保留。普通休眠不等于断电重启。
