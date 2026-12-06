#!/usr/bin/env bash
# API and report upload functions bundled in the signed TcpQuality rootfs.
GET_NODES_URL="${GET_NODES_URL:-https://tcpquality.ibsgss.uk/getNodes}"
REPORT_API=${TCPQUALITY_REPORT_API:-https://tcpquality.ibsgss.uk/generate}
ROUTE_ASN_API=${TCPQUALITY_ROUTE_ASN_API:-${REPORT_API%/generate}/route/asn?format=tsv}
RANK_SESSION_API=${TCPQUALITY_RANK_SESSION_API:-${REPORT_API%/generate}/rank/session}

load_remote_nodes() {
  local scope="${1:-$(node_scope)}"
  local tmp err line type family prov isp host ip port target backup_host backup_ip backup_port backup_target url sep curl_status
  command -v curl &>/dev/null || return 1
  tmp=$(mktemp)
  err="${tmp}.err"
  sep="?"
  [[ "$GET_NODES_URL" == *"?"* ]] && sep="&"
  url="${GET_NODES_URL}${sep}format=tsv&scope=${scope}"
  if ! curl -4 -fsSL --connect-timeout 5 --max-time 30 "$url" > "$tmp" 2>"$err"; then
    curl_status=$?
    if ! curl -fsSL --connect-timeout 5 --max-time 30 "$url" > "$tmp" 2>>"$err"; then
      GET_NODES_LAST_URL="$url"
      GET_NODES_LAST_ERROR=$(tr '\n' ' ' < "$err" | sed 's/[[:space:]][[:space:]]*/ /g' | cut -c1-240)
      GET_NODES_LAST_STATUS="$curl_status"
      rm -f "$tmp" "$err"
      return 1
    fi
  fi
  rm -f "$err"

  if [ "$scope" = "telegram" ]; then
    REMOTE_TELEGRAM_DC_NODES=()
  else
    REMOTE_CDN4_NODES=()
    REMOTE_CDN6_NODES=()
    REMOTE_CERNET_NODES=()
    REMOTE_CERNET2_NODES=()
    REMOTE_TELEGRAM_DC_NODES=()
  fi

  while IFS= read -r line; do
    line=${line//$'\t'/'|'}
    IFS='|' read -r type family prov isp host ip port target backup_host backup_ip backup_port backup_target <<< "$line"
    [ "$type" = "type" ] && continue
    [ -n "$ip" ] || continue
    port=${port:-80}
    case "$type:$family" in
      cdn:4) REMOTE_CDN4_NODES+=("$prov|$isp|$host|$ip|$port|$backup_host|$backup_ip|${backup_port:-80}") ;;
      cdn:6) REMOTE_CDN6_NODES+=("$prov|$isp|$host|$ip|$port|$backup_host|$backup_ip|${backup_port:-80}") ;;
      cernet:4) REMOTE_CERNET_NODES+=("$prov|$host|$ip|$port|$backup_host|$backup_ip|${backup_port:-443}") ;;
      cernet2:6) REMOTE_CERNET2_NODES+=("$prov|$host|$ip|$port|$backup_host|$backup_ip|${backup_port:-443}") ;;
      telegram:4|telegram:6) REMOTE_TELEGRAM_DC_NODES+=("$prov|$family|$ip|$port") ;;
    esac
  done < "$tmp"
  rm -f "$tmp"

  if [ "${#REMOTE_CDN4_NODES[@]}" -gt 0 ] || [ "${#REMOTE_CDN6_NODES[@]}" -gt 0 ] ||
     [ "${#REMOTE_CERNET_NODES[@]}" -gt 0 ] || [ "${#REMOTE_CERNET2_NODES[@]}" -gt 0 ] ||
     [ "${#REMOTE_TELEGRAM_DC_NODES[@]}" -gt 0 ]; then
    REMOTE_NODES_LOADED=1
    return 0
  fi
  return 1
}

