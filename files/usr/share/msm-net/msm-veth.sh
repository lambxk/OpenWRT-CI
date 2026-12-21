#!/bin/sh
# msm-veth: 给 msm 容器注入 eth0（veth 桥接进 br-lan），固定 MAC，掉线/被摘桥自愈
# 仅当容器存在、在运行、且 network_mode=none 时才建 veth；否则空转
IF=msmveth
PEER=msmvethp
MAC_HOST=02:6d:73:6d:00:01
MAC_CTR=02:6d:73:6d:00:02

build() {
	pid=$1
	ip link del "$IF" 2>/dev/null
	ip link add "$IF" type veth peer name "$PEER" 2>/dev/null || return 1
	ip link set dev "$IF" address "$MAC_HOST" 2>/dev/null
	ip link set dev "$PEER" address "$MAC_CTR" 2>/dev/null
	ip link set dev "$IF" master br-lan && ip link set dev "$IF" up
	if ip link set dev "$PEER" netns "$pid" 2>/dev/null; then
		docker exec msm ip link set dev "$PEER" name eth0 2>/dev/null
		docker exec msm ip link set dev eth0 address "$MAC_CTR" 2>/dev/null
		docker exec msm ip link set dev eth0 up 2>/dev/null
	else
		ip link del "$IF" 2>/dev/null
	fi
}

while :; do
	mode=$(docker inspect -f '{{.HostConfig.NetworkMode}}' msm 2>/dev/null)
	pid=$(docker inspect -f '{{.State.Pid}}' msm 2>/dev/null)
	if [ "$mode" = "none" ] && [ -n "$pid" ] && [ "$pid" != "0" ]; then
		if docker exec msm ip link show eth0 >/dev/null 2>&1; then
			if [ ! -e "/sys/class/net/$IF" ]; then
				# 容器有 eth0 但宿主端不见了：删掉容器内 eth0 重新建对
				docker exec msm ip link del eth0 2>/dev/null
				build "$pid"
			elif ! ip -o link show dev "$IF" 2>/dev/null | grep -q ' master br-lan'; then
				# 宿主端还在但被 network reload 从 br-lan 摘掉：重新挂回
				ip link set dev "$IF" master br-lan 2>/dev/null
				ip link set dev "$IF" up 2>/dev/null
			fi
		else
			build "$pid"
		fi
	fi
	sleep 2
done
