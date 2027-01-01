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

#注意：不改 SFP port@6 的 phy-mode（保持默认 10gbase-r），其它模块不受影响
# SFP 猫棒（华为 MA5671A / ALCATEL 3FE46541AA，2500base-X）的问题已由上游修复：
#   VIKINGYFY/immortalwrt owrt 分支 commit fc907922（issue #246）
#   - 0314-net-phylink-validate-optical-SFP-autoneg-after-PCS-filtering.patch：
#       phylink 先过 PCS 校验再检查 in-band autoneg（PCS 会把 2500BASEX 的 Autoneg 位清掉）
#   - 0313-02：pcs 给直连 SFP 口打 sfp 标记，2500BASEX 且 in-band 关闭时在 UNIPHY 配置成功后上报 link
#   - 0327-02：直连 SFP 口默认 default_an_inband
# 编译时直接 git clone 上游 owrt 分支，无需本地补丁（原 patches/qualcommbe 的 0800/0810 已删除）。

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
