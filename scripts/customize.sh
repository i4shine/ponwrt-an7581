#!/usr/bin/env bash
set -euo pipefail

# PonWrt-ZN504 Custom Package & Architecture Integration Script
# Integrates:
# - QWRT Recommended: Airoha PPE / EIP-93, CPUFreq, RAMFree, Diskman, TTYD, FileTransfer
# - QWRT Optional: Samba4, GecoosAC, WOL Ultra
# - Kahen Essence: Temperature RPC (/sbin/tempinfo), Footstrap Theme, Clean Feeds
# - LeoooChen Essence: Line-rate PPPoE / XG-PON offload & High Throughput Buffers
# - Sing-Box & Honk: Dual-engine transparent proxy architecture

echo "=== [PonWrt-ZN504] Preparing build dependencies and custom packages ==="

# 1. 确保 luci-app-airoha-npu (NPU/PPE SoC 状态监控) 处于可用状态
if [ ! -d "./package/luci-app-airoha-npu" ]; then
    echo "--> Cloning luci-app-airoha-npu..."
    git clone --depth 1 https://github.com/rchen14b/luci-app-airoha-npu.git ./package/luci-app-airoha-npu
else
    echo "[OK] luci-app-airoha-npu is present"
fi

# 2. 清理历史遗留 Momo 组件（全面切换至裸核 Sing-Box 与 Honk eBPF 双核方案）
rm -rf ./package/luci-app-momo 2>/dev/null || true
echo "[OK] Momo package removed, Sing-Box & Honk ready"

# 3. 集成 Kahen 精华：luci-theme-footstrap (轻量响应式主题)
if [ ! -d "./package/luci-theme-footstrap" ]; then
    echo "--> Importing luci-theme-footstrap..."
    tmp_theme="$(mktemp -d)"
    git clone --depth 1 https://github.com/VizzleTF/luci-theme-footstrap.git "$tmp_theme/footstrap"
    if [ -d "$tmp_theme/footstrap/luci-theme-footstrap" ]; then
        cp -a "$tmp_theme/footstrap/luci-theme-footstrap" ./package/luci-theme-footstrap
    elif [ -f "$tmp_theme/footstrap/Makefile" ]; then
        cp -a "$tmp_theme/footstrap" ./package/luci-theme-footstrap
    fi
    rm -rf "$tmp_theme"
fi

# 4. 集成 Kahen 精华：自动连接 autocore 温度检测至 LuCI 状态界面
if [ -f "./scripts/integrate-temperature.py" ]; then
    echo "--> Running temperature integration..."
    python3 ./scripts/integrate-temperature.py . || true
fi

# 5. 集成 NNdroid 关键优化：EN7572 激光冷启动防抖 & LOID 补零方向与原始报文字节展示
TOP_DIR="$(pwd)"
if [ -d "./feeds/pon_drivers" ] && [ -f "$TOP_DIR/patches/01-pon-drivers-epon-laser-recovery.patch" ]; then
    echo "--> Applying EN7572 burst laser latch recovery patch to pon_drivers..."
    (cd feeds/pon_drivers && git apply --check "$TOP_DIR/patches/01-pon-drivers-epon-laser-recovery.patch" 2>/dev/null && git apply "$TOP_DIR/patches/01-pon-drivers-epon-laser-recovery.patch") || true
    ./scripts/feeds install -p pon_drivers -f || true
fi

if [ -d "./feeds/pon_userspace" ] && [ -f "$TOP_DIR/patches/02-pon-userspace-loid-padding-wire-view.patch" ]; then
    echo "--> Applying LOID padding & wire byte preview patch to pon_userspace..."
    (cd feeds/pon_userspace && git apply --check "$TOP_DIR/patches/02-pon-userspace-loid-padding-wire-view.patch" 2>/dev/null && git apply "$TOP_DIR/patches/02-pon-userspace-loid-padding-wire-view.patch") || true
    ./scripts/feeds install -p pon_userspace -f || true
fi

if [ -d "./feeds/pon_userspace" ] && [ -f "$TOP_DIR/patches/03-pon-userspace-iptv-bridge-mac-fix.patch" ]; then
    echo "--> Applying IPTV bridge MAC flipping root-fix patch to pon_userspace..."
    (cd feeds/pon_userspace && git apply --check "$TOP_DIR/patches/03-pon-userspace-iptv-bridge-mac-fix.patch" 2>/dev/null && git apply "$TOP_DIR/patches/03-pon-userspace-iptv-bridge-mac-fix.patch") || true
    ./scripts/feeds install -p pon_userspace -f || true
