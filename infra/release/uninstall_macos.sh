#!/usr/bin/env bash
# Removes CampusCore from macOS (AP-02). Local data is kept by default.
# --remove-data needs the typed confirmation phrase and a verified backup.
set -euo pipefail

confirm_phrase='REMOVE CAMPUSCORE DATA'
remove_data=0
confirm=''
backup_path=''

while [[ $# -gt 0 ]]; do
  case "$1" in
    --remove-data)
      remove_data=1
      shift
      ;;
    --confirm-remove-data)
      if [[ $# -lt 2 ]]; then
        echo 'REFUSED: --confirm-remove-data needs a value.' >&2
        exit 2
      fi
      confirm="$2"
      shift 2
      ;;
    --backup-path)
      if [[ $# -lt 2 ]]; then
        echo 'REFUSED: --backup-path needs a path.' >&2
        exit 2
      fi
      backup_path="$2"
      shift 2
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

app_path="${CAMPUSCORE_APP_PATH:-/Applications/CampusCore.app}"
data_path="${CAMPUSCORE_DATA_PATH:-$HOME/Library/Application Support/CampusCore}"
cache_path="${CAMPUSCORE_CACHE_PATH:-$HOME/Library/Caches/CampusCore}"
prefs_path="$HOME/Library/Preferences/app.campuscore.desktop.plist"
registry_log="${CAMPUSCORE_REGISTRY_LOG:-$HOME/Library/Preferences/app.campuscore.uninstall.jsonl}"

backup_verified=false
data_existed=false
if [[ -e "$data_path" ]]; then data_existed=true; fi

verify_backup() {
  local archive="$1"
  local source="$2"
  local verify_dir
  verify_dir="$(mktemp -d "${TMPDIR:-/tmp}/campuscore-backup-verify.XXXXXX")"
  if ! tar -xzf "$archive" -C "$verify_dir" >/dev/null 2>&1; then
    rm -rf "$verify_dir"
    return 1
  fi
  local extracted="$verify_dir/$(basename "$source")"
  if [[ ! -d "$extracted" ]]; then
    rm -rf "$verify_dir"
    return 1
  fi
  local expected archived
  expected="$(cd "$source" && find . ! -type d | LC_ALL=C sort)"
  archived="$(cd "$extracted" && find . ! -type d | LC_ALL=C sort)"
  rm -rf "$verify_dir"
  [[ "$expected" == "$archived" ]]
}

json_escape() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  value="${value//$'\n'/ }"
  printf '%s' "$value"
}

log_choice() {
  local choice="$1"
  local logged_at
  logged_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  mkdir -p "$(dirname "$registry_log")"
  printf '{"loggedAt":"%s","choice":"%s","backupPath":"%s","backupVerified":%s,"dataExisted":%s}\n' \
    "$logged_at" "$choice" "$(json_escape "$backup_path")" \
    "$backup_verified" "$data_existed" >> "$registry_log"
  if command -v defaults >/dev/null 2>&1; then
    defaults write app.campuscore.uninstall lastChoice -string "$choice" >/dev/null 2>&1 || true
    defaults write app.campuscore.uninstall lastLoggedAt -string "$logged_at" >/dev/null 2>&1 || true
    defaults write app.campuscore.uninstall lastBackupVerified -bool "$backup_verified" >/dev/null 2>&1 || true
  fi
}

if (( remove_data == 1 )); then
  if [[ "$confirm" != "$confirm_phrase" ]]; then
    echo "REFUSED: data removal needs the typed confirmation phrase: --confirm-remove-data \"$confirm_phrase\". Nothing was removed." >&2
    exit 2
  fi
  if [[ -e "$data_path" ]]; then
    if [[ -z "$backup_path" ]]; then
      echo 'REFUSED: data removal needs --backup-path for a verified backup. Nothing was removed.' >&2
      exit 2
    fi
    if [[ -e "$backup_path" ]]; then
      echo "REFUSED: backup path already exists: $backup_path" >&2
      exit 2
    fi
    backup_dir="$(dirname "$backup_path")"
    mkdir -p "$backup_dir"
    full_data="$(cd "$(dirname "$data_path")" && pwd)/$(basename "$data_path")"
    full_backup="$(cd "$backup_dir" && pwd)/$(basename "$backup_path")"
    if [[ "$full_backup" == "$full_data" || "$full_backup" == "$full_data"/* ]]; then
      echo 'REFUSED: backup path must be outside the data path. Nothing was removed.' >&2
      exit 2
    fi
    if ! tar -czf "$backup_path" -C "$(dirname "$data_path")" "$(basename "$data_path")"; then
      rm -f "$backup_path"
      echo 'REFUSED: backup could not be created. Nothing was removed.' >&2
      exit 2
    fi
    if ! verify_backup "$backup_path" "$data_path"; then
      rm -f "$backup_path"
      echo 'REFUSED: backup verification failed. App and data were not removed.' >&2
      exit 2
    fi
    backup_verified=true
  fi
fi

rm -rf "$app_path"
if (( remove_data == 1 )); then
  rm -rf "$data_path" "$cache_path" "$prefs_path"
  log_choice removed
  echo 'CampusCore uninstalled and local data removed.'
else
  log_choice keep
  echo "CampusCore uninstalled. Local data was kept at $data_path."
fi
