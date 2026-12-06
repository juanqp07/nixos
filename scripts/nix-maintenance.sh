#!/usr/bin/env bash
# Mantenimiento NixOS: salida resumida y errores con contexto.
# Nunca añade, confirma ni descarta cambios del repositorio automáticamente.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
FLAKE_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
cd "$FLAKE_DIR"

# Estilo común para KDE Plasma, Konsole y sesiones SSH.
# shellcheck source=scripts/terminal-style.sh
source "$SCRIPT_DIR/terminal-style.sh"

# Adaptadores del antiguo vocabulario visual al API compartido term_*.
# Se mantienen locales a este script para no ampliar innecesariamente la
# interfaz de terminal-style.sh.
banner() {
  term_banner "Mantenimiento NixOS" "$1"
}

section() {
  local number="$1"
  local title="$2"
  local description="${3:-}"

  term_section "${number} · ${title}"
  if [[ -n "$description" ]]; then
    term_info "$description"
  fi
}

note() {
  term_info "$*"
}

warning() {
  term_warning "$*"
}

format_duration() {
  local total_seconds="${1:-0}"
  local hours minutes seconds

  [[ "$total_seconds" =~ ^[0-9]+$ ]] || total_seconds=0
  hours=$((total_seconds / 3600))
  minutes=$(((total_seconds % 3600) / 60))
  seconds=$((total_seconds % 60))

  if ((hours > 0)); then
    printf '%dh %02dm %02ds' "$hours" "$minutes" "$seconds"
  elif ((minutes > 0)); then
    printf '%dm %02ds' "$minutes" "$seconds"
  else
    printf '%ds' "$seconds"
  fi
}

# Bash 5 proporciona EPOCHREALTIME con microsegundos. Convertimos el reloj
# a décimas para que el spinner no repita "0s", "1s", etc. cuatro veces por
# segundo al refrescarse cada 250 ms.
get_clock_tenths() {
  local timestamp="${EPOCHREALTIME:-}"
  local whole_seconds fractional

  if [[ "$timestamp" =~ ^([0-9]+)\.([0-9]{1,6})$ ]]; then
    whole_seconds="${BASH_REMATCH[1]}"
    fractional="${BASH_REMATCH[2]}000000"
    printf '%s%s' "$whole_seconds" "${fractional:0:1}"
  else
    # Compatibilidad con Bash sin EPOCHREALTIME (resolución de un segundo).
    printf '%s0' "$SECONDS"
  fi
}

format_elapsed() {
  local tenths="${1:-0}"
  local total_seconds=$((tenths / 10))
  local tenth_digit=$((tenths % 10))

  if ((total_seconds >= 3600)); then
    printf '%dh %02dm %02d.%ds' \
      "$((total_seconds / 3600))" \
      "$(((total_seconds % 3600) / 60))" \
      "$((total_seconds % 60))" \
      "$tenth_digit"
  elif ((total_seconds >= 60)); then
    printf '%dm %02d.%ds' \
      "$((total_seconds / 60))" \
      "$((total_seconds % 60))" \
      "$tenth_digit"
  else
    printf '%d.%ds' "$total_seconds" "$tenth_digit"
  fi
}

print_summary() {
  local duration="$1"
  local result="$2"

  term_rule
  term_section "RESUMEN DEL MANTENIMIENTO"
  term_info "Equipo: $HOST"
  term_info "Duración: $(format_duration "$duration")"
  if [[ "$INPUTS_CHANGED" == yes ]]; then
    term_info "Inputs del flake: se han detectado cambios en flake.lock"
  elif [[ -n "$LOCK_SNAPSHOT" && -f "$LOCK_SNAPSHOT" ]]; then
    term_info "Inputs del flake: sin cambios"
  fi
  if [[ "$PACKAGE_DIFF_AVAILABLE" == yes ]]; then
    term_info "Paquetes: $PACKAGE_UPDATED modificados · $PACKAGE_ADDED añadidos · $PACKAGE_REMOVED eliminados"
  fi
  case "$REBOOT_STATUS" in
  required)
    term_warning "Reinicio: necesario"
    ;;
  not-required)
    term_success "Reinicio: no necesario"
    ;;
  *)
    term_warning "Reinicio: no se ha podido determinar"
    ;;
  esac

  case "$result" in
  "Configuración aplicada" | "Preparada para el próximo arranque")
    term_success "$result"
    ;;
  "Aplicación cancelada")
    term_warning "$result"
    ;;
  *)
    term_info "$result"
    ;;
  esac
}

die() {
  EXIT_SUMMARY="$*"
  term_error "$*"
  exit 1
}

need_command() {
  command -v "$1" >/dev/null 2>&1 || die "No se encuentra el comando requerido: $1"
}

for command in nix git sudo mktemp tail sed date sleep cat env cp diff readlink basename df jq flock; do
  need_command "$command"
done

HOST="$(hostname -s)"
[[ -n "$HOST" ]] || die "No se pudo detectar el hostname."
if [[ "$HOST" == "atlas" || "$HOST" == "pico" ]]; then
  need_command python3
fi

# Auto package updates pass exact, immutable revisions after their safety gate.
# Manual maintenance reuses the last safely applied revisions when flake.lock
# has not advanced, preventing a routine nix-maintain from downgrading packages.
NIX_STABLE_INPUT_ARGS=()
STABLE_UPDATE_STATE="/var/lib/nixos-stable-update"
if [[ "${NIXOS_AUTO_PACKAGE_UPDATE:-no}" == "yes" ]]; then
  for rev in "${NIXOS_AUTO_NIXPKGS_REV:-}" "${NIXOS_AUTO_HOME_MANAGER_REV:-}"; do
    [[ "$rev" =~ ^[0-9a-f]{40}$ ]] || die "Revisiones estables automáticas no válidas."
  done
  NIX_STABLE_INPUT_ARGS=(
    --override-input nixpkgs-stable "github:NixOS/nixpkgs/${NIXOS_AUTO_NIXPKGS_REV}"
    --override-input home-manager-stable "github:nix-community/home-manager/${NIXOS_AUTO_HOME_MANAGER_REV}"
  )
