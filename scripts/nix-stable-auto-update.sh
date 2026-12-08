#!/usr/bin/env bash
# Applies current stable server package updates only when protected components
# keep exactly the same derivation. Never pulls Git or reboots the host.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
FLAKE_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
STATE_DIR="/var/lib/nixos-stable-update"
HOST="$(hostname -s)"

log() {
  logger -t nixos-stable-package-update -- "$HOST: $*"
}

write_status() {
  local state="$1"
  local message="$2"
  local tmp
  mkdir -p "$STATE_DIR"
  chmod 2770 "$STATE_DIR"
  tmp="$(mktemp "$STATE_DIR/status.XXXXXX")"
  {
    printf 'state=%s\n' "$state"
    printf 'host=%s\n' "$HOST"
    printf 'time=%s\n' "$(date --iso-8601=seconds)"
    printf 'message=%s\n' "$message"
    [[ -z "${NIXPKGS_CANDIDATE_REV:-}" ]] || printf 'nixpkgs_rev=%s\n' "$NIXPKGS_CANDIDATE_REV"
    [[ -z "${HOME_MANAGER_CANDIDATE_REV:-}" ]] || printf 'home_manager_rev=%s\n' "$HOME_MANAGER_CANDIDATE_REV"
  } >"$tmp"
  chmod 0600 "$tmp"
  mv -f -- "$tmp" "$STATE_DIR/status"
  log "$state: $message"
}

defer() {
  write_status deferred "$*"
  exit 0
}

fail() {
  write_status failed "$*"
  exit 1
}

need() {
  command -v "$1" >/dev/null 2>&1 || fail "No se encuentra el comando requerido: $1"
}

[[ "$EUID" -eq 0 ]] || fail "El actualizador debe ejecutarse como root."
case "$HOST" in
atlas | pico) ;;
*) fail "Host fuera del alcance: $HOST" ;;
esac

for command in date git jq logger mktemp mv nix readlink flock; do need "$command"; done

# The service runs as root while manual nix-maintain runs as juan.
# First trust this exact checkout for commands that inherit this environment;
# sudo resets these variables, so root's global config is also scoped to it.
export GIT_CONFIG_COUNT=1
export GIT_CONFIG_KEY_0=safe.directory
export GIT_CONFIG_VALUE_0="$FLAKE_DIR"

LOCK_DIR="/run/lock/nixos-maintenance"
LOCK_FILE="$LOCK_DIR/lock"
mkdir -p "$LOCK_DIR" "$STATE_DIR"
chown root:users "$LOCK_DIR"
chmod 2770 "$LOCK_DIR"
chmod 2770 "$STATE_DIR"

# Usa el mismo grupo y permisos que el mantenimiento manual (juan).
LOCK_OLD_UMASK="$(umask)"
umask 0007
exec 9>"$LOCK_FILE"
umask "$LOCK_OLD_UMASK"
flock -n 9 || defer "Hay otro mantenimiento NixOS en curso."

cd "$FLAKE_DIR"
[[ -d .git ]] || defer "El checkout local no es un repositorio Git."

# sudo inside nix-maintenance may reset GIT_CONFIG_* variables. Persist the
# explicit root trust for this one admin-managed checkout so nixos-rebuild
# subprocesses also read its Flake without Git's dubious-ownership rejection.
if ! git config --global --get-all safe.directory 2>/dev/null | grep -Fxq "$FLAKE_DIR"; then
  git config --global --add safe.directory "$FLAKE_DIR" ||
    fail "No se pudo autorizar el checkout de configuración para Git ejecutado como root."
fi
[[ -z "$(git status --porcelain --untracked-files=normal)" ]] ||
  defer "El checkout contiene cambios locales; no se actualizará una configuración no revisada."
[[ "$(git branch --show-current)" == "main" ]] ||
  defer "El checkout no está en main; no se actualizará una rama de trabajo."

CONFIG_REV="$(git rev-parse HEAD)"
APPROVED_CONFIG_FILE="$STATE_DIR/approved-config-rev"
[[ -f "$APPROVED_CONFIG_FILE" ]] ||
  defer "Todavía no hay una revisión de configuración aprobada. Ejecuta nix-maintain una vez para activar y aprobar esta política."
