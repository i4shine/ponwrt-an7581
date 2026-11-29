# 无线 WED 卸载开启说明（WED/NPU 实验线）

> 适用分支：`feat/wed-npu-offload-6.18`（索引包仓 `repo-wed`）；适用机型：`fiberhome_hg5585f-ct`、`fiberhome_hg5585f-ct-usb-sfp`。主线 `master` 不走这套 NPU/WED 后端，本文不适用。
> 一句话结论：**无线 WED TX 卸载由 `mt7915e` 模块参数 `wed_enable` 控制；本 WED 分支固件已默认带 `wed_enable=Y`（mt76 Makefile 把 AN7581 纳入默认条件），用于上机试开硬件卸载。若需关闭，按第 5 节写 `wed_enable=N` 持久化覆盖；参数只在 probe 读取一次，改动需重载模块或重启生效。**

---

## 1. 三条卸载路径，别混在一起

| 卸载路径 | 由谁控制 | 本文是否涉及 |
| --- | --- | --- |
| 无线 WED TX（mt7915/7916 经 WED 把报文直送以太网后端） | `mt7915e` 模块参数 `wed_enable` | 是，本文主题 |
| 无线 NPU RX（98K NPU 协处理器收包卸载） | 编译期编入 `npu.o` + NPU 固件 `*.bin`；不由 `wed_enable` 控制 | 否，已随固件编入 |
| 有线 PPE / flowtable 硬件卸载 | 内核以太网驱动 + 防火墙 UCI `flow_offloading` / `flow_offloading_hw` | 否，见防火墙配置 |

> `wed_enable=Y` 只打开无线 WED TX；它不影响 NPU RX，也不影响有线硬件卸载。

## 2. 固件默认情况（实证口径）

- WED 线固件的 `mt7915e.ko` 已编入 Airoha NPU / WED 后端代码；NPU 固件在 `/lib/firmware/airoha/`（`en7581_MT7916_npu_rv32.bin`、`en7581_MT7916_npu_data.bin` 等）；内核已开启 `CONFIG_NET_MEDIATEK_SOC_WED=y`。
- **本分支由 mt76 Makefile 的 `MODPARAMS.mt7915e:=wed_enable=Y` 把 AN7581 纳入默认条件**，打包出的 `/etc/modules.d/mt7915e` 会带上 `wed_enable=Y`；上游驱动 `wed_enable` 本身默认 `false`，是本分支在包层默认带开。
- 因此出厂默认即尝试打开无线 WED TX；后端能否 attach 成功、卸载报文是否正确，以上机读取第 3/6 节状态与 dmesg 为准（风险见第 9 节）。
- 终端入口：LuCI 菜单已内置 `luci-app-ttyd` 网页终端（绑 LAN，用路由器账号登录）；也可直接 SSH 到路由器。

## 3. 查看当前状态

```sh
# 模块是否已加载
lsmod | grep mt7915e

# 读取当前 wed_enable（Y/1 = 开，N/0 = 关）
cat /sys/module/mt7915e/parameters/wed_enable

# 看 WED / NPU 初始化日志
dmesg | grep -iE 'wed|npu'
```

- 若 sysfs 节点不存在，说明 `mt7915e` 尚未加载，先等无线起来或手动 `modprobe mt7915e`。
- `dmesg` 里出现 WED attach / NPU RX initialized 之类日志，才代表对应路径真正起来。

## 4. 持久化开启 WED

参数只在模块加载（probe）时读取一次，**必须写进 `/etc` 配置文件**；只改 sysfs 节点既不生效也不持久化。

### 方式 A：OpenWrt 模块列表（推荐，与本固件机制一致）

```sh
# 写入模块名 + 参数（覆盖原有裸名行）
echo 'mt7915e wed_enable=Y' > /etc/modules.d/mt7915e

# 确认内容
cat /etc/modules.d/mt7915e
```

### 方式 B：modprobe 标准配置

```sh
cat > /etc/modprobe.d/99-wed.conf <<'EOF'
options mt7915e wed_enable=Y
EOF
```

两种方式二选一即可；同时存在时以 modprobe.d 的 `options` 为准。

### 生效：重载模块或重启

参数不会对已加载的模块热生效，需要重新 probe：

```sh
# 方式一：重启（最稳）
reboot

# 方式二：在线重载 mt7915e（会断开无线，有线 LAN / 管理页不受影响）
wifi down
rmmod mt7915e
modprobe mt7915e wed_enable=Y
wifi up
```

