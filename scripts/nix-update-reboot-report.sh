#!/usr/bin/env bash
set -Eeuo pipefail

BASE_FLAKE="$(cd -- "${1:?Usage: nix-update-reboot-report.sh <base-flake-dir> <candidate-flake-dir>}" && pwd)"
CANDIDATE_FLAKE="$(cd -- "${2:?Usage: nix-update-reboot-report.sh <base-flake-dir> <candidate-flake-dir>}" && pwd)"
COMPONENTS=(kernel kernel-modules initrd systemd)

printf '## Informe de reinicio\n\n'
printf 'Comparación de las clausuras NixOS completas de `main` y de esta actualización.\n\n'
printf '| Servidor | Resultado | Componentes que cambian |\n'
printf '|---|---|---|\n'

for host in atlas pico; do
  if ! base_system="$(nix build --no-link --print-out-paths --show-trace --no-write-lock-file \
    "$BASE_FLAKE#nixosConfigurations.$host.config.system.build.toplevel")"; then
    printf '| %s | **Indeterminado** | No se pudo construir la configuración base |\n' "$host"
    continue
  fi

  if ! candidate_system="$(nix build --no-link --print-out-paths --show-trace --no-write-lock-file \
    "$CANDIDATE_FLAKE#nixosConfigurations.$host.config.system.build.toplevel")"; then
    printf '| %s | **Indeterminado** | No se pudo construir la configuración candidata |\n' "$host"
    continue
  fi

  changed=()
  unknown=0

  for component in "${COMPONENTS[@]}"; do
    if [[ ! -e "$base_system/$component" || ! -e "$candidate_system/$component" ]]; then
      unknown=1
      continue
    fi

    base_path="$(readlink -f "$base_system/$component")"
    candidate_path="$(readlink -f "$candidate_system/$component")"
    [[ "$base_path" == "$candidate_path" ]] || changed+=("$component")
  done

  if ((unknown)); then
    printf '| %s | **Indeterminado** | Faltan componentes para una comparación completa |\n' "$host"
  elif (("${#changed[@]}" > 0)); then
    joined="$(
      IFS=', '
      printf '%s' "${changed[*]}"
    )"
    printf '| %s | **Reinicio necesario** | %s |\n' "$host" "$joined"
  else
    printf '| %s | **No necesario** | Ninguno de los cuatro componentes de arranque |\n' "$host"
  fi
done

printf '\n> El informe compara kernel, módulos, initrd y systemd entre las generaciones construidas. No sustituye las comprobaciones operativas posteriores ni implica que los contenedores no necesiten recrearse.\n'
