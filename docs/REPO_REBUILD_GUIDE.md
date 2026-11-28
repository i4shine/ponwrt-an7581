# 仓库重建存档说明（给 AI / 维护者）

> 用途：当本 fork 的改动被上游覆盖、误删，或历史被冲掉后，**结合本文档 + 与维护者人工交流**，从上游基线把仓库重建出来。
> 阅读顺序：第 1 节身份与远程 → 第 2 节必须保持的构建口径 → 第 3 节目录地图 → 第 5 节重建步骤 → 第 6 节外部依赖 → 第 7 节待人工确认项。
> 互补文档：[`FORK_CHANGES.md`](./FORK_CHANGES.md) 记录「每条 fork 差异解决什么问题」；本文档记录「仓库怎么搭起来、改动在哪、怎么恢复」。两者一起读。
> 口径优先级：**本文档与实际仓库不一致时，以仓库现状 + 维护者人工交流为准。**

---

## 1. 仓库身份与远程

| 项 | 值 |
| --- | --- |
| 本 fork | `github.com/ufo1cn/ponwrt-ZN504-HG5585F` |
| 上游 | `github.com/wuziwei/ponwrt-ZN504-HG5585F`（再上游源 `pbs05/ponwrt`） |
| 包仓库（独立） | `github.com/ufo1cn/ponwrt-apk-repo`；索引分支 `repo`（主线）、`repo-wed`（WED 实验线） |
| 分支 | `master`（主线固件，索引分支 `repo`）；`feat/wed-npu-offload-6.18`（WED/NPU 硬件卸载实验线，索引分支 `repo-wed`，增量清单见 4.3） |
| 目标平台 | Airoha AN7581（en7581），内核 6.18，架构 `aarch64_cortex-a53` |
| 主线机型（五台） | fiberhome_hg5585f-ct、fiberhome_hg5585f-ct-usb-sfp、nokia_xg-040g-md-ubi、znxt_zn504xg-d、fiberhome_hg5382a（口径见 `configs/devices/`） |
| WED 机型（两台） | fiberhome_hg5585f-ct、fiberhome_hg5585f-ct-usb-sfp；WED/NPU 补丁与 dtsi 只覆盖这两台，其余三台不编 |

> 远程认证、secrets、变量不在本文档记录明文；重建后在 GitHub 仓库 Settings 里按第 6 节重配。

## 2. 必须保持的构建口径

### 2.1 两阶段构建（不要推翻）

- **固件流** `.github/workflows/fw-build.yml`：统一内核 + 全部 kmod + kmod apk + 各机型 `.itb`。带内核树依赖的包只能在这里编。
- **包流** `build-packages-incremental.yml` / `build-packages-legacy.yml` / `build-packages-extra.yml`：只编用户态 apk，**不碰内核树**；kmod 依赖的包不能进这三条流。
- **发布流** `fw-publish.yml`（固件入 apk-repo 的 GitHub Release + 写 `meta/fw/<device>.json` 索引）、`pkg-publish.yml`（apk 归仓 + 重建签名索引）。
- **统一入口** `fw-all.yml`：一次派发分支线（mainline / wed）与机型列表，再分别调 `fw-build.yml`。

### 2.2 统一内核魔数（首要约束）

- 所有机型共用**一份**内核配置基底：`configs/an7581.config` + `configs/release.config` + `target/linux/airoha/an7581/config-6.18`。**禁止按机型分叉内核 `.config`**，否则 vermagic 不一致，kmod 无法跨机型复用。
- 所有 kmod 在固件流统一编出（`=m` 进 apk 仓），多机型编出的 `vmlinux` 与 vermagic / 内核指纹一致；机型能力只决定「装不装进 rootfs」，不决定「编不编进内核」。
- **公共必装 kmod** 在基底 `release.config` 写 `=y`（进每台镜像）；**外设/可选 kmod** 写 `=m`，由机型 `DEVICE_PREINSTALL` 决定是否进镜像。

### 2.3 机型 — 能力 — 预装口径

- 唯一事实来源：`configs/devices/<board>.config`，字段 `DEVICE_BOARD` / `DEVICE_CAPS`（`usb wifi bt`，空=只装公共部件）/ `DEVICE_PREINSTALL`（预装进该机型 rootfs 的包清单）。
- 能力片段：`configs/features/<cap>.config`；仓库专用 kmod 清单：`configs/features/kmod-repo.config`（`=m`，只出 apk 不进镜像）。
- 预装清单在镜像装配阶段写进对应 Device 的 `DEVICE_PACKAGES`；**不靠全局 `.config` 的 `=y`** 把包塞进每台镜像。
- 配置合并顺序：`./scripts/kconfig.pl + configs/an7581.config configs/release.config > .config`（`+` 合并时 release.config 覆盖 an7581.config）；能力片段 / kmod-repo 片段在 `make defconfig` 之前写入；defconfig 之后只做机型锁定，不再 defconfig。

