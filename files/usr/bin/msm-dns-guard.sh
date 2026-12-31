#!/bin/sh
# msm-dns-guard — 守护 10.10.0.2 的 DNS 解析
# 正常：DHCP 下发 DNS = 10.10.0.2
# 10.10.0.2 解析失败（连续 N 次）：把 LAN 的 DHCP DNS 改成 10.10.0.1
# 恢复（连续 N 次成功）：再改回 10.10.0.2
# 由 /etc/init.d/msm-dns-guard 以 procd 常驻；日志：/tmp/msm-dns-guard.log、logread -t msm-dns-guard

PRIMARY=10.10.0.2
FALLBACK=10.10.0.1
DOMAINS="www.baidu.com www.qq.com www.taobao.com"   # 多个国内域名，防单域名抽风误判
INTERVAL=5           # 健康时探测间隔（秒）
FAIL_THRESHOLD=3     # 连续失败多少次判定挂了
OK_THRESHOLD=3       # 连续成功多少次判定恢复
HOLD=120             # 切换后冷却期（秒），防止来回抖
TRY_GAP=60           # 两次切换尝试之间的最小间隔（秒）
PROBE_TIMEOUT=2      # 单次 nslookup 超时（秒）
BOOT_GRACE=180       # 开机阶段先等 msm(10.10.0.2) 启动的宽限时间（秒），期间不判故障
BOOT_UPTIME=300      # 仅当开机时间小于该值（秒）时才启用启动宽限（手动重启服务不会白等）
FORCE=/tmp/msm-dns-guard.force-down   # 调试用：内容为 epoch 秒，未到该时刻前视为 10.10.0.2 挂了

LOG=/tmp/msm-dns-guard.log
LOGLINES=0

log() {
	printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$LOG" 2>/dev/null
	logger -t msm-dns-guard "$*" 2>/dev/null
	LOGLINES=$((LOGLINES + 1))
	if [ "$LOGLINES" -gt 200 ]; then
		tail -n 200 "$LOG" > "$LOG.tmp" 2>/dev/null && mv "$LOG.tmp" "$LOG"
		LOGLINES=100
	fi
}

get_current_dns() {
	for v in $(uci -q get dhcp.lan.dhcp_option 2>/dev/null); do
		case "$v" in
			6,*) echo "${v#6,}"; return ;;
		esac
	done
}

# 探测某个 DNS 服务器是否能解析出至少一个域名
probe() {
	srv="$1"
	for d in $DOMAINS; do
		out=$(timeout "$PROBE_TIMEOUT" nslookup "$d" "$srv" 2>&1)
		rc=$?
		[ "$rc" -ne 0 ] && continue
		# 排除 "Address: <server>:53" 那一行，剩下的 Address: 行才算真的解析结果
		if echo "$out" | grep -E '^Address:' | grep -v "${srv}:53" | grep -q .; then
			return 0
		fi
	done
	return 1
}

probe_primary() {
	if [ -f "$FORCE" ]; then
		until=$(cat "$FORCE" 2>/dev/null)
		case "$until" in
			''|*[!0-9]*) ;;
			*) [ "$(date +%s)" -lt "$until" ] && return 1 ;;
		esac
	fi
	probe "$PRIMARY"
}

# 改 DHCP DNS 并校验 dnsmasq 配置真的生效；保留其它 dhcp_option 条目
apply_dns() {
	want="$1"
	others=""
	for v in $(uci -q get dhcp.lan.dhcp_option 2>/dev/null); do
		case "$v" in
			6,*) ;;
			*) others="$others $v" ;;
		esac
	done
	uci -q delete dhcp.lan.dhcp_option
	uci add_list dhcp.lan.dhcp_option="6,$want" >/dev/null
	for o in $others; do
		uci add_list dhcp.lan.dhcp_option="$o" >/dev/null
	done
	uci commit dhcp 2>/dev/null
	/etc/init.d/dnsmasq reload >/dev/null 2>&1
	i=0
	while [ "$i" -lt 8 ]; do
		if grep -qs "dhcp-option=lan,6,$want" /var/etc/dnsmasq.conf.*; then
			return 0
		fi
		sleep 1
		i=$((i + 1))
	done
	return 1
}