elif [[ "$HOST" == "atlas" || "$HOST" == "pico" ]] &&
  [[ -f "$STABLE_UPDATE_STATE/applied-nixpkgs-rev" && -f "$STABLE_UPDATE_STATE/applied-home-manager-rev" &&
    -f "$STABLE_UPDATE_STATE/baseline-lock-nixpkgs-rev" && -f "$STABLE_UPDATE_STATE/baseline-lock-home-manager-rev" ]]; then
  local_lock_nixpkgs="$(jq -er '.nodes["nixpkgs-stable"].locked.rev' flake.lock)"
  local_lock_home_manager="$(jq -er '.nodes["home-manager-stable"].locked.rev' flake.lock)"
  if [[ "$local_lock_nixpkgs" == "$(<"$STABLE_UPDATE_STATE/baseline-lock-nixpkgs-rev")" &&
  "$local_lock_home_manager" == "$(<"$STABLE_UPDATE_STATE/baseline-lock-home-manager-rev")" ]]; then
    applied_nixpkgs="$(<"$STABLE_UPDATE_STATE/applied-nixpkgs-rev")"
    applied_home_manager="$(<"$STABLE_UPDATE_STATE/applied-home-manager-rev")"
    [[ "$applied_nixpkgs" =~ ^[0-9a-f]{40}$ && "$applied_home_manager" =~ ^[0-9a-f]{40}$ ]] ||
      die "El estado de las revisiones estables aplicadas no es válido."
    NIX_STABLE_INPUT_ARGS=(
      --override-input nixpkgs-stable "github:NixOS/nixpkgs/$applied_nixpkgs"
      --override-input home-manager-stable "github:nix-community/home-manager/$applied_home_manager"
    )
  fi
fi

