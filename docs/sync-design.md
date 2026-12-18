# Personal synchronization

Scope: todos, diary/events/captures, notebook entries, reminder rules. Device settings,
AI keys, local file contents, chat history, snoozes and undo logs stay on their device.
References to local files can sync, but the files themselves are not uploaded.

The server is independent from x-ui/Xray: dedicated port 18443, dedicated Unix user,
SQLite WAL database, 20% of one CPU and 192 MiB memory limit. No Docker, reverse-proxy
changes, package upgrades, changes to 443, or changes to existing firewall policies.
TLS uses a private certificate trusted only by paired clients; no certificate checks
are bypassed. A random bearer credential is never embedded in source or an APK.

All accepted revisions and rejected conflicting versions are retained by the server.
Clients retain an acknowledged baseline, cursor, idempotent pending operations and
deletion tombstones. Initial pairing merges by ID; an empty client never deletes
server data. Disjoint fields can merge, same-field edits and edit/delete collisions
require a user choice. Completion status/date/archive fields are one logical group.

Before applying remote changes clients save a local backup and a durable apply
journal. Interrupted applies recover before the UI loads. User edits while a request
is in flight are preserved. Incoming changes wait while content editors/dialogs are
open; local edits can still upload. Clearing a local workspace first disconnects
sync, so it cannot erase other devices. Disconnecting keeps local content.

Daily server snapshots use SQLite's online backup API; fourteen snapshots are kept.
Local pre-sync recovery snapshots are separate from daily automatic backups. The
server is the online copy, not an independent off-site backup; deployment copies and
the pre-migration export are also kept on the Windows computer.