require_remote_nodes() {
  local scope="${1:-$(node_scope)}"
  if load_remote_nodes "$scope"; then
    return 0
  fi
  echo -e "${RED}[X] 无法从 getNodes 获取节点 IP+端口，请稍后重试${NC}"
  echo -e "${DIM}    getNodes: ${GET_NODES_LAST_URL:-${GET_NODES_URL}}${NC}"
  [ -n "$GET_NODES_LAST_ERROR" ] && echo -e "${DIM}    curl: ${GET_NODES_LAST_ERROR}${NC}"
  exit 1
}

report_api_base() {
  printf '%s' "${REPORT_API%/generate}"
}

ensure_public_ips_for_rank() {
  if [ -z "${IPV4_PUBLIC:-}" ]; then
    get_public_ipv4 || true
  fi
  if [ -z "${IPV6_PUBLIC:-}" ]; then
    get_public_ipv6 || true
  fi
}

upload_route_trace_bundle() {
  local report_id="$1" section="$2" prefix="$3" trace_glob bundle list_file manifest_file response_file endpoint http_code count
  trace_glob="$RESULT_DIR/${prefix}_trace_*"
  compgen -G "$trace_glob" >/dev/null || return 0
  command -v tar >/dev/null 2>&1 || return 0
  command -v curl >/dev/null 2>&1 || return 0

  bundle=$(mktemp "${TMPDIR:-/tmp}/tcpquality-${section}.XXXXXX.tar.gz") || return 0
  list_file=$(mktemp "${TMPDIR:-/tmp}/tcpquality-${section}.XXXXXX.list") || {
    rm -f "$bundle"
    return 0
  }
  manifest_file="$RESULT_DIR/${prefix}_trace_manifest.json"
  count=$(find "$RESULT_DIR" -maxdepth 1 -type f -name "${prefix}_trace_*" | wc -l | tr -d ' ')
  printf '{"reportId":"%s","section":"%s","prefix":"%s","generatedAt":"%s","traceFiles":%s}\n' \
    "$report_id" "$section" "$prefix" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "${count:-0}" > "$manifest_file"
  find "$RESULT_DIR" -maxdepth 1 -type f -name "${prefix}_trace_*" -exec basename {} \; > "$list_file"
  basename "$manifest_file" >> "$list_file"
  if ! tar -C "$RESULT_DIR" -czf "$bundle" -T "$list_file" 2>/dev/null; then
    rm -f "$bundle" "$list_file"
    return 0
  fi

  response_file=$(mktemp)
  endpoint="$(report_api_base)/route-traces/${report_id}.${section}.tar.gz"
  if http_code=$(curl -4 -sS --connect-timeout 10 --max-time 30 --retry 2 \
    -o "$response_file" -w '%{http_code}' \
    -H 'Content-Type: application/gzip' \
    --data-binary "@$bundle" "$endpoint" 2>/dev/null); then
    if [ "$DEBUG_MODE" -eq 1 ]; then
      printf '%s\n' "$http_code" > "$RESULT_DIR/route_trace_${section}_upload_http_code.txt"
      cp "$response_file" "$RESULT_DIR/route_trace_${section}_upload_response.json" 2>/dev/null || true
    fi
  elif [ "$DEBUG_MODE" -eq 1 ]; then
    printf '%s\n' "curl_failed" > "$RESULT_DIR/route_trace_${section}_upload_http_code.txt"
  fi
  rm -f "$bundle" "$list_file" "$response_file"
}

upload_route_trace_bundles() {
  local report_id="$1"
  [ -n "$report_id" ] || return 0
  upload_route_trace_bundle "$report_id" "ipv4" "summary_route4"
  upload_route_trace_bundle "$report_id" "ipv4_large" "summary_large_route4"
  upload_route_trace_bundle "$report_id" "ipv6" "summary_route6"
  upload_route_trace_bundle "$report_id" "cernet_ipv4" "edu_route4"
  upload_route_trace_bundle "$report_id" "cernet2_ipv6" "edu_route6"
}

