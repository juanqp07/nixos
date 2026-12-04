#!/usr/bin/env bash
# Comprueba si la generación seleccionada requiere reiniciar el equipo.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
FLAKE_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
cd "$FLAKE_DIR"

# Estilo común de la suite de administración.
# shellcheck source=scripts/terminal-style.sh
source "$SCRIPT_DIR/terminal-style.sh"

HOST="$(hostname -s)"
OUTPUT_MODE="human"
case "${1:-}" in
"")
  ;;
--machine-readable)
  OUTPUT_MODE="machine"
  ;;
*)
  echo "Uso: $0 [--machine-readable]" >&2
  exit 2
  ;;
esac

if [[ "$OUTPUT_MODE" == "human" && "${NIX_MAINTENANCE_CONTEXT:-no}" != "yes" ]]; then
  term_banner "Comprobación de reinicio" "$HOST"
fi

BOOTED="${NIX_REBOOT_CHECK_BOOTED_PATH:-/run/booted-system}"
NEXT="${NIX_REBOOT_CHECK_NEXT_PATH:-/nix/var/nix/profiles/system}"

report_required() {
  if [[ "$OUTPUT_MODE" == "machine" ]]; then
    echo required
  else
    term_warning "$1"
  fi
  exit 0
}

report_not_required() {
  if [[ "$OUTPUT_MODE" == "machine" ]]; then
    echo not-required
  else
    term_success "No es necesario reiniciar."
  fi
  exit 0
}

report_unknown() {
  local message="$1"
  local status="${2:-2}"

  if [[ "$OUTPUT_MODE" == "machine" ]]; then
    echo unknown
    exit 0
  fi

  term_error "$message"
  exit "$status"
}

[[ -e "$BOOTED" ]] || report_unknown "No se puede identificar el sistema que está arrancado." 1
[[ -e "$NEXT" ]] || report_unknown "No se puede identificar la generación seleccionada." 1

if [[ -n "${NIX_REBOOT_CHECK_OPERATION:-}" ]]; then
  OPERATION="$NIX_REBOOT_CHECK_OPERATION"
elif ! OPERATION="$(nix eval --no-write-lock-file --raw ".#nixosConfigurations.$HOST.config.system.autoUpgrade.operation" 2>/dev/null)"; then
  report_unknown "No se pudo consultar la estrategia de actualización del host." 2
fi

BOOTED_SYSTEM="$(readlink -f "$BOOTED")"
NEXT_SYSTEM="$(readlink -f "$NEXT")"

if [[ "$OPERATION" == "boot" && "$BOOTED_SYSTEM" != "$NEXT_SYSTEM" ]]; then
  # A guarded automatic switch changes the running userspace without requiring
  # a reboot when kernel, modules, initrd and systemd remain identical. Its
  # marker is bound to the exact selected generation, never to a stale path.
  LIVE_MARKER="${NIX_REBOOT_CHECK_LIVE_MARKER:-/var/lib/nixos-stable-update/live-applied-generation}"
  if [[ -f "$LIVE_MARKER" && "$(<"$LIVE_MARKER")" == "$NEXT_SYSTEM" ]]; then
    OPERATION="switch"
  else
    report_required "Reinicio pendiente: hay una generación preparada para el próximo arranque."
  fi
elif [[ "$OPERATION" == "boot" && "$BOOTED_SYSTEM" == "$NEXT_SYSTEM" ]]; then
  LIVE_MARKER="${NIX_REBOOT_CHECK_LIVE_MARKER:-/var/lib/nixos-stable-update/live-applied-generation}"
  if [[ -f "$LIVE_MARKER" ]]; then
    rm -f -- "$LIVE_MARKER"
  fi
  report_not_required
fi

if [[ "$OPERATION" != "switch" ]]; then
  report_unknown "Estrategia de actualización no reconocida: $OPERATION" 2
fi

changed_components=()
unverified=0

for component in kernel kernel-modules initrd systemd; do
  booted_component="$BOOTED/$component"
  next_component="$NEXT/$component"

  if [[ ! -e "$booted_component" || ! -e "$next_component" ]]; then
    unverified=1
    continue
  fi

  if [[ "$(readlink -f "$booted_component")" != "$(readlink -f "$next_component")" ]]; then
    changed_components+=("$component")
  fi
done

if ((${#changed_components[@]} > 0)); then
  report_required "Reinicio necesario: cambios en ${changed_components[*]}."
fi

if ((unverified)); then
  report_unknown "No se pudo comprobar si hace falta reiniciar." 2
fi

report_not_required
