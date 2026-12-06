#!/usr/bin/env bash
# Идемпотентная установка 0048-post-ppapatches-fixes.sh в dkms-пакет nvidia-340.
# Безопасно запускать повторно (после purge/reinstall пакета).
set -euo pipefail

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
SCRIPT_NAME="0048-post-ppapatches-fixes.sh"
DKMS_SRC="/usr/src/nvidia-340-340.108"

[ -d "$DKMS_SRC" ] || { echo "ERROR: $DKMS_SRC не найден — сначала установите пакет nvidia-340"; exit 1; }
[ -f "$SRC_DIR/patches/$SCRIPT_NAME" ] || { echo "ERROR: $SRC_DIR/patches/$SCRIPT_NAME не найден"; exit 1; }

# 1. Скопировать скрипт (сносит и копирует заново — защита от устаревшей версии)
install -m 0755 "$SRC_DIR/patches/$SCRIPT_NAME" "$DKMS_SRC/patches/$SCRIPT_NAME"

# 2. Идемпотентно добавить PRE_BUILD в dkms.conf
CONF="$DKMS_SRC/dkms.conf"
if grep -q "^PRE_BUILD=" "$CONF"; then
    sed -i "s|^PRE_BUILD=.*|PRE_BUILD=\"patches/$SCRIPT_NAME\"|" "$CONF"; echo "PRE_BUILD обновлён в $CONF"
else
    printf '\nPRE_BUILD="patches/%s"\n' "$SCRIPT_NAME" >> "$CONF"
    echo "PRE_BUILD добавлен в $CONF"
fi

# 3. Самопроверка: хук должен идти ПОСЛЕ применения PATCH=
ORDER=$(grep -n 'run_build_script pre_build' /usr/sbin/dkms | head -1 | cut -d: -f1 || true)
PATCHES=$(grep -n 'patch -p1' /usr/sbin/dkms | head -1 | cut -d: -f1 || true)
if [ -n "$ORDER" ] && [ -n "$PATCHES" ] && [ "$PATCHES" -lt "$ORDER" ]; then
    echo "OK: порядок подтверждён — PATCH= (строка $PATCHES) раньше PRE_BUILD (строка $ORDER)"
else
    echo "WARNING: не удалось подтвердить порядок патчей/хуков в /usr/sbin/dkms — проверьте вручную:"
    echo "  grep -n 'patch -p1\\|run_build_script pre_build' /usr/sbin/dkms"
fi
echo "Готово. 0048 установлен в $DKMS_SRC/patches/"
