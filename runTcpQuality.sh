#!/usr/bin/env bash
#
# TcpQuality 默认入口。
# 旧命令保持不变：
#   bash <(curl -fsSL https://raw.githubusercontent.com/ibsgss/TcpQuality/main/runTcpQuality.sh)
#   bash <(curl -fsSL https://tcpquality.ibsgss.uk/run)
# fish/zsh 不支持或不稳定时可用：
#   curl -fsSL https://tcpquality.ibsgss.uk/run | env TERM=xterm bash
#
# 默认进入临时 Debian rootfs + chroot 后运行 runTcpQuality-core.sh。
# 客户端依赖经过签名验证的 rootfs。
#

set -Eeuo pipefail

RAW_BASE="${TCPQUALITY_RAW_BASE:-https://raw.githubusercontent.com/ibsgss/TcpQuality/v1beta}"
case "$RAW_BASE" in
  http://*|https://*) ;;
  *)
    echo "[!] TCPQUALITY_RAW_BASE 非法，已回退到官方 GitHub 源" >&2
    RAW_BASE="https://raw.githubusercontent.com/ibsgss/TcpQuality/v1beta"
    ;;
esac
RAW_BASE="${RAW_BASE%/}"
export TCPQUALITY_RAW_BASE="$RAW_BASE"
if [ -z "${TCPQUALITY_ROOTFS_SOURCE_ORDER:-}" ]; then
  case "$RAW_BASE" in
    *tcpquality.ibsgss.uk*)
      export TCPQUALITY_ROOTFS_SOURCE_ORDER="ibsgss github"
      ;;
    *githubusercontent.com*|*github.com*)
      export TCPQUALITY_ROOTFS_SOURCE_ORDER="github ibsgss"
      ;;
    *)
      export TCPQUALITY_ROOTFS_SOURCE_ORDER="ibsgss github"
      ;;
  esac
fi
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd || printf '.')
LOCAL_ROOTFS="$SCRIPT_DIR/runTcpQuality-rootfs.sh"
LOCAL_CORE="$SCRIPT_DIR/runTcpQuality-core.sh"
ORIGINAL_ARGS=("$@")
KEEP_ROOTFS=0
ROOTFS_DEBUG=0
ALLOW_SPEEDTEST_STAGED=0
ROOTFS_DISTRO="${TCPQUALITY_ROOTFS_DISTRO:-debian}"
ROOTFS_EXTRA_ARGS=()
CORE_ARGS=()
TEMP_DIR=""

usage() {
  cat <<'EOF'
用法:
  bash runTcpQuality.sh [入口选项] [主脚本参数]

入口选项:
  --rootfs-distro NAME rootfs 类型：debian 或 alpine，默认 debian
  --debug-rootfs       保留临时 rootfs，便于调试
  --allow-speedtest-staged
                       允许北京三段限速测速修改宿主 qdisc/ifb

主脚本参数:
  其余参数会原样透传给 runTcpQuality-core.sh。例如 -v4、--intl、--all。
EOF
}

cleanup() {
  [ -n "${TEMP_DIR:-}" ] && [ -d "$TEMP_DIR" ] && rm -rf -- "$TEMP_DIR"
}
trap cleanup EXIT

while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-rootfs)
      echo "[X] --no-rootfs 已停用，请使用经过签名验证的 rootfs" >&2
      exit 1
      ;;
    --rootfs-distro)
      [ "$#" -ge 2 ] || { echo "[X] --rootfs-distro 缺少参数" >&2; exit 1; }
      ROOTFS_DISTRO="$2"
      shift 2
      ;;
    --debug-rootfs)
      ROOTFS_DEBUG=1
      KEEP_ROOTFS=1
      shift
      ;;
    --allow-speedtest-staged)
      ALLOW_SPEEDTEST_STAGED=1
      shift
      ;;
    --rootfs-help)
      if [ -f "$LOCAL_ROOTFS" ]; then
        exec bash "$LOCAL_ROOTFS" --help
      fi
      usage
      exit 0
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      CORE_ARGS+=("$@")
      break
      ;;
    *)
      CORE_ARGS+=("$1")
      shift
      ;;
  esac
