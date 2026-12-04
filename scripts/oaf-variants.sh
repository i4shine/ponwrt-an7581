#!/usr/bin/env bash
# ============================================================================
# OAF 两代并存：从 destan19/OpenAppFilter 派生「新世代」的两个独立包
#
#   旧世代（不动）：appfilter        + kmod-oaf        + luci-app-appfilter
#   新世代（本脚本）：appfilter-fwx  + kmod-oaf-fwx    + luci-app-oaf
#
# 为什么要两套：
#   上游在 2026 年把守护进程整体改名 fwx（ubus 对象 fwx、配置 /etc/config/fwx、
#   netlink 消息 FWX_NL_MSG_*、特征库 #format v4.0）。旧包 appfilter 钉在
#   2026-04-20 的 569f93bf（ubus 对象 appfilter、配置 /etc/config/appfilter），
#   两者用户态与内核模块必须同代配对，混装会出现「模块加载成功、daemon 起得来、
#   但收不到数据」的静默失效。
#
# 为什么不能同装：
#   两代都往 /lib/modules/6.18.60/oaf.ko 落文件、内核里的模块名、/proc 节点、
#   netlink family 也只有一个，所以同一台设备任一时刻只能跑其中一套。切换必须
#   先 `apk del` 旧套再装新套（apk 对同路径文件会报冲突，靠覆盖属于自找麻烦）。
#
# 版本矩阵与说明文案见 configs/oaf-variants.txt（供说明页/文档生成读取）。
# ============================================================================
set -euo pipefail

# 固定 commit：OAF 上游 HEAD 会漂移，构建必须可重现。
# 282ea05 = luci-app-oaf 7.0-r3 对应的上游提交（luci-i18n 版本串 26.336.32915~282ea05 可佐证）。
OAF_REPO="${OAF_REPO:-https://github.com/destan19/OpenAppFilter.git}"
OAF_COMMIT="${OAF_COMMIT:-282ea051b10a4c0ffc67037d631793b655c50b9d}"

TOP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$TOP_DIR"

SRC=""
TMPDIR_OAF=""
cleanup() { if [ -n "$TMPDIR_OAF" ]; then rm -rf "$TMPDIR_OAF"; fi; }
trap cleanup EXIT

# 优先复用 feeds/oaf（固件流会加这个 feed；包流不一定有），并把它钉到 OAF_COMMIT
if [ -d ./feeds/oaf/.git ]; then
    git -C ./feeds/oaf fetch -q --depth 1 origin "$OAF_COMMIT" 2>/dev/null || true
    if git -C ./feeds/oaf cat-file -e "${OAF_COMMIT}^{commit}" 2>/dev/null; then
        git -C ./feeds/oaf checkout -q "$OAF_COMMIT"
        SRC="./feeds/oaf"
        echo "--> [oaf] 使用 feeds/oaf @ ${OAF_COMMIT:0:7}"
    fi
fi

if [ -z "$SRC" ]; then
    echo "--> [oaf] feeds/oaf 不可用，临时克隆 ${OAF_COMMIT:0:7}"
    TMPDIR_OAF="$(mktemp -d)"
    # 强制 LF 检出：Windows 上 core.autocrlf=true 会把 .init/.sh 转成 CRLF，
    # 带 CRLF 的 init 脚本装到设备上会 shebang 失效（/etc/rc.common: not found）。
    git -c core.autocrlf=false -c core.eol=lf clone -q --filter=blob:none --no-checkout "$OAF_REPO" "$TMPDIR_OAF/oaf"
    git -C "$TMPDIR_OAF/oaf" -c core.autocrlf=false -c core.eol=lf checkout -q "$OAF_COMMIT"
    SRC="$TMPDIR_OAF/oaf"
fi

for d in open-app-filter oaf; do
    [ -d "$SRC/$d" ] || { echo "::error::上游缺少目录 $d"; exit 1; }
done

# 派生：源目录内容原样复制，只改包标识与描述，构建逻辑仍用上游的，避免自己重写 Makefile
rm -rf ./package/appfilter-fwx ./package/kmod-oaf-fwx
cp -a "$SRC/open-app-filter" ./package/appfilter-fwx
cp -a "$SRC/oaf" ./package/kmod-oaf-fwx