upload_speedtest_debug_bundle() {
  local report_id="$1" debug_dir="$RESULT_DIR/speedtest-debug" bundle response_file endpoint http_code
  [ -n "$report_id" ] || return 0
  [ -d "$debug_dir" ] || return 0
  find "$debug_dir" -type f | grep -q . || return 0
  command -v tar >/dev/null 2>&1 || return 0
  command -v curl >/dev/null 2>&1 || return 0

  printf '{"reportId":"%s","generatedAt":"%s","type":"speedtest-debug"}\n' \
    "$report_id" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" > "$debug_dir/manifest.json"
  bundle=$(mktemp "${TMPDIR:-/tmp}/tcpquality-speedtest-debug.XXXXXX.tar.gz") || return 0
  if ! tar -C "$debug_dir" -czf "$bundle" . 2>/dev/null; then
    rm -f "$bundle"
    return 0
  fi

  response_file=$(mktemp)
  endpoint="$(report_api_base)/speedtest-debug/${report_id}.tar.gz"
  if http_code=$(curl -4 -sS --connect-timeout 10 --max-time 30 --retry 2 \
    -o "$response_file" -w '%{http_code}' \
    -H 'Content-Type: application/gzip' \
    --data-binary "@$bundle" "$endpoint" 2>/dev/null); then
    if [ "$DEBUG_MODE" -eq 1 ]; then
      printf '%s\n' "$http_code" > "$RESULT_DIR/speedtest_debug_upload_http_code.txt"
      cp "$response_file" "$RESULT_DIR/speedtest_debug_upload_response.json" 2>/dev/null || true
    fi
  elif [ "$DEBUG_MODE" -eq 1 ]; then
    printf '%s\n' "curl_failed" > "$RESULT_DIR/speedtest_debug_upload_http_code.txt"
  fi
  rm -f "$bundle" "$response_file"
}

upload_probe_debug_bundle() {
  local report_id="$1" bundle list_file response_file endpoint http_code count
  [ "${DEBUG_MODE:-0}" -eq 1 ] || return 0
  [ -n "$report_id" ] || return 0
  command -v tar >/dev/null 2>&1 || return 0
  command -v curl >/dev/null 2>&1 || return 0

  list_file=$(mktemp "${TMPDIR:-/tmp}/tcpquality-probe-debug.XXXXXX.list") || return 0
  {
    find "$RESULT_DIR" -maxdepth 1 -type f \
      \( -name 'nping_*.log' \
        -o -name 'nping_*_meta.txt' \
        -o -name 'backup_retry_meta.txt' \
        -o -name 'route_debug_meta.txt' \
        -o -name 'report_upload.csv' \
        -o -name 'report_upload*.json' \
        -o -name 'report_upload*.txt' \
        -o -name 'route_trace_*_upload*.json' \
        -o -name 'route_trace_*_upload*.txt' \
        -o -name 'speedtest_debug_upload*.json' \
        -o -name 'speedtest_debug_upload*.txt' \
        -o -name 'speedtest.log' \
        -o -name 'speedtest.progress' \
        -o -name 'speedtest.state' \
        -o -name 'internet_*.ips' \
        -o -name 'internet_*.http' \) \
      -exec basename {} \;
    find "$RESULT_DIR" -maxdepth 2 -type f -path '*/speedtest.*/*' \
      | sed "s#^$RESULT_DIR/##"
  } | sort -u > "$list_file"
  count=$(wc -l < "$list_file" | tr -d ' ')
  [ "${count:-0}" -gt 0 ] 2>/dev/null || {
    rm -f "$list_file"
    return 0
  }

  printf '{"reportId":"%s","generatedAt":"%s","type":"probe-debug","files":%s}\n' \
    "$report_id" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "${count:-0}" > "$RESULT_DIR/probe_debug_manifest.json"
  printf '%s\n' "probe_debug_manifest.json" >> "$list_file"

  bundle=$(mktemp "${TMPDIR:-/tmp}/tcpquality-probe-debug.XXXXXX.tar.gz") || {
    rm -f "$list_file"
    return 0
  }
  if ! tar -C "$RESULT_DIR" -czf "$bundle" -T "$list_file" 2>/dev/null; then
    rm -f "$bundle" "$list_file"
    return 0
  fi

  response_file=$(mktemp)
  endpoint="$(report_api_base)/probe-debug/${report_id}.tar.gz"
  if http_code=$(curl -4 -sS --connect-timeout 10 --max-time 30 --retry 2 \
    -o "$response_file" -w '%{http_code}' \
    -H 'Content-Type: application/gzip' \
    --data-binary "@$bundle" "$endpoint" 2>/dev/null); then
    printf '%s\n' "$http_code" > "$RESULT_DIR/probe_debug_upload_http_code.txt"
    cp "$response_file" "$RESULT_DIR/probe_debug_upload_response.json" 2>/dev/null || true
  else
    printf '%s\n' "curl_failed" > "$RESULT_DIR/probe_debug_upload_http_code.txt"
  fi
  rm -f "$bundle" "$list_file" "$response_file"
}