done

case "$ROOTFS_DISTRO" in
  debian|alpine) ;;
  *) echo "[X] --rootfs-distro 只能是 debian 或 alpine" >&2; exit 1 ;;
esac

run_rootfs() {
  local runner="$1"
  shift
  if [ "${#CORE_ARGS[@]}" -gt 0 ]; then
    exec bash "$runner" "$@" -- "${CORE_ARGS[@]}"
  fi
  exec bash "$runner" "$@" --
}

if [ "$(uname -s)" != Linux ]; then
  echo "[X] 签名 rootfs 模式仅支持 Linux" >&2
  exit 1
fi

if [ "$(id -u)" -ne 0 ]; then
  if command -v sudo >/dev/null 2>&1; then
    TEMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/tcpquality-entry.XXXXXX")
    temp_entry="$TEMP_DIR/runTcpQuality.sh"
    cat "$0" > "$temp_entry"
    chmod 0755 "$temp_entry"
    if [ "${#ORIGINAL_ARGS[@]}" -gt 0 ]; then
      exec sudo -E bash -c '
        dir=$1
        script=$2
        shift 2
        trap "rm -rf -- \"$dir\"" EXIT
        exec bash "$script" "$@"
      ' bash "$TEMP_DIR" "$temp_entry" "${ORIGINAL_ARGS[@]}"
    fi
    exec sudo -E bash -c '
      dir=$1
      script=$2
      shift 2
      trap "rm -rf -- \"$dir\"" EXIT
      exec bash "$script" "$@"
    ' bash "$TEMP_DIR" "$temp_entry"
  fi
  echo "[X] rootfs 模式需要 root 权限，请使用 root 运行" >&2
  exit 1
fi

ROOTFS_EXTRA_ARGS+=(--distro "$ROOTFS_DISTRO")
[ "$KEEP_ROOTFS" -eq 1 ] && ROOTFS_EXTRA_ARGS+=(--keep)
[ "$ALLOW_SPEEDTEST_STAGED" -eq 1 ] && ROOTFS_EXTRA_ARGS+=(--allow-speedtest)

if [ -f "$LOCAL_ROOTFS" ] && [ -f "$LOCAL_CORE" ]; then
  export TCPQUALITY_CORE_SCRIPT="$LOCAL_CORE"
  [ -r "$SCRIPT_DIR/tcpquality-tcpinfo.c" ] &&
    export TCPQUALITY_TCP_INFO_SOURCE="$SCRIPT_DIR/tcpquality-tcpinfo.c"
  [ -r "$SCRIPT_DIR/tcpquality-retrans-seq.bt" ] &&
    export TCPQUALITY_RETRANS_TRACE_SCRIPT_SOURCE="$SCRIPT_DIR/tcpquality-retrans-seq.bt"
  [ -r "$SCRIPT_DIR/tcpquality-retrans-skb.bt" ] &&
    export TCPQUALITY_RETRANS_TRACE_FALLBACK_SCRIPT_SOURCE="$SCRIPT_DIR/tcpquality-retrans-skb.bt"
  run_rootfs "$LOCAL_ROOTFS" "${ROOTFS_EXTRA_ARGS[@]}"
fi

TEMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/tcpquality-entry.XXXXXX")
rootfs_runner="$TEMP_DIR/runTcpQuality-rootfs.sh"
core_script="$TEMP_DIR/runTcpQuality-core.sh"
curl -fsSL --retry 3 --connect-timeout 15 --max-time 120 \
  "$RAW_BASE/runTcpQuality-rootfs.sh" -o "$rootfs_runner"
curl -fsSL --retry 3 --connect-timeout 15 --max-time 120 \
  "$RAW_BASE/runTcpQuality-core.sh" -o "$core_script"
chmod 0755 "$rootfs_runner" "$core_script"
export TCPQUALITY_CORE_SCRIPT="$core_script"
run_rootfs "$rootfs_runner" "${ROOTFS_EXTRA_ARGS[@]}"