PY="${PYTHON:-python3}"   # CI 上是 python3；本地 Windows 验证时可以 PYTHON=python
"$PY" - "$TOP_DIR" <<'PYEOF'
import os, sys, io, shutil

top = sys.argv[1]

def read(p):
    with io.open(p, "r", encoding="utf-8", newline="") as f:
        # 统一按 LF 处理再写回：上游仓库本身是 LF，这里顺手把 Windows 检出的
        # CRLF 归一化掉，保证进 git 的 diff 只有内容差异、没有换行噪音。
        return f.read().replace("\r\n", "\n")

def write(p, s):
    with io.open(p, "w", encoding="utf-8", newline="") as f:
        f.write(s)

def sub_desc(s, open_line, body):
    """替换已有的 description 块（不新增第二个 define，避免重复定义）"""
    head = "define %s\n" % open_line
    i = s.index(head)
    j = s.index("endef", i)
    return s[:i] + head + body + s[j:]

# ---------------- 1. 用户态：appfilter -> appfilter-fwx ----------------
p = os.path.join(top, "package/appfilter-fwx/Makefile")
s = read(p)
assert "PKG_NAME:=appfilter" in s, "上游 appfilter Makefile 结构变了（PKG_NAME）"
s = s.replace("PKG_NAME:=appfilter", "PKG_NAME:=appfilter-fwx", 1)
n_pkg = s.count("Package/appfilter")
assert n_pkg >= 3, "上游 appfilter Makefile 结构变了（Package/appfilter 段）"
s = s.replace("Package/appfilter", "Package/appfilter-fwx")
assert "BuildPackage,appfilter)" in s
s = s.replace("BuildPackage,appfilter)", "BuildPackage,appfilter-fwx)")
# 内核侧依赖指向新世代的 kmod（包流会把它摘掉，因为包流不编 kmod）
s = s.replace("+kmod-oaf", "+kmod-oaf-fwx")
# init 脚本改名，避免与旧包的 /etc/init.d/appfilter 互相覆盖
s = s.replace("./files/appfilter.init", "./files/appfilter-fwx.init")
# 安装目标也改名：两套服务各叫各的，切换时不会误 stop/删对方的 init
s = s.replace("$(1)/etc/init.d/appfilter", "$(1)/etc/init.d/appfilter-fwx")

s = sub_desc(s, "Package/appfilter-fwx/description", """\tPonWrt: OAF 新世代用户态守护 oafd（上游 7.0.x，ubus 对象改名为 fwx；
\t主配置仍读写 /etc/config/appfilter，另建 /etc/config/fwx 存 global/advanced 等新段）\n
\t内核侧必须配 kmod-oaf-fwx（同 commit 编出），界面为 luci-app-oaf。
\t互斥：不能与旧世代 appfilter 同时安装 —— /usr/bin/oafd、rule_manager、hnat.sh、
\t/lib/modules/<ver>/oaf.ko、/etc/modules.d/oaf、/etc/config/appfilter 全部同一路径，
\t且争同一个内核模块。切换用 /usr/bin/oaf-switch，或先 del 旧套四件再装本包。
""")
write(p, s)

# 附带文件改名（Makefile 里引用已同步改）
old_init = os.path.join(top, "package/appfilter-fwx/files/appfilter.init")
new_init = os.path.join(top, "package/appfilter-fwx/files/appfilter-fwx.init")
if os.path.exists(old_init):
    os.replace(old_init, new_init)

