#!/bin/sh
# SPDX-License-Identifier: MIT
# 首次开机后台执行：安装 /root/pkg 目录下的所有 .apk（不校验签名）。
# 由 /etc/uci-defaults/95-msm-autosetup 拉起；脚本随镜像长期存在，可手动重跑：
#   sh /usr/share/msm-autosetup/install.sh
# 约定：同一个软件包在 /root/pkg 里只保留一个版本，否则 apk 会因版本冲突报错。

PKG_DIR="/root/pkg"
LOG="$PKG_DIR/msm-install.log"

# U 盘还没挂上时日志先落到 /tmp
log() {
	echo "[$(date '+%F %T')] $*" >> "$LOG" 2>/dev/null ||
		echo "[$(date '+%F %T')] $*" >> /tmp/msm-install.log 2>/dev/null
}

if [ -x /usr/bin/msm ]; then
	log "msm already installed, only enabling the service"
	/etc/init.d/msm enable 2>/dev/null
	exit 0
fi

# 等 U 盘挂载、并且目录里出现 apk（最多 2 分钟）
i=0
while [ "$i" -lt 24 ]; do
	set -- "$PKG_DIR"/*.apk
	[ -f "$1" ] && break
	i=$((i + 1))
	sleep 5
done

set -- "$PKG_DIR"/*.apk
if [ ! -f "$1" ]; then
	log "ERROR: $PKG_DIR 下没有 .apk，跳过安装"
	exit 1
fi

log "installing $(printf '%s ' "$@")"
apk add --allow-untrusted --force-non-repository "$@" >>"$LOG" 2>&1
rc=$?

if [ "$rc" -ne 0 ]; then
	log "ERROR: apk add 失败 (rc=$rc)，详见上面的输出"
	exit "$rc"
fi

log "installed: $(apk list --installed 2>/dev/null | grep -E '^msm-|^luci-app-msm-' | tr '\n' ' ' )"

# 面板装了才去管它的服务，其它 apk 不受影响
if [ -x /usr/bin/msm ]; then
	/etc/init.d/msm enable 2>/dev/null
	/etc/init.d/msm start 2>/dev/null
	/etc/init.d/rpcd restart 2>/dev/null
	rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache 2>/dev/null
fi
log "done"
exit 0