## 3. 目录地图（fork 专属 overlay vs 上游基线）

### 3.1 fork overlay（上游不触碰，重建时原样放回）

- 配置：`configs/pon-*.txt`、`configs/pon-packages/**`、`configs/pon-extra/**`、`configs/devices/**`、`configs/features/**`
- 运行时文件：`files/**`（sysctl、hotplug、rc.local、uci-defaults、自带脚本与二进制）
- 用户态包 `package/pon-userspace/`：`bluez-alsa`、`camlive`、`camwatch`、`gensio`、`go2rtc`、`luci-app-audiorec`、`luci-app-blueaudio`、`luci-app-btsp`、`luci-app-camlive`、`luci-app-go2rtc`、`luci-app-ser2net`、`ser2net`、`tempinfo`、`triggerhappy`
- 其他 fork 包：`package/honk`、`package/luci-app-honk`、`package/luci-app-iptvscan`、`package/luci-app-lucky`、`package/lucky`、`package/luci-app-ponwrt-update`、`package/luci-lib-daeuniverse`
- 脚本：`scripts/kmod-closure.py`、`scripts/kmod-demand.py`、`scripts/pkg-name-map.sh`（`scripts/customize.sh` 为对上游脚本的改动，见 3.3）
- 工作流：`.github/workflows/fw-all.yml`、`fw-build.yml`、`fw-publish.yml`、`pkg-publish.yml`、`build-packages-incremental.yml`、`build-packages-legacy.yml`、`build-packages-extra.yml`、`notify.yml`
- 文档：`docs/**`
- 补丁：`patches/feeds/pon_drivers/**`、`patches/feeds/pon_userspace/**`

### 3.2 上游基线（从上游仓库恢复，不在此层手改）

- `target/linux/airoha/**`（除 fork 自有补丁外）、`package/` 下上游自有包、`feeds/**`、`scripts/` 下上游原有脚本。

### 3.3 fork 直接改过的上游文件（冲突高发区，建议外置成 `patches/fork/`）

重建时需对照 `FORK_CHANGES.md` 逐条恢复：

```
README.md  README_en.md  README_zh.md
configs/an7581.config            configs/release.config
files/etc/hotplug.d/net/98-pppoe-rps
files/etc/rc.local
files/etc/sysupgrade.conf
files/etc/uci-defaults/99-custom-settings
package/honk/Makefile
package/honk/files/honk.init
package/luci-app-airoha-npu/root/usr/libexec/rpcd/luci.airoha_npu
scripts/customize.sh
target/linux/airoha/an7581/config-6.18
target/linux/airoha/image/an7581.mk
```

## 4. 关键配置与决策记录

### 4.1 已内置进镜像的公共 kmod（基底 `release.config` `=y`）

本次核对并内置的 4 个防火墙/桥/队列公共 kmod（缺它们会出现「客户端能拿 IP，但 ping 不通网关、打不开管理页」）：

| kmod | 对应 `.ko` | 状态 |
| --- | --- | --- |
| `kmod-nft-bridge` | `nft_meta_bridge.ko`、`nft_reject_bridge.ko` | 基底 `=y` |
| `kmod-nft-socket` | `nft_socket.ko` | 基底 `=y` |
| `kmod-nf-socket` | `nf_socket_ipv4.ko`、`nf_socket_ipv6.ko` | 基底 `=y`（此前缺失） |
| `kmod-nft-queue` | `nft_queue.ko` | 基底 `=y` |

同链路已内置的还有：`kmod-nf-conntrack-bridge`、`kmod-nft-offload`、`kmod-nft-tproxy`、`kmod-tun`、`kmod-veth`、`kmod-wireguard`、`kmod-tcp-bbr`、内置无线 `kmod-mt7915e` / `kmod-mt7916-firmware` / `kmod-cfg80211` / `kmod-mac80211` / `wpad-openssl` 等。

> 已排除项（上游镜像同样未装，不要误补）：`kmod-br-netfilter`（`br_netfilter.ko`）、`kmod-nf-log6`。

### 4.2 其余主要 fork 决策（细节见 FORK_CHANGES.md）