## 5. 持久化关闭 WED

### 方式 A

```sh
echo 'mt7915e wed_enable=N' > /etc/modules.d/mt7915e
```

### 方式 B

```sh
cat > /etc/modprobe.d/99-wed.conf <<'EOF'
options mt7915e wed_enable=N
EOF
```

然后同样重载模块或重启：

```sh
wifi down
rmmod mt7915e
modprobe mt7915e wed_enable=N
wifi up
# 或 reboot
```

> 彻底移除持久化参数：删除 `/etc/modules.d/mt7915e` 中的参数部分，或删掉 `/etc/modprobe.d/99-wed.conf`，再重载/重启，即回到上游默认（关闭）。

## 6. 开启后验证

```sh
# 应返回 Y（或 1）
cat /sys/module/mt7915e/parameters/wed_enable

# dmesg 中应出现 WED 初始化 / attach 成功的日志
dmesg | grep -iE 'wed|npu'

# 卸载计数（具体命令视机型驱动暴露的 ethtool 统计 / NPU 状态页而定）
ethtool -S <无线接口> | grep -iE 'wed|npu|tx|rx'
```

LuCI 的 Airoha NPU 页面（`luci-app-airoha-npu`）可查看 NPU 侧状态。

## 7. 注意事项与排错

- **在线改 sysfs 无效**：`echo Y > /sys/module/mt7915e/parameters/wed_enable` 不会让已加载的模块切换 WED；该值只在 probe 读取。持久化落文件 + 重载/重启才是正路。
- **重载会断无线**：`wifi down / rmmod / modprobe` 期间无线断开，有线连接和管理页不受影响；远程操作时务必保留有线通道，避免把自己锁在门外。
- **参数只是条件之一**：WED TX 真正起来还需要内核 `CONFIG_NET_MEDIATEK_SOC_WED=y`、DT WED 节点、平台后端（airoha-eth / `mtk_wed_ops`）注册成功。若 `dmesg` 报缺后端、未定义符号或 attach 失败，属于编译/内核侧问题，调参数解决不了，需回到源码与补丁层排查。
- **NPU RX 与本参数无关**：若 NPU RX 未起来，检查 NPU 固件是否在 `/lib/firmware/airoha/`、`mt7915e.ko` 是否编入 `npu.o`，而不是改 `wed_enable`。
- **回退口径**：关闭 WED 后若无线异常，先 `wifi down && wifi up` 或重启；仍异常则移除参数文件并重启，回到上游默认路径。

## 8. 无线 NPU RX 卸载：现状与未来修复交接指引（供 AI / 开发者接手）

> 本节面向后续"上游出现成熟无线卸载实现、或具备调试条件后再来修复"的场景。接手前请先通读：本机对照实验已闭环、根因已坐实为本地自研 hostadpt 回注环与 98K 固件 ABI 对接未跑通；不要再按"配置冲突 / 硬件损坏 / 缺包"方向重复排查。

### 8.1 当前状态快照（2026-11-29，fiberhome_hg5585f-ct，WED r59 c56fd3b）
- **故障现象**：手机点连即断、未到 DHCP；站表为空；两 vif 上行 RX 恒 0；br-lan 无包；hostapd 无认证/关联/断开记录；PHY 层有接收尝试（mpdu/mrdy 非零），但 `rx_fifo_full` 百万级，定界符/长度错误高；RX 环 head 填满、tail 不回收；dmesg 无 MCU 复位 / mailbox timeout。
- **NPU 状态**：`fw_version` 读空（`mt7916_rx_only` 下主动跳过 `GET_WAIT_NPU_VERSION`，属设计行为，不是握手失败的直接证据）；`offload_bound=0` / `offload_total=0`；`num_cores=8`。
- **对照闭环**：同一份 `/etc`、同一套射频 / EEPROM，刷主线镜像（不带 NPU 无线 RX 挂钩）后，2.4G 扫到 58 个、5G 扫到 35 个周边 AP；手机关联成功、DHCP 拿到 `192.168.1.242`、HTTP 200 进入 dashboard。
- **定性**：本地自研 hostadpt 慢路径 RX 环与 MT7916 98K RX-only 固件在本机的对接未跑通；**不是**运行时配置冲突、原生射频/校准/MCU 硬件缺陷、或缺软件包。

