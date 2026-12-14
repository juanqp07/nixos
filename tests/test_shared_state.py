import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
SHARED_STATE = REPO_ROOT / "scripts" / "shared-state.sh"


class SharedStateTests(unittest.TestCase):
    def make_root_owned_file(self, path, group_id):
        if os.geteuid() == 0:
            os.chown(path, 0, group_id)
            os.chmod(path, 0o600)
            return

        sudo = shutil.which("sudo")
        if sudo is None:
            self.skipTest("Root ownership simulation requires sudo.")

        subprocess.run(
            [sudo, "-n", "chown", f"0:{group_id}", str(path)],
            check=True,
            capture_output=True,
            text=True,
        )
        subprocess.run(
            [sudo, "-n", "chmod", "0600", str(path)],
            check=True,
            capture_output=True,
            text=True,
        )

    def test_replaces_root_owned_0600_file_with_group_writable_state(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            directory = Path(temporary_directory)
            os.chmod(directory, 0o2770)
            target = directory / "approved-config-rev"
            target.write_text("old-revision\n", encoding="utf-8")
            group_id = directory.stat().st_gid
            self.make_root_owned_file(target, group_id)

            revision = "a" * 40
            result = subprocess.run(
                [
                    "bash",
                    "-c",
                    'source "$1"; write_shared_state_file "$2" "$3"',
                    "shared-state-test",
                    str(SHARED_STATE),
                    str(target),
                    revision,
                ],
                check=False,
                capture_output=True,
                text=True,
            )

            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(target.read_text(encoding="utf-8"), f"{revision}\n")
            self.assertEqual(target.stat().st_uid, os.geteuid())
            self.assertEqual(target.stat().st_gid, group_id)
            self.assertEqual(stat.S_IMODE(target.stat().st_mode), 0o660)
            self.assertEqual(list(directory.iterdir()), [target])


if __name__ == "__main__":
    unittest.main()
