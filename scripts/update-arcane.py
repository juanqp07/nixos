"""Update Atlas' pinned Arcane image without crossing major versions."""

from __future__ import annotations

import argparse
import importlib.util
import json
import os
import re
import socket
import stat
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import urlsplit
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parents[1]
MODULE_FILE = ROOT / "modules" / "atlas" / "arcane.nix"
MODULE_RELATIVE_PATH = "modules/atlas/arcane.nix"
IMAGE_REPOSITORY = "ghcr.io/getarcaneapp/manager"
RELEASES_URL = "https://api.github.com/repos/getarcaneapp/arcane/releases?per_page=100"
USER_AGENT = "juanqp07-nixos-arcane-updater/1.0"
VERSION_PATTERN = re.compile(r"^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$")
DIGEST_PATTERN = re.compile(r"^sha256:[0-9a-f]{64}$")
MANAGER_API_URL_PATTERN = re.compile(r'ARCANE_APP_URL\s*=\s*"(https?://[^"]+)"\s*;')
MANAGER_API_TIMEOUT = 10
RELEASE_MARKER_PATTERN = re.compile(
    r"^(?P<prefix>[ \t]*# Stable release represented by this digest:[ \t]*)"
    r"(?P<version>v[0-9]+\.[0-9]+\.[0-9]+)(?P<suffix>[ \t]*)$",
    re.MULTILINE,
)
IMAGE_PATTERN = re.compile(
    r'^(?P<prefix>[ \t]*image[ \t]*=[ \t]*")'
    r"ghcr\.io/getarcaneapp/manager:(?P<tag>[A-Za-z0-9._-]+)@"
    r"(?P<digest>sha256:[0-9a-f]{64})"
    r'(?P<suffix>"[ \t]*;[ \t]*)$',
    re.MULTILINE,
)


class UpdateError(RuntimeError):
    """Raised when an Arcane update cannot be completed safely."""


def parse_version(tag: str) -> tuple[int, int, int]:
    """Parse a stable vMAJOR.MINOR.PATCH release tag."""
    match = VERSION_PATTERN.fullmatch(tag)
    if match is None:
        raise UpdateError(f"Arcane release tag is not stable SemVer: {tag!r}")
    return tuple(int(part) for part in match.groups())


def update_kind(current: tuple[int, int, int], latest: tuple[int, int, int]) -> str:
    """Classify a release without silently crossing a major-version boundary."""
    if latest <= current:
        return "current"
    if latest[0] != current[0]:
        return "major"
    return "same-major"


def read_arcane_image(content: str) -> tuple[str, str]:
    """Return the one pinned Arcane Manager tag and digest in the Nix module."""
    matches = list(IMAGE_PATTERN.finditer(content))
    if len(matches) != 1:
        raise UpdateError(
            "Expected exactly one pinned ghcr.io/getarcaneapp/manager image "
            f"in {MODULE_RELATIVE_PATH}; found {len(matches)}."
        )
    match = matches[0]
    return match.group("tag"), match.group("digest")


def replace_release_marker(content: str, tag: str) -> str:
    """Update the stable release metadata associated with the pinned digest."""
    parse_version(tag)
    matches = list(RELEASE_MARKER_PATTERN.finditer(content))
    if len(matches) != 1:
        raise UpdateError(
            f"Expected exactly one Arcane release marker; found {len(matches)}."
        )
    match = matches[0]
    replacement = f"{match.group('prefix')}{tag}{match.group('suffix')}"
    return content[: match.start()] + replacement + content[match.end() :]


def replace_arcane_image(content: str, tag: str, digest: str) -> str:
    """Replace only the Arcane Manager tag and digest."""
    if tag != "latest":
        raise UpdateError(
            "Arcane Manager must use the official :latest stable channel."
        )
    if not DIGEST_PATTERN.fullmatch(digest):
        raise UpdateError(f"Invalid GHCR digest for Arcane: {digest!r}")

    matches = list(IMAGE_PATTERN.finditer(content))
    if len(matches) != 1:
        raise UpdateError(
            f"Expected exactly one pinned Arcane Manager image; found {len(matches)}."
        )

    match = matches[0]
    replacement = (
        f"{match.group('prefix')}{IMAGE_REPOSITORY}:{tag}@{digest}"
        f"{match.group('suffix')}"
    )
    return content[: match.start()] + replacement + content[match.end() :]


def select_latest_same_major_release(current_tag: str, releases: list[str]) -> str:
    """Choose the newest stable release that stays on the installed major."""
    current_version = parse_version(current_tag)
    compatible_versions: list[tuple[tuple[int, int, int], str]] = []

    for tag in releases:
        try:
            version = parse_version(tag)
        except UpdateError:
            # Ignore non-SemVer tags rather than guessing their ordering.
            continue
        if version[0] == current_version[0] and version > current_version:
            compatible_versions.append((version, tag))

    if not compatible_versions:
        return current_tag
    return max(compatible_versions, key=lambda item: item[0])[1]