- **全锥 NAT（fullcone2）**：内核 hack `target/linux/generic/hack-6.18/982~985` + 用户态 `libnftnl` / `nftables` / `firewall4` 补丁；默认不启用，需 `uci set firewall.@defaults[0].fullcone='1'`。
- **honk 透明代理**：只出 apk 不预装；DEPENDS 里 `bpftool` / `tar` 必须是条件依赖，写成硬依赖会让符号被 kconfig 清掉、包双双消失。
- **zram**：`kmod-zram` + `zram-swap` 预装全部机型，配 256MB、zstd、`vm.swappiness=20`。
- **运行时调优**：`files/etc/sysctl.d/*`、hotplug RPS、`rc.local` 硬中断分核 / governor 锁 performance 等；上游 `rc.local` 里强插 `fe80::1` 走 br-lan 那段已删（污染多机型拓扑）。
- **包流剥离内核构建**：三条包流 Configure 后删掉全部 `CONFIG_PACKAGE_kmod-*` 选择；预检拒绝 `$(LINUX_DIR)` / `KERNEL_MAKE` / `vmlinux` 形态的包；相关实现见 `scripts/kmod-closure.py`、`scripts/kmod-demand.py`、`scripts/pkg-name-map.sh`。
- **WED/NPU 卸载**：不在 master，单独在 `feat/wed-npu-offload-6.18`；专属增量（内核补丁、mt76 补丁、NPU dtsi、内核开关、机型/工作流归属）见 4.3；该线固件只读 `repo-wed` 索引。

### 4.3 WED/NPU 专属增量（只在 `feat/wed-npu-offload-6.18`，master 无；重建 WED 必须恢复）

**内核补丁** `target/linux/airoha/patches-6.18/`：

- `952-net-mediatek-wed-allow-airoha-ops-only.patch`
- `953-net-airoha-add-an7581-wed-v1-tx-offload.patch`
- `954-net-airoha-npu-mt7916-rx-and-hostadpt.patch`

**mt76 无线驱动** `package/kernel/mt76/`：

- `patches/120-mt76-npu-connac2-compat.patch`
- `patches/121-mt7915-add-airoha-npu-rx-and-dual-pcie-wed.patch`
- `Makefile`：在 `CONFIG_TARGET_airoha` 分支下追加 `CONFIG_MT7915_NPU=y`、`CONFIG_MT76_NPU=y`（同时进 `PKG_MAKE_FLAGS` 与 `NOSTDINC_FLAGS`）

**设备树** `target/linux/airoha/dts/`：

- 新增 `an7581-npu-mt7916.dtsi`（MT7916 NPU RX / 双 PCIe WED 节点）
- `an7581-fiberhome-hg5585f-common.dtsi` 顶部 `#include "an7581-npu-mt7916.dtsi"`

**内核开关** `target/linux/airoha/an7581/config-6.18`（相对 master 的增量符号）：

- `CONFIG_NET_MEDIATEK_SOC_WED=y`
- `CONFIG_NET_VENDOR_MEDIATEK=y`
- `# CONFIG_NET_MEDIATEK_SOC is not set`
- `# CONFIG_NET_MEDIATEK_STAR_EMAC is not set`
- 注：`CONFIG_NET_AIROHA_NPU=y` 主线已有，**非** WED 专属，不要重复记。

**机型与工作流归属**（`.github/workflows/fw-all.yml` 的 `build-wed`）：

- 机型 `WED_ALL = ['fiberhome_hg5585f-ct', 'fiberhome_hg5585f-ct-usb-sfp']`
- `source_ref: 'feat/wed-npu-offload-6.18'`（编 WED 自己的树）
- `apk_repo_branch: 'repo-wed'`（固件索引只写 repo-wed，不进主线 repo）
- `label: 'wed'`；产物默认只留本 run artifact，不写版本索引（见 fw-build 注释）

### 4.4 非 WED 专属差异（重建 WED 时以最新 master 为准对齐，不要当成 WED 特性保留）

WED 分支是从某个历史 master 拉出的实验线，树里还混着两分支各自演进、尚未回同步的差异。重建 WED 时，下列内容**先取最新 master 的版本**，再叠加 4.3 专属增量：

- **包流归属演进**：`honk`/`luci-app-honk` 固件侧撤 `=m` 改 not set（走 extra 流）；`camwatch`/`triggerhappy`/`luci-app-audiorec`/`tempinfo`/`lucky`/`luci-app-lucky`/`appfilter`/`luci-app-appfilter` 归 incremental/extra 流；`luci-app-ponwrt-update` 改纯内置。
- **kmod 修复**：`kmod-md` → `kmod-md-mod` + 配套 `CONFIG_KERNEL_MD*` / `ASYNC_*` 内核符号；`input-core` / `input-evdev` / `input-support` 输入设备系。
- **4.1 四个公共防火墙 kmod 的 `=y`**：与主线同口径，两分支都要，不是 WED 独有。
- **包流剥离内核构建**：三条包流（incremental/legacy/extra）的门槛与预检、`scripts/kmod-closure.py` / `kmod-demand.py` / `pkg-name-map.sh`、工具缓存与 mtime 归一化等，以最新 master 为准。
- **用户态源码与文档**：`camlive.c`、`camwatch/*`、`luci-app-audiorec/Makefile`、README、`docs/FORK_CHANGES.md`，两分支对齐到最新 master。

