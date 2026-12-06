# Hook notes: подключение 0048 к dkms сборке

## Выбранный способ: PRE_BUILD в dkms.conf

```
PRE_BUILD="bash patches/0048-post-ppapatches-fixes.sh"
```

## Почему

- 0048 — shell-скрипт, а не `.patch`; dkms гонит `PATCH=` через `patch -p1`, поэтому добавить в `PATCH=` нельзя.
- `PRE_BUILD` выполняется в build-каталоге после применения всех `PATCH=` (строка 1453 vs 1459 в `/usr/sbin/dkms`) — так и задумано (имя «post-ppapatches»).
- Обязателен `bash`, НЕ `sh`: на Ubuntu `/bin/sh` — это `dash`; скрипт содержит bashisms.
- Скрипт идемпотентен: `install-0048.sh` можно запускать повторно после любого переустановки/`purge` пакета.

## Порядок фаз dkms (подтверждено)

1. Копирование исходников в build-каталог (включая `patches/`).
2. Цикл `patch -p1` по массиву `PATCH=` (строка ~1453).
3. `run_build_script pre_build` — выполнение `PRE_BUILD` (строка ~1459).
4. Сборка (`MAKE[0]`).

## Восстановление после переустановки пакета

```bash
sudo ./install-0048.sh
```

## Факт подключения

Выполнено: `sudo ./install-0048.sh`
Результат: `PRE_BUILD добавлен`, порядок подтверждён (PATCH= строка 1453 < PRE_BUILD строка 1459).
