#!/bin/bash
# 包流（build-packages-incremental.yml）复用的两个函数：
#   strip_embedded_kernel_build <path>   摘掉 Makefile 里内联编内核模块的段
#   inject_kmod_hint <path> <apk>        给被摘掉 +kmod-* 的包注入装机时提示
#
# 使用方：scripts/pkg-strip-kernel.sh（第 ② 步清单循环）
#         step「Build pon-userspace packages」（入批前再剥一次，缓存树里的 Makefile 可能没剥过）
# 前提：在仓库根目录；/tmp 可写。
# 注意：本文件只定义函数，不要在这里写 set -e，避免污染调用方。

# 清单名/产物名 → 真实包定义名（`define Package/<name>` 里的 name）。
# 少数清单条目为了可读性写的是源码目录名、ABI 产物名或 PROVIDES 虚拟名：
#   ksmbd-tools → ksmbd-server（ksmbd-tools 只是 Default 模板，没有 BuildPackage）
#   libncursesw → libncurses（PROVIDES 虚拟名，无独立包）
#   libnl-core200 / libnl-genl200 → libnl-core / libnl-genl（ABI 后缀只进 apk 文件名）
#   libpcap1 → libpcap
# 注入 postinst 必须用真实名，否则 `define Package/<清单名>/postinst` 永远不会被
# eval（ksmbd 实证：注入名 ksmbd-tools，真实包 ksmbd-server，提示从未触发）。
# 这里是静态表，不依赖 tmp/.config-package.in（strip 阶段 feeds 元数据可能还没生成）。
real_pkg_name() {
  case "$1" in
    ksmbd-tools) echo "ksmbd-server" ;;
    libncursesw) echo "libncurses" ;;
    libnl-*200) echo "${1%200}" ;;
    libpcap1) echo "libpcap" ;;
    *) echo "$1" ;;
  esac
}

strip_embedded_kernel_build() {
  local path="$1" mk="$1/Makefile"
  [ -f "$mk" ] || return 0
  grep -q 'define KernelPackage/' "$mk" || return 0
  grep -q 'define Package/' "$mk" || return 0
  # 前面的 Strip 步骤可能已把 KERNEL_MAKE 段摘掉，不能再用它当门槛：
  # appfilter 这类「先摘内核编译段、后删 KernelPackage 定义」的包会被漏掉（r90 实证）。
  grep -qE 'define KernelPackage/|include .*kernel\.mk' "$mk" || return 0
  sed -i -E 's/\+(kmod-[A-Za-z0-9_.+-]+)//g' "$mk"
  # 只摘 Build/Compile 不够：KernelPackage/xxx 这段定义会让 .built 依赖
  # build_dir/.../linux-<ver>/.config（内核树），包流没有内核源码，会报
  # "No rule to make target .../.config"。整段定义和它的 eval 一行一起删掉。
  sed -i '/^define KernelPackage\//,/^endef/d' "$mk"
  sed -i '/^\$(eval \$(call KernelPackage,/d' "$mk"
  # kernel.mk 自带 `-include $(LINUX_DIR)/.config`，且它的 KernelPackage 机制会把内核树
  # .config 变成 .built 的前置依赖。包流没有内核源码，光删 KernelPackage 段不够，
  # 必须把 include kernel.mk 一起摘掉（r89 实证：删段后仍报 No rule to make target
  # .../linux-6.18.60/.config, needed by .../.built）。
  sed -i '\#^include \$(INCLUDE_DIR)/kernel.mk#d' "$mk"
  # 含 KERNEL_MAKE 的 Build/Compile 定义块整体丢弃，再在 BuildPackage 之前补默认用户态编译，
  # 保证 eval 时拿到的是 $(call Build/Compile/Default)，而不是残留的 oaf.ko 编译段。
  awk '
    /^define Build\/Compile/ { inblk=1; buf=$0 "\n"; next }
    inblk { buf=buf $0 "\n"; if ($0 ~ /^endef/) { inblk=0; if (buf !~ /KERNEL_MAKE/) printf "%s", buf; buf="" } next }
    { print }
    END { if (inblk) printf "%s", buf }
  ' "$mk" > "$mk.stripped" && mv "$mk.stripped" "$mk"
  awk '{ if (!done && $0 ~ /\$\(eval \$\(call BuildPackage,/) { print "Build/Compile=$(call Build/Compile/Default)"; done=1 } print }' "$mk" > "$mk.stripped" && mv "$mk.stripped" "$mk"
  if grep -q 'KernelPackage\|KERNEL_MAKE\|include \$(INCLUDE_DIR)/kernel.mk' "$mk"; then
    echo "::warning::$mk 剥离后仍有内核依赖残留，请检查"
  fi
  echo ">>> 已改写 $mk：删掉内联 KernelPackage 段、摘掉 +kmod-*，Build/Compile 回落到默认用户态编译"
}

