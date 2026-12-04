import os
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
UPDATER = REPO_ROOT / "scripts" / "nix-stable-package-update.sh"
COMPONENTS = ("kernel", "kernel-modules", "initrd", "systemd")
STABLE_REV = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"


class StablePackageUpdateTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.flake = self.root / "flake"
        self.flake.mkdir()
        (self.flake / "flake.nix").write_text("{}\n", encoding="utf-8")
        subprocess.run(["git", "init", "-q", str(self.flake)], check=True)
        subprocess.run(
            [
                "git",
                "-C",
                str(self.flake),
                "config",
                "user.email",
                "test@example.invalid",
            ],
            check=True,
        )
        subprocess.run(
            ["git", "-C", str(self.flake), "config", "user.name", "Test"],
            check=True,
        )
        subprocess.run(["git", "-C", str(self.flake), "add", "flake.nix"], check=True)
        subprocess.run(
            ["git", "-C", str(self.flake), "commit", "-qm", "test"],
            check=True,
        )

        self.old = self.root / "old-system"
        self.candidate = self.root / "candidate-system"
        self.next_candidate = self.root / "next-candidate-system"
        self.targets = self.root / "targets"
        self.old.mkdir()
        self.candidate.mkdir()
        self.next_candidate.mkdir()
        self.targets.mkdir()
        for component in COMPONENTS:
            target = self.targets / component
            target.write_text(component, encoding="utf-8")
            (self.old / component).symlink_to(target)
            (self.candidate / component).symlink_to(target)
            (self.next_candidate / component).symlink_to(target)

        self.booted = self.root / "booted-system"
        self.current = self.root / "current-system"
        self.selected = self.root / "selected-system"
        self.booted.symlink_to(self.old)
        self.current.symlink_to(self.old)
        self.selected.symlink_to(self.old)

        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.rebuild_log = self.root / "rebuild.log"
        fake_nix = self.bin / "nix"
        fake_nix.write_text(
            "#!/usr/bin/env bash\n"
            "if [[ \"$1 $2\" == \"flake metadata\" ]]; then\n"
            "  printf '{\"locks\":{\"nodes\":{\"nixpkgs-server-packages\":{\"locked\":{\"rev\":\"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\"}}}}}\\n'\n"
            "elif [[ \"$1\" == \"build\" ]]; then\n"
            "  printf '%s\\n' \"$TEST_CANDIDATE\"\n"
            "else exit 90; fi\n",
            encoding="utf-8",
        )
        fake_nix.chmod(0o755)
        fake_rebuild = self.bin / "nixos-rebuild"
        fake_rebuild.write_text(
            "#!/usr/bin/env bash\nprintf '%s\\n' \"$*\" >> \"$TEST_REBUILD_LOG\"\n",
            encoding="utf-8",
        )
        fake_rebuild.chmod(0o755)

        self.env = os.environ.copy()
        self.env.update(
            {
                "PATH": f"{self.bin}{os.pathsep}{self.env['PATH']}",
                "NIXOS_FLAKE_DIR": str(self.flake),
                "NIXOS_UPDATE_HOST": "atlas",
                "NIXOS_STORE_PREFIX": str(self.root),
                "NIXOS_BOOTED_SYSTEM": str(self.booted),
                "NIXOS_CURRENT_SYSTEM": str(self.current),
                "NIXOS_SELECTED_SYSTEM": str(self.selected),
                "NIXOS_UPDATE_LOCK_FILE": str(self.root / "update.lock"),
                "NIXOS_NIX_BIN": str(fake_nix),
                "NIXOS_REBUILD_BIN": str(fake_rebuild),
                "TEST_CANDIDATE": str(self.candidate),
                "TEST_REBUILD_LOG": str(self.rebuild_log),
            }
        )

    def run_updater(self):
        return subprocess.run(
            ["bash", str(UPDATER)],
            cwd=REPO_ROOT,
            env=self.env,
            capture_output=True,
            text=True,
            check=False,
        )

    def test_applies_packages_when_protected_components_are_unchanged(self):
        result = self.run_updater()
        self.assertEqual(result.returncode, 0, result.stderr)
        rebuild = self.rebuild_log.read_text(encoding="utf-8")
        self.assertIn("switch", rebuild)
        self.assertIn(STABLE_REV, rebuild)

    def test_skips_noop_when_candidate_is_already_running(self):
        self.env["TEST_CANDIDATE"] = str(self.old)

        result = self.run_updater()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("no introduce cambios nuevos", result.stdout)
        self.assertFalse(self.rebuild_log.exists())

    def test_allows_next_update_after_switch_without_reboot(self):
        self.booted.unlink()
        self.booted.symlink_to(self.old)
        self.current.unlink()
        self.current.symlink_to(self.candidate)
        self.selected.unlink()
        self.selected.symlink_to(self.candidate)
        self.env["TEST_CANDIDATE"] = str(self.next_candidate)

        # The booted generation is old but kernel/systemd paths remain equal.
        result = self.run_updater()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("switch", self.rebuild_log.read_text(encoding="utf-8"))

    def test_skips_update_when_kernel_changes(self):
        new_kernel = self.targets / "kernel-new"
        new_kernel.write_text("new kernel", encoding="utf-8")
        (self.candidate / "kernel").unlink()
        (self.candidate / "kernel").symlink_to(new_kernel)

        result = self.run_updater()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("cambia kernel", result.stdout)
        self.assertFalse(self.rebuild_log.exists())

    def test_skips_update_when_manual_reboot_is_pending(self):
        other = self.root / "other-selected"
        other.mkdir()
        self.selected.unlink()
        self.selected.symlink_to(other)

        result = self.run_updater()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("próximo arranque", result.stdout)
        self.assertFalse(self.rebuild_log.exists())

    def test_does_not_apply_when_component_cannot_be_compared(self):
        (self.candidate / "initrd").unlink()

        result = self.run_updater()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no se pudo comparar", result.stderr.lower())
        self.assertFalse(self.rebuild_log.exists())


if __name__ == "__main__":
    unittest.main()
