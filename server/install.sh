#!/bin/sh
set -eu
cd "$(dirname "$0")"
test "$(id -u)" = 0
test ! -e /etc/zendiary-sync/config.json || { echo 'Existing sync installation: refusing to overwrite credentials'; exit 1; }
test -f token.sha256
if ss -lntH | awk '{print $4}' | grep -q ':18443$'; then echo 'Port 18443 already occupied'; exit 1; fi
python3 -m unittest -v test_sync_server
id zendiary-sync >/dev/null 2>&1 || useradd --system --home-dir /var/lib/zendiary-sync --shell /usr/sbin/nologin zendiary-sync
install -d -m 755 /opt/zendiary-sync
install -m 644 sync_server.py /opt/zendiary-sync/sync_server.py
install -d -m 750 -o root -g zendiary-sync /etc/zendiary-sync
install -d -m 700 -o zendiary-sync -g zendiary-sync /var/lib/zendiary-sync
umask 077
openssl req -x509 -newkey rsa:3072 -sha256 -nodes -days 825 \
  -keyout /etc/zendiary-sync/server.key -out /etc/zendiary-sync/server.pem \
  -subj '/CN=ZenDiary private sync' -addext 'subjectAltName=IP:72.11.130.231' \
  -addext 'basicConstraints=critical,CA:TRUE' >/dev/null 2>&1
python3 - <<'PY'
import json
from pathlib import Path
digest = Path('token.sha256').read_text().strip()
assert len(digest) == 64 and all(c in '0123456789abcdef' for c in digest)
config = dict(host='0.0.0.0', port=18443, token_sha256=digest,
              database='/var/lib/zendiary-sync/sync.sqlite3', backups='/var/lib/zendiary-sync/backups',
              certificate='/etc/zendiary-sync/server.pem', private_key='/etc/zendiary-sync/server.key')
Path('/etc/zendiary-sync/config.json').write_text(json.dumps(config))
PY
chown root:zendiary-sync /etc/zendiary-sync/*
chmod 640 /etc/zendiary-sync/*
install -m 644 zendiary-sync.service zendiary-sync-backup.service zendiary-sync-backup.timer /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now zendiary-sync.service zendiary-sync-backup.timer
systemctl is-active zendiary-sync.service
openssl x509 -in /etc/zendiary-sync/server.pem -noout -fingerprint -sha256 -enddate
