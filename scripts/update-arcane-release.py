"""Update Atlas' stable Arcane Manager digest from GitHub Actions."""

from __future__ import annotations

import importlib.util
import json
import os
import re
import stat
import sys
import tempfile
from pathlib import Path
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parents[1]
MODULE_FILE = ROOT / "modules" / "atlas" / "arcane.nix"
IMAGE_REPOSITORY = "ghcr.io/getarcaneapp/manager"
RELEASES_URL = "https://api.github.com/repos/getarcaneapp/arcane/releases?per_page=100"
USER_AGENT = "juanqp07-nixos-arcane-release-updater/1.0"
VERSION_PATTERN = re.compile(r"^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$")
DIGEST_PATTERN = re.compile(r"^sha256:[0-9a-f]{64}$")
RELEASE_MARKER_PATTERN = re.compile(
    r"^(?P<prefix>[ \t]*# Stable release represented by this digest:[ \t]*)"
    r"(?P<version>v[0-9]+\.[0-9]+\.[0-9]+)(?P<suffix>[ \t]*)$",
    re.MULTILINE,
)
IMAGE_PATTERN = re.compile(
    r'^(?P<prefix>[ \t]*image[ \t]*=[ \t]*"'
    r"ghcr\.io/getarcaneapp/manager:latest@)"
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


def read_release_marker(content: str) -> str:
    """Read the release version represented by the pinned Manager digest."""
    matches = list(RELEASE_MARKER_PATTERN.finditer(content))
    if len(matches) != 1:
        raise UpdateError(
            "Expected exactly one '# Stable release represented by this digest' "
            f"marker in {MODULE_FILE.relative_to(ROOT)}; found {len(matches)}."
        )
    tag = matches[0].group("version")
    parse_version(tag)
    return tag


def replace_release_marker(content: str, tag: str) -> str:
    """Update the tracked stable release marker without changing other Nix content."""
    parse_version(tag)
    matches = list(RELEASE_MARKER_PATTERN.finditer(content))
    if len(matches) != 1:
        raise UpdateError(
            "Expected exactly one stable release marker in modules/atlas/arcane.nix; "
            f"found {len(matches)}."
        )
    match = matches[0]
    replacement = f"{match.group('prefix')}{tag}{match.group('suffix')}"
    return content[: match.start()] + replacement + content[match.end() :]


def read_manager_digest(content: str) -> str:
    """Read the one digest-pinned official :latest Manager image."""
    matches = list(IMAGE_PATTERN.finditer(content))
    if len(matches) != 1:
        raise UpdateError(
            "Expected exactly one digest-pinned ghcr.io/getarcaneapp/manager:latest "
            f"image; found {len(matches)}."
        )
    return matches[0].group("digest")


def replace_manager_digest(content: str, digest: str) -> str:
    """Replace only the official Manager image digest."""
    if not DIGEST_PATTERN.fullmatch(digest):
        raise UpdateError(f"Invalid GHCR digest for Arcane: {digest!r}")
    matches = list(IMAGE_PATTERN.finditer(content))
    if len(matches) != 1:
        raise UpdateError(
            "Expected exactly one digest-pinned Arcane Manager image; "
            f"found {len(matches)}."
        )
    match = matches[0]
    replacement = f"{match.group('prefix')}{digest}{match.group('suffix')}"
    return content[: match.start()] + replacement + content[match.end() :]


def select_latest_same_major_release(current_tag: str, releases: list[str]) -> str:
    """Choose the newest stable release without crossing a major-version boundary."""
    current_version = parse_version(current_tag)
    compatible: list[tuple[tuple[int, int, int], str]] = []

    for tag in releases:
        try:
            version = parse_version(tag)
        except UpdateError:
            continue
        if version[0] == current_version[0] and version > current_version:
            compatible.append((version, tag))

    if not compatible:
        return current_tag
    return max(compatible, key=lambda item: item[0])[1]


def fetch_stable_releases() -> list[str]:
    """Read published stable SemVer releases from the official GitHub repository."""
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
    """Reuse the repository's tested anonymous OCI digest resolver for GHCR."""
    script_path = ROOT / "scripts" / "update-docker-digests.py"
    spec = importlib.util.spec_from_file_location("update_docker_digests", script_path)
    if spec is None or spec.loader is None:
        raise UpdateError("Could not load scripts/update-docker-digests.py.")

    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    digest = module.fetch_digest(IMAGE_REPOSITORY, tag)
    if not isinstance(digest, str) or not DIGEST_PATTERN.fullmatch(digest):
        raise UpdateError(f"GHCR returned an invalid digest for Arcane {tag}.")
    return digest


def atomic_write(path: Path, content: str) -> None:
    """Atomically replace the module and preserve its file permissions."""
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


def write_github_outputs(current_tag: str, target_tag: str, changed: bool) -> None:
    """Expose validated release values to later GitHub Actions steps."""
    output_path = os.environ.get("GITHUB_OUTPUT")
    if not output_path:
        return
    with Path(output_path).open("a", encoding="utf-8") as output_file:
        output_file.write(f"current_version={current_tag}\n")
        output_file.write(f"target_version={target_tag}\n")
        output_file.write(f"has_changes={str(changed).lower()}\n")


def main() -> int:
    try:
        content = MODULE_FILE.read_text(encoding="utf-8")
        current_tag = read_release_marker(content)
        read_manager_digest(content)

        releases = fetch_stable_releases()
        newest_published = max(releases, key=parse_version)
        if parse_version(newest_published)[0] > parse_version(current_tag)[0]:
            print(
                f"Arcane {newest_published} is a major-version upgrade from "
                f"{current_tag}; automatic migration is intentionally blocked."
            )

        target_tag = select_latest_same_major_release(current_tag, releases)
        target_digest = fetch_registry_digest(target_tag)

        updated = replace_release_marker(content, target_tag)
        updated = replace_manager_digest(updated, target_digest)
        changed = updated != content
        write_github_outputs(current_tag, target_tag, changed)

        if not changed:
            print(
                f"Arcane Manager is current: {current_tag} "
                "with its verified immutable GHCR digest."
            )
            return 0

        atomic_write(MODULE_FILE, updated)
        if target_tag == current_tag:
            print(
                f"Arcane {current_tag} keeps the same release version; "
                "its pinned registry digest was refreshed."
            )
        else:
            print(f"Arcane Manager update prepared: {current_tag} -> {target_tag}.")
        print(
            "Only modules/atlas/arcane.nix was changed. Review the generated PR; "
            "no server is contacted and no deployment is performed."
        )
        return 0
    except (OSError, ValueError, TimeoutError, UpdateError) as error:
        print(f"Arcane Manager update failed: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
