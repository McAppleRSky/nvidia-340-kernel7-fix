# NVIDIA 340.108 на ядре 7.0 (Ubuntu) — воспроизводимый фикс

Легаси-драйвер NVIDIA 340.108 для GeForce GT 330M (Toshiba Satellite P500)
собирается под ядро 7.0.0-44-generic (gcc 15.2) с помощью пост-патч-скрипта
поверх dkms-пакета из PPA. Патч адаптирует драйвер ОС под устаревшее оборулование,
такое как BIOS, procfs и отсутствующее UEFI.

## Источник пакета

Исходники драйвера проприетарны и здесь не публикуются. Пакет берётся из
PPA `ppa:kelebek333/nvidia-legacy` (ветки jammy и resolute):

    sudo add-apt-repository ppa:kelebek333/nvidia-legacy
    sudo apt install nvidia-340

## Механика решения

Пакет nvidia-340 из PPA содержит штатные патчи 0001–0047, которые тянут
драйвер до современных ядер, но до 7.0 не дотягивают. Наш скрипт
`patches/0048-post-ppapatches-fixes.sh` выполняется после них при каждой
сборке dkms и чинит оставшиеся API-разрывы.

## Хронология ошибок сборки (счётчик gcc error по слоям)

Счётчик ошибок первой сессии (исторический; в новой среде счёт может отличаться):

26 → 5 → 5 → 2 → 1 → 1 → 0 → 1 → 16 → 0

| Симптом в make.log | Правка |
|---|---|
| undefined: drm_pci_init | nv-drm.c: nvidia-drm отключён |
| undefined: acpi_bus_get_device | nv-linux.h: ACPI-события отключены |
| undefined: set_memory_array_uc/wb | переименование в set_pages_array_uc/wb |
| undefined: acquire/release_console_sem | console_lock/console_unlock |
| undefined: do_gettimeofday | nv-time.h: ktime_get_real_ts64 |
| incompatible pointer (struct page**) | nv-vm.c: конвертация через virt_to_page |
| objtool падает на nv-kernel.o | Makefile.build headers + OBJECT_FILES_NON_STANDARD |
| modpost: missing .cmd | заглушка ./.nv-kernel.o.cmd |
| GPL-only symbol __vma_start_write | запись vma->vm_flags напрямую (под mmap_lock) |
| uvm: запись в const vm_flags (16 ошибок) | uvm conftest: `#if 1` в nvidia_uvm_linux.h |
| `fatal error: stdarg.h` в nv_stdarg.h:36 | Конфтест-тест NV_LINUX_STDARG_H_PRESENT отсутствует в 340.108; fallback <stdarg.h> недоступен при -nostdinc. Лечится блоком 11 в 0048 (fallback → <linux/stdarg.h>). Сборка строго с -k $(uname -r) — обязательна всегда, но к этой ошибке отношения не имеет. |

## Пересборка

    sudo ./install-0048.sh    # если /usr/src/nvidia-340-340.108 создан пакетом заново
    sudo dkms remove -m nvidia-340 -v 340.108 --all
    sudo dkms add -m nvidia-340 -v 340.108
    sudo dkms build -m nvidia-340 -v 340.108 -k $(uname -r)
    sudo dkms install -m nvidia-340 -v 340.108 -k $(uname -r)

Диагностика ошибок: `/var/lib/dkms/nvidia-340/340.108/build/make.log`
(искать и `error:`, и `ERROR:`).

## Финиш

1. `sudo dpkg --configure -a`
2. Перезагрузка, сессия **Ubuntu on Xorg** (Wayland не работает — nvidia-drm отключён)
3. `nvidia-smi` — должна показать GT 330M и драйвер 340.108
4. Если модуль не грузится (IBT): `ibt=off` в `GRUB_CMDLINE_LINUX_DEFAULT`,
   затем `sudo update-grub` и перезагрузка

## Грабли

- При **новом ядре** в скрипте 0048 обновить путь к headers
  (`/usr/src/linux-headers-X.Y.Z-.../scripts/Makefile.build`).
- Не соглашаться на `apt autoremove`, который предлагает снести
  `dkms`, `libcuda1-340`, `nvidia-settings`.
- Перед сборкой: `sudo rm -f /var/crash/nvidia-340.0.crash`
  (иначе apport блокирует пакет).
- dkms строит модуль для ВСЕХ ядер с headers в /usr/src, а не только для
  рабочего. Всегда указывай явное ядро: `dkms ... -k $(uname -r)` — это
  экономит время и отсекает шум от чужих ядер, но НЕ является лечением
  ошибок сборки: они диагностируются по make.log рабочего ядра.

## Постинст и configure: механика повторных падений

`dpkg --configure -a` при недонастроенном nvidia-340 перезапускает postinst,
который запускает dkms build против ВСЕХ ядер с headers. Пока headers соседних
ядер в системе, configure будет повторять падение. Порядок: сначала успешная
ручная сборка с `-k $(uname -r)`, потом configure. С установленным 0048
(см. «Возврат 0048 после purge») сборка рабочего ядра в postinst пройдёт;
для остальных ядер она может падать — это не блокирует рабочий модуль.

## Возврат 0048 после purge

`apt purge nvidia-340` сносит `/usr/src/nvidia-340-340.108` ВМЕСТЕ с
скопированным 0048. После любой повторной установки пакета шаг «скопировать
0048» нужно выполнять заново. Сборка без 0048 падает на API-разрывах ядра 7.0.

## Процесс правок: полигон и боевая конфигурация

- `patches/0048-post-ppapatches-fixes.sh` — только проверенные блоки (нумерация `# N)`). Заморожен: новые правки сюда не добавлять напрямую.
- `patches/staging.sh` — тестовый полигон для непроверенных правок. Деплой: `./install-staging.sh` (после `install-0048.sh`). Боевой DKMS-билд полигон игнорирует, если файла нет.
- Цикл: правка в staging.sh → `install-0048.sh && install-staging.sh` → `dkms remove/add/build` → по логу: успех — блок переносится в 0048, staging очищается до шаблона; провал — правим staging, 0048 не трогаем.
- Логи забегов: `logs/raw/make-log-<тема>.log`. DKMS пишет make.log только при падении — при успехе cp даст «No such file», это нормально.
