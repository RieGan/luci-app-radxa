#
# Copyright (C) 2026 RieGan <riegan@riegan.dev>
#
# Licensed under the Apache License, Version 2.0.
#

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-radxa
PKG_VERSION:=1.0.0
PKG_RELEASE:=1
PKG_LICENSE:=Apache-2.0
PKG_MAINTAINER:=RieGan <riegan@riegan.dev>

LUCI_TITLE:=LuCI monitoring and control for Radxa boards
LUCI_DESCRIPTION:=Shows ports, USB, PCIe, temperatures, storage and power rails of a Radxa board, keeps history graphs, logs alerts and controls the fan, CPU governor and LEDs.
LUCI_DEPENDS:=+luci-base +ucode-mod-log +ucode-mod-uloop
# Runtime only: listed here so the SDK does not build it. The SDK wants a version.
LUCI_EXTRA_DEPENDS:=nvme-cli (>=2.0)
LUCI_PKGARCH:=all
LUCI_URL:=https://github.com/RieGan/luci-app-radxa
LUCI_MAINTAINER:=$(PKG_MAINTAINER)

define Package/luci-app-radxa/conffiles
/etc/config/radxa
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