def fetch_stable_releases() -> list[str]:
    """Read stable, published Arcane releases from GitHub."""
    request = Request(
        RELEASES_URL,
        headers={
            "Accept": "application/vnd.github+json",
            "User-Agent": USER_AGENT,
            "X-GitHub-Api-Version": "2022-11-28",
        },
    )
    with urlopen(request, timeout=20) as response:
        releases = json.load(response)

    if not isinstance(releases, list):
        raise UpdateError("GitHub returned an invalid Arcane releases response.")

    tags: list[str] = []
    for release in releases:
        if not isinstance(release, dict):
            continue
        if release.get("draft") or release.get("prerelease"):
            continue
        tag = release.get("tag_name")
        if isinstance(tag, str):
            try:
                parse_version(tag)
            except UpdateError:
                continue
            tags.append(tag)

    if not tags:
        raise UpdateError("GitHub did not return any stable Arcane SemVer releases.")
    return tags


def fetch_registry_digest(tag: str) -> str:
    """Reuse the repository's authenticated OCI registry digest resolver."""
    script_path = ROOT / "scripts" / "update-docker-digests.py"
    spec = importlib.util.spec_from_file_location("update_docker_digests", script_path)
    if spec is None or spec.loader is None:
        raise UpdateError("Could not load the shared OCI digest resolver.")

    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.fetch_digest(IMAGE_REPOSITORY, tag)


def ensure_module_image_is_clean() -> None:
    """Protect a local image edit without blocking unrelated Nix module changes."""
    result = subprocess.run(
        ["git", "show", f"HEAD:{MODULE_RELATIVE_PATH}"],
        cwd=ROOT,
        check=True,
        capture_output=True,
        text=True,
    )
    committed_content = result.stdout
    current_content = MODULE_FILE.read_text(encoding="utf-8")
    committed_reference = read_arcane_image(committed_content)
    current_reference = read_arcane_image(current_content)
    if current_reference != committed_reference:
        raise UpdateError(
            f"The Arcane image reference in {MODULE_RELATIVE_PATH} has local changes. "
            "Commit or restore that image line before updating it."
        )
    if read_manager_api_url(current_content) != read_manager_api_url(committed_content):
        raise UpdateError(
            f"ARCANE_APP_URL in {MODULE_RELATIVE_PATH} has local changes. "
            "Commit or restore the Manager URL before checking its running version."
        )


def read_manager_api_url(content: str) -> str:
    """Read and validate Atlas' Manager URL from the Nix module."""
    matches = list(MANAGER_API_URL_PATTERN.finditer(content))
    if len(matches) != 1:
        raise UpdateError(
            "Expected exactly one ARCANE_APP_URL in "
            f"{MODULE_RELATIVE_PATH}; found {len(matches)}."
        )

    url = matches[0].group(1)
    parsed = urlsplit(url)
    try:
        _port = parsed.port
    except ValueError as error:
        raise UpdateError("ARCANE_APP_URL contains an invalid port.") from error

    if (
        parsed.scheme not in {"http", "https"}
        or not parsed.hostname
        or parsed.username is not None
        or parsed.password is not None
        or parsed.query
        or parsed.fragment
    ):
        raise UpdateError(
            "ARCANE_APP_URL must be an HTTP(S) base URL without credentials, "
            "query parameters or fragments."
        )
    return url.rstrip("/")


def fetch_manager_version(manager_api_url: str) -> str:
    """Read the actual running Manager version from Arcane's version endpoint."""
    endpoint = f"{manager_api_url}/api/app/version"
    request = Request(
        endpoint,
        headers={
            "Accept": "application/json",
            "User-Agent": USER_AGENT,
        },
    )
    try:
        with urlopen(request, timeout=MANAGER_API_TIMEOUT) as response:
            payload = json.load(response)
    except (OSError, TimeoutError, ValueError) as error:
        raise UpdateError(
            f"Could not query the running Arcane Manager at {endpoint}: {error}"
        ) from error

    if not isinstance(payload, dict):
        raise UpdateError("Arcane Manager returned an invalid version response.")
    manager_tag = payload.get("currentVersion")
    if not isinstance(manager_tag, str):
        raise UpdateError(
            "Arcane Manager response does not contain a string currentVersion."
        )
    parse_version(manager_tag)
    return manager_tag


def confirm_update(current_tag: str, latest_tag: str, automatic: bool) -> bool:
    """Require confirmation unless the caller explicitly selected --yes."""
    if automatic:
        print("Automatic mode: accepting this same-major Arcane update.")
        return True

    try:
        answer = (
            input(f"Update Arcane {current_tag} to {latest_tag}? [s/N] ")
            .strip()
            .lower()
        )
    except EOFError:
        answer = ""
    return answer in {"s", "si", "sí", "y", "yes"}


