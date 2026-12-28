#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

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
ROUTER_TOOL="./package/viking/luci-app-router-tool/root/etc/config/router-tool"
for file in "$ROUTER_TOOL" "$WIFI_UC"; do
	[ -f "$file" ] && sed -i "s/ssid '.*'/ssid '$WRT_SSID'/g; s/key '.*'/key '$WRT_WORD'/g" "$file"
done

#按频段自定义 SSID：2.4G=yy, 5.2G=YY, 5.8G=YY-GAME（改 wifi-scripts 的 default_ssid 返回；不匹配则回退默认名，不影响 WiFi 起来）
if [ -f "$WIFI_UC" ]; then
	sed -i "s|return substr(hostname, 0, size) + '-' + suffix;|return (band == '2G') ? 'yy' : (band == '5G') ? (first_channel >= 100 ? 'YY-GAME' : 'YY') : (band == '6G') ? 'YY-6G' : substr(hostname, 0, size) + '-' + suffix;|" "$WIFI_UC"
fi

CFG_FILE="./package/base-files/files/bin/config_generate"
#修改默认IP地址
sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" $CFG_FILE
#修改默认子网掩码为 255.255.0.0
sed -i 's/255\.255\.255\.0/255.255.0.0/g' $CFG_FILE
#修改默认主机名
sed -i "s/hostname='.*'/hostname='$WRT_NAME'/g" $CFG_FILE

#SFP(port@6) 适配 2.5G GPON 猫棒：phy-mode 10gbase-r -> 2500base-x，managed in-band-status -> auto
#（qcom,ipq9574-pcs 驱动支持 2500BASEX；2500BASEX 不支持 in-band 自协商，故 managed 用 auto）
for SFP_DTS in ./target/linux/qualcommbe/dts/ipq9570-be10000.dts ./target/linux/qualcommbe/dts/ipq9574-be10000-es.dts; do
	[ -f "$SFP_DTS" ] || continue
	sed -i '/ppe_sfp: port@6/,/sfp = <&sfp>;/ {
		s/phy-mode = "10gbase-r"/phy-mode = "2500base-x"/
		s/managed = "in-band-status"/managed = "auto"/
	}' "$SFP_DTS"
done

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
