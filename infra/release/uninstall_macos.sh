#!/usr/bin/env bash
# Removes CampusCore from macOS. --remove-data erases application support and
# caches as the clean uninstall choice (AP-02); without it data is kept.
set -euo pipefail

remove_data=0
for arg in "$@"; do
  case "$arg" in
    --remove-data) remove_data=1 ;;
    *) echo "Unknown argument: $arg" >&2; exit 2 ;;
  esac
done

app_path="${CAMPUSCORE_APP_PATH:-/Applications/CampusCore.app}"
data_path="${CAMPUSCORE_DATA_PATH:-$HOME/Library/Application Support/CampusCore}"
cache_path="${CAMPUSCORE_CACHE_PATH:-$HOME/Library/Caches/CampusCore}"
prefs_path="$HOME/Library/Preferences/app.campuscore.desktop.plist"

rm -rf "$app_path"
if (( remove_data == 1 )); then
  rm -rf "$data_path" "$cache_path" "$prefs_path"
  echo "CampusCore uninstalled and local data removed."
else
  echo "CampusCore uninstalled. Local data was kept at $data_path."
fi