fi

# 6. 升级 sing-box 核心至 1.15.0-alpha.13（支持 endpoints[].on_demand 等 1.15+ 新版配置语法）
# OpenWrt APK v3 禁止 PKG_VERSION 包含 '-'，因此包版本使用 1.15.0_alpha13，源码与二进制版本号保留 1.15.0-alpha.13
SING_BOX_MK="./feeds/packages/net/sing-box/Makefile"
if [ -f "$SING_BOX_MK" ] && ! grep -q "PKG_UPSTREAM_VERSION:=1.15.0-alpha.13" "$SING_BOX_MK"; then
    echo "--> Updating sing-box to 1.15.0-alpha.13..."
    python3 - "$SING_BOX_MK" <<'PYEOF'
import re, sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    src = f.read()

target_pkg_ver = "1.15.0_alpha13"
target_upstream = "1.15.0-alpha.13"
target_hash = "29047987ed69ba790f2ae4eec62abf41bd1619d093af071f505b4ba081e06b44"

src, n1 = re.subn(
    r"^PKG_VERSION:=.*$",
    f"PKG_VERSION:={target_pkg_ver}\nPKG_UPSTREAM_VERSION:={target_upstream}",
    src, count=1, flags=re.M,
)
src, n2 = re.subn(r"^PKG_RELEASE:=.*$", "PKG_RELEASE:=1", src, count=1, flags=re.M)
src, n3 = re.subn(
    r"^PKG_SOURCE:=.*$",
    "PKG_SOURCE:=$(PKG_NAME)-$(PKG_UPSTREAM_VERSION).tar.gz",
    src, count=1, flags=re.M,
)
src, n4 = re.subn(
    r"^PKG_SOURCE_URL:=.*$",
    "PKG_SOURCE_URL:=https://codeload.github.com/SagerNet/sing-box/tar.gz/v$(PKG_UPSTREAM_VERSION)?",
    src, count=1, flags=re.M,
)
src, n5 = re.subn(
    r"^PKG_HASH:=.*$",
    f"PKG_HASH:={target_hash}\nPKG_BUILD_DIR:=$(BUILD_DIR)/$(if $(BUILD_VARIANT),$(PKG_NAME)-$(BUILD_VARIANT)/)$(PKG_NAME)-$(PKG_UPSTREAM_VERSION)",
    src, count=1, flags=re.M,
)
src = src.replace("constant.Version=$(PKG_VERSION)", "constant.Version=$(PKG_UPSTREAM_VERSION)")

assert all(n == 1 for n in (n1, n2, n3, n4, n5)), f"Unexpected sing-box Makefile layout: {(n1, n2, n3, n4, n5)}"
with open(path, "w", encoding="utf-8") as f:
    f.write(src)
PYEOF
    rm -f ./tmp/.packageinfo ./tmp/.config-package.in 2>/dev/null || true
fi

# 7. 规避 Airoha 架构下非必要 feed 循环依赖 (如无用的 squeezelite 音频)
if [ -L "./package/feeds/packages/squeezelite" ]; then
    rm -f "./package/feeds/packages/squeezelite"
fi