if [[ "${NIXOS_MAINTENANCE_LOCK_HELD:-no}" != "yes" ]]; then
  # El mantenimiento se ejecuta como usuario y eleva privilegios solo para
  # operaciones concretas. /run/lock suele ser escribible únicamente por root,
  # por lo que el bloqueo debe residir en un directorio privado del usuario.
  if [[ -n "${XDG_RUNTIME_DIR:-}" && -d "$XDG_RUNTIME_DIR" &&
    -O "$XDG_RUNTIME_DIR" && -w "$XDG_RUNTIME_DIR" ]]; then
    lock_base="$XDG_RUNTIME_DIR"
  elif [[ -n "${XDG_STATE_HOME:-}" && "$XDG_STATE_HOME" == /* ]]; then
    lock_base="$XDG_STATE_HOME"
  else
    lock_base="$HOME/.local/state"
  fi
  lock_dir="$lock_base/nixos-maintenance"

  if ! mkdir -p -- "$lock_dir" || ! chmod 0700 -- "$lock_dir"; then
    die "No se pudo preparar el directorio privado para el bloqueo: $lock_dir"
  fi
  if [[ ! -O "$lock_dir" || ! -w "$lock_dir" ]]; then
    die "El directorio de bloqueo no pertenece al usuario actual o no es escribible: $lock_dir"
  fi

  # El archivo permanece en su sitio entre ejecuciones: no borrarlo al salir
  # evita carreras entre procesos que estén esperando adquirir el mismo inode.
  lock_umask="$(umask)"
  umask 077
  exec 9>"$lock_dir/maintenance.lock" ||
    die "No se pudo abrir el archivo de bloqueo: $lock_dir/maintenance.lock"
  umask "$lock_umask"
  flock -n 9 || die "Ya hay otra tarea de mantenimiento NixOS en curso."
fi

# El spinner se pinta en stderr para no contaminar salidas capturadas.
# Solo se activa en terminales interactivas; CI y logs conservan salida limpia.
SPINNER_ACTIVE=no

clear_spinner() {
  if [[ "$SPINNER_ACTIVE" == yes ]]; then
    # wait_with_spinner deja el cursor al final de la segunda línea.
    # Subimos al estado, limpiamos las dos líneas y dejamos el cursor en la
    # posición inicial para que el siguiente mensaje no herede texto antiguo.
    printf '\033[1A\r\033[2K\033[1B\r\033[2K\033[1A\r' >&2
    SPINNER_ACTIVE=no
  fi
}

NOTIFICATION_ENABLED=no
NOTIFICATION_TASK="Mantenimiento"
EXIT_SUMMARY=""

# Informe de cambios: se conserva la generación anterior y una copia del lock
# solo durante esta ejecución. Nunca se modifica ni se restaura el repositorio.
REPORT_DIR=""
LOCK_SNAPSHOT=""
BUILD_OUT_LINK=""
BASE_SYSTEM=""
PREVIOUS_SELECTED_SYSTEM=""
PREVIOUS_BOOTED_SYSTEM=""
NEW_SYSTEM=""
INPUTS_CHANGED=no
PACKAGE_DIFF_AVAILABLE=no
PACKAGE_UPDATED=0
PACKAGE_ADDED=0
PACKAGE_REMOVED=0
REBOOT_STATUS=unknown

notify_desktop() {
  local urgency="$1"
  local title="$2"
  local body="$3"
  local bus_address="${DBUS_SESSION_BUS_ADDRESS:-}"

  # Las notificaciones son opcionales: sin libnotify o sin una sesión D-Bus,
  # el mantenimiento sigue funcionando y la terminal conserva los detalles.
  command -v notify-send >/dev/null 2>&1 || return 0

  if [[ -z "$bus_address" && -n "${XDG_RUNTIME_DIR:-}" && -S "${XDG_RUNTIME_DIR}/bus" ]]; then
    bus_address="unix:path=${XDG_RUNTIME_DIR}/bus"
  fi
  [[ -n "$bus_address" ]] || return 0

  DBUS_SESSION_BUS_ADDRESS="$bus_address" notify-send \
    --app-name="Mantenimiento NixOS" \
    --urgency="$urgency" \
    --expire-time=10000 \
    "$title" "$body" >/dev/null 2>&1 || true
}

finish_with_notification() {
  local exit_status="$?"
  local details

  trap - EXIT
  clear_spinner

  if [[ "$NOTIFICATION_ENABLED" == yes ]]; then
    if ((exit_status == 0)); then
      details="${APPLY_RESULT:-Operación completada correctamente}"
      notify_desktop normal "NixOS · ${HOST:-equipo}" \
        "${NOTIFICATION_TASK}: terminado" "$details"
    else
      details="${EXIT_SUMMARY:-Consulta la terminal para ver los detalles del error.}"
      notify_desktop critical "NixOS · ${HOST:-equipo}" \
        "${NOTIFICATION_TASK}: error (código ${exit_status})" "$details"
    fi
  fi

  if [[ -n "$REPORT_DIR" && -d "$REPORT_DIR" ]]; then
    rm -rf -- "$REPORT_DIR"
  fi

  exit "$exit_status"
}

trap finish_with_notification EXIT

wait_with_spinner() {
  local command_pid="$1"
  local log_file="${2:-}"
  local spinner_started
  local now_tenths
  local frame=0
  local status=0
  local elapsed
  local preview_line preview_width command_preview
  local -a terminal_size=()
  local -a command_args=("${@:3}")
  local -a frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')

  # Los comandos de captura (nix eval --raw, por ejemplo) pueden no escribir
  # nada hasta finalizar. Mostrar el comando desde el primer frame evita que
  # "En curso" aparezca vacío; cuando haya salida, se sustituye por su última línea.
  if (("${#command_args[@]}" > 0)); then
    printf -v command_preview '%q ' "${command_args[@]}"
    command_preview="${command_preview% }"
  else
    command_preview="proceso PID $command_pid"
  fi

  spinner_started="$(get_clock_tenths)"

  if [[ -t 2 && "${TERM:-dumb}" != "dumb" && -z "${CI:-}" ]]; then
    while kill -0 "$command_pid" 2>/dev/null; do
      now_tenths="$(get_clock_tenths)"
      elapsed="$(format_elapsed "$((now_tenths - spinner_started))")"

      # Leer la última línea del registro y eliminar ANSI/controles para que
      # la vista previa no rompa el panel de dos líneas.
      if [[ -n "$log_file" && -s "$log_file" ]]; then
        preview_line="$(tail -n 1 -- "$log_file" 2>/dev/null |
          sed -E 's/\x1B\[[0-9;?]*[ -/]*[@-~]//g; s/\r/ /g; s/[[:cntrl:]]//g' || true)"
      else
        preview_line=""
      fi

      if [[ -z "$preview_line" ]]; then
        preview_line="Ejecutando: $command_preview"
      fi

      # Usar el ancho real de la terminal; COLUMNS queda como alternativa.
      if read -r -a terminal_size < <(stty size 2>/dev/null); then
        preview_width="${terminal_size[1]:-}"
      else
        preview_width="${COLUMNS:-100}"
      fi
      [[ "$preview_width" =~ ^[0-9]+$ ]] || preview_width=100
      preview_width=$((preview_width - 8))
      ((preview_width < 20)) && preview_width=20
      if ((${#preview_line} > preview_width)); then
        preview_line="${preview_line:0:$((preview_width - 1))}…"
      fi

      # El panel ocupa exactamente dos líneas. En cada refresco subimos una
      # fila con CSI A y volvemos al inicio; así no dependemos de ESC[s/ESC[u
      # (save/restore), que algunas capturas de terminal no reproducen bien.
      if [[ "$SPINNER_ACTIVE" == yes ]]; then
        printf '\033[1A\r' >&2
      fi
      printf '\033[2K%b  %s%b  En curso · %s\n\033[2K%b    ↳ %s%b' \
        "$TERM_STYLE_CYAN$TERM_STYLE_BOLD" \
        "${frames[$frame]}" \
        "$TERM_STYLE_RESET" \
        "$elapsed" \
        "$TERM_STYLE_MUTED" \
        "$preview_line" \
        "$TERM_STYLE_RESET" >&2
      SPINNER_ACTIVE=yes

      sleep 0.25 || true
      frame=$(((frame + 1) % ${#frames[@]}))
    done

    clear_spinner
  fi

  wait "$command_pid" || status=$?
  return "$status"
}

# Ejecuta cualquier operación mostrando actividad sin inundar la terminal.
# La salida normal se conserva en un temporal y solo se enseña si se solicita
# expresamente o si el comando falla.
run_step_internal() {
  local show_output="$1"
  local description="$2"
  shift 2

  local log_file status started_at finished_at elapsed command_pid

  log_file="$(mktemp)" || die "No se pudo crear un archivo temporal para registrar la operación."
  started_at="$(date +%s)"
  term_step "$description"

  # Autenticar antes de lanzar sudo en segundo plano evita que el spinner
  # sobrescriba una petición interactiva de contraseña.
  if [[ "${1:-}" == sudo ]]; then
    if sudo -v; then
      :
    else
      status=$?
      rm -f "$log_file"
      EXIT_SUMMARY="$description (autenticación sudo cancelada o fallida)"
      term_error "$description (autenticación sudo cancelada o fallida)"
      return "$status"
    fi
  fi

  "$@" >"$log_file" 2>&1 &
  command_pid=$!

  if wait_with_spinner "$command_pid" "$log_file" "$@"; then
    finished_at="$(date +%s)"
    elapsed="$((finished_at - started_at))"

    if [[ "$show_output" == yes && -s "$log_file" ]]; then
      cat "$log_file"
    fi

    rm -f "$log_file"
    term_success "Completado · $(format_duration "$elapsed")"
  else
    status=$?
    EXIT_SUMMARY="$description (código $status)"
    term_error "$description (código $status)"
    if [[ -s "$log_file" ]]; then
      term_info "Detalle del error (últimas 20 líneas):"
      tail -n 20 "$log_file" >&2 || true
    fi
    rm -f "$log_file"
    return "$status"
  fi
}

run_step() {
  run_step_internal no "$@"
}

# Variante para comprobaciones que producen un resumen útil en caso de éxito.
run_step_show() {
  run_step_internal yes "$@"
}

# Variante para comandos cuyo stdout se usa como valor de retorno. El progreso
# y los diagnósticos se envían por stderr para que command substitution siga
# recibiendo exclusivamente el resultado del comando.
run_step_capture() {
  local description="$1"
  shift

  local stdout_file stderr_file status started_at finished_at elapsed command_pid

  stdout_file="$(mktemp)" || die "No se pudo crear un temporal para la salida del comando."
  stderr_file="$(mktemp)" || {
    rm -f "$stdout_file"
    die "No se pudo crear un temporal para los errores del comando."
  }

  started_at="$(date +%s)"
  term_step "$description" >&2
  "$@" >"$stdout_file" 2>"$stderr_file" &
  command_pid=$!

  if wait_with_spinner "$command_pid" "$stderr_file" "$@"; then
    finished_at="$(date +%s)"
    elapsed="$((finished_at - started_at))"

    if [[ -s "$stderr_file" ]]; then
      cat "$stderr_file" >&2
    fi
    term_success "Completado · $(format_duration "$elapsed")" >&2
    cat "$stdout_file"
  else
    status=$?
    EXIT_SUMMARY="$description (código $status)"
    term_error "$description (código $status)" >&2
    if [[ -s "$stderr_file" ]]; then
      term_info "Detalle del error (últimas 20 líneas):" >&2
      tail -n 20 "$stderr_file" >&2 || true
    fi
    if [[ -s "$stdout_file" ]]; then
      term_info "Salida del comando (últimas 20 líneas):" >&2
      tail -n 20 "$stdout_file" >&2 || true
    fi
    rm -f "$stdout_file" "$stderr_file"
    return "$status"
  fi

  rm -f "$stdout_file" "$stderr_file"
}

prepare_report_context() {
  REPORT_DIR="$(mktemp -d)" || die "No se pudo crear el directorio temporal del informe."
  LOCK_SNAPSHOT="$REPORT_DIR/flake.lock.before"
  BUILD_OUT_LINK="$REPORT_DIR/system-build"
}

capture_baseline() {
  BASE_SYSTEM=""
  PREVIOUS_SELECTED_SYSTEM=""
  PREVIOUS_BOOTED_SYSTEM=""

  # /run/current-system representa el sistema en ejecución después de switch.
  # /run/booted-system conserva la generación con la que arrancó el kernel.
  if [[ -e /run/current-system ]]; then
    BASE_SYSTEM="$(readlink -f /run/current-system 2>/dev/null || true)"
  fi
  if [[ -e /run/booted-system ]]; then
    PREVIOUS_BOOTED_SYSTEM="$(readlink -f /run/booted-system 2>/dev/null || true)"
  fi
  if [[ -e /nix/var/nix/profiles/system ]]; then
    PREVIOUS_SELECTED_SYSTEM="$(readlink -f /nix/var/nix/profiles/system 2>/dev/null || true)"
  fi
  if [[ -z "$BASE_SYSTEM" || ! -d "$BASE_SYSTEM" ]]; then
    BASE_SYSTEM="$PREVIOUS_BOOTED_SYSTEM"
  fi
  if [[ -z "$BASE_SYSTEM" || ! -d "$BASE_SYSTEM" ]]; then
    BASE_SYSTEM="$PREVIOUS_SELECTED_SYSTEM"
  fi
  [[ -d "$BASE_SYSTEM" ]] || BASE_SYSTEM=""

  term_section "ESTADO INICIAL"
  if [[ -n "$BASE_SYSTEM" ]]; then
    term_info "Generación en ejecución: $BASE_SYSTEM"
  else
    term_warning "No se ha podido identificar la generación en ejecución."
  fi
  if [[ -n "$PREVIOUS_BOOTED_SYSTEM" ]]; then
    term_info "Generación con la que arrancó el kernel: $PREVIOUS_BOOTED_SYSTEM"
  fi
  if [[ -n "$PREVIOUS_SELECTED_SYSTEM" ]]; then
    term_info "Generación seleccionada: $PREVIOUS_SELECTED_SYSTEM"
  fi
  term_info "Nix: $(nix --version 2>/dev/null || printf 'versión no disponible')"
}

system_version() {
  local system_path="$1"
  local version=""

  # El toplevel contiene el valor de versión generado para esa generación.
  # Leerlo evita ejecutar un nixos-version que pudiera consultar el sistema activo.
  if [[ -r "$system_path/nixos-version" ]]; then
    version="$(sed -n '1p' "$system_path/nixos-version" || true)"
  fi
  if [[ -n "$version" ]]; then
    printf '%s' "$version"
  else
    basename "$system_path"
  fi
}

system_kernel() {
  local system_path="$1"
  local kernel_path=""

  if [[ -e "$system_path/kernel" ]]; then
    kernel_path="$(readlink -f "$system_path/kernel" 2>/dev/null || true)"
  fi
  if [[ -n "$kernel_path" ]]; then
    # kernel apunta normalmente a .../<paquete-linux>/bzImage.
    basename "$(dirname "$kernel_path")"
  else
    printf 'no disponible'
  fi
}

show_generation_metadata() {
  local old_version old_kernel new_version new_kernel

  term_section "GENERACIONES COMPARADAS"
  if [[ -n "$BASE_SYSTEM" ]]; then
    old_version="$(system_version "$BASE_SYSTEM")"
    old_kernel="$(system_kernel "$BASE_SYSTEM")"
    term_info "Anterior (en ejecución): $old_version"
    term_info "Kernel anterior: $old_kernel"
    term_info "Ruta anterior: $BASE_SYSTEM"
  else
    term_warning "No hay una generación anterior legible para comparar."
  fi

  new_version="$(system_version "$NEW_SYSTEM")"
  new_kernel="$(system_kernel "$NEW_SYSTEM")"
  term_info "Nueva: $new_version"
  term_info "Kernel nuevo: $new_kernel"
  term_info "Ruta nueva: $NEW_SYSTEM"

  if [[ -n "$PREVIOUS_SELECTED_SYSTEM" && "$PREVIOUS_SELECTED_SYSTEM" != "$BASE_SYSTEM" ]]; then
    term_info "Aviso: la generación seleccionada antes del mantenimiento no coincidía con la arrancada."
    term_info "Seleccionada antes: $PREVIOUS_SELECTED_SYSTEM"
  fi
}

show_flake_input_changes() {
  local status=0

  term_section "CAMBIOS EN INPUTS / FLAKE.LOCK"
  if [[ ! -f "$LOCK_SNAPSHOT" ]]; then
    term_skip "No se ha actualizado flake.lock en esta operación."
    return 0
  fi

  if diff -u --label "flake.lock (antes)" --label "flake.lock (después)" \
    "$LOCK_SNAPSHOT" "$FLAKE_DIR/flake.lock"; then
    term_success "Los inputs no han cambiado."
  else
    status=$?
    if ((status == 1)); then
      INPUTS_CHANGED=yes
      term_info "Diff completo: revisiones, hashes y metadatos de los inputs modificados."
    else
      warning "No se pudo generar el diff de flake.lock (código $status)."
    fi
  fi
}

show_closure_changes() {
  local diff_output=""
  local counts=""

  term_section "CAMBIOS REALES EN PAQUETES"
  if [[ -z "$BASE_SYSTEM" || ! -d "$BASE_SYSTEM" ]]; then
    warning "No hay una generación anterior válida; se omite la comparación de paquetes."
    return 0
  fi
  if [[ -z "$NEW_SYSTEM" || ! -d "$NEW_SYSTEM" ]]; then
    warning "No se ha encontrado la nueva generación construida."
    return 0
  fi

  if diff_output="$(run_step_capture \
    "Comparando las clausuras NixOS anterior y nueva" \
    nix store diff-closures "$BASE_SYSTEM" "$NEW_SYSTEM")"; then
    PACKAGE_DIFF_AVAILABLE=yes
    if [[ -z "$diff_output" ]]; then
      PACKAGE_UPDATED=0
      PACKAGE_ADDED=0
      PACKAGE_REMOVED=0
      term_success "No se detectan diferencias de paquetes entre ambas generaciones."
      return 0
    fi

    counts="$(printf '%s\n' "$diff_output" | awk '
      /: ∅ →/ { added++; next }
      /→ ∅/ { removed++; next }
      NF { modified++ }
      END { printf "%d %d %d", modified, added, removed }
    ')"
    read -r PACKAGE_UPDATED PACKAGE_ADDED PACKAGE_REMOVED <<<"$counts"

    term_success "Resultado: $PACKAGE_UPDATED modificados · $PACKAGE_ADDED añadidos · $PACKAGE_REMOVED eliminados"
    term_info "Detalle completo de nix store diff-closures (versiones y cambios de tamaño):"
    printf '%s\n' "$diff_output"
    term_info "Nix omite cambios de tamaño inferiores a 8 KiB cuando no cambia la versión."
  else
    warning "No se pudo calcular el diff de paquetes. La construcción sigue siendo válida; revisa el error anterior."
  fi
}

show_closure_sizes() {
  local size_report=""

  term_section "TAMAÑO DE LAS GENERACIONES"
  if [[ -z "$BASE_SYSTEM" || ! -d "$BASE_SYSTEM" || -z "$NEW_SYSTEM" || ! -d "$NEW_SYSTEM" ]]; then
    term_skip "No se pueden calcular ambos tamaños de clausura."
    return 0
  fi

  if size_report="$(run_step_capture \
    "Calculando el tamaño total de las clausuras NAR" \
    nix path-info --closure-size --human-readable "$BASE_SYSTEM" "$NEW_SYSTEM")"; then
    term_info "Tamaño NAR de cada clausura (no equivale al espacio físico exclusivo ocupado):"
    printf '%s\n' "$size_report"
  else
    warning "No se pudo obtener el tamaño de las clausuras."
  fi
}

show_store_usage() {
  local label="$1"

  term_section "ESPACIO EN DISCO · $label"
  if ! df -h /nix/store; then
    warning "No se pudo consultar el espacio disponible en /nix/store."
  fi
}

show_final_system_state() {
  local selected running booted

  term_section "ESTADO FINAL DEL SISTEMA"
  selected="$(readlink -f /nix/var/nix/profiles/system 2>/dev/null || true)"
  running="$(readlink -f /run/current-system 2>/dev/null || true)"
  booted="$(readlink -f /run/booted-system 2>/dev/null || true)"
  [[ -n "$selected" ]] && term_info "Generación seleccionada: $selected"
  [[ -n "$running" ]] && term_info "Generación en ejecución: $running"
  [[ -n "$booted" ]] && term_info "Generación con la que arrancó el kernel: $booted"

  if [[ -n "$selected" && -n "$running" && "$selected" != "$running" ]]; then
    warning "Hay una generación seleccionada que aún no está en ejecución; el cambio queda pendiente de reinicio."
  fi

  if command -v nix-env >/dev/null 2>&1; then
    if ! run_step_show "Consultando todas las generaciones del perfil del sistema" \
      sudo nix-env --profile /nix/var/nix/profiles/system --list-generations; then
      warning "No se pudo listar el historial de generaciones."
    fi
  fi
  show_store_usage "DESPUÉS DEL MANTENIMIENTO"
}

if ! run_step "Validando la configuración de $HOST" \
  nix eval --no-write-lock-file "${NIX_STABLE_INPUT_ARGS[@]}" --raw ".#nixosConfigurations.$HOST.config.networking.hostName"; then
  die "El host '$HOST' no existe o no se puede evaluar en flake.nix."
fi

get_operation() {
  local operation
  operation="$(run_step_capture \
    "Consultando la estrategia de actualización de $HOST" \
    nix eval --no-write-lock-file "${NIX_STABLE_INPUT_ARGS[@]}" --raw ".#nixosConfigurations.$HOST.config.system.autoUpgrade.operation")" ||
    die "No se pudo consultar la estrategia de actualización de $HOST."
  case "$operation" in
  switch | boot) printf '%s' "$operation" ;;
  *) die "Estrategia de actualización no reconocida para $HOST." ;;
  esac
}

# NixOS usa switch por defecto si no se declara otra operación.
if [[ "${NIXOS_AUTO_PACKAGE_UPDATE:-no}" == "yes" ]]; then
  OPERATION="switch"
else
  OPERATION="$(get_operation)"
fi

confirm() {
  local prompt="$1"
  local answer
  printf '%b  ?%b  %s [s/N] ' "$TERM_STYLE_WARNING$TERM_STYLE_BOLD" "$TERM_STYLE_RESET" "$prompt"
  if ! read -r answer; then
    answer=""
  fi
  case "$answer" in
  s | S | si | SI | sí | Sí | sÍ | SÍ) return 0 ;;
  *) return 1 ;;
  esac
}

check_lock_clean() {
  if ! git diff --quiet HEAD -- flake.lock; then
    local lock_status lock_summary
    lock_status="$(git status --short -- flake.lock || true)"
    lock_summary="$(git diff --stat HEAD -- flake.lock || true)"

    warning "flake.lock contiene cambios locales respecto a HEAD."
    [[ -z "$lock_status" ]] || term_info "Estado: $lock_status"
    [[ -z "$lock_summary" ]] || term_info "$lock_summary"
    note "Inspección: git diff HEAD -- flake.lock"
    note "Para conservarlos, crea un commit o guárdalos con: git stash push -m 'flake.lock pendiente' -- flake.lock"
    die "No se han descartado ni sobrescrito cambios. Revisa flake.lock y vuelve a ejecutar."
  fi
}

get_gc_args() {
  local gc_options
  local -a GC_ARGS

  gc_options="$(run_step_capture \
    "Consultando la política de limpieza de $HOST" \
    nix eval --no-write-lock-file "${NIX_STABLE_INPUT_ARGS[@]}" --raw ".#nixosConfigurations.$HOST.config.nix.gc.options")" ||
    die "No se pudo consultar la política de limpieza de $HOST."

  # Solo se acepta la política de retención declarada para este repositorio.
  read -r -a GC_ARGS <<<"$gc_options"
  [[ "${#GC_ARGS[@]}" -eq 2 ]] ||
    die "La política de limpieza configurada no tiene el formato esperado."
  [[ "${GC_ARGS[0]}" == "--delete-older-than" ]] ||
    die "La política de limpieza configurada no está reconocida."
  [[ "${GC_ARGS[1]}" =~ ^[0-9]+d$ ]] ||
    die "El periodo de retención configurado no es válido."

  printf '%s' "$gc_options"
}

clean_generations() {
  local automatic="$1"
  local gc_options
  local -a GC_ARGS

  # En modo boot no se borran generaciones mientras la nueva siga pendiente.
  if [[ "$OPERATION" == "boot" && -e /run/booted-system && -e /nix/var/nix/profiles/system ]]; then
    if [[ "$(readlink -f /run/booted-system)" != "$(readlink -f /nix/var/nix/profiles/system)" ]]; then
      warning "Limpieza omitida: hay una generación pendiente de reinicio."
      return 0
    fi
  fi

  gc_options="$(get_gc_args)"
  read -r -a GC_ARGS <<<"$gc_options"

  if [[ "$automatic" != "yes" ]] &&
    ! confirm "¿Limpiar las generaciones antiguas según la política del sistema?"; then
    note "Limpieza omitida."
    return 0
  fi

  run_step_show "Limpiando generaciones antiguas del sistema" sudo nix-collect-garbage "${GC_ARGS[@]}"

  # Los perfiles XDG del usuario (p. ej. ~/.local/state/nix/profiles) no
  # siempre quedan cubiertos por la recogida ejecutada como root.
  if ! run_step_show "Limpiando generaciones antiguas del usuario" nix-collect-garbage "${GC_ARGS[@]}"; then
    warning "No se pudieron limpiar las generaciones del usuario; la limpieza del sistema sí se ha completado."
  fi
}

build_and_show() {
  [[ -n "$REPORT_DIR" && -d "$REPORT_DIR" ]] ||
    die "No se ha preparado el directorio temporal del informe."
  rm -f -- "$BUILD_OUT_LINK"

  run_step_show "Construyendo la clausura completa de $HOST" \
    sudo nix build --show-trace --print-build-logs --no-write-lock-file \
    "${NIX_STABLE_INPUT_ARGS[@]}" \
    --out-link "$BUILD_OUT_LINK" \
    ".#nixosConfigurations.$HOST.config.system.build.toplevel"

  [[ -e "$BUILD_OUT_LINK" ]] ||
    die "Nix terminó la construcción, pero no creó el enlace a la nueva generación."
  NEW_SYSTEM="$(readlink -f "$BUILD_OUT_LINK")"
  [[ "$NEW_SYSTEM" == /nix/store/* && -d "$NEW_SYSTEM" ]] ||
    die "La ruta generada no apunta a una clausura válida de /nix/store."

  show_generation_metadata
  show_closure_changes
  show_closure_sizes

  run_step_show "Comprobando la activación sin aplicar cambios" \
    sudo nixos-rebuild dry-activate "${NIX_STABLE_INPUT_ARGS[@]}" --no-write-lock-file --flake ".#$HOST"
  note "La generación está construida y validada; todavía no se ha aplicado."
}

refresh_reboot_status() {
  local description="$1"
  local strict="${2:-no}"
  local detected=""
  local -a reboot_check_env=()

  if [[ "${NIXOS_AUTO_PACKAGE_UPDATE:-no}" == "yes" ]]; then
    reboot_check_env=(NIX_REBOOT_CHECK_OPERATION=switch)
  fi

  if detected="$(run_step_capture \
    "$description" \
    env "${reboot_check_env[@]}" NIX_MAINTENANCE_CONTEXT=yes bash "$SCRIPT_DIR/nix-reboot-check.sh" --machine-readable)"; then
    case "$detected" in
    required | not-required | unknown) REBOOT_STATUS="$detected" ;;
    *) REBOOT_STATUS=unknown ;;
    esac
  else
    REBOOT_STATUS=unknown
  fi

  case "$REBOOT_STATUS" in
  required)
    if [[ "${NIXOS_AUTO_PACKAGE_UPDATE:-no}" == "yes" ]]; then
      rm -f -- "$STABLE_UPDATE_STATE/live-applied-generation"
    fi
    term_warning "Reinicio necesario: hay una generación preparada o componentes de arranque diferentes."
    ;;
  not-required)
    term_success "No es necesario reiniciar."
    ;;
  *)
    warning "No se pudo determinar si es necesario reiniciar."
    ;;
  esac

  if [[ "$REBOOT_STATUS" == unknown && "$strict" == yes ]]; then
    return 1
  fi
}

apply_generation() {
  section "05" "ACTIVACIÓN" "Desplegando la generación validada"
  backup_arcane_before_apply
  case "$OPERATION" in
  switch)
    run_step_show "Aplicando la configuración ahora" sudo nixos-rebuild switch "${NIX_STABLE_INPUT_ARGS[@]}" --no-write-lock-file --flake ".#$HOST"
    APPLY_RESULT="Configuración aplicada"
    if [[ "${NIXOS_AUTO_PACKAGE_UPDATE:-no}" == "yes" ]]; then
      mkdir -p "$STABLE_UPDATE_STATE"
      readlink -f /nix/var/nix/profiles/system >"$STABLE_UPDATE_STATE/live-applied-generation"
      chmod 0600 "$STABLE_UPDATE_STATE/live-applied-generation"
    fi
    ;;
  boot)
    run_step_show "Preparando la configuración para el próximo arranque" sudo nixos-rebuild boot "${NIX_STABLE_INPUT_ARGS[@]}" --no-write-lock-file --flake ".#$HOST"
    APPLY_RESULT="Preparada para el próximo arranque"
    ;;
  esac

  refresh_reboot_status "Verificando el estado de reinicio después de aplicar" no
  show_final_system_state
}

# Actualiza ambos ámbitos de Flatpak sin convertir sus fallos en un fallo del
# mantenimiento NixOS. nix-flatpak (módulo NixOS) instala en system; las
# instalaciones manuales del usuario viven en --user.
update_flatpak_apps() {
  local user_refs

  if ! command -v flatpak >/dev/null 2>&1; then
    term_skip "Flatpak no está instalado en este host."
    return 0
  fi

  section "06" "ACTUALIZACIONES FLATPAK" "Actualizando aplicaciones y runtimes del sistema y del usuario"

  if ! run_step_show "Actualizando aplicaciones y runtimes Flatpak del sistema" \
    sudo flatpak update --system --assumeyes --noninteractive; then
    warning "No se pudieron actualizar los Flatpaks del sistema. El mantenimiento NixOS continúa."
  fi

  # Consultar todas las referencias, no solo las aplicaciones: una instalación
  # de usuario puede contener runtimes que también necesitan recibir updates.
  if user_refs="$(flatpak list --user --columns=ref 2>/dev/null)"; then
    if [[ -n "${user_refs//[[:space:]]/}" ]]; then
      if ! run_step_show "Actualizando aplicaciones y runtimes Flatpak del usuario" \
        flatpak update --user --assumeyes --noninteractive; then
        warning "No se pudieron actualizar los Flatpaks del usuario. El mantenimiento NixOS continúa."
      fi
    else
      term_skip "No hay referencias Flatpak instaladas para el usuario."
    fi
  else
    warning "No se pudo consultar la instalación Flatpak del usuario; se omite esa actualización."
  fi

  section "07" "LIMPIEZA FLATPAK" "Retirando runtimes y extensiones que ya no necesita ninguna aplicación"

  if ! run_step_show "Eliminando runtimes Flatpak sin uso del sistema" \
    sudo flatpak uninstall --system --unused --assumeyes --noninteractive; then
    warning "No se pudieron retirar los runtimes sin uso del sistema."
  fi

  if ! run_step_show "Eliminando runtimes Flatpak sin uso del usuario" \
    flatpak uninstall --user --unused --assumeyes --noninteractive; then
    warning "No se pudieron retirar los runtimes sin uso del usuario."
  fi
}

backup_arcane_before_apply() {
  local container image_attribute backup_script declaration desired_image current_image
  local desired_digest current_digest

  case "$HOST" in
  atlas)
    container="arcane"
    image_attribute="arcane"
    backup_script="$SCRIPT_DIR/backup-arcane.sh"
    declaration="modules/atlas/arcane.nix"
    ;;
  pico)
    container="arcane-agent"
    image_attribute="arcane-agent"
    backup_script="$SCRIPT_DIR/backup-arcane-agent.sh"
    declaration="hosts/zimablade/configuration.nix"
    ;;
  *)
    return 0
    ;;
  esac

  term_section "COPIA PREVIA DE ARCANE"
  if ! git diff --quiet HEAD -- "$declaration"; then
    git diff HEAD -- "$declaration" >&2 || true
    die "La declaración $declaration tiene cambios locales. Atlas y Pico solo aplican configuraciones recibidas de GitHub; revisa o restaura el archivo antes de continuar."
  fi

  desired_image="$(run_step_capture \
    "Consultando la imagen declarada para $container" \
    nix eval --no-write-lock-file "${NIX_STABLE_INPUT_ARGS[@]}" --raw \
    ".#nixosConfigurations.$HOST.config.virtualisation.oci-containers.containers.$image_attribute.image")" ||
    die "No se pudo consultar la imagen declarada de $container."

  # Authenticate before running docker in command substitution, so sudo never
  # competes with the maintenance spinner for terminal input.
  sudo -v || die "No se pudo autenticar para comprobar la imagen actual de $container."
  current_image="$(sudo docker inspect --format '{{.Config.Image}}' "$container" 2>/dev/null || true)"

  [[ -n "$desired_image" ]] || die "La imagen declarada de $container está vacía."
  [[ -n "$current_image" ]] ||
    die "No se pudo leer la imagen actual de $container; se cancela la aplicación para no omitir la copia de seguridad."

  desired_digest="${desired_image##*@}"
  current_digest="${current_image##*@}"
  if [[ "$desired_image" == "$current_image" ]] ||
    [[ "$desired_digest" == "$current_digest" && "$desired_digest" =~ ^sha256:[0-9a-f]{64}$ ]]; then
    term_skip "La imagen de $container no cambia; no hace falta crear una copia adicional."
    return 0
  fi

  term_info "Imagen actual: $current_image"
  term_info "Imagen nueva: $desired_image"
  run_step_show "Creando una copia de seguridad antes de cambiar $container" \
    sudo bash "$backup_script" ||
    die "La copia de seguridad de $container ha fallado; no se aplicará la nueva generación."
}

run_update() {
  local update_inputs="${1:-no}"

  if [[ "$update_inputs" == "yes" && ("$HOST" == "atlas" || "$HOST" == "pico") ]]; then
    die "Atlas y Pico solo actualizan inputs mediante PR en GitHub. Ejecuta nix-maintain para aplicar el lockfile revisado; no ejecutes nix-update en el servidor."
  fi

  if [[ "$update_inputs" == "yes" ]]; then
    section "02" "ACTUALIZACIONES" "Sincronizando las entradas del flake"
    check_lock_clean
  else
    section "02" "ACTUALIZACIONES" "Conservando las versiones fijadas en flake.lock"
  fi

  case "$HOST" in
  atlas)
    term_info "Arcane Manager: la versión se cambia en el equipo principal y llega a Atlas mediante Git pull."
    ;;
  pico)
    term_info "Arcane Agent: la versión se cambia en el equipo principal y llega a Pico mediante Git pull."
    ;;
  esac

  if [[ "$update_inputs" == "yes" ]]; then
    cp -- "$FLAKE_DIR/flake.lock" "$LOCK_SNAPSHOT"
    run_step_show "Actualizando las versiones de los inputs" nix flake update
    NIX_STABLE_INPUT_ARGS=()
    show_flake_input_changes
  else
    term_skip "Actualización de inputs omitida; se utilizarán las versiones fijadas en flake.lock."
  fi

  # Los paquetes automáticos pueden usar switch solo tras pasar el control crítico.
  if [[ "${NIXOS_AUTO_PACKAGE_UPDATE:-no}" == "yes" ]]; then
    OPERATION="switch"
  else
    OPERATION="$(get_operation)"
  fi
}

run_build_apply() {
  local automatic="$1"
  local include_clean="$2"
  section "03" "CONSTRUIR Y VALIDAR" "Comprobar que la nueva generación puede activarse"
  build_and_show

  if [[ "$include_clean" == "yes" ]]; then
    section "04" "LIMPIEZA" "Aplicando automáticamente la política de retención de generaciones"
    clean_generations yes
  fi

  if [[ "$automatic" == "yes" ]] || confirm "¿Aplicar la nueva configuración en $HOST?"; then
    apply_generation
  else
    APPLY_RESULT="Aplicación cancelada"
    warning "Aplicación cancelada. El sistema sigue usando la generación anterior."
  fi
}

record_manual_server_approval() {
  [[ "$HOST" == "atlas" || "$HOST" == "pico" ]] || return 0
  [[ "${NIXOS_AUTO_PACKAGE_UPDATE:-no}" != "yes" ]] || return 0

  case "$APPLY_RESULT" in
  "Configuración aplicada" | "Preparada para el próximo arranque")
    sudo install -d -o juan -g users -m 2770 "$STABLE_UPDATE_STATE"
    local current_nixpkgs current_home_manager
    current_nixpkgs="$(jq -er '.nodes["nixpkgs-stable"].locked.rev' flake.lock)" ||
      die "No se pudo registrar la revisión estable aprobada de Nixpkgs."
    current_home_manager="$(jq -er '.nodes["home-manager-stable"].locked.rev' flake.lock)" ||
      die "No se pudo registrar la revisión estable aprobada de Home Manager."

    # A reviewed lockfile change starts a new baseline. Otherwise retain the
    # newer package revisions already applied automatically.
    if [[ -f "$STABLE_UPDATE_STATE/baseline-lock-nixpkgs-rev" &&
      "$current_nixpkgs" != "$(<"$STABLE_UPDATE_STATE/baseline-lock-nixpkgs-rev")" ]] ||
      [[ -f "$STABLE_UPDATE_STATE/baseline-lock-home-manager-rev" &&
        "$current_home_manager" != "$(<"$STABLE_UPDATE_STATE/baseline-lock-home-manager-rev")" ]]; then
      rm -f -- "$STABLE_UPDATE_STATE/applied-nixpkgs-rev" \
        "$STABLE_UPDATE_STATE/applied-home-manager-rev" \
        "$STABLE_UPDATE_STATE/baseline-lock-nixpkgs-rev" \
        "$STABLE_UPDATE_STATE/baseline-lock-home-manager-rev"
    fi
    git rev-parse HEAD >"$STABLE_UPDATE_STATE/approved-config-rev"
    chmod 0600 "$STABLE_UPDATE_STATE/approved-config-rev"
    ;;
  esac
}

run_maintenance() {
  local automatic="$1"
  local started_at finished_at mode_label

  started_at="$(date +%s)"
  prepare_report_context
  if [[ "$automatic" == "yes" ]]; then
    mode_label="MODO AUTOMÁTICO · confirmaciones omitidas"
  else
    mode_label="MODO INTERACTIVO · tú decides cuándo aplicar"
  fi
  banner "$mode_label"
  capture_baseline
  show_store_usage "ANTES DEL MANTENIMIENTO"

  section "01" "COMPROBACIONES" "Revisando el estado de arranque"
  if ! refresh_reboot_status "Comprobando si hay un reinicio pendiente" yes; then
    die "No se pudo verificar el estado de reinicio."
  fi

  # El mantenimiento rutinario conserva flake.lock; nix-update permite
  # refrescar los inputs de forma explícita cuando el usuario lo decide.
  run_update no
  case "$OPERATION" in
  switch) note "Estrategia: aplicar inmediatamente (switch)." ;;
  boot) note "Estrategia: preparar para el próximo arranque (boot)." ;;
  esac
  APPLY_RESULT="Sin aplicar"
  run_build_apply "$automatic" yes
  record_manual_server_approval

  case "$APPLY_RESULT" in
  "Configuración aplicada")
    update_flatpak_apps
    ;;
  "Preparada para el próximo arranque")
    term_skip "Actualizaciones Flatpak omitidas: la nueva generación todavía no está activa y se aplicará al reiniciar."
    ;;
  *)
    term_skip "Actualizaciones Flatpak omitidas porque no se ha aplicado la nueva configuración."
    ;;
  esac

  finished_at="$(date +%s)"
  print_summary "$((finished_at - started_at))" "$APPLY_RESULT"
}

usage() {
  cat <<'EOF'
Uso:
  nix-maintenance.sh maintain [-y|--yes]
  nix-maintenance.sh update
  nix-maintenance.sh apply
  nix-maintenance.sh clean [-y|--yes]

Comandos:
  maintain  Actualiza aplicaciones gestionadas, construye y aplica con los inputs fijados.
  update    Actualiza explícitamente los inputs, construye y pregunta antes de aplicar.
  apply     Construye con las versiones fijadas y pregunta antes de aplicar.
  clean     Limpia las generaciones antiguas según la política del host.

Opciones:
  -y, --yes  Omite confirmaciones en maintain y clean.
EOF
}

case "${1:-}" in
maintain)
  shift
  automatic="no"
  if [[ "${1:-}" == "-y" || "${1:-}" == "--yes" ]]; then
    automatic="yes"
    shift
  fi
  [[ "$#" -eq 0 ]] || {
    usage >&2
    exit 2
  }
  NOTIFICATION_TASK="Mantenimiento"
  NOTIFICATION_ENABLED=yes
  run_maintenance "$automatic"
  ;;
update)
  [[ "$#" -eq 1 ]] || {
    usage >&2
    exit 2
  }
  NOTIFICATION_TASK="Actualización"
  NOTIFICATION_ENABLED=yes
  prepare_report_context
  capture_baseline
  show_store_usage "ANTES DE ACTUALIZAR"
  banner "MODO INTERACTIVO · actualizar y revisar antes de aplicar"
  run_update yes
  run_build_apply no no
  record_manual_server_approval
  ;;
apply)
  [[ "$#" -eq 1 ]] || {
    usage >&2
    exit 2
  }
  NOTIFICATION_TASK="Construcción y aplicación"
  NOTIFICATION_ENABLED=yes
  prepare_report_context
  capture_baseline
  show_store_usage "ANTES DE CONSTRUIR"
  banner "MODO INTERACTIVO · versiones fijadas en flake.lock"
  note "No se actualizarán los inputs."
  run_build_apply no no
  record_manual_server_approval
  ;;
clean)
  shift
  automatic="no"
  if [[ "${1:-}" == "-y" || "${1:-}" == "--yes" ]]; then
    automatic="yes"
    shift
  fi
  [[ "$#" -eq 0 ]] || {
    usage >&2
    exit 2
  }
  NOTIFICATION_TASK="Limpieza de generaciones"
  NOTIFICATION_ENABLED=yes
  banner "MODO LIMPIEZA · política declarada por el host"
  section "01" "LIMPIEZA" "Revisando generaciones antiguas"
  clean_generations "$automatic"
  ;;
-h | --help | "")
  usage
  [[ -n "${1:-}" ]] || exit 2
  ;;
*)
  usage >&2
  exit 2
  ;;
esac