### 8.2 代码地图（WED 分支相对 master 的增量）
- 内核补丁 `target/linux/airoha/patches-6.18/`：
  - `952-net-mediatek-wed-allow-airoha-ops-only.patch`：Kconfig 裁剪，允许 Airoha 单独编 `mtk_wed_ops.o`。
  - `953-net-airoha-add-an7581-wed-v1-tx-offload.patch`：新增 `drivers/net/ethernet/airoha/airoha_wed.c`，AN7581 WED v1 **TX-only** 后端。
  - `954-net-airoha-npu-mt7916-rx-and-hostadpt.patch`：MT7916 98K RX-only 兼容 + 自研 hostadpt 慢路径 RX 环（**本次故障核心**）。
- mt76 补丁 `package/kernel/mt76/patches/`：
  - `120-mt76-npu-connac2-compat.patch`：Connac2(MT7916) RX-only 兼容。
  - `121-mt7915-add-airoha-npu-rx-and-dual-pcie-wed.patch`：`mt7915/npu.c` 新增 EN7581 NPU RX + 双 PCIe WED 适配。
- DTS：`target/linux/airoha/dts/an7581-npu-mt7916.dtsi`（新）；`an7581-fiberhome-hg5585f-common.dtsi` include 该 dtsi。
- 编译配置：`an7581/config-6.18` 开 `NET_MEDIATEK_SOC_WED` / `NET_VENDOR_MEDIATEK`；mt76 Makefile 在 TARGET_airoha 下编 `CONFIG_MT7915_NPU` / `CONFIG_MT76_NPU`。
- **954 关键实现**：hostadpt 双环 `2 × 512 × 24B` 描述符（共 0x6000B coherent DMA）、3500B RX skb、2 IRQ + NAPI 轮询；CSR `0x1ec0d034/038/180/188/190/198`；core0 就绪 barrier 寄存器 `0x1ec0d190`；dummy netdev `npu_hostadpt`。
- **回调链（已核对接通，断点不在 mt76 侧）**：121 注册 `mt7915_npu_hostadpt_rx_cb` → `mt7915_queue_rx_skb` → `mt76_rx_poll_complete` 上交 mac80211。
- **固件二进制**：`files/lib/firmware/airoha/en7581_MT7916_npu_rv32.bin`（93404B）、`en7581_MT7916_npu_data.bin`（2764B）；随仓库携带，无公开源码仓。

### 8.3 已排除项（接手前不必重复排查）
- 开放网络、无 MAC ACL、无 PMF / 加密兼容问题；桥接、DHCP、防火墙 LAN 放通正常。
- factory 分区 / WiFi EEPROM：头魔数 `16 79`、双 MAC `70:d6:1e:38:c8:80/c8:88` 与驱动副本逐字节一致，校准在位，**无需重刷工厂分区**。
- 非缺软件包；非主线 / WED 两套配置互相冲突（主线根本没启用这条链路）；原生射频、校准、MCU 硬件缺陷已被主线对照实验排除。

### 8.4 修复前必须先拿到 / 反推的 ABI 依据（当前缺失，是卡点）
1. **24B 描述符字段约定**：DONE 位、CUR_LEN、`info`、`data`、`addr`、`rsv` 的位定义，以及固件何时、如何回写。
2. **CSR 寄存器映射**：`REG_RX_BASE` / `REG_RX_CPU_IDX` / `REG_IRQ_RXDONE` / `REG_IRQ_STATUS` 的实际偏移；补丁注释列的 `0x1ec0d180/188/190/198/034/038` 与代码宏逐一对应。
3. **core0 就绪握手**：`0x1ec0d190` barrier 的方向（host→固件写释放值，还是固件→host 就绪位）、等待/超时条件。
4. **mailbox 命令清单**：MT7916 RX-only 下跳过的命令是否完整；`SET_WAIT_DRIVER_MODEL` / `BA_WIN_SIZE` / `DEL_STA` / `BAR_INFO` / `GET_RXDESC_BASE` 的入参与返回约定。
5. **环内存布局**：pkt/ba 保留区划分、描述符对齐、DMA 方向与缓存一致性维护。
- 获取途径：Airoha / MediaTek 私有 SDK 或寄存器规格书；上机抓寄存器与描述符状态对照；等待上游作者的 mt7915 NPU 正式补丁。

