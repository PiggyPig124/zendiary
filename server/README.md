# ZenDiary personal sync server

Python 3.12+ and its standard library only. SQLite WAL, authenticated HTTPS,
field-level optimistic concurrency, durable idempotency, conflict history and
deletion tombstones. This is a private single-workspace service, not a public
multi-tenant registration service.

The deployed instance listens on **18443**, independently from the existing
x-ui/Xray services on 443/16899/2096. Its Unix user is `zendiary-sync`, code is
in `/opt/zendiary-sync`, configuration and TLS material in `/etc/zendiary-sync`,
and database/backups in `/var/lib/zendiary-sync`. The service is limited to
192 MiB memory, 20% of one CPU, and 24 tasks. No Docker, package upgrades,
reverse-proxy replacement or existing firewall changes were needed.

## Pairing

Use Settings → Device sync on an already paired client to copy a connection
code and paste it on another device. It contains the endpoint, a random private
workspace credential and the pinned TLS certificate. Do not commit it to source
or embed it in an APK. The server stores only the credential's SHA-256 digest.
Clients trust that certificate exclusively and still validate its IP SAN and
expiry; there is no accept-all certificate callback. The deployed certificate
expires on 2029-02-17 UTC; replace the certificate and re-pair devices before
expiry, or introduce a managed domain/certificate renewal scheme.

## Operation

```sh
systemctl status zendiary-sync --no-pager
systemctl list-timers zendiary-sync-backup.timer --no-pager
runuser -u zendiary-sync -- python3 /opt/zendiary-sync/sync_server.py --config /etc/zendiary-sync/config.json --backup
```

The backup timer runs daily with a random delay up to fifteen minutes. Fourteen
consistent SQLite snapshots are retained; the startup also takes a snapshot.
Validate a snapshot using SQLite `PRAGMA integrity_check`. Copy snapshots to a
separate machine as well: a snapshot on the VPS alone is not protection against
loss of the entire VPS. An initial verified snapshot is also stored with the
Windows pre-sync backup.

For code updates, back up first, replace only `/opt/zendiary-sync/sync_server.py`
and restart **zendiary-sync**, preserving its existing configuration and TLS key.
`install.sh` is a first-install script and refuses to overwrite existing credentials.
Do not stop/restart x-ui or Xray for a sync-server update.

Restore a database only while the sync service is stopped, retaining the old
database and its WAL files for recovery. A client whose cursor is ahead of a
restored server pauses rather than silently clearing or reseeding data; review
and reconnect deliberately. Removing records does not remove tombstones/history,
which are needed for offline clients and recovery.

## Checks

```sh
python3 -m unittest discover -s server -v
flutter test test/sync_service_test.dart test/sync_panel_test.dart
```

The public `/health` route contains only a service/protocol identifier. All data
access is authenticated through `/v1/sync`. Request bodies and tokens are not
logged. The service accepts only the four content boxes; settings, AI keys,
chat history and files are not accepted as synchronized records.
