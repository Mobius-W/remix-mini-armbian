#!/bin/bash
# kodi-prime-watch.sh — 保证 Kodi 运行期间 videoplayer.useprimedecoder=true
# 原因：该设置被 Kodi 当作"不可见/默认项"，启动时会被写回 false 且无法持久化，
#       而 DRM PRIME 解码器只有在它为 true 时才会被创建。
URL=http://127.0.0.1:8080/jsonrpc
HDR='Content-Type: application/json'

get_val() {
  curl -s -m 3 -H "$HDR" \
    -d '{"jsonrpc":"2.0","id":1,"method":"Settings.GetSettingValue","params":{"setting":"videoplayer.useprimedecoder"}}' \
    "$URL" 2>/dev/null
}
set_val() {
  curl -s -m 3 -H "$HDR" \
    -d '{"jsonrpc":"2.0","id":1,"method":"Settings.SetSettingValue","params":{"setting":"videoplayer.useprimedecoder","value":true}}' \
    "$URL" 2>/dev/null
}

while true; do
  v=$(get_val)
  case "$v" in
    *'"value":true'*)
      sleep 60
      ;;
    *'"value":false'*)
      if set_val | grep -q '"result":true'; then
        logger -t kodi-prime "re-enabled videoplayer.useprimedecoder"
      fi
      sleep 60
      ;;
    *)
      # RPC 还没起来（Kodi 启动中）或超时，快速重试
      sleep 5
      ;;
  esac
done
