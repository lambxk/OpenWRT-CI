#!/bin/sh
# /usr/bin/router-root-backup.sh
# 每周把路由器 /root 打包压缩后直接写入飞牛 NAS（NFSv4），最多保留 5 份
# 依赖固件内置：kmod-fs-nfs、kmod-fs-nfs-v4、nfs-utils-v4
set -u

NAS_SRC="${NAS_SRC-10.10.1.2:/fs/1000/nfs}"
NAS_MNT="${NAS_MNT:-/mnt/nas}"
NAS_DIR="${NAS_DIR:-$NAS_MNT/米万u盘}"
SRC="${SRC:-/root}"
KEEP="${KEEP:-5}"
EXCLUDES="${EXCLUDES:-}"
LOG="${LOG:-/root/log/router-root-backup.log}"
TS=$(date +%Y%m%d-%H%M%S)
NAME="root-$TS.tar.gz"

log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$LOG" 2>/dev/null; logger -t router-root-backup "$*" 2>/dev/null; }

mkdir -p "$NAS_MNT" "$(dirname "$LOG")" 2>/dev/null

# 1) 挂载 NFS（v4 不需要 rpcbind）
mounted=0
if [ -n "${NAS_SRC:-}" ] && ! grep -qs " $NAS_MNT " /proc/mounts; then
  if [ -x /sbin/mount.nfs4 ]; then
    /sbin/mount.nfs4 -o nfsvers=4.2 "$NAS_SRC" "$NAS_MNT" || { log "ERROR: mount nfs4 failed"; exit 1; }
  else
    mount -t nfs4 -o nfsvers=4.2 "$NAS_SRC" "$NAS_MNT" || { log "ERROR: mount nfs4 failed"; exit 1; }
  fi
  mounted=1
fi
mkdir -p "$NAS_DIR"

log "start -> $NAME"

# 2) 压缩：先写 NAS 上的 .part 临时文件，成功后再改名
EXCL_FILE=/tmp/router-root-backup-excl.txt
: > "$EXCL_FILE"
for d in ${EXCLUDES:-}; do echo "./$d" >> "$EXCL_FILE"; done

TMP="$NAS_DIR/.$NAME.part"
if tar -czf "$TMP" -C "$SRC" -X "$EXCL_FILE" . 2>/dev/null; then
  mv -f "$TMP" "$NAS_DIR/$NAME"
  ( cd "$NAS_DIR" && sha256sum "$NAME" > "$NAME.sha256" )
  log "ok: $NAS_DIR/$NAME ($(ls -l "$NAS_DIR/$NAME" | awk '{print $5}') bytes)"
  # 3) 轮转：只保留最近 KEEP 份
  ls -1t "$NAS_DIR"/root-*.tar.gz 2>/dev/null | tail -n +$((KEEP + 1)) | while read -r f; do
    rm -f "$f" "$f.sha256"
    log "rotate: removed $(basename "$f")"
  done
else
  rm -f "$TMP"
  log "ERROR: tar failed"
  [ "$mounted" = 1 ] && umount "$NAS_MNT"
  exit 1
fi

[ "$mounted" = 1 ] && umount "$NAS_MNT"
log "done"
