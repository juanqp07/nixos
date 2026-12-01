"""Offline tests for the Arcane image updater."""

from __future__ import annotations

import importlib.util
import io
import unittest
from pathlib import Path
from unittest.mock import patch
from urllib.request import Request

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "update-arcane.py"
SPEC = importlib.util.spec_from_file_location("update_arcane", SCRIPT)
if SPEC is None or SPEC.loader is None:
    raise RuntimeError(f"Could not load Arcane updater from {SCRIPT}")

update_arcane = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(update_arcane)

OLD_DIGEST = "sha256:" + "a" * 64
NEW_DIGEST = "sha256:" + "b" * 64
SAMPLE = (
    "    arcane = {\n"
    f'      image = "ghcr.io/getarcaneapp/manager:latest@{OLD_DIGEST}";\n'
    "      autoStart = true;\n"
    "      environment = {\n"
    '        ARCANE_APP_URL = "http://192.168.1.143:3552";\n'
    "      };\n"
    "    };\n"
)


class ArcaneVersionTests(unittest.TestCase):
    def test_parse_stable_semver(self) -> None:
        self.assertEqual(update_arcane.parse_version("v2.17.3"), (2, 17, 3))

    def test_parse_rejects_prerelease_or_missing_prefix(self) -> None:
        for tag in ("v3.0.1-rc.1", "3.0.1", "latest", "v3.0"):
            with self.subTest(tag=tag), self.assertRaises(update_arcane.UpdateError):
                update_arcane.parse_version(tag)

    def test_same_major_release_can_be_updated(self) -> None:
        self.assertEqual(
            update_arcane.update_kind((2, 17, 3), (2, 18, 0)),
            "same-major",
        )

    def test_major_release_requires_manual_migration(self) -> None:
        self.assertEqual(
            update_arcane.update_kind((2, 17, 3), (3, 0, 1)),
            "major",
        )

    def test_older_or_equal_release_is_not_an_update(self) -> None:
        self.assertEqual(
            update_arcane.update_kind((2, 17, 3), (2, 17, 3)),
            "current",
        )
        self.assertEqual(
            update_arcane.update_kind((2, 17, 3), (2, 16, 9)),
            "current",
        )

    def test_selects_newest_release_within_installed_major(self) -> None:
        self.assertEqual(
            update_arcane.select_latest_same_major_release(
                "v2.17.3",
                ["v3.0.1", "v2.18.0", "v2.17.4", "v2.16.9"],
            ),
            "v2.18.0",
        )

    def test_keeps_current_version_when_only_newer_major_exists(self) -> None:
        self.assertEqual(
            update_arcane.select_latest_same_major_release(
                "v2.17.3",
                ["v3.0.1", "v3.0.0", "v2.17.3"],
            ),
            "v2.17.3",
        )

    def test_ignores_non_semver_tags_when_selecting_compatible_release(self) -> None:
        self.assertEqual(
            update_arcane.select_latest_same_major_release(
                "v2.17.3",
                ["latest", "v3.0.1", "v2.17.4"],
            ),
            "v2.17.4",
        )


class ArcaneImageTests(unittest.TestCase):
    def test_reads_single_pinned_manager_image(self) -> None:
        self.assertEqual(
            update_arcane.read_arcane_image(SAMPLE),
            ("latest", OLD_DIGEST),
        )

    def test_updates_release_marker(self) -> None:
        marked_sample = SAMPLE.replace(
            "      image = ",
            "      # Stable release represented by this digest: v3.1.1\\n      image = ",
        )
        updated = update_arcane.replace_release_marker(marked_sample, "v3.2.0")
        self.assertIn("# Stable release represented by this digest: v3.2.0", updated)
        self.assertIn(OLD_DIGEST, updated)

    def test_updates_only_manager_tag_and_digest(self) -> None:
        updated = update_arcane.replace_arcane_image(
            SAMPLE,
            "latest",
            NEW_DIGEST,
        )
        self.assertIn(
            f"ghcr.io/getarcaneapp/manager:latest@{NEW_DIGEST}",
            updated,
        )
        self.assertIn("autoStart = true;", updated)
        self.assertNotIn(OLD_DIGEST, updated)

    def test_rejects_invalid_digest(self) -> None:
        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.replace_arcane_image(
                SAMPLE,
                "latest",
                "not-a-digest",
            )

    def test_rejects_non_latest_image_channel(self) -> None:
        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.replace_arcane_image(SAMPLE, "next", NEW_DIGEST)

    def test_rejects_missing_or_duplicate_manager_images(self) -> None:
        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.read_arcane_image("services.arcane.enable = true;\n")

        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.read_arcane_image(SAMPLE + SAMPLE)


class ArcaneManagerApiTests(unittest.TestCase):
    def test_reads_manager_api_url_from_nix_module(self) -> None:
        self.assertEqual(
            update_arcane.read_manager_api_url(SAMPLE),
            "http://192.168.1.143:3552",
        )

    def test_rejects_missing_or_duplicate_manager_api_url(self) -> None:
        no_url = 'image = "ghcr.io/getarcaneapp/manager:latest@' + OLD_DIGEST + '";'
        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.read_manager_api_url(no_url)
        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.read_manager_api_url(SAMPLE + SAMPLE)

    def test_rejects_unsafe_manager_api_url(self) -> None:
        invalid = SAMPLE.replace(
            "http://192.168.1.143:3552",
            "ftp://atlas:3552",
        )
        with self.assertRaises(update_arcane.UpdateError):
            update_arcane.read_manager_api_url(invalid)

    def test_fetches_running_manager_version(self) -> None:
        response = io.BytesIO(b'{"currentVersion":"v3.1.1"}')
        with patch.object(update_arcane, "urlopen", return_value=response) as mocked:
            self.assertEqual(
                update_arcane.fetch_manager_version("http://192.168.1.143:3552"),
                "v3.1.1",
            )
        request = mocked.call_args.args[0]
        self.assertIsInstance(request, Request)
        self.assertEqual(
            request.full_url,
            "http://192.168.1.143:3552/api/app/version",
        )
        self.assertEqual(mocked.call_args.kwargs["timeout"], 10)

    def test_rejects_invalid_manager_version_response(self) -> None:
        response = io.BytesIO(b'{"currentVersion":"not-a-version"}')
        with (
            patch.object(update_arcane, "urlopen", return_value=response),
            self.assertRaises(update_arcane.UpdateError),
        ):
            update_arcane.fetch_manager_version("http://192.168.1.143:3552")


if __name__ == "__main__":
    unittest.main()
