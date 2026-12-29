#!/bin/bash
# 私有扩展（由 Scripts/Packages.sh 在 ./wrt 目录下 source）
# 把仓库内 files/ 覆盖层并入源码树，用于把自定义服务/配置打进固件
if [ -d "$GITHUB_WORKSPACE/files" ]; then
	mkdir -p ./files
	cp -a "$GITHUB_WORKSPACE/files/." ./files/
	# 统一转换行尾 & 加执行位（files/ 深处不在 Check Scripts 的 maxdepth 3 覆盖范围内）
	find ./files -type f -exec dos2unix {} \; 2>/dev/null
	chmod +x ./files/etc/init.d/* ./files/etc/uci-defaults/* ./files/usr/share/msm-net/*.sh ./files/usr/bin/*.sh 2>/dev/null
fi