APPROVED_CONFIG_REV="$(<"$APPROVED_CONFIG_FILE")"
[[ "$CONFIG_REV" == "$APPROVED_CONFIG_REV" ]] ||
  defer "main ha cambiado desde el último mantenimiento aprobado. Ejecuta nix-maintain para revisar y preparar la nueva configuración."

REBOOT_STATE="$(bash "$SCRIPT_DIR/nix-reboot-check.sh" --machine-readable)" ||
  defer "No se pudo determinar el estado de reinicio."
[[ "$REBOOT_STATE" == "not-required" ]] ||
  defer "Hay un reinicio pendiente o no se pudo comprobar. No se acumularán generaciones."

LOCK_NIXPKGS_REV="$(jq -er '.nodes["nixpkgs-stable"].locked.rev' flake.lock)" ||
  fail "No se pudo leer nixpkgs-stable.locked.rev."
LOCK_HOME_MANAGER_REV="$(jq -er '.nodes["home-manager-stable"].locked.rev' flake.lock)" ||
  fail "No se pudo leer home-manager-stable.locked.rev."
NIXPKGS_REF="$(jq -er '.nodes["nixpkgs-stable"].original.ref' flake.lock)" ||
  fail "No se pudo leer la rama original de nixpkgs-stable."
HOME_MANAGER_REF="$(jq -er '.nodes["home-manager-stable"].original.ref' flake.lock)" ||
  fail "No se pudo leer la rama original de home-manager-stable."

[[ "$NIXPKGS_REF" =~ ^nixos-[0-9]{2}\.[0-9]{2}$ ]] ||
  fail "Rama estable no reconocida: $NIXPKGS_REF"
[[ "$HOME_MANAGER_REF" =~ ^release-[0-9]{2}\.[0-9]{2}$ ]] ||
  fail "Rama Home Manager estable no reconocida: $HOME_MANAGER_REF"

NIXPKGS_URL="github:NixOS/nixpkgs/$NIXPKGS_REF"
HOME_MANAGER_URL="github:nix-community/home-manager/$HOME_MANAGER_REF"

# Use the last successfully applied stable inputs as the baseline. If the
# committed lock has advanced, require a manual nix-maintain before resuming.
APPLIED_NIXPKGS_FILE="$STATE_DIR/applied-nixpkgs-rev"
APPLIED_HOME_MANAGER_FILE="$STATE_DIR/applied-home-manager-rev"
BASELINE_NIXPKGS_LOCK_FILE="$STATE_DIR/baseline-lock-nixpkgs-rev"
BASELINE_HOME_MANAGER_LOCK_FILE="$STATE_DIR/baseline-lock-home-manager-rev"

if [[ -f "$APPLIED_NIXPKGS_FILE" && -f "$APPLIED_HOME_MANAGER_FILE" ]]; then
  [[ -f "$BASELINE_NIXPKGS_LOCK_FILE" && -f "$BASELINE_HOME_MANAGER_LOCK_FILE" ]] ||
    defer "Falta el estado de referencia de la última actualización; ejecuta nix-maintain."
  [[ "$LOCK_NIXPKGS_REV" == "$(<"$BASELINE_NIXPKGS_LOCK_FILE")" ]] ||
    defer "flake.lock ha avanzado en nixpkgs-stable; requiere revisión y mantenimiento manual."
  [[ "$LOCK_HOME_MANAGER_REV" == "$(<"$BASELINE_HOME_MANAGER_LOCK_FILE")" ]] ||
    defer "flake.lock ha avanzado en home-manager-stable; requiere revisión y mantenimiento manual."
  BASELINE_NIXPKGS_REV="$(<"$APPLIED_NIXPKGS_FILE")"
  BASELINE_HOME_MANAGER_REV="$(<"$APPLIED_HOME_MANAGER_FILE")"
else
  BASELINE_NIXPKGS_REV="$LOCK_NIXPKGS_REV"
  BASELINE_HOME_MANAGER_REV="$LOCK_HOME_MANAGER_REV"
fi

for rev in "$BASELINE_NIXPKGS_REV" "$BASELINE_HOME_MANAGER_REV"; do
  [[ "$rev" =~ ^[0-9a-f]{40}$ ]] || fail "Revisión estable de referencia no válida: $rev"
done

write_status checking "Consultando las revisiones actuales de las ramas estables."