### 8.5 上机应补的诊断点（当前这些计数不可见）
- 每环 `head` / `tail` 快照、已回收 / 已填槽计数；每环 IRQ 触发次数；NAPI 调度次数与 poll 返回 `done`；描述符 DONE 位命中率；相关 CSR 回读；固件 core 状态与就绪寄存器值。
- 判读分支：中断根本不来 → 查 IRQ 映射 / 触发方式；中断来但 DONE 永不清 → 查描述符格式 / 环基址；DONE 已清但上交 0 → 查回调注册、skb 长度、RX 队列。

### 8.6 可疑点排序（静态复核，按优先级）
1. **描述符 DONE 位与回写约定不符**：NAPI 以 `ctrl & NPU_RX_DMA_DESC_DONE_MASK` 判定完成；若固件置位位置 / 位宽与假设不符，轮询永远看不到完成 → 环 head 填满、tail 不回收（与现场现象最吻合）。
2. **RX 基址 / CPU 索引 CSR 偏移**：写入的寄存器偏移是否就是固件期望的环 PA 地址寄存器。
3. **`0x1ec0d190` 就绪 barrier**：主机侧是否应在环编程完成后写释放值；当前代码未见显式就绪写位。
4. **中断触发与共享判定**：`IRQF_SHARED` 共用 `npu->irqs[q]`，handler 读 `REG_IRQ_STATUS` 按 mask 判定；确认中断号映射、触发方式正确。
5. **固件与环内存布局 / 描述符格式不匹配**。

### 8.7 上游追踪与回移植触发条件
- mt76 上游：<https://github.com/openwrt/mt76>；关注 `mt7915/npu.c` 或 Connac2 NPU 支持的提交。
- 内核补丁系列：`net: airoha: Introduce NPU callbacks for wlan offloading`（Lorenzo Bianconi，v2→v7，2025-07/08）；**当前仅落地 MT7996，mt76 / mt7915 仍为 RFC**。
- 上游开发者分支：`github.com/LorenzoBianconi/openwrt` 的 `airoha-npu-wifi`、`mt76-base-for-npu`、`mt76-kite-npu`、`mt76-eagle-npu*`（当前未提供 mt7915 NPU RX 可用实现）。
- 社区旁证：OpenWrt 论坛帖 252114（AN7581 + MT7916AN/MT7976DN hif-link，结论：wlan NPU 卸载上游仍处 RFC）。
- **触发与原则**：当上游出现正式 mt7915 / 7916 NPU WiFi RX 补丁系列，优先回移植上游实现，替换本仓 954 / 121 自研环；在没有 ABI 依据和现场抓包条件前，不要盲改描述符格式或 CSR 布局。

### 8.8 短期规避（不等上游，先恢复可用无线）
- DTS 摘掉无线节点的 `airoha,npu` 挂钩，或编译关闭 `CONFIG_MT7915_NPU` / `CONFIG_MT76_NPU`、不编 hostadpt 环；`mt7915e` 回退原生 mac80211 RX。
- **注意**：不要整禁 `&npu` 节点——有线 PPE 流卸载也依赖 `airoha_npu`。
- 规避后无线 RX 路径与主线等价；固件仍残留 953 WED TX 实验代码（本分支默认带 `wed_enable=Y` 试测，可按第 5 节关回原生路径）。要一个无实验残留的干净固件，直接使用主线镜像。

### 8.9 修复验收标准
- 手机关联成功（hostapd `AP-STA-CONNECTED`）并拿到 DHCP 租约；
- 无线 vif `rx_packets` / `rx_bytes` 持续增长，br-lan 双向有流量；周边 AP 扫描正常；
- NPU 侧 `offload_bound` / `offload_total` 非 0，`fw_version` 可读；
- 长时间连接不掉关联、`rx_fifo_full` 不再暴涨。

### 8.10 相关记录留存
- 主排查报告：`5585F-手机连上AP即断开排查.md`（第六节主线对照闭环、第七节代码归因、第八节上游溯源、第九节可行性评估）。
- 954 补丁导出：`repos/main-r59/954-npu-rx.patch`。
- 主线 / WED 镜像与基线快照路径见主报告"留存文件与回滚"一节。

---

## 9. `wed_enable` 默认开启可行性评估（2026-11-29，静态代码 + 配置核对）

> 本节为 2026-11-29 静态代码 + 配置核对；初版结论为"不建议默认开"。同日决策已改为：**WED 实验分支默认带 `wed_enable=Y` 上机试测**（见 9.4 更新），9.2/9.3 列出的风险在实测中仍需逐项核对。