# 给被摘掉 +kmod-* 的包注入 postinst：装机时打印缺失的 kmod。
# 依赖元数据被摘掉后，apk 装应用不会自动带 kmod；这个钩子只提示、不自动装，
# 所以离线（无外网/无源）也能工作——kmod-depcheck 纯本地读 /lib/apk/db/installed
# 与 /lib/modules/$(uname -r)/modules.builtin，不发任何网络请求。
# 注入点必须在 $(eval $(call BuildPackage,<apk>)) 之前，否则 eval 读不到；
# 已自带 postinst 的包跳过（不覆盖包自己的钩子）。
# 两种落点：
#   1) 包自己的 Makefile 里有 $(eval $(call BuildPackage,<apk>)) → 插在它前面；
#   2) luci.mk 聚合包（luci-app-*）/多子包包：没有这行，BuildPackage 是 include 时
#      由 luci.mk 内部 eval 的 → 插在第一个 include 之前（define 只是变量赋值，
#      放在最前面无害，且一定早于 eval）。
inject_kmod_hint() {
  local path="$1" apk="$2"
  local real mk="$path/Makefile"
  real=$(real_pkg_name "$apk")
  [ -f "$mk" ] || return 0
  case " $(cat /tmp/kmod-hint-list 2>/dev/null | tr '\n' ' ') " in
    *" $real "*) return 0 ;;
  esac
  if grep -qE "^define Package/${real}/postinst" "$mk"; then
    echo "::warning::${real}（清单名 ${apk}）已自带 postinst，跳过 kmod 提示注入（该包装完不会打印缺失 kmod）"
    return 0
  fi
  local mode=""
  if grep -qF "\$(eval \$(call BuildPackage,${real}))" "$mk"; then
    mode="anchor"
  elif grep -qE '^[[:space:]]*include[[:space:]]' "$mk"; then
    mode="include"
  else
    echo "::warning::${real}（清单名 ${apk}）既无 \$(eval \$(call BuildPackage,${real})) 也无 include 行，跳过 kmod 提示注入"
    return 0
  fi
  {
    printf 'define Package/%s/postinst\n' "$real"
    printf '[ -x /usr/sbin/kmod-depcheck ] || exit 0\n'
    printf '[ -n "$${IPKG_INSTROOT}" ] && exit 0\n'
    printf '/usr/sbin/kmod-depcheck check %s >&2 || true\n' "$real"
    printf 'endef\n\n'
  } > /tmp/kmod-postinst.mk
  if [ "$mode" = "anchor" ]; then
    awk -v blk=/tmp/kmod-postinst.mk \
        -v anchor="\$(eval \$(call BuildPackage,$real))" '
      !done && index($0, anchor) {
        while ((getline l < blk) > 0) print l
        close(blk); done=1
      }
      { print }
    ' "$mk" > "$mk.inj" && mv "$mk.inj" "$mk"
  else
    awk -v blk=/tmp/kmod-postinst.mk '
      !done && /^[[:space:]]*include[[:space:]]/ {
        while ((getline l < blk) > 0) print l
        close(blk); done=1
      }
      { print }
    ' "$mk" > "$mk.inj" && mv "$mk.inj" "$mk"
  fi
  if grep -q "^define Package/${real}/postinst" "$mk"; then
    if [ "$real" = "$apk" ]; then
      echo ">>> 已注入 kmod 依赖提示：${real}（落点 ${mode}，装机时打印缺失的 kmod，离线可用）"
    else
      echo ">>> 已注入 kmod 依赖提示：${real}（清单名 ${apk} → 真实包 ${real}，落点 ${mode}，装机时打印缺失的 kmod，离线可用）"
    fi
  else
    echo "::warning::${real} 注入后未见 postinst 段，注入可能失败"
  fi
  printf '%s\n' "$real" >> /tmp/kmod-hint-list
}