METADATA="$(nix flake metadata --json --no-write-lock-file \
  --override-input nixpkgs-stable "$NIXPKGS_URL" \
  --override-input home-manager-stable "$HOME_MANAGER_URL" \
  "$FLAKE_DIR")" || fail "No se pudieron consultar las ramas estables."

NIXPKGS_CANDIDATE_REV="$(jq -er '.locks.nodes["nixpkgs-stable"].locked.rev' <<<"$METADATA")" ||
  fail "No se pudo resolver el commit actual de Nixpkgs Stable."
HOME_MANAGER_CANDIDATE_REV="$(jq -er '.locks.nodes["home-manager-stable"].locked.rev' <<<"$METADATA")" ||
  fail "No se pudo resolver el commit actual de Home Manager Stable."

for rev in "$NIXPKGS_CANDIDATE_REV" "$HOME_MANAGER_CANDIDATE_REV"; do
  [[ "$rev" =~ ^[0-9a-f]{40}$ ]] || fail "La rama estable devolvió una revisión no válida: $rev"
done

if [[ "$NIXPKGS_CANDIDATE_REV" == "$BASELINE_NIXPKGS_REV" &&
  "$HOME_MANAGER_CANDIDATE_REV" == "$BASELINE_HOME_MANAGER_REV" ]]; then
  # Persist the current baseline so that a later local config/lock change is
  # detected before another unattended activation.
  printf '%s\n' "$CONFIG_REV" >"$APPROVED_CONFIG_FILE"
  printf '%s\n' "$LOCK_NIXPKGS_REV" >"$BASELINE_NIXPKGS_LOCK_FILE"
  printf '%s\n' "$LOCK_HOME_MANAGER_REV" >"$BASELINE_HOME_MANAGER_LOCK_FILE"
  printf '%s\n' "$BASELINE_NIXPKGS_REV" >"$APPLIED_NIXPKGS_FILE"
  printf '%s\n' "$BASELINE_HOME_MANAGER_REV" >"$APPLIED_HOME_MANAGER_FILE"
  chmod 0660 "$STATE_DIR"/*
  write_status current "No hay cambios nuevos en las ramas estables."
  exit 0
fi

BASELINE_NIXPKGS_URL="github:NixOS/nixpkgs/$BASELINE_NIXPKGS_REV"
BASELINE_HOME_MANAGER_URL="github:nix-community/home-manager/$BASELINE_HOME_MANAGER_REV"
CANDIDATE_NIXPKGS_URL="github:NixOS/nixpkgs/$NIXPKGS_CANDIDATE_REV"
CANDIDATE_HOME_MANAGER_URL="github:nix-community/home-manager/$HOME_MANAGER_CANDIDATE_REV"

eval_attr() {
  local nixpkgs_url="$1"
  local home_manager_url="$2"
  local format="$3"
  local attribute="$4"
  local -a format_args=()
  [[ "$format" != json ]] || format_args=(--json)
  [[ "$format" != raw ]] || format_args=(--raw)

  nix eval --no-write-lock-file \
    --override-input nixpkgs-stable "$nixpkgs_url" \
    --override-input home-manager-stable "$home_manager_url" \
    "${format_args[@]}" \
    "$FLAKE_DIR#nixosConfigurations.$HOST.$attribute"
}

# These components can affect boot, remote access, Docker workloads, firewall
# rules or persistent storage. If any changes, defer the whole package update
# for a reviewed PR and the normal backup/boot workflow.
critical_attributes=(
  "config.boot.kernelPackages.kernel.drvPath"
  "config.system.modulesTree"
  "config.system.build.initialRamdisk.drvPath"
  "config.systemd.package.drvPath"
  "config.virtualisation.docker.package.drvPath"
  "config.systemd.units.\"docker.service\".text"
  "config.networking.firewall.enable"
  "config.networking.firewall.allowedTCPPorts"
  "config.networking.firewall.allowedUDPPorts"
  "config.networking.firewall.trustedInterfaces"
  "config.networking.firewall.interfaces"
  "config.networking.firewall.extraCommands"
  "config.networking.firewall.extraStopCommands"
  "config.networking.nftables.enable"
  "config.virtualisation.docker.daemon.settings"
  "config.fileSystems"
  "config.swapDevices"
  "config.nix.package.drvPath"
  "pkgs.networkmanager.drvPath"
  "pkgs.netbird.drvPath"
  "pkgs.openssh.drvPath"
  "pkgs.nftables.drvPath"
  "pkgs.iptables.drvPath"
  "pkgs.iproute2.drvPath"
  "pkgs.util-linux.drvPath"
  "pkgs.e2fsprogs.drvPath"
)

# OCI service unit definitions are treated as critical too. If an updated
# NixOS module changes how Docker containers are started/stopped, wait for
# the reviewed configuration workflow instead of restarting them in place.
case "$HOST" in
atlas)
  critical_attributes+=(
    "config.systemd.units.\"docker-arcane.service\".text"
    "config.systemd.units.\"docker-arcane-postgres.service\".text"
    "config.systemd.units.\"docker-arcane-docker-proxy.service\".text"
    "config.systemd.units.\"docker-published-ports-private.service\".text"
  )
  ;;
pico)
  critical_attributes+=(
    "config.systemd.units.\"docker-arcane-agent.service\".text"
  )
  ;;
esac

changed_critical=()
for attribute in "${critical_attributes[@]}"; do
  format=raw
  case "$attribute" in
  config.system.modulesTree | \
    config.networking.firewall.allowedTCPPorts | \
    config.networking.firewall.allowedUDPPorts | \
    config.networking.firewall.trustedInterfaces | \
    config.networking.firewall.interfaces | \
    config.virtualisation.docker.daemon.settings | \
    config.fileSystems | \
    config.swapDevices)
    format=json
    ;;
  esac

  baseline_value="$(eval_attr "$BASELINE_NIXPKGS_URL" "$BASELINE_HOME_MANAGER_URL" "$format" "$attribute" 2>/dev/null)" ||
    defer "No se pudo inspeccionar el componente protegido $attribute; se aplaza la actualización por seguridad."
  candidate_value="$(eval_attr "$CANDIDATE_NIXPKGS_URL" "$CANDIDATE_HOME_MANAGER_URL" "$format" "$attribute" 2>/dev/null)" ||
    defer "No se pudo inspeccionar el componente candidato $attribute; se aplaza la actualización por seguridad."

  if [[ "$baseline_value" != "$candidate_value" ]]; then
    changed_critical+=("$attribute")
  fi
done

if (("${#changed_critical[@]}" > 0)); then
  defer "Cambios en componentes críticos: ${changed_critical[*]}. Revisa la PR y usa nix-maintain; no se aplican automáticamente."
fi

write_status applying "Actualizando paquetes estables sin cambios en componentes críticos."

NIXOS_AUTO_PACKAGE_UPDATE=yes \
  NIXOS_MAINTENANCE_LOCK_HELD=yes \
  NIXOS_AUTO_NIXPKGS_REV="$NIXPKGS_CANDIDATE_REV" \
  NIXOS_AUTO_HOME_MANAGER_REV="$HOME_MANAGER_CANDIDATE_REV" \
  bash "$SCRIPT_DIR/nix-maintenance.sh" maintain --yes ||
  fail "nix-maintain no pudo construir o aplicar la actualización estable."

REBOOT_STATE="$(bash "$SCRIPT_DIR/nix-reboot-check.sh" --machine-readable)" ||
  fail "La actualización se aplicó, pero no se pudo comprobar el estado de reinicio."
[[ "$REBOOT_STATE" == "not-required" ]] ||
  fail "La actualización aplicada requiere reinicio ($REBOOT_STATE). No se reiniciará automáticamente."

# Only advance the baseline after a successful switch and a confirmed
# no-reboot result. This also prevents a later run from downgrading packages
# to the older revision pinned in the local flake.lock.
printf '%s\n' "$NIXPKGS_CANDIDATE_REV" >"$APPLIED_NIXPKGS_FILE"
printf '%s\n' "$HOME_MANAGER_CANDIDATE_REV" >"$APPLIED_HOME_MANAGER_FILE"
printf '%s\n' "$LOCK_NIXPKGS_REV" >"$BASELINE_NIXPKGS_LOCK_FILE"
printf '%s\n' "$LOCK_HOME_MANAGER_REV" >"$BASELINE_HOME_MANAGER_LOCK_FILE"
printf '%s\n' "$CONFIG_REV" >"$APPROVED_CONFIG_FILE"
chmod 0660 "$STATE_DIR"/*

write_status updated "Paquetes estables actualizados. No hace falta reiniciar."
