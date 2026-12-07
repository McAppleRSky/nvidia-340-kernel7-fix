# Техническая инвентаризация системы (машина clark-p500)

Ведёт: Алиса через zoo. Обновляется по мере накопления фактов. Дата создания: 2026-12-07.
Факты с пометкой «подтверждено» — получены выводом команд в этой и прошлых сессиях.

## Железо и базовая система
- Ноутбук: Toshiba Satellite P500, CPU i7-840QM (Nehalem/Clarksfield, встроенного GPU нет, без AVX).
- GPU: NVIDIA GT 330M (GT216), PCI 01:00.0, 10de:0a29 rev a2, подсистема 1179:ff50.
- Kernel driver in use: nouveau (подтверждено lspci -nnk); модули ядра: nvidiafb, nouveau.
- Панель 18.4", нативное разрешение 1680×945 (подтверждено эталонным прогоном).
- ОС: Ubuntu 26.04.1 LTS resolute; ядро 7.0.0-44-generic (44-Ubuntu SMP PREEMPT_DYNAMIC,
  Fri Nov 6 2026). Второе ядро в системе: 7.0.0-43 (в задаче не отлаживается).
- gcc 15.2.0-16ubuntu1; sysrq = 1.

## Сессия и графика
- Активная сессия: Wayland / ubuntu:GNOME (подтверждено 2026-12-07 20:13).
- /usr/share/xsessions/ — отсутствует (подтверждено, exit 2).
- /usr/share/wayland-sessions/ubuntu.desktop — есть (от ubuntu-session 50.1-0ubuntu0.1).
- GDM3 50.3-0ubuntu0.2; gnome-shell 50.1-0ubuntu1.5; gnome-session-bin 50.1-0ubuntu0.1.
- ГИПОТЕЗА: GNOME 50 не поставляет X11-сессию (выпилена из GNOME) — проверяется командой
  dpkg -S /usr/share/xsessions и apt-cache search; исход проверяем 2026-12-07.

## Пакеты nvidia/nouveau (состояние на 2026-12-07 ~20:13)
- Установлены: libcuda1-340 340.108-4ppajammy9.2; libdrm-nouveau2 2.4.134; xserver-xorg-video-nouveau
  1:1.0.18-1build1; linux-firmware-nvidia-graphics; screen-resolution-extra 0.18.5build1.
- НЕ установлены: nvidia-340, nvidia-settings, nvidia-opencl-icd-340, весь xorg-метастек
  (xorg, xserver-xorg, xserver-xorg-video-all и др. — сняты purge 2026-12-07 00:18 и 01:13).
- dkms status: пуст (модуль не собран/не установлен). apt-mark showhold: пуст.
- Важно: libcuda1-340 не матчится шаблоном ^nvidia — в скриптах отката grep по 'nvidia|^libcuda1-340'.

## Xorg-конфигурация
- /etc/X11/xorg.conf содержал Driver "nvidia" (создан 2026-12-07 00:04, во время установочных
  попыток; ГИПОТЕЗА: postinst nvidia-340). Это принудительно ломало Xorg: драйвер nvidia
  отсутствует → деградация режима (симптом ~640×480). Wayland файл игнорирует.
- 2026-12-07 21:05: файл перемещён в /etc/X11/xorg.conf.disabled-nvidia-2026-12-07.
  Откат: sudo mv /etc/X11/xorg.conf.disabled-nvidia-2026-12-07 /etc/X11/xorg.conf.
  Копия-оригинал: /mnt/xorg.conf.bak-2026-12-07.
- /etc/X11/xorg.conf.d/ — пуст.

## Modprobe
- blacklist-nouveau.conf снят (остался только .bak от 2026-12-07 00:02) — nouveau активен.
- Прочие файлы modprobe.d — штатные (alsa, blacklist-*, dkms.conf, iwlwifi и т.д.).

## Репозитории
- /etc/apt/sources.list.d/: docker.list, kelebek333-ubuntu-nvidia-legacy-mantic.sources,
  kelebek333-ubuntu-nvidia-legacy-resolute.sources, ubuntu.sources, vscode.sources,
  yandex-browser.sources (+ ubuntu.sources.curtin.orig — резерв установки).
- PPA kelebek333/nvidia-legacy добавлен 2026-12-06 предыдущей сессией; решение человека:
  PPA легален, других не добавлять.
- nvidia-340 candidate: 340.108-4ppajammy9.2 из PPA jammy (подтверждено apt-cache policy).

