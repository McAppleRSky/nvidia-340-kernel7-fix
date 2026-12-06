#!/usr/bin/env bash
# Деплой staging.sh в dkms-пакет. Запускать ПОСЛЕ install-0048.sh.
set -euo pipefail
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
DKMS_SRC="/usr/src/nvidia-340-340.108"
[ -f "$SRC_DIR/patches/staging.sh" ] || { echo "ERROR: patches/staging.sh не найден"; exit 1; }
install -m 0755 "$SRC_DIR/patches/staging.sh" "$DKMS_SRC/patches/staging.sh"
echo "Готово. staging.sh установлен в $DKMS_SRC/patches/ (применится на следующем dkms build)"
