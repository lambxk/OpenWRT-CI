#!/bin/sh
# Diff-based band steering for a single AP, dual-band same-SSID "YY".
# 2.4G <-> 5.2G only; the 5.8G "YY-GAME" radio is left untouched.
# UP:   client on 2.4G, both bands >= FLOOR and (s24 - s52) < DIFF, held HOLD seconds
#       -> ban 2.4G briefly, force it onto 5.2G
# DOWN: client on 5.2G, s52 < DOWN -> ban 5.2G briefly, force it back to 2.4G
# usteer stays running only to report the OTHER band's probe signal (get_client_info).
# Its own band steering / global kicks are disabled in /etc/config/usteer.
SSID=YY
DIFF=15
FLOOR=-72
DOWN=-78
HOLD=5
BAN_MS=15000
INTERVAL=1
COOLDOWN=120
LOG=/tmp/band-steer-diff.log
COOLDIR=/tmp/band-steer-cooldown
HOLDDIR=/tmp/band-steer-hold
IF24=""
IF52=""

logf(){ echo "$(date "+%F %T") $*" >> "$LOG"; }

# Auto-detect the 2.4G and 5.2G AP interfaces that carry SSID "YY".
# 2.4G  = 2.4xxx GHz ; 5.2G = 5.xxx GHz with channel < 100 ; 5.8G (>=100) ignored.
detect(){
  local d24="" d52="" i info freq ch
  for i in $(iwinfo 2>/dev/null | awk -v s="ESSID: \"$SSID\"" 'index($0,s){print $1}'); do
    info=$(iwinfo "$i" info 2>/dev/null)
    freq=$(echo "$info" | sed -n "s/.*(\([0-9.]*\) GHz).*/\1/p" | head -1)
    ch=$(echo "$info" | sed -n "s/.*Channel: \([0-9]*\).*/\1/p" | head -1)
    case "$freq" in
      2.*) [ -z "$d24" ] && d24="$i";;
      5.*) if [ -n "$ch" ] && [ "$ch" -lt 100 ]; then [ -z "$d52" ] && d52="$i"; fi;;
    esac
  done
  IF24="$d24"; IF52="$d52"
  logf "DETECT if24=$IF24 if52=$IF52"
}

mac24(){ [ -n "$IF24" ] && iwinfo "$IF24" assoclist 2>/dev/null | awk "/dBm/{print tolower(\$1)}"; }
mac52(){ [ -n "$IF52" ] && iwinfo "$IF52" assoclist 2>/dev/null | awk "/dBm/{print tolower(\$1)}"; }
sig24(){ [ -n "$IF24" ] && iwinfo "$IF24" assoclist 2>/dev/null | awk -v m="$1" "tolower(\$1)==m{print \$2; exit}"; }
sig52(){ [ -n "$IF52" ] && iwinfo "$IF52" assoclist 2>/dev/null | awk -v m="$1" "tolower(\$1)==m{print \$2; exit}"; }
sig52u(){ [ -n "$IF52" ] && ubus call usteer get_client_info "{\"address\":\"$1\"}" 2>/dev/null | jsonfilter -e "@.nodes[\"hostapd.$IF52\"].signal" 2>/dev/null; }

cd_ok(){ local f="$COOLDIR/$1"; [ -f "$f" ] || return 0; local last now; last=$(cat "$f" 2>/dev/null); now=$(date +%s); [ $((now-last)) -ge "$COOLDOWN" ]; }
mark(){ echo "$(date +%s)" > "$COOLDIR/$1"; }
steer(){ logf "KICK $3 mac=$2 from=$1"; ubus call "hostapd.$1" del_client "{\"addr\":\"$2\",\"reason\":5,\"deauth\":true,\"ban_time\":$BAN_MS}" >/dev/null 2>&1; }

mkdir -p "$COOLDIR" "$HOLDDIR"
detect
logf "START ssid=$SSID diff=$DIFF floor=$FLOOR down=$DOWN hold=${HOLD}s ban=${BAN_MS}ms interval=${INTERVAL}s cooldown=${COOLDOWN}s"

while true; do
  # re-detect if an interface is missing (e.g. after wifi reload / rename)
  if [ -z "$IF24" ] || [ ! -d "/sys/class/net/$IF24" ] || [ -z "$IF52" ] || [ ! -d "/sys/class/net/$IF52" ]; then
    detect
  fi

  cur=$(mac24)
  # drop hold counters for clients no longer on 2.4G
  for f in "$HOLDDIR"/*; do
    [ -e "$f" ] || continue
    b=$(basename "$f")
    case " $(echo $cur) " in *" $b "*) ;; *) rm -f "$f";; esac
  done

  now=$(date +%s)
  for m in $cur; do
    s24=$(sig24 "$m"); s52=$(sig52u "$m")
    case "$s24" in ""|*[!-0-9]*) rm -f "$HOLDDIR/$m"; continue;; esac
    case "$s52" in ""|*[!-0-9]*) rm -f "$HOLDDIR/$m"; continue;; esac
    if [ "$s24" -ge "$FLOOR" ] && [ "$s52" -ge "$FLOOR" ] && [ $((s24 - s52)) -lt "$DIFF" ]; then
      start=$(cat "$HOLDDIR/$m" 2>/dev/null)
      if [ -z "$start" ]; then
        echo "$now" > "$HOLDDIR/$m"
        logf "HOLD-START $m (24=$s24,52=$s52,diff=$((s24-s52))) need ${HOLD}s"
      elif [ $((now - start)) -ge "$HOLD" ]; then
        rm -f "$HOLDDIR/$m"
        if cd_ok "$m"; then mark "$m"; steer "$IF24" "$m" "UP(24=$s24,52=$s52,diff=$((s24-s52)),held=$((now-start))s)"; fi
      fi
    else
      rm -f "$HOLDDIR/$m"
    fi
  done

  for m in $(mac52); do
    s=$(sig52 "$m")
    case "$s" in ""|*[!-0-9]*) continue;; esac
    if [ "$s" -lt "$DOWN" ]; then
      if cd_ok "$m"; then mark "$m"; steer "$IF52" "$m" "DOWN(52=$s)"; fi
    fi
  done

  sleep "$INTERVAL"
done
