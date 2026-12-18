import copy
import tempfile
import unittest
from pathlib import Path
from sync_server import Store, merge


class SyncTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.store = Store(Path(self.directory.name) / "sync.db")
        self.index = 0

    def tearDown(self):
        self.directory.cleanup()

    def write(self, value, base=0, device="pc", id="task", box="todo_box_v2"):
        self.index += 1
        op = {"opId": str(self.index), "box": box, "id": id, "baseRevision": base, "data": value}
        payload = {"device": device, "cursor": 0, "changes": [op]}
        return self.store.sync(payload)["acks"][0], payload

    def test_new_device_pulls_without_deleting_server(self):
        self.write({"title": "original", "isCompleted": True, "completedAt": "2026-11-15"})
        result = self.store.sync({"device": "phone", "changes": []})
        self.assertEqual(result["records"][0]["data"]["completedAt"], "2026-11-15")

    def test_idempotent_retries_and_immutable_operation_ids(self):
        first, payload = self.write({"title": "one"})
        second = self.store.sync(payload)["acks"][0]
        self.assertEqual(first, second)
        payload["changes"][0]["data"] = {"title": "changed"}
        with self.assertRaises(ValueError):
            self.store.sync(payload)

    def test_independent_nested_fields_merge(self):
        base = {"title": "task", "context": {"progress": "old", "nextStep": "step"}}
        first, _ = self.write(base)
        pc, phone = copy.deepcopy(base), copy.deepcopy(base)
        pc["context"]["progress"] = "new"
        phone["context"]["nextStep"] = "next"
        self.write(pc, first["record"]["revision"])
        second, _ = self.write(phone, first["record"]["revision"], device="phone")
        self.assertEqual(second["record"]["data"]["context"], {"progress": "new", "nextStep": "next"})

    def test_conflicting_edit_retains_both_versions(self):
        first, _ = self.write({"title": "base"})
        self.write({"title": "pc"}, first["record"]["revision"])
        conflict, _ = self.write({"title": "phone"}, first["record"]["revision"], device="phone")
        self.assertEqual(conflict["status"], "conflict")
        self.assertEqual(conflict["local"]["title"], "phone")
        self.assertEqual(conflict["record"]["data"]["title"], "pc")

    def test_delete_versus_offline_edit_does_not_silently_erase_or_revive(self):
        first, _ = self.write({"title": "base"})
        deleted, _ = self.write(None, first["record"]["revision"])
        conflict, _ = self.write({"title": "offline"}, first["record"]["revision"], device="phone")
        self.assertEqual(conflict["status"], "conflict")
        self.assertIsNone(conflict["record"]["data"])
        resolved, _ = self.write({"title": "explicit restore"}, deleted["record"]["revision"])
        self.assertEqual(resolved["status"], "ok")

    def test_completion_fields_are_atomic(self):
        base = {"isCompleted": False, "completedAt": None, "isArchived": False}
        pc = {**base, "isCompleted": True, "completedAt": "first"}
        phone = {**base, "isArchived": True}
        _, conflicts = merge(base, pc, phone)
        self.assertIn("completion", conflicts)

    def test_settings_credentials_are_never_accepted(self):
        with self.assertRaises(ValueError):
            self.write({"apiKey": "must stay local"}, box="settings_box")

    def test_backup_restores_every_record_and_tombstone(self):
        first, _ = self.write({"title": "keep"})
        self.write(None, first["record"]["revision"])
        backup = self.store.backup(Path(self.directory.name) / "backups")
        restored = Store(backup)
        self.assertIsNone(restored.sync({"device": "new", "changes": []})["records"][0]["data"])
        self.assertTrue(restored.sync({"device": "new", "cursor": 999, "changes": []})["resetRequired"])


if __name__ == "__main__":
    unittest.main()