# ---------------- 2. 内核模块：oaf -> oaf-fwx ----------------
p = os.path.join(top, "package/kmod-oaf-fwx/Makefile")
s = read(p)
assert "PKG_NAME:=oaf" in s, "上游 oaf Makefile 结构变了（PKG_NAME）"
s = s.replace("PKG_NAME:=oaf", "PKG_NAME:=oaf-fwx", 1)
assert "KernelPackage/oaf" in s and "KernelPackage,oaf)" in s
s = s.replace("KernelPackage/oaf", "KernelPackage/oaf-fwx")
s = s.replace("KernelPackage,oaf)", "KernelPackage,oaf-fwx)")
# 自动加载保持原样（PKG_AUTOLOAD:=oaf 不改）：
#   两代 .ko 的模块名都是 oaf，生成的 /etc/modules.d/oaf 内容也完全相同，
#   所以「自动加载声明」本身不构成冲突，改空反而少一层保障（新版 init 里
#   start_service 虽有 modprobe oaf 兜底）。真正的冲突只有文件路径归属，
#   交给 apk 的 file conflict 裁决，见下方描述文案。

s = sub_desc(s, "KernelPackage/oaf-fwx/description", """\tPonWrt: OAF 新世代内核模块 oaf.ko（netlink FWX_NL_MSG_*，特征库 #format v4.0）\n
\t必须与 appfilter-fwx 同 commit 配对（同一个 oafd 二进制，仅 ubus 对象名改为 fwx）；旧世代 appfilter 的 oafd 注册对象是 appfilter，与它不通，表现为
\t模块能加载、daemon 能起，但收不到数据。
\t互斥：与 kmod-oaf 都提供 /lib/modules/<ver>/oaf.ko 与 /etc/modules.d/oaf 这两个路径，
\tapk 会按文件归属报冲突，故同一台设备只能装一套（先 del 再 add）。
""")
write(p, s)

# ---------------- 3. 卸载守卫：/usr/bin/oaf-offload-fwx + init 钩子 ----------------
# 上游只有单向「Auto Disable Acceleration」（hnat.sh 直接改写 firewall 并 commit，
# 原值丢失）。这里补可逆的一套：启动存原值再关，停止按原值恢复。
src_offload = os.path.join(top, "patches/oaf-variants/oaf-offload-fwx")
assert os.path.exists(src_offload), "缺少 patches/oaf-variants/oaf-offload-fwx"
dst_offload = os.path.join(top, "package/appfilter-fwx/files/oaf-offload-fwx")
shutil.copyfile(src_offload, dst_offload)
os.chmod(dst_offload, 0o755)

p = os.path.join(top, "package/appfilter-fwx/Makefile")
s = read(p)
anchor = "\t$(INSTALL_BIN) ./files/hnat.sh $(1)/usr/bin/hnat.sh\n"
assert anchor in s, "appfilter-fwx Makefile install 段结构变了"
if "oaf-offload-fwx" not in s:
    s = s.replace(anchor, anchor + "\t$(INSTALL_BIN) ./files/oaf-offload-fwx $(1)/usr/bin/\n", 1)
    write(p, s)

p = os.path.join(top, "package/appfilter-fwx/files/appfilter-fwx.init")
s = read(p)

old_stop = "stop_service(){\n\tkillall -9 oafd\n\tkillall -9 rule_manager\n}"
new_stop = """stop_service(){
\t# PonWrt: 卸载守卫 —— 停止时按保存的原值恢复硬件卸载（设置页开启后生效）
\tif [ -x /usr/bin/oaf-offload-fwx ] && [ "$(uci -q get fwx.advanced.auto_restore_offload)" = "1" ]; then
\t\t/usr/bin/oaf-offload-fwx restore
\tfi
\tkillall -9 oafd
\tkillall -9 rule_manager
}"""
assert old_stop in s, "init stop_service 结构变了"
s = s.replace(old_stop, new_stop, 1)

# 模块加载：apk 卸载只删文件、不会 rmmod，切换代际后内存里可能还是上一代的 oaf.ko。
# 原来的 `lsmod | grep oaf` 判断会因此跳过 modprobe，导致「新 daemon 配旧内核模块」
# 静默收不到数据。这里改成强制按磁盘上的模块重载。
old_modprobe = """\tlsmod |grep "oaf" >/dev/null
\tif [ $? -ne 0 ];then
\t\tmodprobe oaf
\tfi
"""
new_modprobe = """\t# PonWrt: 强制按磁盘上的 oaf.ko 重载（apk 卸载不会 rmmod 已在内存的旧模块）
\tif lsmod | grep -q '^oaf '; then
\t\tmodprobe -r oaf 2>/dev/null || true
\tfi
\tif ! lsmod | grep -q '^oaf '; then
\t\tmodprobe oaf
\tfi
"""
assert old_modprobe in s, "init 里 modprobe 段结构变了"
s = s.replace(old_modprobe, new_modprobe, 1)

