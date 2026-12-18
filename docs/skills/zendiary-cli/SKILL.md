---
name: zendiary-cli
description: Use when reading, diffing, syncing course updates, or modifying ZenDiary tasks, events, notes, and reminders via the official `zd` CLI (`bin/zd.dart`).
---

# ZenDiary CLI (`zd`)

Use the official `zd` CLI instead of writing ad-hoc Hive scripts or editing `.hive` files directly.

## Command Invocation

Always invoke `zd` using the bundled Dart toolchain:

```powershell
D:\zendiary\tmp\flutter\bin\dart.bat run bin/zd.dart [--data-dir <path>] [--pretty] <command>
```

- When `--data-dir` is omitted, `zd` checks `ZENDIARY_DATA_DIR`, then the configured ZenDiary data directory in `shared_preferences.json`, then `Documents`.
- If ZenDiary desktop is running, `zd` automatically detects `.zendiary_bridge.json` and routes commands over the authenticated loopback bridge (`live_bridge`), updating the UI and reminder schedules immediately.
- If ZenDiary is closed, `zd` falls back to `offline` mode with the exact same validation, reminder linkage, automatic backup (`zendiary_backups/before_cli/`), and unified `agent_cli` change log.

## Mandatory Workflow

1. **Check mode & inspect current items**:
   ```powershell
   D:\zendiary\tmp\flutter\bin\dart.bat run bin/zd.dart status --pretty
   D:\zendiary\tmp\flutter\bin\dart.bat run bin/zd.dart list --type todo --status active --pretty
   D:\zendiary\tmp\flutter\bin\dart.bat run bin/zd.dart list --type todo --course CS2310 --pretty
   ```
2. **Write a JSON spec file** (or pipe via stdin `-`) using one of the two schemas below.
3. **Dry-run diff first (NEVER writes)**:
   ```powershell
   D:\zendiary\tmp\flutter\bin\dart.bat run bin/zd.dart diff spec.json --pretty
   ```
4. **Apply only after verifying the diff** (`--yes` is required; omitting `--yes` exits with code `2` and prints the preview):
   ```powershell
   D:\zendiary\tmp\flutter\bin\dart.bat run bin/zd.dart apply spec.json --yes --pretty
   ```
5. **Inspect or undo**:
   ```powershell
   D:\zendiary\tmp\flutter\bin\dart.bat run bin/zd.dart history --source agent_cli --pretty
   D:\zendiary\tmp\flutter\bin\dart.bat run bin/zd.dart undo <changeId> --pretty
   ```

## Spec Schemas

### Mode A: `course_update` (Updating Existing Course Tasks)
Use when syncing/verifying existing course tasks from Canvas/Pearson/syllabus. **Never overwrites** `isCompleted`, `completedAt`, `context.progress`, `context.nextStep`, `scheduledAt`, or `attentionDate`.

```json
{
  "mode": "course_update",
  "updates": [
    {
      "id": "<existing-todo-id>",
      "title": "[CS2310] Assignment 2",
      "opensAt": "2026-12-15T09:00:00+08:00",
      "deadline": "2026-12-22T23:59:00+08:00",
      "course": "CS2310",
      "informationStatus": "confirmed",
      "verifiedAt": "2026-12-14T21:00:00+08:00",
      "sourceUrl": "https://canvas.cityu.edu.hk/...",
      "sourceNote": "Checked Canvas assignment page"
    }
  ]
}
```

- Allowed keys per update: `id`, `title`, `opensAt`, `deadline`, `course`, `informationStatus` (`unverified` | `tentative` | `confirmed` | `awaiting`), `verifiedAt`, `sourceUrl`, `sourceNote`.
- If a confirmed task's `title`, `opensAt`, or `deadline` changes, supply a new `verifiedAt` (or set `informationStatus` to `unverified`/`tentative`).

### Mode B: `operations` (Creating or Modifying Items & Reminders)
Supported `action`s: `create_item`, `update_item`, `archive_item`, `create_reminder`, `update_reminder`, `archive_reminder`.

```json
{
  "mode": "operations",
  "operations": [
    {
      "action": "create_item",
      "args": {
        "type": "todo",
        "title": "[CS2310] Quiz 3",
        "category": "CS2310",
        "taskKind": "timed",
        "opensAt": "2026-12-16T10:00:00+08:00",
        "deadline": "2026-12-16T11:00:00+08:00",
        "tags": ["CS2310", "Quiz"]
      }
    }
  ]
}
```

## Safety Rules

- NEVER modify `.hive` or `.zendiary_bridge.json` files directly.
- NEVER print or copy the token inside `.zendiary_bridge.json`.
- ALWAYS run `zd diff` before `zd apply --yes`.
- Every `zd apply --yes` change appears in the App's unified Change History under **外部 Agent** (`agent_cli`) and can be undone via the UI or `zd undo <changeId>`.