# 8. 集成 pon_userspace 相关补丁
#    feed 侧补丁放在 patches/feeds/ 下，按目录对应贴回去。
#    注意：bluez-alsa 只在第三方仓库 bluealsa4openwrt 里有源码，本仓库不引入，
#          因此 luci-app-blueaudio 也不参与编译；蓝牙侧只保留 luci-app-btsp，
#          其依赖 ser2net + bluez-daemon 均来自标准 feeds。
if [ -d "./feeds/pon_userspace" ]; then
    for p in "$TOP_DIR"/patches/feeds/pon_userspace/*.patch; do
        [ -f "$p" ] || continue
        echo "--> Applying $(basename "$p") to pon_userspace..."
        ( cd feeds/pon_userspace && git apply --check "$p" 2>/dev/null && git apply "$p" ) \
            || echo "[WARN] $(basename "$p") 未应用（可能已应用或上下文不匹配）"
    done
    ./scripts/feeds install -p pon_userspace -f || true
fi

# 8.1 标准 feed（packages / luci）上的本地补丁：OAF ↔ 硬件卸载互斥控制
#     补丁目录与 feed 包目录一一对应。补丁失配必须硬失败，不能静默跳过、
#     否则会编出不带让路逻辑的旧包（增量 #92 实证：补丁未落地但 job 仍 success）。
apply_feed_patch() {
    local feed_dir="$1" patch_dir="$2"
    if [ ! -d "$feed_dir" ]; then
        echo "::error::feed 目录不存在，补丁中止：$feed_dir"
        exit 1
    fi
    if [ ! -d "$patch_dir" ]; then
        echo "::error::补丁目录不存在：$patch_dir"
        exit 1
    fi
    # feed 包是外层 feed git 仓的二级子目录（packages/net/<pkg>、luci/applications/<pkg>）。
    # git apply 把补丁路径相对仓根解析：若在子目录里执行，仓根下不存在的目标会被
    # "Skipped patch" 且退出码仍为 0（run #93 实证：静默跳过、文件不落盘）。
    # 因此切到 feed 仓根执行，并用 --directory 显式指到包子目录。
    local feed_root rel_dir p
    feed_root=$(dirname "$(dirname "$feed_dir")")
    rel_dir=${feed_dir#"$feed_root/"}
    for p in "$patch_dir"/*.patch; do
        [ -f "$p" ] || continue
        echo "--> Applying $(basename "$p") to ${feed_dir##*/}..."
        ( cd "$feed_root" && git apply --check --directory="$rel_dir" "$p" && git apply --directory="$rel_dir" "$p" ) \
            || { echo "::error::补丁未应用（上下文失配 / 已应用 / 路径错误）：$(basename "$p")"; exit 1; }
    done
}

# 标准 feed 源码树保留仓内分组子目录：packages 按 net/ 分组，luci 按 applications/ 分组。
apply_feed_patch "./feeds/packages/net/open-app-filter" "$TOP_DIR/patches/feeds/packages/open-app-filter"
apply_feed_patch "./feeds/luci/applications/luci-app-appfilter" "$TOP_DIR/patches/feeds/luci/luci-app-appfilter"

# 硬校验：补丁关键标记必须真实落地到 feed 源码树，缺失直接失败，不把旧包带进产物。
OAF_PKG="./feeds/packages/net/open-app-filter"
[ -f "$OAF_PKG/files/oaf-offload" ] || { echo "::error::$OAF_PKG/files/oaf-offload 未随补丁落地"; exit 1; }
[ -f "$OAF_PKG/files/appfilter.init" ] || { echo "::error::$OAF_PKG/files/appfilter.init 未随补丁落地"; exit 1; }
[ -f "$OAF_PKG/files/appfilter.config" ] || { echo "::error::$OAF_PKG/files/appfilter.config 未随补丁落地"; exit 1; }
grep -q './files/oaf-offload' "$OAF_PKG/Makefile" || { echo "::error::appfilter Makefile 未引用 ./files/oaf-offload"; exit 1; }
grep -q './files/appfilter.init' "$OAF_PKG/Makefile" || { echo "::error::appfilter Makefile 未引用 ./files/appfilter.init"; exit 1; }
grep -q './files/appfilter.config' "$OAF_PKG/Makefile" || { echo "::error::appfilter Makefile 未引用 ./files/appfilter.config"; exit 1; }

OAF_LUCI="./feeds/luci/applications/luci-app-appfilter"
grep -q 'oaf_offload' "$OAF_LUCI/luasrc/controller/appfilter.lua" || { echo "::error::luci 控制器未含 oaf_offload leaf"; exit 1; }
grep -q 'visit_obj and visit_obj.dev_list' "$OAF_LUCI/luasrc/controller/appfilter.lua" || { echo "::error::luci 控制器未含 visit_list 空值兜底"; exit 1; }
grep -q 'appfilter", "class_list"' "$OAF_LUCI/luasrc/controller/appfilter.lua" || { echo "::error::luci 控制器未改调本机 class_list 后端"; exit 1; }
grep -q 'oaf-offload restore' "$OAF_LUCI/luasrc/controller/appfilter.lua" || { echo "::error::luci 控制器未含 enable=0 自动 restore 联动"; exit 1; }
# 只拦真正的 ubus 私有旁路（旧世代 ubus 对象名是 appfilter）；"fwx" 作为世代标识是正常用法
{ grep -qF 'ubus call fwx' "$OAF_LUCI/luasrc/controller/appfilter.lua" \
  || grep -qF '"fwx", "common"' "$OAF_LUCI/luasrc/controller/appfilter.lua" \
  || grep -qF "'fwx', 'common'" "$OAF_LUCI/luasrc/controller/appfilter.lua"; } \
    && { echo "::error::luci 控制器仍残留 fwx 私有旁路调用"; exit 1; }