# 启动时按当前配置判断状态
state=primary
cur=$(get_current_dns)
case "$cur" in
	"$PRIMARY") state=primary ;;
	"$FALLBACK") state=fallback ;;
	*) state=primary ;;   # 未知值：交给后续探测纠正
esac
log "启动：当前 DHCP DNS=${cur:-?}，状态=$state"

fails=0
oks=0
last_switch=0
last_try=0

# 开机阶段：docker/msm 容器可能还没起来，先等 10.10.0.2 就绪（最多 BOOT_GRACE 秒），期间不累计失败
up=$(cut -d. -f1 /proc/uptime 2>/dev/null)
case "$up" in ''|*[!0-9]*) up=9999 ;; esac
if [ "$state" = primary ] && [ "$up" -lt "$BOOT_UPTIME" ]; then
	waited=0
	while [ "$waited" -lt "$BOOT_GRACE" ]; do
		probe_primary && break
		sleep 5
		waited=$((waited + 5))
	done
	if [ "$waited" -lt "$BOOT_GRACE" ]; then
		[ "$waited" -gt 0 ] && log "$PRIMARY 已就绪（开机等待 ${waited}s）"
	else
		log "$PRIMARY 开机等待 ${BOOT_GRACE}s 仍未就绪，开始正常探测"
	fi
fi

while :; do
	now=$(date +%s)

	if [ "$state" = primary ]; then
		if probe_primary; then
			[ "$fails" -gt 0 ] && log "$PRIMARY DNS 探测恢复正常（之前失败 $fails 次）"
			fails=0
			# 配置被手动改掉的话纠回来
			[ "$(get_current_dns)" = "$PRIMARY" ] || {
				apply_dns "$PRIMARY" && log "配置不是 $PRIMARY，已纠正为 $PRIMARY"
			}
		else
			fails=$((fails + 1))
			if [ "$fails" -ge "$FAIL_THRESHOLD" ] && [ $((now - last_try)) -ge "$TRY_GAP" ]; then
				last_try=$now
				if [ $((now - last_switch)) -lt "$HOLD" ]; then
					log "$PRIMARY 仍失败，但处于切换冷却期（$HOLD 秒），暂不切换"
				elif probe "$FALLBACK"; then
					if apply_dns "$FALLBACK"; then
						state=fallback
						last_switch=$now
						fails=0
						oks=0
						log "$PRIMARY 解析连续失败 $FAIL_THRESHOLD 次 → 已把 DHCP DNS 切到 $FALLBACK"
					else
						log "切换到 $FALLBACK 失败：dnsmasq 配置未生效"
					fi
				else
					log "$PRIMARY 和 $FALLBACK 都解析失败，保持现状"
				fi
			fi
		fi
	else
		# 处于 fallback 状态：持续观察主 DNS
		if probe_primary; then
			oks=$((oks + 1))
			if [ "$oks" -ge "$OK_THRESHOLD" ] && [ $((now - last_try)) -ge "$TRY_GAP" ]; then
				last_try=$now
				if [ $((now - last_switch)) -ge "$HOLD" ]; then
					if apply_dns "$PRIMARY"; then
						state=primary
						last_switch=$now
						oks=0
						fails=0
						log "$PRIMARY 连续成功 $OK_THRESHOLD 次 → 已把 DHCP DNS 切回 $PRIMARY"
					else
						log "切回 $PRIMARY 失败：dnsmasq 配置未生效"
					fi
				else
					log "$PRIMARY 已恢复，但处于切换冷却期（$HOLD 秒），暂不切回"
				fi
			fi
		else
			oks=0
		fi
	fi

	sleep "$INTERVAL"
done
