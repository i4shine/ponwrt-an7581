#!/bin/bash
# 包流（build-packages-incremental.yml 第 ② 步）：
# 把用户态清单里包的 Makefile 内核依赖摘掉，并给被摘掉 +kmod-* 的包注入装机提示。
#
# 独立成脚本的原因：这段逻辑约 7KB，内联在 step 的 run 里会让该 step 超过
# GitHub 对单个 run 脚本 21000 字符的上限，整个 workflow 会变成
# Invalid workflow file（startup_failure，无 job、无日志）。
#
# 前置条件：在仓库根目录执行；.config 与 feeds 已就位；③ 段（包元数据重建）由
# 调用方在本脚本之后继续做。
set -euo pipefail

[ -f configs/pon-userspace-packages.txt ] || {
  echo "::error::scripts/pkg-strip-kernel.sh 需在仓库根目录执行"
  exit 1
}

# 用户态清单里「同一份 Makefile 内联编内核模块」的包（open-app-filter 的 oaf.ko）：
# 包流没有内核源码树，编前把 +kmod-* 依赖摘掉、Build/Compile 改写回默认用户态编译，
# kmod 本体仍由固件流程交付（不在包流产出）。
# 注意：必须在清单循环里对每个 path 都跑（不能只对「入批」包跑）——后端 open-app-filter
# 是 luci-app-appfilter 的 +appfilter 依赖，会被 make 自动拉进来编，不剥它就会报
# No rule to make target .../linux-<ver>/.config, needed by .../open-app-filter.../.built。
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
inject_kmod_hint() {
  local path="$1" apk="$2"
  local mk="$path/Makefile"
  [ -f "$mk" ] || return 0
  case " $(cat /tmp/kmod-hint-list 2>/dev/null | tr '\n' ' ') " in
    *" $apk "*) return 0 ;;
  esac
  if grep -qE "^define Package/${apk}/postinst" "$mk"; then
    echo "::warning::$apk 已自带 postinst，跳过 kmod 提示注入（该包装完不会打印缺失 kmod）"
    return 0
  fi
  if ! grep -qF "\$(eval \$(call BuildPackage,${apk}))" "$mk"; then
    echo "::warning::$apk 未见 \$(eval \$(call BuildPackage,${apk}))（luci.mk 聚合包等情况），跳过 kmod 提示注入"
    return 0
  fi
  {
    printf 'define Package/%s/postinst\n' "$apk"
    printf '[ -x /usr/sbin/kmod-depcheck ] || exit 0\n'
    printf '[ -n "$${IPKG_INSTROOT}" ] && exit 0\n'
    printf '/usr/sbin/kmod-depcheck check %s >&2 || true\n' "$apk"
    printf 'endef\n\n'
  } > /tmp/kmod-postinst.mk
  awk -v blk=/tmp/kmod-postinst.mk \
      -v anchor="\$(eval \$(call BuildPackage,$apk))" '
    !done && index($0, anchor) {
      while ((getline l < blk) > 0) print l
      close(blk); done=1
    }
    { print }
  ' "$mk" > "$mk.inj" && mv "$mk.inj" "$mk"
  if grep -q "^define Package/${apk}/postinst" "$mk"; then
    echo ">>> 已注入 kmod 依赖提示：$apk（装机时打印缺失的 kmod，离线可用）"
  else
    echo "::warning::$apk 注入后未见 postinst 段，注入可能失败"
  fi
  printf '%s\n' "$apk" >> /tmp/kmod-hint-list
}

: > /tmp/kmod-hint-list

# ② 清单包 Makefile 摘掉 kmod / kernel / gpio 依赖
: > /tmp/stripped-kmods.txt
touched=0
for manifest in configs/pon-userspace-packages.txt configs/pon-extra-packages.txt; do
  [ -f "$manifest" ] || continue
  while IFS='|' read -r path apk required || [ -n "${path:-}" ]; do
    [ -n "${path:-}" ] || continue
    case "$path" in \#*) continue ;; esac
    [ -f "$path/Makefile" ] || continue
    hits=$(sed -n -e '/^[[:space:]]*#/!p' "$path/Makefile" | grep -oE '\+(kmod-[A-Za-z0-9_.+-]+|kernel|gpio-button-hotplug)' | sed 's/^+//' | sort -u || true)
    # 有些包的 Makefile 用 $(KERNEL_MAKE) 在同一份文件里编内核模块（open-app-filter
    # 就是：+$(KERNEL_MAKE) ... M="$(PKG_BUILD_DIR)/oaf/src" modules）。包流没有内核
    # 构建产物，这段必须摘掉，只留 $(call Build/Compile/Default) 的用户态编译；
    # oaf.ko 本体由固件流以 kmod-oaf apk 出。摘不掉就直接失败，避免又拉起内核链。
    if grep -q 'KERNEL_MAKE' "$path/Makefile"; then
      cp -f "$path/Makefile" "/tmp/kernelmk-$(echo "$apk" | tr '/' '_').bak"
      sed -i -E '/^[[:space:]]*\+\$\(KERNEL_MAKE\)/{N;d}' "$path/Makefile"
      if grep -q 'KERNEL_MAKE' "$path/Makefile"; then
        echo "::error::$apk 的 Makefile 仍有 KERNEL_MAKE 编译段（形态与预期不符），拒绝在包流编它"
        exit 1
      fi
      echo ">>> 已摘除 $apk 的 Makefile 内核编译段（内核模块由固件流程编）"
    fi
    # 再整体剥掉内联内核模块（删 KernelPackage 段 + include kernel.mk + Build/Compile 回落）。
    # 这一步必须对清单里每个 path 都做（不能只对「入批」包做）：后端 open-app-filter 是
    # luci-app-appfilter 的 +appfilter 依赖，会被 make 自动拉进来编，漏剥就报
    # No rule to make target .../linux-<ver>/.config, needed by .../open-app-filter.../.built。
    strip_embedded_kernel_build "$path"
    [ -n "$hits" ] || continue
    sed -i -E '/^[[:space:]]*#/! s/\+(kmod-[A-Za-z0-9_.+-]+|kernel|gpio-button-hotplug)//g' "$path/Makefile"
    sed -i -E '/^[[:space:]]*DEPENDS/ s/[[:space:]]+/ /g; /^[[:space:]]*DEPENDS/ s/[[:space:]]+$//' "$path/Makefile"
    touched=$((touched+1))
    printf '%s\n' "$hits" >> /tmp/stripped-kmods.txt
    echo ">>> 摘掉依赖：$apk ->$(printf ' %s' $hits)"
    # 依赖被摘掉后 apk 里不再声明 kmod，注入 postinst 在装机时报缺
    inject_kmod_hint "$path" "$apk"
  done < "$manifest"
done
sort -u /tmp/stripped-kmods.txt -o /tmp/stripped-kmods.txt
echo ">>> 共 $touched 个包、$(wc -l < /tmp/stripped-kmods.txt) 个不同依赖被摘除（kmod 由固件流程编）"
{ echo "### 已摘除的 kmod 依赖（由固件流程编译）"; echo '```'; cat /tmp/stripped-kmods.txt; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
