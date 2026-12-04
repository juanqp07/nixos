#!/usr/bin/env bash
# Apply current NixOS 26.11 packages without pulling the local configuration
# repository or accepting an unreviewed kernel/initrd/systemd/Docker/Nix update.

set -Eeuo pipefail

HOST="${NIXOS_UPDATE_HOST:-$(hostname -s)}"
case "$HOST" in
  atlas | pico) ;;
  *)
    echo "Stable package updater is restricted to Atlas and Pico; found: $HOST" >&2
    exit 2
    ;;
esac

FLAKE_DIR="${NIXOS_FLAKE_DIR:-/home/juan/nixos}"
PACKAGES_REF="${NIXOS_SERVER_PACKAGES_REF:-github:NixOS/nixpkgs/nixos-26.11}"
BOOTED_SYSTEM="${NIXOS_BOOTED_SYSTEM:-/run/booted-system}"
CURRENT_SYSTEM="${NIXOS_CURRENT_SYSTEM:-/run/current-system}"
SELECTED_SYSTEM="${NIXOS_SELECTED_SYSTEM:-/nix/var/nix/profiles/system}"
LOCK_FILE="${NIXOS_UPDATE_LOCK_FILE:-/run/lock/nixos-stable-package-update.lock}"
NIX_BIN="${NIXOS_NIX_BIN:-nix}"
REBUILD_BIN="${NIXOS_REBUILD_BIN:-nixos-rebuild}"
STORE_PREFIX="${NIXOS_STORE_PREFIX:-/nix/store}"

log() {
  printf '[nixos-stable-package-update] %s\n' "$*"
}

skip_update() {
  log "SKIP: $*"
  exit 0
}

fail_update() {
  log "ERROR: $*" >&2
  exit 1
}

[[ -d "$FLAKE_DIR/.git" && -f "$FLAKE_DIR/flake.nix" ]] ||
  fail_update "No se encuentra el checkout Git esperado en $FLAKE_DIR."

if [[ -n "$(git -c safe.directory="$FLAKE_DIR" -C "$FLAKE_DIR" status --porcelain)" ]]; then
  skip_update "El checkout local tiene cambios o archivos sin seguimiento; no se usa una configuración ambigua."
fi

[[ -e "$BOOTED_SYSTEM" && -e "$CURRENT_SYSTEM" && -e "$SELECTED_SYSTEM" ]] ||
  fail_update "No se puede identificar la generación arrancada, en ejecución y seleccionada."

BOOTED_PATH="$(readlink -f "$BOOTED_SYSTEM")"
CURRENT_PATH="$(readlink -f "$CURRENT_SYSTEM")"
SELECTED_PATH="$(readlink -f "$SELECTED_SYSTEM")"

# A package-only switch changes current-system and the selected profile but
# does not reboot, so booted-system may legitimately remain on an older path.
# A manual nixos-rebuild boot, in contrast, changes the selected profile only.
[[ "$CURRENT_PATH" == "$SELECTED_PATH" ]] ||
  skip_update "Hay una generación preparada para el próximo arranque; se conserva sin sobrescribirla."

mkdir -p "$(dirname "$LOCK_FILE")"
exec 9>"$LOCK_FILE"
flock -n 9 || skip_update "Ya hay otra ejecución del actualizador."

METADATA="$("$NIX_BIN" flake metadata --json \
  --no-write-lock-file \
  --override-input nixpkgs-server-packages "$PACKAGES_REF" \
  "$FLAKE_DIR")" || fail_update "No se pudo resolver el input estable de Nixpkgs."

PACKAGES_REV="$(jq -er '.locks.nodes["nixpkgs-server-packages"].locked.rev // empty' <<<"$METADATA")" ||
  fail_update "No se pudo obtener el commit exacto de Nixpkgs estable."

[[ "$PACKAGES_REV" =~ ^[0-9a-f]{40}$ ]] ||
  fail_update "El commit resuelto de Nixpkgs no tiene un SHA válido."

PINNED_PACKAGES_REF="github:NixOS/nixpkgs/$PACKAGES_REV"
log "Evaluando Nixpkgs 26.11 en $PACKAGES_REV."

CANDIDATE="$("$NIX_BIN" build \
  --no-link \
  --print-out-paths \
  --show-trace \
  --no-write-lock-file \
  --override-input nixpkgs-server-packages "$PINNED_PACKAGES_REF" \
  "$FLAKE_DIR#nixosConfigurations.$HOST.config.system.build.toplevel")" ||
  fail_update "No se pudo construir la generación candidata."

[[ "$CANDIDATE" == "$STORE_PREFIX/"* && -d "$CANDIDATE" ]] ||
  fail_update "Nix no devolvió una clausura de sistema válida."

for component in kernel kernel-modules initrd systemd; do
  [[ -e "$BOOTED_PATH/$component" && -e "$CANDIDATE/$component" ]] ||
    fail_update "No se pudo comparar el componente protegido: $component."

  running_component="$(readlink -f "$BOOTED_PATH/$component")"
  candidate_component="$(readlink -f "$CANDIDATE/$component")"

  if [[ "$running_component" != "$candidate_component" ]]; then
    skip_update "La actualización cambia $component. No se aplica ningún paquete; requiere revisión y despliegue manual."
  fi
done

if [[ "$CANDIDATE" == "$CURRENT_PATH" ]]; then
  skip_update "La revisión estable no introduce cambios nuevos en esta generación."
fi

[[ "$(readlink -f "$CURRENT_SYSTEM")" == "$(readlink -f "$SELECTED_SYSTEM")" ]] ||
  skip_update "Apareció una generación preparada durante la construcción."

log "Los componentes protegidos no cambian; aplicando paquetes estables."
"$REBUILD_BIN" switch \
  --flake "$FLAKE_DIR#$HOST" \
  --no-write-lock-file \
  --override-input nixpkgs-server-packages "$PINNED_PACKAGES_REF" \
  --show-trace

log "Actualización de paquetes aplicada. No se ha reiniciado el servidor."
