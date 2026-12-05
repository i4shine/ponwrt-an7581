#!/bin/bash
# 包流（build-packages-incremental.yml 第 ② 步）：
# 把用户态清单里包的 Makefile 内核依赖摘掉，并给被摘掉 +kmod-* 的包注入装机提示。
#
# 独立成脚本的原因：这段逻辑约 7KB，内联在 step 的 run 里会让该 step 超过
# GitHub 对单个 run 脚本 21000 字符的上限，整个 workflow 会变成
# Invalid workflow file（startup_failure，无 job、无日志）。
#
# 两个函数本体在 scripts/pkg-strip-lib.sh：编译 step 入批前还要再剥一次，
# 那里 source 同一个库，避免两处各写一份实现（r119 实证：函数搬走后编译 step 报
# strip_embedded_kernel_build: command not found，exit 127）。
set -euo pipefail

[ -f configs/pon-userspace-packages.txt ] || {
  echo "::error::scripts/pkg-strip-kernel.sh 需在仓库根目录执行"
  exit 1
}

. scripts/pkg-strip-lib.sh

# 装机提示的判定依据：deps.map 里有这个 apk 就注入，与「本次有没有摘到 +kmod」无关。
# 与 build-packages-extra.yml 的 strip step 用同一口径。
KMOD_MAP=package/pon-kmod-depcheck/files/deps.map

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
    # kmod 装机提示：按映射表判定，不要求本次摘到 +kmod。
    # 前端包（luci-app-appfilter / luci-app-camlive 这类）自己只写 +后端 依赖，
    # +kmod 写在后端包里，用旧条件（hits 非空）永远够不到它们；
    # 映射表里没有的包不注入（装了也不会打印，kmod-depcheck 无映射直接静默跳过）。
    # 映射表用「已安装包名」作键，清单第二列可能是别名（ksmbd-tools → ksmbd-server），
    # 所以查表前先归一化，否则别名条目永远命中不到（r76 实证）。
    apk_real=$(real_pkg_name "$apk")
    if [ -f "$KMOD_MAP" ] && grep -q "^${apk_real}|" "$KMOD_MAP"; then
      inject_kmod_hint "$path" "$apk"
    fi
    [ -n "$hits" ] || continue
    sed -i -E '/^[[:space:]]*#/! s/\+(kmod-[A-Za-z0-9_.+-]+|kernel|gpio-button-hotplug)//g' "$path/Makefile"
    sed -i -E '/^[[:space:]]*DEPENDS/ s/[[:space:]]+/ /g; /^[[:space:]]*DEPENDS/ s/[[:space:]]+$//' "$path/Makefile"
    touched=$((touched+1))
    printf '%s\n' "$hits" >> /tmp/stripped-kmods.txt
    echo ">>> 摘掉依赖：$apk ->$(printf ' %s' $hits)"
  done < "$manifest"
done
sort -u /tmp/stripped-kmods.txt -o /tmp/stripped-kmods.txt
echo ">>> 共 $touched 个包、$(wc -l < /tmp/stripped-kmods.txt) 个不同依赖被摘除（kmod 由固件流程编）"
{ echo "### 已摘除的 kmod 依赖（由固件流程编译）"; echo '```'; cat /tmp/stripped-kmods.txt; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
