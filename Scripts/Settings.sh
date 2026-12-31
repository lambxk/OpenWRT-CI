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

#按频段自定义 SSID（双频同名 YY，2.4G 与 5.2G 共用；5.8G=YY-GAME）：2.4G=YY, 5.2G=YY, 5.8G=YY-GAME（改 wifi-scripts 的 default_ssid 返回；不匹配则回退默认名，不影响 WiFi 起来）
if [ -f "$WIFI_UC" ]; then
	sed -i "s|return substr(hostname, 0, size) + '-' + suffix;|return (band == '2G') ? 'YY' : (band == '5G') ? (first_channel >= 100 ? 'YY-GAME' : 'YY') : (band == '6G') ? 'YY-6G' : substr(hostname, 0, size) + '-' + suffix;|" "$WIFI_UC"
fi

#2.4G 固定 ch6 + 20MHz（ch1 有邻居 CU_666 -37dBm、ch11 有 ChinaNet -55dBm，ch6 最干净；2.4G 跑 40M 边缘更容易掉）
if [ -f "$WIFI_UC" ]; then
	sed -i "s|channel = 'auto';|channel = (band_name == '2G') ? '6' : 'auto';|" "$WIFI_UC"
	sed -i "s|htmode = plan?.htmode ?? htmode;|htmode = (band_name == '2G') ? 'EHT20' : (plan?.htmode ?? htmode);|" "$WIFI_UC"
fi

#给自动生成的 wifi-iface 注入 802.11k/v（漫游邻居报告/BSS 转换，单 AP 下无副作用，留作多 AP 扩展）
if [ -f "$WIFI_UC" ]; then
	sed -i "s|device: name, network: 'lan', mode: 'ap',|device: name, network: 'lan', mode: 'ap', ieee80211k: '1', ieee80211v: '1', bss_transition: '1',|" "$WIFI_UC"
fi

CFG_FILE="./package/base-files/files/bin/config_generate"
#修改默认IP地址
sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" $CFG_FILE
#修改默认子网掩码为 255.255.0.0
sed -i 's/255\.255\.255\.0/255.255.0.0/g' $CFG_FILE
#修改默认主机名
sed -i "s/hostname='.*'/hostname='$WRT_NAME'/g" $CFG_FILE

#注意：不再改 SFP port@6 的 phy-mode（这口是 10G lane，强制 2500base-x 会把以太网控制器带崩，wan/sfp 全没了）
#猫棒直插此口不通是硬件限制；要走猫棒请经带 2500base-x 自协商的交换机 SFP 口中转，RJ45 进路由器 WAN

# SFP 猫棒（华为 MA5671A，2500base-X）的两份内核补丁：
#  0800-...: sfp 驱动给 MA5671A 的 quirk 清掉 Autoneg 位（ipq9574 PCS 的 2500BASE-X 只支持
#            in-band 自协商关闭；sfp-bus 总会置 Autoneg → phylink 报
#            "autoneg setting not compatible with PCS"、sfp 状态机 error）。
#  0810-...: pcs-qcom-ipq9574 在 2500BASEX 且 in-band 关闭时，把 link 直接上报为 up
#            （和 1000BASEX 一样：PCS 的 link 状态位不反映强制 Base-X 的 SFP 连接，
#             由 SFP 状态机的 LOS 门控）。
# 不改 port@6 的 phy-mode（仍 10gbase-r），其它模块不受影响。
SFP_PATCH_DIR="$GITHUB_WORKSPACE/patches/qualcommbe"
if [ -d "$SFP_PATCH_DIR" ] && [ -d ./target/linux/qualcommbe/patches-6.18 ]; then
	cp "$SFP_PATCH_DIR"/*.patch ./target/linux/qualcommbe/patches-6.18/
	echo "SFP patches installed: $(ls "$SFP_PATCH_DIR" | tr '\n' ' ')"
else
	echo "WARNING: SFP patches not installed (missing patches dir)"
fi

#配置文件修改
echo "CONFIG_PACKAGE_luci=y" >> ./.config
echo "CONFIG_LUCI_LANG_zh_Hans=y" >> ./.config
echo "CONFIG_PACKAGE_luci-theme-$WRT_THEME=y" >> ./.config
echo "CONFIG_PACKAGE_luci-app-$WRT_THEME=y" >> ./.config
echo "CONFIG_PACKAGE_luci-app-$WRT_THEME-config=y" >> ./.config

# usteer：仅用其探针/客户端信号上报，band steering 由 files/usr/bin/band-steer-diff.sh 接管
echo "CONFIG_PACKAGE_usteer=y" >> ./.config
echo "CONFIG_PACKAGE_luci-app-usteer=y" >> ./.config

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
