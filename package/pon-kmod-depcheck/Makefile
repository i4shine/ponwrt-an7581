#
# pon-kmod-depcheck —— 包流剥离 +kmod-* 依赖后的装机提示
#
# 背景：build-packages-incremental 没有内核源码树，编前会摘掉清单包 DEPENDS 里的
#       +kmod-*（日志 `>>> 摘掉依赖：xxx -> kmod-yyy`）。副作用是 apk 元数据里也
#       没有这条依赖，装应用包不会自动带上 kmod。本包提供 kmod-depcheck 命令与
#       映射表 deps.map；包流会给受影响的应用包注入 postinst 调用它。
#
# 口径：纯本地判断，不联网、不查 apk 源，离线装包同样有提示。
#       只读 /lib/apk/db/installed 与 /lib/modules/$(uname -r)/modules.builtin。
#

include $(TOPDIR)/rules.mk

PKG_NAME:=pon-kmod-depcheck
PKG_VERSION:=1.0
PKG_RELEASE:=1

PKG_LICENSE:=MIT

include $(INCLUDE_DIR)/package.mk

define Package/pon-kmod-depcheck
  SECTION:=utils
  CATEGORY:=Utilities
  TITLE:=PonWrt 内核模块依赖检查（装包时提示缺失 kmod）
  PKGARCH:=all
endef

define Package/pon-kmod-depcheck/description
包流（build-packages-incremental）为了不把内核源码树拉进依赖链，编译前会摘掉用户态包
DEPENDS 里的 +kmod-*，导致生成的 apk 不再声明内核模块依赖。本包提供
/usr/sbin/kmod-depcheck 与 /usr/share/kmod-depcheck/deps.map，安装应用包后检查缺哪些
kmod，并给出要装的 apk 名。纯本地判断，无外网也能用。
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Compile
endef

define Package/pon-kmod-depcheck/install
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) ./files/kmod-depcheck $(1)/usr/sbin/kmod-depcheck
	$(INSTALL_DIR) $(1)/usr/share/kmod-depcheck
	$(INSTALL_DATA) ./files/deps.map $(1)/usr/share/kmod-depcheck/deps.map
endef

$(eval $(call BuildPackage,pon-kmod-depcheck))