### 9.1 链路前提（后端能否挂上）——已齐备
- 内核 `an7581/config-6.18` 已开 `CONFIG_NET_MEDIATEK_SOC_WED=y`、`CONFIG_NET_AIROHA_NPU=y`；`airoha_wed.o` 会被编译进 airoha-eth。
- DTS `an7581-npu-mt7916.dtsi` 已定义 `wed0/wed1` + `wdma0/wdma1`，并在 `&eth { airoha,wed = <&wed0>, <&wed1>; }` 挂接。
- 953 在 `airoha_probe` 调 `airoha_wed_init()`：从 DTS 解析 WED/WDMA 资源建 `hw_list`，计数大于 0 时把全局 `mtk_soc_wed_ops` 指向 `airoha_wed_ops`。
- 因此 `wed_enable=Y` 后，`mt7915e` 走 WED TX 时后端在本机**有机会 attach 成功**，不会因缺 DTS 节点或缺编译开关直接 `-ENODEV`。

### 9.2 正确性风险（能 attach ≠ 卸载报文正确）——未验证
- 953 `airoha_wed.c` 是本地移植的 AN7581 WED v1 **TX-only** 后端；`rx_ring_setup` 直接返回 `-EOPNOTSUPP`。
- WED/WDMA/WPDMA 寄存器镜像、TX BM 初始化、PPE FOE 的 NBQ 编码均为实验实现，**未上机做过下行转发 / 吞吐实证**；attach 成功不代表 TX 卸载报文正确。
- 上游成熟 WED 用例集中在 mt7996 / mt7986；mt7915 / 7916 这套后端属本地实验代码，无上游成熟实现可对照。

### 9.3 与当前无线故障的关系——两条独立路径
- 已坐实故障是 **NPU RX（954 hostadpt 回注环）** 未跑通；WED TX（953）与 NPU RX（954）是两条独立路径。
- 默认开 `wed_enable` **既不修复 RX 断连，也不改善 RX 计数**；在 RX 缺陷未修前，无线整体仍不可用。
- 模块参数只在 probe 阶段读取一次，不支持在线热切换；默认带开后若 TX 后端行为异常，排障面更大。

### 9.4 处置口径（2026-11-29 决策更新）
- **决策：WED 分支默认把 AN7581 纳入 `wed_enable=Y`**——mt76 Makefile 的 `MODPARAMS.mt7915e:=wed_enable=Y` 条件加入 `CONFIG_TARGET_airoha_an7581`，实验线上机试开 TX WED 硬件卸载。主线 `master` 不纳入该条件，保持原生 mac80211 路径。
- 风险仍成立（见 9.2/9.3）：953 TX 后端未做过下行转发 / 吞吐实证，attach 成功不等于卸载报文正确；默认开不修复 NPU RX 断连。上机后若 TX 转发异常，按第 5 节写 `wed_enable=N` 持久化回退到原生路径。
- 再评估条件：953 TX 后端上机验证通过、且上游出现成熟的 mt7915 / 7916 WED 实现后，再决定是否长期保留默认开。

### 9.5 非卸载类问题修复记录（两线已落地，与无线 NPU RX 无关）
- **NPU 状态页 Cores**：rpcd 脚本改为优先读驱动导出的 `num_cores` sysfs 属性，WDT 中断计数仅作回退（此前中断计数口径不准）。
- **NPU 状态页 Firmware Unknown**：DTS 缺 `firmware-name` 时，兜底遍历 `/lib/firmware/airoha/`，先取 MT7916 专用 rv32 镜像再取通用镜像；固件无 TLB 版本串时展示文件名，不再停在 Unknown。
- **ttyd 网页终端启动即退**：feed 仍为 ttyd 1.7.7-r1、未合并 tsl0922/ttyd#1589；libwebsockets 5.1 foreign libuv 模式下 `lws_service(ctx,0)` 不再驱动事件循环。已在 `package/utils/ttyd/` 放覆盖包，200 补丁按 #1589 改为 `uv_run(server->loop, UV_RUN_DEFAULT)`，复用本机已编 libuv，不降级 lws。
- 上述改动已分别提交到 `master` 与 `feat/wed-npu-offload-6.18` 两线；无线 NPU RX 卸载（954 / 121 自研环）仍按第 8 节交接指引等待上游 / ABI 依据，不在本轮修复范围。
