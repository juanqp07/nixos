#!/usr/bin/env bash
# Compares the NixOS generations represented by two Flake checkouts.
# Prints a Markdown report for Atlas and Pico; it never builds or deploys.

set -uo pipefail

BASE_FLAKE="${1:?Usage: nix-reboot-impact.sh <base-flake-dir> <candidate-flake-dir>}"
CANDIDATE_FLAKE="${2:?Usage: nix-reboot-impact.sh <base-flake-dir> <candidate-flake-dir>}"

eval_attr() {
  local flake_dir="$1"
  local host="$2"
  local attribute="$3"
  local format="$4"
  if [[ "$format" == json ]]; then
    nix eval --no-write-lock-file --json "$flake_dir#nixosConfigurations.$host.$attribute"
  else
    nix eval --no-write-lock-file --raw "$flake_dir#nixosConfigurations.$host.$attribute"
  fi
}

declare -A REBOOT_RESULT MANUAL_RESULT REBOOT_DETAILS MANUAL_DETAILS
unknown_found=no

compare_component() {
  local host="$1"
  local label="$2"
  local attribute="$3"
  local format="$4"
  local category="$5"
  local old_value new_value

  if ! old_value="$(eval_attr "$BASE_FLAKE" "$host" "$attribute" "$format" 2>/dev/null)"; then
    unknown_found=yes
    if [[ "$category" == reboot ]]; then
      REBOOT_RESULT["$host"]="indeterminado"
      REBOOT_DETAILS["$host"]+="$label (base no evaluable); "
    else
      MANUAL_RESULT["$host"]="indeterminado"
      MANUAL_DETAILS["$host"]+="$label (base no evaluable); "
    fi
    return
  fi

  if ! new_value="$(eval_attr "$CANDIDATE_FLAKE" "$host" "$attribute" "$format" 2>/dev/null)"; then
    unknown_found=yes
    if [[ "$category" == reboot ]]; then
      REBOOT_RESULT["$host"]="indeterminado"
      REBOOT_DETAILS["$host"]+="$label (candidato no evaluable); "
    else
      MANUAL_RESULT["$host"]="indeterminado"
      MANUAL_DETAILS["$host"]+="$label (candidato no evaluable); "
    fi
    return
  fi

  [[ "$old_value" == "$new_value" ]] && return

  if [[ "$category" == reboot ]]; then
    [[ "${REBOOT_RESULT[$host]}" == "indeterminado" ]] || REBOOT_RESULT["$host"]="sí"
    REBOOT_DETAILS["$host"]+="$label; "
  else
    [[ "${MANUAL_RESULT[$host]}" == "indeterminado" ]] || MANUAL_RESULT["$host"]="sí"
    MANUAL_DETAILS["$host"]+="$label; "
  fi
}

for host in atlas pico; do
  REBOOT_RESULT["$host"]="no"
  MANUAL_RESULT["$host"]="no"
  REBOOT_DETAILS["$host"]=""
  MANUAL_DETAILS["$host"]=""

  compare_component "$host" "kernel" "config.boot.kernelPackages.kernel.drvPath" raw reboot
  compare_component "$host" "módulos del kernel" "config.system.modulesTree" json reboot
  compare_component "$host" "initrd" "config.system.build.initialRamdisk.drvPath" raw reboot
  compare_component "$host" "systemd" "config.systemd.package.drvPath" raw reboot

  compare_component "$host" "Docker systemd unit" 'config.systemd.units."docker.service".text' raw manual
  compare_component "$host" "firewall TCP ports" "config.networking.firewall.allowedTCPPorts" json manual
  compare_component "$host" "firewall UDP ports" "config.networking.firewall.allowedUDPPorts" json manual
  compare_component "$host" "firewall trusted interfaces" "config.networking.firewall.trustedInterfaces" json manual
  compare_component "$host" "firewall interfaces" "config.networking.firewall.interfaces" json manual
  compare_component "$host" "firewall custom commands" "config.networking.firewall.extraCommands" raw manual
  compare_component "$host" "firewall cleanup commands" "config.networking.firewall.extraStopCommands" raw manual
  compare_component "$host" "nftables enablement" "config.networking.nftables.enable" raw manual
  compare_component "$host" "Docker daemon settings" "config.virtualisation.docker.daemon.settings" json manual
  compare_component "$host" "filesystem declarations" "config.fileSystems" json manual
  compare_component "$host" "swap declarations" "config.swapDevices" json manual

  case "$host" in
  atlas)
    compare_component "$host" "Arcane Manager unit" 'config.systemd.units."docker-arcane.service".text' raw manual
    compare_component "$host" "Arcane PostgreSQL unit" 'config.systemd.units."docker-arcane-postgres.service".text' raw manual
    compare_component "$host" "Arcane proxy unit" 'config.systemd.units."docker-arcane-docker-proxy.service".text' raw manual
    compare_component "$host" "Atlas Docker firewall unit" 'config.systemd.units."docker-published-ports-private.service".text' raw manual
    ;;
  pico)
    compare_component "$host" "Arcane Agent unit" 'config.systemd.units."docker-arcane-agent.service".text' raw manual
    ;;
  esac

  compare_component "$host" "Docker Engine" "config.virtualisation.docker.package.drvPath" raw manual
  compare_component "$host" "gestor Nix" "config.nix.package.drvPath" raw manual
  compare_component "$host" "NetworkManager" "pkgs.networkmanager.drvPath" raw manual
  compare_component "$host" "NetBird" "pkgs.netbird.drvPath" raw manual
  compare_component "$host" "OpenSSH" "pkgs.openssh.drvPath" raw manual
  compare_component "$host" "nftables" "pkgs.nftables.drvPath" raw manual
  compare_component "$host" "iptables" "pkgs.iptables.drvPath" raw manual
  compare_component "$host" "iproute2" "pkgs.iproute2.drvPath" raw manual
  compare_component "$host" "util-linux" "pkgs.util-linux.drvPath" raw manual
  compare_component "$host" "e2fsprogs" "pkgs.e2fsprogs.drvPath" raw manual
done

printf '%s\n' "## Informe de reinicio y componentes protegidos"
printf '%s\n' ""
printf '%s\n' "| Servidor | ¿Reinicio necesario? | ¿Revisión manual de componentes críticos? |"
printf '%s\n' "|---|---:|---:|"
for host in atlas pico; do
  printf '| %s | %s | %s |\n' "$host" "${REBOOT_RESULT[$host]}" "${MANUAL_RESULT[$host]}"
done

printf '%s\n' ""
printf '%s\n' "### Detalle"
for host in atlas pico; do
  printf '%s\n' ""
  printf '**%s**\n' "$host"

  if [[ -n "${REBOOT_DETAILS[$host]}" ]]; then
    printf -- '- Reinicio: %s\n' "${REBOOT_DETAILS[$host]}"
  else
    printf '%s\n' "- Reinicio: no cambian kernel, módulos, initrd ni systemd."
  fi

  if [[ -n "${MANUAL_DETAILS[$host]}" ]]; then
    printf -- '- Revisión manual: %s\n' "${MANUAL_DETAILS[$host]}"
  else
    printf '%s\n' "- Revisión manual: no cambian los paquetes protegidos de Docker, arranque, red, acceso remoto, firewall o almacenamiento."
  fi
done

printf '%s\n' ""
printf '%s\n' "> El resultado compara las derivaciones evaluadas en la base y en la rama candidata. No reinicia ni despliega los servidores. Un resultado indeterminado debe revisarse antes de aplicar."

if [[ "$unknown_found" == yes ]]; then
  exit 2
fi
