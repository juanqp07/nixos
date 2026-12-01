"""Offline tests for the coordinated Arcane Manager and Agent updater."""

from __future__ import annotations

import importlib.util
import io
import unittest
from pathlib import Path
from unittest.mock import patch
from urllib.request import Request

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "update-arcane-release.py"
SPEC = importlib.util.spec_from_file_location("update_arcane_release", SCRIPT)
if SPEC is None or SPEC.loader is None:
    raise RuntimeError(f"Could not load Arcane updater from {SCRIPT}")

update_arcane = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(update_arcane)

OLD_DIGEST = "sha256:" + "a" * 64
NEW_DIGEST = "sha256:" + "b" * 64
MANAGER_SAMPLE = (
    "    arcane = {\n"
    "      # Stable release represented by this digest: v3.1.1\n"
    f'      image = "ghcr.io/getarcaneapp/manager:latest@{OLD_DIGEST}";\n'
    "      autoStart = true;\n"
    "    };\n"
)
AGENT_SAMPLE = (
    "      containers.arcane-agent = {\n"
    f'        image = "ghcr.io/getarcaneapp/agent:v3.1.1@{OLD_DIGEST}";\n'
    "        autoStart = true;\n"
    "      };\n"
)


class ArcaneVersionTests(unittest.TestCase):
    def test_parse_stable_semver(self) -> None:
        self.assertEqual(update_arcane.parse_version("v3.1.1"), (3, 1, 1))

    def test_rejects_prerelease_and_invalid_versions(self) -> None:
        for tag in ("v3.1.1-rc.1", "3.1.1", "latest", "v3.1"):
            with self.subTest(tag=tag), self.assertRaises(update_arcane.UpdateError):
                update_arcane.parse_version(tag)

    def test_selects_newest_release_within_current_major(self) -> None:
        self.assertEqual(
            update_arcane.select_latest_same_major_release(
                "v3.1.1",
                ["v4.0.0", "v3.1.2", "v3.2.0", "v3.1.9", "v3.0.8"],
            ),
            "v3.2.0",
        )

    def test_does_not_cross_major_version(self) -> None:
        self.assertEqual(
            update_arcane.select_latest_same_major_release(
                "v3.1.1",
                ["v4.0.0", "v5.0.0", "v3.1.1"],
            ),
            "v3.1.1",
        )

    def test_ignores_non_semver_release_tags(self) -> None:
        self.assertEqual(
            update_arcane.select_latest_same_major_release(
                "v3.1.1",
                ["latest", "next", "v3.1.2-rc.1", "v3.1.2"],
            ),
            "v3.1.2",
        )

    def test_manager_and_agent_must_start_on_same_release(self) -> None:
        update_arcane.assert_versions_aligned("v3.1.1", "v3.1.1")
        with self.assertRaisesRegex(update_arcane.UpdateError, "not aligned"):
            update_arcane.assert_versions_aligned("v3.1.1", "v3.0.1")


class ArcaneManagerTests(unittest.TestCase):
    def test_reads_version_marker_and_manager_digest(self) -> None:
        self.assertEqual(update_arcane.read_release_marker(MANAGER_SAMPLE), "v3.1.1")
        self.assertEqual(
            update_arcane.read_manager_digest(MANAGER_SAMPLE), OLD_DIGEST
        )

    def test_updates_version_marker(self) -> None:
        updated = update_arcane.replace_release_marker(MANAGER_SAMPLE, "v3.2.0")
        self.assertIn("# Stable release represented by this digest: v3.2.0", updated)
        self.assertIn(f"manager:latest@{OLD_DIGEST}", updated)

    def test_updates_only_manager_digest(self) -> None:
        updated = update_arcane.replace_manager_digest(MANAGER_SAMPLE, NEW_DIGEST)
        self.assertIn(f"manager:latest@{NEW_DIGEST}", updated)
        self.assertIn("# Stable release represented by this digest: v3.1.1", updated)
        self.assertNotIn(OLD_DIGEST, updated)

    def test_rejects_invalid_manager_digest(self) -> None:
        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.replace_manager_digest(MANAGER_SAMPLE, "not-a-digest")

    def test_rejects_missing_or_duplicate_manager_pins(self) -> None:
        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.read_release_marker("services.arcane.enable = true;\n")
        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.read_release_marker(MANAGER_SAMPLE + MANAGER_SAMPLE)
        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.read_manager_digest("services.arcane.enable = true;\n")
        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.read_manager_digest(MANAGER_SAMPLE + MANAGER_SAMPLE)


class ArcaneAgentTests(unittest.TestCase):
    def test_reads_agent_tag_and_digest(self) -> None:
        self.assertEqual(
            update_arcane.read_agent_image(AGENT_SAMPLE),
            ("v3.1.1", OLD_DIGEST),
        )

    def test_updates_agent_tag_and_digest_together(self) -> None:
        updated = update_arcane.replace_agent_image(
            AGENT_SAMPLE, "v3.2.0", NEW_DIGEST
        )
        self.assertIn(
            f"ghcr.io/getarcaneapp/agent:v3.2.0@{NEW_DIGEST}",
            updated,
        )
        self.assertNotIn(OLD_DIGEST, updated)
        self.assertIn("autoStart = true;", updated)

    def test_rejects_invalid_agent_digest_or_version(self) -> None:
        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.replace_agent_image(AGENT_SAMPLE, "v3.2.0", "not-a-digest")
        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.replace_agent_image(AGENT_SAMPLE, "next", NEW_DIGEST)

    def test_rejects_missing_or_duplicate_agent_pins(self) -> None:
        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.read_agent_image("services.arcane.enable = true;\n")
        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.read_agent_image(AGENT_SAMPLE + AGENT_SAMPLE)


class GitHubReleaseApiTests(unittest.TestCase):
    def test_fetches_only_published_stable_semver_releases(self) -> None:
        payload = (
            b'[{"tag_name":"v3.2.0","draft":false,"prerelease":false},'
            b'{"tag_name":"v3.3.0-rc.1","draft":false,"prerelease":true},'
            b'{"tag_name":"v4.0.0","draft":true,"prerelease":false},'
            b'{"tag_name":"next","draft":false,"prerelease":false}]'
        )
        response = io.BytesIO(payload)
        with patch.object(update_arcane, "urlopen", return_value=response) as mocked:
            self.assertEqual(update_arcane.fetch_stable_releases(), ["v3.2.0"])
        request = mocked.call_args.args[0]
        self.assertIsInstance(request, Request)
        self.assertEqual(
            request.full_url,
            "https://api.github.com/repos/getarcaneapp/arcane/releases?per_page=100",
        )
        self.assertEqual(mocked.call_args.kwargs["timeout"], 20)


if __name__ == "__main__":
    unittest.main()
