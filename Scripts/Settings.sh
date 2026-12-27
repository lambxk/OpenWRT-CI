#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

# 旁路部署：LAN 固定用 10.10.0.100/16，把 10.10.0.1 让给主网关（覆盖 workflow 传入的默认 10.10.0.1）
WRT_IP="10.10.0.100"

#移除luci-app-attendedsysupgrade
find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "/attendedsysupgrade/d" {} +
#修改默认主题
find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "s/luci-theme-bootstrap/luci-theme-$WRT_THEME/g" {} +
#修改immortalwrt.lan关联IP
find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js" -exec sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" {} +
#添加编译日期标识
find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js" -exec sed -i "s/(\(luciversion || ''\))/(\1) + (' \/ $WRT_MARK-$WRT_DATE')/g" {} +

#修改默认WIFI账号密码
WIFI_UC="./package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
ROUTER_TOOL="./package/emortal/luci-app-router-tool/root/etc/config/router-tool"
for file in "$ROUTER_TOOL" "$WIFI_UC"; do
	[ -f "$file" ] && sed -i "s/ssid '.*'/ssid '$WRT_SSID'/g; s/key '.*'/key '$WRT_WORD'/g" "$file"
done

CFG_FILE="./package/base-files/files/bin/config_generate"
#修改默认IP地址
sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" $CFG_FILE
#修改默认子网掩码为 255.255.0.0
sed -i 's/255\.255\.255\.0/255.255.0.0/g' $CFG_FILE
#修改默认主机名
sed -i "s/hostname='.*'/hostname='$WRT_NAME'/g" $CFG_FILE

#配置文件修改
echo "CONFIG_PACKAGE_luci=y" >> ./.config
echo "CONFIG_LUCI_LANG_zh_Hans=y" >> ./.config
echo "CONFIG_PACKAGE_luci-theme-$WRT_THEME=y" >> ./.config
echo "CONFIG_PACKAGE_luci-app-$WRT_THEME=y" >> ./.config
echo "CONFIG_PACKAGE_luci-app-$WRT_THEME-config=y" >> ./.config

#引入私有扩展配置
if [ -f "$GITHUB_WORKSPACE/Config/PRIVATE.txt" ]; then
	echo "Applying private configurations from PRIVATE.txt..."
	cat $GITHUB_WORKSPACE/Config/PRIVATE.txt >> ./.config
fi

#手动调整的插件
if [ -n "$WRT_PACKAGE" ]; then
	echo -e "$WRT_PACKAGE" >> ./.config
fi

#高通平台调整
DTS_PATH="./target/linux/qualcommax/dts/"
if [[ "${WRT_TARGET^^}" == *"QUALCOMMAX"* ]]; then
	#无WIFI配置调整Q6大小
	if [[ "$WRT_WIFI" == "WIFI-NO" ]]; then
		find $DTS_PATH -type f ! -iname '*nowifi*' -exec sed -i 's/ipq\(6018\|8074\).dtsi/ipq\1-nowifi.dtsi/g' {} +
		echo "qualcommax set up nowifi successfully!"
	fi
fi

# 小米 BE10000：SFP port@6 保持上游默认（10gbase-r）。
# 2026-12-27 教训：把 phy-mode 改成 1000base-x、managed 改 auto 会导致有线以太网(PPE)初始化失败、
# 只剩 WiFi 可用（能进 LuCI 但所有 LAN 口不通）。此口 SerDes 疑似不支持 1000base-x。
# 故停用该补丁，恢复原始 DTS。猫棒 1G 问题另行评估（改换 2.5G 猫棒或别的口/设备）。
#
# BE10000_DTS="./target/linux/qualcommbe/dts/ipq9570-be10000.dts"
# if [[ "${WRT_TARGET^^}" == *"QUALCOMMBE"* ]] && [ -f "$BE10000_DTS" ]; then
# 	awk '/ppe_sfp: port@6/{s=1} s&&/phy-mode = "10gbase-r";/{sub(/10gbase-r/,"1000base-x")} s&&/managed = "in-band-status";/{sub(/in-band-status/,"auto")} s&&/^[[:space:]]*};/{s=0} {print}' "$BE10000_DTS" > "${BE10000_DTS}.tmp" && mv "${BE10000_DTS}.tmp" "$BE10000_DTS"
# 	echo "BE10000 SFP set to 1000base-x"
# fi
