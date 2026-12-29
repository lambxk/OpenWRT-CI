#!/bin/sh
# usb-root-guard — 守护 /root 所在的 U 盘
# /root 掉盘（或文件系统 EIO）后，等设备回来重新挂载，再重启 dockerd 让容器恢复
# 由 /etc/init.d/usb-root-guard 以 procd 常驻；日志：/tmp/usb-root-guard.log、logread -t usb-root-guard

LOG=/tmp/usb-root-guard.log
PROBE=/root/.usb-root-guard.probe
FORCE=/tmp/usb-root-guard.force-drop	# 调试用：内容为恢复"健康"的时间戳（epoch 秒）
STATE=init
FAILS=0
OKS=0
LAST_TRY=0

log() {
	printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$LOG" 2>/dev/null
	logger -t usb-root-guard "$*" 2>/dev/null
}

get_uuid() {
	for s in $(uci -q show fstab 2>/dev/null | sed -n 's/^fstab\.\([^=]*\)=mount$/\1/p'); do
		if [ "$(uci -q get "fstab.$s.target")" = "/root" ]; then
			uci -q get "fstab.$s.uuid"
			return 0
		fi
	done
	return 1
}

dev_of_root() { awk '$2 == "/root" { print $1; exit }' /proc/mounts 2>/dev/null; }

root_healthy() {
	# 调试钩子：在指定时间点前假装掉盘
	if [ -e "$FORCE" ]; then
		f=$(cat "$FORCE" 2>/dev/null)
		if [ -n "$f" ] && [ "$(date +%s)" -lt "$f" ] 2>/dev/null; then
			return 1
		fi
	fi
	dev=$(dev_of_root)
	[ -n "$dev" ] || return 1
	case "$dev" in /dev/*) ;; *) return 1 ;; esac
	[ -e "/sys/class/block/${dev#/dev/}" ] || return 1
	[ -e "$PROBE" ] || echo ok > "$PROBE" 2>/dev/null || return 1
	timeout 3 dd if="$PROBE" of=/dev/null bs=64 count=1 2>/dev/null || return 1
	return 0
}

restart_docker() {
	log "U盘已恢复，重启 dockerd 恢复容器"
	/etc/init.d/dockerd restart >/dev/null 2>&1
	i=0
	while [ $i -lt 30 ]; do
		sleep 2
		i=$((i + 1))
		docker ps --format '{{.Names}}' 2>/dev/null | grep -qx msm && break
	done
	log "dockerd 重启完成: $(docker ps --format '{{.Names}}={{.Status}}' 2>/dev/null | tr '\n' ' ')"
}

UUID=$(get_uuid)
mkdir -p /root 2>/dev/null
[ -e "$PROBE" ] || echo ok > "$PROBE" 2>/dev/null
if [ -n "$UUID" ]; then
	log "守护启动，/root UUID=$UUID，当前设备 $(dev_of_root)"
else
	log "守护启动，但 fstab 中找不到 /root 的 UUID；掉盘后只能靠自动挂载恢复"
fi

while :; do
	now=$(date +%s)

	if root_healthy; then
		FAILS=0
		if [ "$STATE" = init ]; then
			STATE=ok
			OKS=0
			log "开始监视 /root ($(dev_of_root))"
		elif [ "$STATE" != ok ]; then
			OKS=$((OKS + 1))
			if [ $OKS -ge 2 ]; then
				restart_docker
				STATE=ok
				OKS=0
			fi
		fi
		sleep 2
		continue
	fi

	# /root 不可读
	if [ "$STATE" = ok ]; then
		FAILS=$((FAILS + 1))
		if [ $FAILS -ge 2 ]; then
			cur=$(dev_of_root)
			blk=""
			[ -n "$cur" ] && blk=${cur#/dev/}
			present=no
			[ -n "$blk" ] && [ -e "/sys/class/block/$blk" ] && present=yes
			STATE=broken
			OKS=0
			FAILS=0
			LAST_TRY=0
			log "检测到 /root 掉盘：原设备 ${cur:-无}，设备节点存在=$present"
			umount -l /root 2>/dev/null
		fi
		sleep 2
		continue
	fi

	# broken / init：设备回来后（或开机还没挂上）主动挂载
	if [ $((now - LAST_TRY)) -ge 8 ]; then
		LAST_TRY=$now
		dev=""
		[ -n "$UUID" ] && dev=$(blkid -U "$UUID" 2>/dev/null)
		if [ -n "$dev" ] && [ -b "$dev" ]; then
			umount -l /root 2>/dev/null
			if mount -t ext4 -o rw,relatime "$dev" /root 2>/dev/null; then
				log "已将 $dev 挂回 /root（状态 $STATE）"
			fi
		fi
	fi

	sleep 2
done