report_upload_error_text() {
  # Remote messages must not emit terminal controls or flood the TUI.
  LC_ALL=C tr -d '\000-\010\013\014\016-\037\177' |
    tr '\r\n' '  ' | sed 's/[[:space:]][[:space:]]*/ /g' | cut -c1-240
}

show_report_upload_failure() {
  local csv="$1" http_code="${2:-000}" curl_status="$3" curl_err="$4" response_file="$5" reason=""
  if [ "$curl_status" -ne 0 ]; then
    echo -e "  ${YELLOW}[!] SVG 报告上传失败（curl $curl_status），本地 CSV 已保留${NC}"
    reason=$(report_upload_error_text < "$curl_err")
  else
    echo -e "  ${YELLOW}[!] SVG 报告上传失败（HTTP $http_code），本地 CSV 已保留${NC}"
    reason=$(sed -nE 's/.*"(error|message)"[[:space:]]*:[[:space:]]*"([^"]+)".*/\2/p' "$response_file" |
      head -1 | report_upload_error_text)
    if [ -z "$reason" ] && [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
      reason="接口响应未包含有效报告链接"
    fi
  fi
  printf '    上传接口：%s\n' "$REPORT_API"
  [ -z "$reason" ] || printf '    原因：%s\n' "$reason"
  printf '    本地 CSV：%s\n' "$csv"
  return 0
}

upload_report() {
  local csv="$1" report_time="${2:-}" response_file curl_err http_code curl_status=0 report_id report_url today_uses total_uses rank_updated rank_reject_reason rank_finished_at
  local rank_headers=()
  if ! command -v curl &>/dev/null; then
    echo -e "  ${YELLOW}[!] 依赖不完整，已跳过 SVG 报告上传${NC}"
    return
  fi
  if [ ! -f "$csv" ] || [ ! -r "$csv" ]; then
    echo -e "  ${YELLOW}[!] 本地 CSV 文件无法读取，已跳过 SVG 报告上传${NC}"
    printf '    本地 CSV：%s\n' "$csv"
    return 0
  fi
  if grep -qE '^(Speedtest|三网单线程速度),' "$csv" 2>/dev/null; then
    ensure_public_ips_for_rank
  fi
  if [ -n "${RANK_SESSION_ID:-}" ] && [ -n "${RANK_SESSION_TOKEN:-}" ]; then
    rank_headers+=(-H "X-TcpQuality-Rank-Session: $RANK_SESSION_ID")
    rank_headers+=(-H "X-TcpQuality-Rank-Token: $RANK_SESSION_TOKEN")
    rank_headers+=(-H "X-TcpQuality-Rank-Started-At: ${RANK_SESSION_STARTED_AT:-}")
    rank_headers+=(-H "X-TcpQuality-Rank-Expires-At: ${RANK_SESSION_EXPIRES_AT:-}")
    rank_headers+=(-H "X-TcpQuality-Rank-Session-IPv4: ${RANK_SESSION_IP4:-}")
  fi
  if [ -n "${SPEEDTEST_RANK_DISABLED_REASON:-}" ]; then
    rank_headers+=(-H "X-TcpQuality-Rank-Disabled-Reason: $SPEEDTEST_RANK_DISABLED_REASON")
  fi

  response_file=$(mktemp)
  curl_err=$(mktemp)
  if [ "$DEBUG_MODE" -eq 1 ] && [ -f "$csv" ]; then
    cp "$csv" "$RESULT_DIR/report_upload.csv" 2>/dev/null || true
  fi
  rank_finished_at=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
  if http_code=$(curl -4 -sS --connect-timeout 10 --max-time 30 --retry 2 \
    -o "$response_file" -w '%{http_code}' \
    -H 'Content-Type: text/csv; charset=utf-8' \
    -H "X-Report-Time: $report_time" \
    -H "X-TcpQuality-Public-IPv4: ${IPV4_PUBLIC:-}" \
    -H "X-TcpQuality-Public-IPv6: ${IPV6_PUBLIC:-}" \
    -H "X-TcpQuality-Rank-Finished-At: $rank_finished_at" \
    "${rank_headers[@]}" \
    --data-binary "@$csv" "$REPORT_API" 2>"$curl_err"); then
    curl_status=0
  else
    curl_status=$?
    show_report_upload_failure "$csv" "$http_code" "$curl_status" "$curl_err" "$response_file"
    if [ "$DEBUG_MODE" -eq 1 ]; then
      cp "$response_file" "$RESULT_DIR/report_upload_response.json" 2>/dev/null || true
      cp "$curl_err" "$RESULT_DIR/report_upload_curl.err" 2>/dev/null || true
      printf '%s\n' "${http_code:-000}" > "$RESULT_DIR/report_upload_http_code.txt"
      printf '%s\n' "$curl_status" > "$RESULT_DIR/report_upload_curl_status.txt"
    fi
    rm -f "$response_file" "$curl_err"
    return
  fi
  if [ "$DEBUG_MODE" -eq 1 ]; then
    cp "$response_file" "$RESULT_DIR/report_upload_response.json" 2>/dev/null || true
    printf '%s\n' "$http_code" > "$RESULT_DIR/report_upload_http_code.txt"
  fi

  if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
    report_id=$(sed -nE 's/.*"id":"([^"]+)".*/\1/p' "$response_file" | head -1)
    report_url=$(sed -nE 's/.*"url":"([^"]+)".*/\1/p' "$response_file" | head -1)
    today_uses=$(sed -nE 's/.*"todayUses":([0-9]+).*/\1/p' "$response_file" | head -1)
    total_uses=$(sed -nE 's/.*"totalUses":([0-9]+).*/\1/p' "$response_file" | head -1)
    rank_updated=$(sed -nE 's/.*"rankUpdated":(true|false).*/\1/p' "$response_file" | head -1)
    rank_reject_reason=$(sed -nE 's/.*"rankRejectReason":"([^"]*)".*/\1/p' "$response_file" | head -1)
  fi
  if [ -n "$report_id" ]; then
    upload_route_trace_bundles "$report_id"
    upload_speedtest_debug_bundle "$report_id"
    upload_probe_debug_bundle "$report_id"
  fi
  if [ -n "$report_url" ]; then
    echo -e "  ${NC}报告链接：${UNDERLINE}${report_url}${NC}"
    if [ -n "$today_uses" ] && [ -n "$total_uses" ]; then
      echo -e "  ${DIM}今日TCP脚本使用次数：${today_uses}；总使用次数：${total_uses}。感谢使用ibsgss网络质量检测脚本！${NC}"
    fi
    if [ "$DEBUG_MODE" -eq 1 ] && [ "$rank_updated" = "false" ] && [ -n "$rank_reject_reason" ]; then
      echo -e "  ${YELLOW}[!] 排名未更新：${rank_reject_reason}${NC}"
    fi
  else
    show_report_upload_failure "$csv" "$http_code" 0 "$curl_err" "$response_file"
  fi
  rm -f "$response_file" "$curl_err"
}

append_server_asn_meta() {
  local ip_file="$1" map_file="$2" response_file
  [ -s "$ip_file" ] || return 0
  response_file=$(mktemp)
  if curl -4 -fsSL --connect-timeout 5 --max-time 20 \
      -X POST -H 'content-type: text/plain; charset=utf-8' \
      --data-binary "@$ip_file" "$ROUTE_ASN_API" > "$response_file" 2>/dev/null; then
    awk -F'\t' '
      NR == 1 { next }
      {
        ip = tolower($1)
        asn = $2
        owner = $3
        sub(/^[Aa][Ss]/, "", asn)
        gsub(/[|\r\n]+/, " ", owner)
        if (ip ~ /^[0-9A-Fa-f:.]+$/ && asn ~ /^[0-9]+$/) print ip "|" asn "|" owner
      }
    ' "$response_file" >> "$map_file"
  fi
  rm -f "$response_file"
}

request_rank_session() {
  local response_file session_id token started_at expires_at session_ip4
  RANK_SESSION_ID=""
  RANK_SESSION_TOKEN=""
  RANK_SESSION_STARTED_AT=""
  RANK_SESSION_EXPIRES_AT=""
  RANK_SESSION_IP4=""
  command -v curl &>/dev/null || return 1

  response_file=$(mktemp)
  if ! curl -4 -fsS --connect-timeout 5 --max-time 15 \
    -H "X-TcpQuality-Public-IPv4: ${IPV4_PUBLIC:-}" \
    -H "X-TcpQuality-Public-IPv6: ${IPV6_PUBLIC:-}" \
    -o "$response_file" "$RANK_SESSION_API" >/dev/null 2>&1; then
    if [ "$DEBUG_MODE" -eq 1 ]; then
      cp "$response_file" "$RESULT_DIR/rank_session_response.json" 2>/dev/null || true
    fi
    rm -f "$response_file"
    return 1
  fi
  if [ "$DEBUG_MODE" -eq 1 ]; then
    cp "$response_file" "$RESULT_DIR/rank_session_response.json" 2>/dev/null || true
  fi

  session_id=$(sed -nE 's/.*"sessionId":"([^"]+)".*/\1/p' "$response_file" | head -1)
  token=$(sed -nE 's/.*"token":"([^"]+)".*/\1/p' "$response_file" | head -1)
  started_at=$(sed -nE 's/.*"startedAt":"([^"]+)".*/\1/p' "$response_file" | head -1)
  expires_at=$(sed -nE 's/.*"expiresAt":"([^"]+)".*/\1/p' "$response_file" | head -1)
  session_ip4=$(sed -nE 's/.*"sessionIp4":"([^"]+)".*/\1/p' "$response_file" | head -1)
  rm -f "$response_file"
  [ -n "$session_id" ] && [ -n "$token" ] || return 1
  RANK_SESSION_ID="$session_id"
  RANK_SESSION_TOKEN="$token"
  RANK_SESSION_STARTED_AT="$started_at"
  RANK_SESSION_EXPIRES_AT="$expires_at"
  RANK_SESSION_IP4="$session_ip4"
  return 0
}

load_remote_speedtest_nodes() {
  local tmp url sep line type family prov isp host ip port target backup_host backup_ip backup_port backup_target region
  local loaded_ct=0 loaded_cu=0 loaded_cm=0
  local ct_candidates="" cu_candidates="" cm_candidates=""
  [ "$SPEEDTEST_TOS_REMOTE_LOADED" -eq 1 ] && return 0
  command -v curl &>/dev/null || return 1

  tmp=$(mktemp)
  sep="?"
  [[ "$GET_NODES_URL" == *"?"* ]] && sep="&"
  url="${GET_NODES_URL}${sep}format=tsv&scope=tos"
  if ! curl -fsSL --connect-timeout 5 --max-time 30 "$url" > "$tmp" 2>/dev/null; then
    rm -f "$tmp"
    return 1
  fi

  while IFS= read -r line; do
    line=${line//$'\t'/'|'}
    IFS='|' read -r type family prov isp host ip port target backup_host backup_ip backup_port backup_target <<< "$line"
    [ "$type" = "type" ] && continue
    [ "$family" = "4" ] || continue
    [ -n "$ip" ] || continue
    case "$type" in
      tos|tosutil|speedtest) ;;
      *) continue ;;
    esac
    region="cn-beijing"
    case "$target" in
      *cn-shanghai*) region="cn-shanghai" ;;
      *cn-guangzhou*) region="cn-guangzhou" ;;
      *cn-beijing*) region="cn-beijing" ;;
    esac
    case "$isp" in
      电信|CT|ChinaTelecom|chinatelecom)
        SPEEDTEST_TOS_CT_IP="$ip"
        SPEEDTEST_TOS_CT_CITY="${prov:-北京}"
        ct_candidates+="${ct_candidates:+$'\n'}$ip|${prov:-北京}|$region"
        loaded_ct=1
        ;;
      联通|CU|ChinaUnicom|chinaunicom)
        SPEEDTEST_TOS_CU_IP="$ip"
        SPEEDTEST_TOS_CU_CITY="${prov:-北京}"
        cu_candidates+="${cu_candidates:+$'\n'}$ip|${prov:-北京}|$region"
        loaded_cu=1
        ;;
      移动|CM|ChinaMobile|chinamobile)
        SPEEDTEST_TOS_CM_IP="$ip"
        SPEEDTEST_TOS_CM_CITY="${prov:-北京}"
        cm_candidates+="${cm_candidates:+$'\n'}$ip|${prov:-北京}|$region"
        loaded_cm=1
        ;;
    esac
  done < "$tmp"
  rm -f "$tmp"

  if [ "$loaded_ct" -eq 1 ] || [ "$loaded_cu" -eq 1 ] || [ "$loaded_cm" -eq 1 ]; then
    [ -n "$ct_candidates" ] && SPEEDTEST_TOS_CT_CANDIDATES="$ct_candidates"
    [ -n "$cu_candidates" ] && SPEEDTEST_TOS_CU_CANDIDATES="$cu_candidates"
    [ -n "$cm_candidates" ] && SPEEDTEST_TOS_CM_CANDIDATES="$cm_candidates"
    SPEEDTEST_TOS_REMOTE_LOADED=1
    return 0
  fi
  return 1
}