def atomic_write(path: Path, content: str) -> None:
    """Replace the Nix module atomically and preserve its permissions."""
    mode = stat.S_IMODE(path.stat().st_mode)
    temporary_path: str | None = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w",
            encoding="utf-8",
            dir=path.parent,
            prefix=f".{path.name}.",
            suffix=".tmp",
            delete=False,
        ) as temporary_file:
            temporary_file.write(content)
            temporary_file.flush()
            os.fsync(temporary_file.fileno())
            temporary_path = temporary_file.name
        os.chmod(temporary_path, mode)
        os.replace(temporary_path, path)
    finally:
        if temporary_path and os.path.exists(temporary_path):
            os.unlink(temporary_path)


def confirm_image_sync(version: str, automatic: bool) -> bool:
    """Confirm normalizing the pinned image to the running stable channel."""
    if automatic:
        print("Automatic mode: accepting the stable Arcane image synchronization.")
        return True

    try:
        answer = (
            input(
                f"Synchronize Arcane's :latest image digest with stable release "
                f"{version}? [s/N] "
            )
            .strip()
            .lower()
        )
    except EOFError:
        answer = ""
    return answer in {"s", "si", "sí", "y", "yes"}


def ensure_not_managed_server() -> None:
    """Prevent workstation-side edits from running on Atlas or Pico."""
    hostname = socket.gethostname().split(".", maxsplit=1)[0].lower()
    if hostname in {"atlas", "pico"}:
        raise UpdateError(
            "Run this updater from the central workstation. Atlas and Pico "
            "only consume configuration from GitHub."
        )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description=(
            "Update the pinned stable Arcane Manager image in this working "
            "copy. Run it from the workstation that publishes the NixOS repo."
        )
    )
    parser.add_argument(
        "--yes",
        action="store_true",
        help="accept same-major updates without an interactive prompt",
    )
    arguments = parser.parse_args(argv)

    try:
        ensure_not_managed_server()
        ensure_module_image_is_clean()
        original_content = MODULE_FILE.read_text(encoding="utf-8")
        current_image_tag, _current_digest = read_arcane_image(original_content)
        if current_image_tag != "latest":
            print(
                f"Current declaration uses :{current_image_tag}; it will be "
                "migrated to the official :latest stable channel."
            )

        manager_api_url = read_manager_api_url(original_content)
        current_manager_tag = fetch_manager_version(manager_api_url)
        print(f"Running Atlas Arcane Manager version: {current_manager_tag}.")

        releases = fetch_stable_releases()
        current_version = parse_version(current_manager_tag)
        newest_release = max(releases, key=parse_version)
        newest_version = parse_version(newest_release)

        if newest_version[0] > current_version[0]:
            print(
                f"Arcane {newest_release} is a major upgrade from "
                f"{current_manager_tag}. It will not be installed automatically."
            )
            print(
                "Major upgrades require the migration checklist in "
                "docs/arcane-updates.md and the official Arcane v3 guide."
            )

        latest_tag = select_latest_same_major_release(current_manager_tag, releases)
        is_new_release = latest_tag != current_manager_tag
        if is_new_release:
            if not confirm_update(current_manager_tag, latest_tag, arguments.yes):
                print("Arcane update skipped; the pinned image was not changed.")
                return 0
        else:
            print(
                f"No newer stable Arcane release is available within major "
                f"version {current_version[0]}; checking the pinned stable channel."
            )

        latest_digest = fetch_registry_digest(latest_tag)
        updated_content = replace_arcane_image(
            original_content,
            "latest",
            latest_digest,
        )
        updated_content = replace_release_marker(updated_content, latest_tag)
        if updated_content == original_content:
            print(
                f"Arcane already pins stable release {latest_tag} through "
                ":latest and its immutable digest."
            )
            return 0

        if not is_new_release and not confirm_image_sync(latest_tag, arguments.yes):
            print(
                "Arcane image synchronization skipped; the declaration was not changed."
            )
            return 0

        # No server backup is run from this workstation-side editor. Atlas
        # creates the verified backup immediately before activating the
        # changed image through NixOS.
        if MODULE_FILE.read_text(encoding="utf-8") != original_content:
            raise UpdateError(
                "The Arcane module changed during the update check; no edit was made."
            )

        atomic_write(MODULE_FILE, updated_content)
        print(f"Arcane image updated: running {current_manager_tag} -> {latest_tag}.")
        print(
            "The declaration uses :latest pinned to the release digest. "
            "Review, commit and push this change from the workstation."
        )
        return 0

    except (OSError, ValueError, UpdateError, subprocess.CalledProcessError) as error:
        print(f"Arcane update skipped: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