判断口径：凡是 4.3 列表里的文件/符号才是 WED/NPU 不可替代的；其余 diff 在重建时用 master 覆盖即可。

### 4.5 签名与仓库归属

- 全仓库同一把 `APK_SIGNING_PRIVATE_KEY`；公钥指纹 `d557dca1a8b8d30b48f7e4b910908342789d389a52db3d7225c6b72840eda4ed`。
- **固件 `.itb` 进 apk-repo 的 GitHub Release**（tag `fw-<device>-r<run>-<commit>`），索引写 `meta/fw/<device>.json`；**固件不在 apk 包目录 / 包索引里**，必须跑过 `fw-publish` 才出现。
- kmod 按 `configs/pon-feature-packages.txt` 归类到 `common/usb/wifi/bt`。

## 5. 重建步骤（从上游基线）

1. 拉取上游 `wuziwei/ponwrt-ZN504-HG5585F` 对应基线（tag / commit 与维护者确认，见第 7 节），建 `master`。
2. 按 3.1 把 fork overlay 目录从备份 / 旧 fork 原样放回。
3. 按 3.3 与 `FORK_CHANGES.md` 逐条恢复对上游文件的改动；新改动尽量写成 `patches/fork/NNN-*.patch`，由 `scripts/customize.sh`（或 fw-build 前置步骤）编译前 `patch -p1` 应用，上游原文件保持干净。
4. 核对配置口径：基底 `release.config` 的公共 `=y` kmod；`configs/devices/<board>.config` 的 `DEVICE_CAPS` / `DEVICE_PREINSTALL` 与能力表一致；`kmod-repo.config` 只列 `=m` 可选 kmod。
5. 在 GitHub 仓库 Settings 配好第 6 节的 secrets / variables。
6. 跑 `fw-all` 验证：
   - 各机型内核指纹 / vermagic 一致；
   - 4.1 的公共 kmod `.ko` 出现在各机型 rootfs（不只在 apk 仓）；
   - 机型预装清单与 `DEVICE_CAPS` 一致（工作流断言通过）；
   - 包流产物依赖闭包完整，无内核树依赖混进用户态包流。
7. **WED 分支单独重建**（顺序不要反）：
   1. 从对应基线的最新 `master` 切出 `feat/wed-npu-offload-6.18`（先继承主线全部用户态、包流与配置演进）；
   2. 按 4.3 叠加 WED/NPU 专属增量：3 个内核补丁、mt76 2 个补丁与 `Makefile` 开关、NPU dtsi 及 common.dtsi 引用、`config-6.18` 的 WED/NPU 符号；
   3. 按 4.4 核对用户态/包流归属，与最新 master 对齐，不要把未同步的旧差异当成 WED 特性固化；
   4. `fw-all` 用 `targets=wed` 只编 CT / CT-USB-SFP 两台，`source_ref=feat/wed-npu-offload-6.18`、索引写 `repo-wed`；不并进主线。

## 6. 外部依赖（不在 git，重建后必须重配）

- **Secrets**：`APK_SIGNING_PRIVATE_KEY`。
- **Variables**：`APK_GITEE_BASE`（Gitee 只读镜像前缀，留空则只有 GitHub 源）等仓库变量。
- **独立仓库**：`ponwrt-apk-repo`（`repo` / `repo-wed` 分支）；本 fork 重建不影响它，但 workflow 指向要核对。
- **其他**：webhook、分支保护规则、Actions 权限与缓存。

## 7. 待人工确认 / 交流项

- 重建时上游基线选哪个 tag / commit（与维护者确认，不自行挑最新）。
- 4.1 四个刚内置的公共 kmod 是否全部保留 `=y`。
- WED/NPU 补丁集与主线的取舍、`repo-wed` 是否仍启用；WED 从哪个 master 基线切出、与主线落后多少，重建前与维护者确认。
- 本文档未覆盖、或与实际仓库有出入的点，以仓库现状 + 人工交流为准。

## 8. 重建前应先导出的备份

```sh
# 1) 按提交导出补丁
git format-patch upstream/master..master -o fork-patches/
# 2) 整体差异（含新增/删除/修改/类型变更）
git diff upstream/master..master > fork-overlay.patch
# 3) WED 分支相对 master 的专属增量（4.3 清单的实证来源）
git format-patch master..feat/wed-npu-offload-6.18 -o wed-patches/
git diff master..feat/wed-npu-offload-6.18 > wed-overlay.patch
# 4) 3.1 overlay 目录整份打包；本文档与 FORK_CHANGES.md 一并存档
# 备份存放位置：独立私有仓库 / GitHub Release，不要放在将被重建的 fork 内
```
