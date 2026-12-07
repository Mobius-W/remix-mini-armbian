#!/bin/bash
set -u
install -m 0755 /root/kodi-prime-watch.sh.sh /usr/local/bin/kodi-prime-watch.sh 2>/dev/null || {
  tr -d '\r' < /root/kodi-prime-watch.sh > /usr/local/bin/kodi-prime-watch.sh
  chmod 0755 /usr/local/bin/kodi-prime-watch.sh
}

cat > /etc/systemd/system/kodi-prime-watch.service <<'EOF'
[Unit]
Description=Keep Kodi DRM PRIME hardware decoding enabled
After=kodi.service
Wants=kodi.service

[Service]
Type=simple
ExecStart=/usr/local/bin/kodi-prime-watch.sh
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now kodi-prime-watch.service
sleep 5
echo "status: $(systemctl is-active kodi-prime-watch)"
systemctl status kodi-prime-watch --no-pager | tail -5
echo -n "setting now: "
curl -s -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"Settings.GetSettingValue","params":{"setting":"videoplayer.useprimedecoder"}}' \
  http://127.0.0.1:8080/jsonrpc; echo
