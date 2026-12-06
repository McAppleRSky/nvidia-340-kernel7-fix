# Подключение 0048-post-ppapatches-fixes.sh к dkms

## Проблема

0048 — shell-скрипт, а не .patch. DKMS применяет элементы `PATCH=` через
`patch -p1`, поэтому добавить 0048 в PATCH= нельзя — он либо не применится,
либо сломает apply.

## Порядок фаз dkms (подтверждено по исходникам /usr/sbin/dkms)

> Номера строк привязаны к установленной версии пакета dkms.
После обновления dkms пере-проверить: `grep -n 'patch -p1\|run_build_script pre_build' /usr/sbin/dkms`

1. Копирование исходников в build-каталог (включая подкаталог patches/).
2. Цикл `patch -p1` по массиву `PATCH=` из dkms.conf.
   Строка 1453: `invoke_command "patch -p1 < ./patches/$p"`
3. `run_build_script pre_build "$pre_build"` — выполнение PRE_BUILD.
   Строка 1459: `run_build_script pre_build "$pre_build" "$build_log"`
4. Сборка (MAKE[0]).

Подтверждение: `grep -n 'patch -p1\|run_build_script pre_build' /usr/sbin/dkms`:
```
1453:        invoke_command "patch -p1 < ./patches/$p" ...
1459:    run_build_script pre_build "$pre_build" "$build_log"
```

## Выбранный способ: PRE_BUILD в dkms.conf

```
PRE_BUILD="patches/0048-post-ppapatches-fixes.sh"
```

**Без `bash` или `sh` обёртки.** Прямой путь к исполняемому скрипту.

### Механика проверки исполнимости (из /usr/sbin/dkms, строка 1094-1095)

```bash
run="$dkms_tree/$module/$module_version/$script_type/$2"
if [[ -x ${run%% *} ]]; then
```

- `$2` = `patches/0048-post-ppapatches-fixes.sh`
- `${run%% *}` = полный путь к файлу (без пробелов в значении)
- `[[ -x ]]` проверяет наличие execute-бита
- Скрипт имеет `-rwxr-xr-x` (установлено `install -m 0755`) → тест проходит
- **Важно:** обёртка `bash patches/...` НЕ сработала бы корректно, если
  `/bin/bash` недоступен относительно build-каталога (dkms проверяет
  `${run%% *}` как путь к файлу, а не как команду shell)

### Почему не `bash patches/...`

- Первое слово значения PRE_BUILD dkms склеивает с путём build-каталога:
  для `bash patches/...` получится `/var/lib/dkms/nvidia-340/340.108/build/bash` —
  файла нет, `[[ -x ]]` проваливается, скрипт пропускается с warning
- `[[ -x ]]` НЕ ищет по `$PATH` — он проверяет конкретный путь. Исполнение при
  этом идёт через shell (`invoke_command "cd ... && $run"` → `exec $run`),
  но до него дело не доходит: `-x`-проверка срабатывает раньше
- Результат: warning вида `<script_type> script ... is not executable`
  (точную строку выписать из установленной /usr/sbin/dkms)
- **Решение:** прямой путь к скрипту, у которого уже есть execute-бит

### Порядок гарантирует

0048 срабатывает после всех штатных PPA-патчей (0001–0047) — так и задумано
(имя «post-ppapatches»).

## Отвергнутые варианты

- **Добавление в PATCH=.** Невозможно: dkms гоняет PATCH= через `patch -p1`.
- **Генерация .patch из build-каталога через git diff.** Неработоспособно:
  build-каталог не git-репозиторий, команда вернёт ошибку или пустой дифф.
- **Ручной запуск 0048 перед dkms build.** Работает один раз, не автоматизирует
  пересборки (dkms clean стирает правки).

## Хрупкость и восстановление

dkms.conf живёт в `/usr/src/nvidia-340-340.108` и перезаписывается при любой
переустановке пакета (в том числе после purge). Восстановление — всегда одна
команда из корня репозитория:

```bash
sudo ./install-0048.sh
```

Скрипт идемпотентен: копирует свежую версию 0048, добавляет PRE_BUILD, если его нет,
обновляет, если есть, и самопроверяет порядок патчей/хуков.

## Идентичность скрипта в DKMS-дереве

```
-rwxr-xr-x 1 root root 13868 Dec  6 20:45 /usr/src/nvidia-340-340.108/patches/0048-post-ppapatches-fixes.sh
```

Установлено `install -m 0755` командой в `install-0048.sh` (строка 14).

## 0048 блок 11: nv_stdarg.h fallback (дополнительно)

Конфтест-тест `NV_LINUX_STDARG_H_PRESENT` отсутствует в 340.108 → `nv_stdarg.h`
падает в fallback `#include <stdarg.h>`, который недоступен при `-nostdinc`
во время kernel build.

Фикс (блок 11 в 0048): замена `<stdarg.h>` на `<linux/stdarg.h>` (файл
существует в headers 7.0).