grep -q 'getOffloadStatus' "$OAF_LUCI/luasrc/view/admin_network/advance.htm" || { echo "::error::luci 视图未含让路控件"; exit 1; }
grep -q 'msgid "saved original"' "$OAF_LUCI/po/zh_Hans/appfilter.po" || { echo "::error::luci po 未含让路中文条目"; exit 1; }
grep -q 'oaf_switch_hint' "$OAF_LUCI/luasrc/controller/appfilter.lua" || { echo "::error::luci 控制器未含世代切换 leaf"; exit 1; }
grep -q 'oafSwitchCmd' "$OAF_LUCI/luasrc/view/admin_network/advance.htm" || { echo "::error::luci 视图未含世代切换区块"; exit 1; }
grep -q 'msgid "Generation Switch"' "$OAF_LUCI/po/zh_Hans/appfilter.po" || { echo "::error::luci po 未含世代切换中文条目"; exit 1; }

# 8.1.1 两代共用的整机切换工具 /usr/bin/oaf-switch
#       旧套也带一份，内容与新套（scripts/oaf-variants.sh 装进 appfilter-fwx）完全一致：
#       切到哪一套都还能用同一条命令切回来。apk 的 prerm / rmmod / firewall 还原
#       全靠它串起来，具体顺序见脚本头部注释。
OAF_SWITCH_SRC="$TOP_DIR/patches/oaf-variants/oaf-switch"
[ -f "$OAF_SWITCH_SRC" ] || { echo "::error::缺少 $OAF_SWITCH_SRC"; exit 1; }
cp -f "$OAF_SWITCH_SRC" "$OAF_PKG/files/oaf-switch"
chmod +x "$OAF_PKG/files/oaf-switch"
python3 - "$OAF_PKG/Makefile" <<'PYEOF'
import sys, io
p = sys.argv[1]
s = io.open(p, encoding="utf-8", newline="").read().replace("\r\n", "\n")
anchor = "\t$(INSTALL_BIN) ./files/appfilter.init $(1)/etc/init.d/appfilter\n"
assert anchor in s, "open-app-filter Makefile 里找不到 appfilter.init 安装行"
if "./files/oaf-switch" not in s:
    s = s.replace(anchor, anchor + "\t$(INSTALL_BIN) ./files/oaf-switch $(1)/usr/bin/\n", 1)
    io.open(p, "w", encoding="utf-8", newline="\n").write(s)
    print("    + 已在 open-app-filter install 段加入 oaf-switch")
else:
    print("    = oaf-switch 已存在，跳过")
PYEOF
grep -q './files/oaf-switch' "$OAF_PKG/Makefile" || { echo "::error::appfilter Makefile 未引用 oaf-switch"; exit 1; }
echo ">>> oaf-switch 已随旧套 appfilter 发布（与新套同一份）"

echo ">>> OAF 让路补丁校验通过：脚本 / init 挂钩 / 控制器 leaf / 视图控件 / 中文条目均已落地"

# 8.1.2 派生新世代两包：appfilter-fwx / kmod-oaf-fwx
#       必须在 8.2 之前执行：脚本会把 feeds/oaf 钉到固定 commit，8.2 的补丁要打在
#       钉住后的干净树上；反过来先打补丁再 checkout 会把补丁冲掉。
#       包流里不一定有 feeds/oaf，脚本会退回临时克隆（CI 有网络）。
[ -f "$TOP_DIR/scripts/oaf-variants.sh" ] || { echo "::error::缺少 scripts/oaf-variants.sh"; exit 1; }
echo "--> 派生新世代包 appfilter-fwx / kmod-oaf-fwx"
( cd "$TOP_DIR" && PYTHON=python3 bash scripts/oaf-variants.sh ) \
    || { echo "::error::oaf-variants.sh 派生失败"; exit 1; }