old_start = "\t[ -x /usr/bin/hnat.sh ] && /usr/bin/hnat.sh 1\n"
new_start = old_start + """
\t# PonWrt: 卸载守卫 —— 启动时保存 firewall 卸载原值再关掉，停止时可原样还原。
\t# auto_save_offload 默认开启；若用了上游 disable_hnat（它直接改写并 commit firewall，
\t# 原值无法还原）就跳过本段，两者互斥。
\tif [ -x /usr/bin/oaf-offload-fwx ] \\
\t\t&& [ "$(uci -q get fwx.advanced.auto_save_offload)" != "0" ] \\
\t\t&& [ "$(uci -q get fwx.advanced.disable_hnat)" != "1" ]; then
\t\t/usr/bin/oaf-offload-fwx on
\tfi
"""
assert old_start in s, "init start_service 里 hnat.sh 那行结构变了"
s = s.replace(old_start, new_start, 1)
write(p, s)

print("[oaf-variants] 卸载守卫 oaf-offload-fwx 已装入 appfilter-fwx（含 init 钩子）")

# ---------------- 4. 整机切换工具 /usr/bin/oaf-switch ----------------
# 两代互斥，切换要「停服务→还原 firewall→卸载→rmmod→清配置→装另一套」，
# 漏一步就是静默失效。脚本自带 re-exec（卸载会删掉它自己，先复制到 /tmp 再跑完）。
src_switch = os.path.join(top, "patches/oaf-variants/oaf-switch")
assert os.path.exists(src_switch), "缺少 patches/oaf-variants/oaf-switch"
dst_switch = os.path.join(top, "package/appfilter-fwx/files/oaf-switch")
shutil.copyfile(src_switch, dst_switch)
os.chmod(dst_switch, 0o755)

p = os.path.join(top, "package/appfilter-fwx/Makefile")
s = read(p)
anchor_switch = "\t$(INSTALL_BIN) ./files/oaf-offload-fwx $(1)/usr/bin/\n"
assert anchor_switch in s, "appfilter-fwx Makefile 未找到 oaf-offload-fwx 安装行"
if "oaf-switch" not in s:
    s = s.replace(anchor_switch, anchor_switch + "\t$(INSTALL_BIN) ./files/oaf-switch $(1)/usr/bin/\n", 1)
    write(p, s)

print("[oaf-variants] 切换工具 oaf-switch 已装入 appfilter-fwx")



# ---------------- 3. 收尾：整棵派生树换行符归一到 LF ----------------
# 上游是 LF；只有在 Windows 且 core.autocrlf=true 的检出里才会变 CRLF。
# 带 CRLF 的 ./files/*.init 装到设备上会直接跑不起来，所以这里兜底清理一遍。
CRLF_FIXED = 0
TEXT_EXT = {".init", ".sh", ".c", ".h", ".lua", ".json", ".cfg", ".config",
            ".mk", ".txt", ".md", ".patch", ".conf"}
for root in ("package/appfilter-fwx", "package/kmod-oaf-fwx"):
    for dirpath, _dirs, files in os.walk(os.path.join(top, root)):
        for fn in files:
            ext = os.path.splitext(fn)[1]
            if fn != "Makefile" and ext not in TEXT_EXT:
                continue
            fp = os.path.join(dirpath, fn)
            with io.open(fp, "rb") as f:
                raw = f.read()
            if b"\r\n" in raw:
                with io.open(fp, "wb") as f:
                    f.write(raw.replace(b"\r\n", b"\n"))
                CRLF_FIXED += 1
if CRLF_FIXED:
    print("[oaf-variants] 归一 LF 的文件数: %d" % CRLF_FIXED)
PYEOF

echo "--> [oaf] 派生完成：package/appfilter-fwx、package/kmod-oaf-fwx"
