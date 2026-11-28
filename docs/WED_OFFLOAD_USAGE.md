# 无线 WED 卸载开启说明（WED/NPU 实验线）

> 适用分支：`feat/wed-npu-offload-6.18`（索引包仓 `repo-wed`）；适用机型：`fiberhome_hg5585f-ct`、`fiberhome_hg5585f-ct-usb-sfp`。主线 `master` 不走这套 NPU/WED 后端，本文不适用。
> 一句话结论：**无线 WED TX 卸载由 `mt7915e` 模块参数 `wed_enable` 控制；上游驱动默认关闭，固件出厂未带该参数。需要在终端里把参数写进持久化配置文件，再重载模块或重启生效。**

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
- **但 `/etc/modules.d/mt7915e` 里只有裸模块名 `mt7915e`，没有带 `wed_enable=Y`**；上游驱动 `wed_enable` 为 `static bool`，默认 `false`。
- 因此出厂状态下，无线 WED TX 大概率未由参数打开；是否已被其他路径强制启用，以上机读取第 3 节的状态为准。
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