[ -d "$TOP_DIR/package/appfilter-fwx" ] || { echo "::error::派生后缺少 package/appfilter-fwx"; exit 1; }
[ -d "$TOP_DIR/package/kmod-oaf-fwx" ] || { echo "::error::派生后缺少 package/kmod-oaf-fwx"; exit 1; }
grep -q 'PKG_NAME:=appfilter-fwx' "$TOP_DIR/package/appfilter-fwx/Makefile" \
    || { echo "::error::appfilter-fwx 包名未改写"; exit 1; }
# kmod 包名由 KernelPackage 名决定（kmod-<name>），源码 PKG_NAME 是 oaf-fwx
grep -q 'KernelPackage/oaf-fwx' "$TOP_DIR/package/kmod-oaf-fwx/Makefile" \
    || { echo "::error::kmod-oaf-fwx 未改写成 KernelPackage/oaf-fwx"; exit 1; }
echo ">>> 新世代派生完成：package/appfilter-fwx、package/kmod-oaf-fwx"

# 8.2 destan19 上游（fwx 世代）luci-app-oaf：卸载守卫（可逆关闭硬件卸载）
#     上游只有单向 disable_hnat（hnat.sh 直接改写 firewall 并 commit，原值丢失），
#     本补丁加「保存原值 / 停止时恢复」与手动开关，后端由 appfilter-fwx 包里的
#     /usr/bin/oaf-offload-fwx 承担（见 scripts/oaf-variants.sh）。
#     oaf feed 的包目录只有一层（feeds/oaf/luci-app-oaf），与 packages/luci 的
#     两级分组不同，所以单独处理：切到 feed 仓根，用 --directory 指到包目录。
OAF_FEED="./feeds/oaf"
if [ -d "$OAF_FEED/luci-app-oaf/.git" ] || [ -d "$OAF_FEED/.git" ]; then
    for p in "$TOP_DIR"/patches/feeds/oaf/luci-app-oaf/*.patch; do
        [ -f "$p" ] || continue
        echo "--> Applying $(basename "$p") to oaf/luci-app-oaf..."
        ( cd "$OAF_FEED" && git apply --check --directory=luci-app-oaf "$p" && git apply --directory=luci-app-oaf "$p" ) \
            || { echo "::error::oaf feed 补丁未应用：$(basename "$p")"; exit 1; }
    done
    ./scripts/feeds install -p oaf -f || true
    grep -q 'auto_restore_offload' "$OAF_FEED/luci-app-oaf/luasrc/controller/oaf_advanced.lua" \
        || { echo "::error::luci-app-oaf 未含卸载守卫 leaf"; exit 1; }
    grep -q 'auto-restore-offload' "$OAF_FEED/luci-app-oaf/luasrc/view/oaf/advanced.htm" \
        || { echo "::error::luci-app-oaf 视图未含恢复开关"; exit 1; }
    grep -q 'get_switch_hint' "$OAF_FEED/luci-app-oaf/luasrc/controller/oaf_advanced.lua" \
        || { echo "::error::luci-app-oaf 未含世代切换 leaf"; exit 1; }
    grep -q 'switch-cmd' "$OAF_FEED/luci-app-oaf/luasrc/view/oaf/advanced.htm" \
        || { echo "::error::luci-app-oaf 视图未含世代切换区块"; exit 1; }
    grep -q 'msgid "Generation Switch"' "$OAF_FEED/luci-app-oaf/po/zh_Hans/oaf.po" \
        || { echo "::error::luci-app-oaf po 未含世代切换中文条目"; exit 1; }
    echo ">>> luci-app-oaf 卸载守卫补丁校验通过"
else
    # 未引入 oaf feed 的工作流（如 legacy 包流）不编 luci-app-oaf，跳过属正常
    echo "[WARN] feeds/oaf 不存在，跳过 luci-app-oaf 卸载守卫补丁"
fi

./scripts/feeds install -p packages -f || true
./scripts/feeds install -p luci -f || true

if [ -d "./feeds/pon_drivers" ] && [ -f "$TOP_DIR/patches/feeds/pon_drivers/rtl8723bu/Makefile" ]; then
    echo "--> Integrating rtl8723bu package into pon_drivers feed..."
    mkdir -p ./feeds/pon_drivers/rtl8723bu
    cp -a "$TOP_DIR/patches/feeds/pon_drivers/rtl8723bu/." ./feeds/pon_drivers/rtl8723bu/
    ./scripts/feeds install -p pon_drivers -f || true
fi

echo "=== [PonWrt-ZN504] Build preparation complete ==="