## История apt 2026-12-06/07 (сводка по /var/log/apt/history.log)
- 16:54–17:58: install --reinstall nvidia-340 → Error: dpkg code 1 (postinst; правило 11).
- 20:08: apt purge --autoremove nvidia-* libnvidia-* xserver-xorg-video-nvidia* → снёс также
  xserver-xorg-core, xserver-xorg-legacy, xcvt, libvdpau1, acpid и прочие зависимости.
- 20:42: apt install nvidia-340 → Error dpkg 1.
- 21:42 и 01:13: повторные purge nvidia-* → полная чистка.
- 00:31 2026-12-07: apt install nvidia-340 + восстановление xorg-стека (xserver-xorg-core,
  xserver-xorg, input-all, video-all, libinput и др.) → Error dpkg 1. ГИПОТЕЗА: xorg-стек
  при этом установился, а упал postinst nvidia-340 (проверяется dpkg -l).
- 00:37: install --reinstall linux-headers-7.0.0-43{,-generic} → Error dpkg 1; крэш-файл
  /var/crash/linux-headers-7.0.0-43-generic.0.crash. Формат ErrorMessage не уточнён — read.
- dpkg --audit (2026-12-07 21:00): пуст — база пакетов целая, падения были в postinst.
- /var/crash: linux-headers-7.0.0-43-generic.0.crash + крэши приложений (yandex_browser,
  gnome-text-editor, nautilus, ptyxis, code) + kdump_lock, kexec_cmd.

## Резервные копии на /mnt (ntfs3, /dev/sdb3, 932G, запись только под root)
- /mnt/inventory_etc-boot_2026-12-07.tgz — 3328 записей (etc+boot), создан 2026-12-07 21:05.
  Восстановление: sudo tar -C / -xzf <файл> (восстанавливает etc и boot поверх).
- /mnt/xorg.conf.bak-2026-12-07 — оригинал отключённого xorg.conf.
- Копий от попыток до 2026-12-07 не существовало.

## Методика и артефакты проекта
- Порядок работ: AGENTS.md (режим «восстановление», правило 16: приведение к состоянию 0,
  старт с шага 5). Патч: patches/0048-post-ppapatches-fixes.sh (303 строки, база 340.108,
  блоки #1–#12 читаны Алисой; хвост 151–304 не читан). install-0048.sh идемпотентен.
- PPA-пакет содержит штатные патчи 0001–0047; 0048 чинит оставшиеся API-разрывы ядра 7.0.
- Прочитано и принято к сведению: README.md (механика, грабли, staging-полигон), AGENTS.md.
- docs/: gnome-crash-recovery.md, hook-notes.md, dkms-hook-integration (zip), INCOMPLETE-TASKS.md,
  KNOWN-NOUVEAU-BUGS.md, backlog-nouveau-legacy-gpu.md, freeze-report-TEMPLATE.md,
  notes/tshiba-p500-nvidia-340-patch-debugging.md — созданы прошлой сессией, содержимое
  в этой сессии не читалось (решение человека: не распыляться, читать по необходимости).
- JOURNAL.md — мастер-журнал (создан 2026-12-07 20:13). Ссылки: task-discrepancies.md.

## Эталонные состояния
- ЭТАЛОН-1 (2026-12-07, Wayland): nouveau + Wayland + GNOME, 1680×945 — работает.
- ЭТАЛОН-2 (план): nouveau + Xorg — пока недостижим (X11-сессии нет), см. гипотезу выше.
- Целевое: nvidia-340.108 (патч 0048) + Xorg + GNOME + аппаратный OpenGL.

## OpenGL под nouveau (замер 2026-12-07 22:00)

glxinfo -B (через XWayland): direct rendering Yes, Accelerated yes, renderer NVA5 (GT216), Mesa 26.2.4, Max core profile 3.3, GLES2/3 до 3.1. Видеопамять: 1017 МБ, свободно ~814 МБ.
Вывод: аппаратное ускорение OpenGL 3.3 доступно без проприетарного драйвера; для заявленных приложений (браузер, VS Code, Telegram, IntelliJ IDEA) достаточен.
Установлен пакет mesa-utils (зависимость mesa-utils-bin), откат: sudo apt remove mesa-utils.
CUDA/OpenCL вычисления на GT216 недоступны при любом драйвере (CC 1.2, toolkit потолок 6.5), вычисления — CPU.