load_remote_applecdn6_nodes() {
  local tmp url sep line type family prov isp host ip port target backup_host backup_ip backup_port backup_target label
  local local_index existing existing_label
  [ "$SPEEDTEST_APPLECDN6_REMOTE_LOADED" -eq 1 ] && return 0
  command -v curl &>/dev/null || return 1

  tmp=$(mktemp)
  sep="?"
  [[ "$GET_NODES_URL" == *"?"* ]] && sep="&"
  url="${GET_NODES_URL}${sep}format=tsv&scope=apple6"
  if ! curl -fsSL --connect-timeout 5 --max-time 30 "$url" > "$tmp" 2>/dev/null; then
    rm -f "$tmp"
    return 1
  fi

  SPEEDTEST_APPLECDN6_NODES=()
  while IFS= read -r line; do
    line=${line//$'\t'/'|'}
    IFS='|' read -r type family prov isp host ip port target backup_host backup_ip backup_port backup_target <<< "$line"
    [ "$type" = "type" ] && continue
    [ "$type" = "applecdn" ] || continue
    [ "$family" = "6" ] || continue
    [ "$isp" = "移动" ] || continue
    is_valid_ipv6 "$ip" || continue
    case "$prov" in
      深圳) label="深圳移动" ;;
      重庆) label="重庆移动" ;;
      *) continue ;;
    esac
    local_index=0
    for existing in "${SPEEDTEST_APPLECDN6_NODES[@]}"; do
      existing_label=${existing%%|*}
      if [ "$existing_label" = "$label" ]; then
        SPEEDTEST_APPLECDN6_NODES[$local_index]="${existing}|$ip"
        break
      fi
      local_index=$((local_index + 1))
    done
    [ "$local_index" -lt "${#SPEEDTEST_APPLECDN6_NODES[@]}" ] || \
      SPEEDTEST_APPLECDN6_NODES+=("$label|$ip")
  done < "$tmp"
  rm -f "$tmp"
  [ "${#SPEEDTEST_APPLECDN6_NODES[@]}" -gt 0 ] || return 1
  SPEEDTEST_APPLECDN6_REMOTE_LOADED=1
  return 0
}
