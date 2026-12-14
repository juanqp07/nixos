#!/usr/bin/env bash
# Atomically replace a state file shared by the manual user and root services.

write_shared_state_file() {
  [[ "$#" -eq 2 ]] || return 2

  local destination="$1"
  local contents="$2"
  local directory file_name temporary_file

  [[ -n "$destination" ]] || return 2
  directory="$(dirname -- "$destination")" || return 1
  file_name="$(basename -- "$destination")" || return 1
  temporary_file="$(mktemp -- "$directory/.${file_name}.XXXXXX")" || return 1

  if ! printf '%s\n' "$contents" >"$temporary_file" ||
    ! chmod 0660 -- "$temporary_file" ||
    ! mv -fT -- "$temporary_file" "$destination"; then
    rm -f -- "$temporary_file"
    return 1
  fi
}
