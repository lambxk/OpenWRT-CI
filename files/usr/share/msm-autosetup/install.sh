#!/bin/sh
# SPDX-License-Identifier: MIT
# 首次开机后台执行：安装 /root/pkg 下的 msm + luci-app-msm（不校验签名）。
# 由 /etc/uci-defaults/95-msm-autosetup 拉起，脚本本身随镜像长期存在，可手动重跑。

PKG_DIR="/root/pkg"
APK_MAIN="msm-2.9.15_beta-r3_aarch64_cortex-a53.apk"
APK_LUCI="luci-app-msm-2.9.15_beta-r3_all.apk"
LOG="/root/pkg/msm-install.log"

# 日志尽量写 U 盘；U 盘还没挂上时先落到 /tmp，最后再抄一份过去
log() {
	echo "[$(date '+%F %T')] $*" >> "$LOG" 2>/dev/null ||
		echo "[$(date '+%F %T')] $*" >> /tmp/msm-install.log 2>/dev/null
}

if [ -x /usr/bin/msm ]; then
	log "msm already installed, only enabling the service"
	/etc/init.d/msm enable 2>/dev/null
	exit 0
fi

# 等 U 盘挂载（fstab 一般很早挂好，这里最多等 2 分钟）
i=0
while [ "$i" -lt 24 ]; do
	[ -f "$PKG_DIR/$APK_MAIN" ] && break
	i=$((i + 1))
	sleep 5
done

if [ ! -f "$PKG_DIR/$APK_MAIN" ] || [ ! -f "$PKG_DIR/$APK_LUCI" ]; then
	log "ERROR: $PKG_DIR 里没有 $APK_MAIN / $APK_LUCI，跳过安装"
	exit 1
fi

log "installing from $PKG_DIR (no signature check, non-repository package)"
apk add --allow-untrusted --force-non-repository \
	"$PKG_DIR/$APK_MAIN" "$PKG_DIR/$APK_LUCI" >>"$LOG" 2>&1
rc=$?

if [ "$rc" -ne 0 ] || [ ! -x /usr/bin/msm ]; then
	log "ERROR: apk add 失败 (rc=$rc)，详见上面的输出"
	exit "$rc"
fi

log "installed: $(apk list --installed 2>/dev/null | grep -m1 '^msm-' )"

# 让面板服务开机自启并立刻生效；刷新 LuCI 的 rpcd 与缓存
/etc/init.d/msm enable 2>/dev/null
/etc/init.d/msm start 2>/dev/null
/etc/init.d/rpcd restart 2>/dev/null
rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache 2>/dev/null
log "done"
exit 0