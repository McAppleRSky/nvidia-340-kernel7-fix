# Восстановление после падения GNOME

Порядок действий при падении графической оболочки. Раздел «Реальный кейс»
описывает фактическое восстановление на этой машине (GT 330M, 340.108,
ядро 7.0.0-44) — не теория.
Ai-агент может читать этот файл, но действия по этому документу не относятся к роли ai-агента, а относятся к роли администратора системы - человеку, имеющему физический доступ к оборудованию и наделенному привелегиями суперпользователя в системе. 

## Шаг 0. Перейти в TTY

Ctrl+Alt+F3 (или F2). Дальше все команды — в текстовой консоли.

## Шаг 1. Диагностика

    nvidia-smi                       # загрузился ли модуль вообще
    dmesg | grep -i nvidia | tail -20
    journalctl -b -1 -p err | tail -30   # ошибки прошлой загрузки
    sudo dpkg --audit                # недонастроенные/сломанные пакеты
    ls /var/crash/                   # есть ли *.crash — они блокируют apt

Типовые картины:

- `nvidia-smi` ругается «couldn't communicate with the NVIDIA driver» —
  модуль не загрузился (см. IBT ниже) или вообще не установлен.
- `dpkg --audit` показывает сломанный nvidia-340 — установка не завершилась,
  была прервана на середине.

## Шаг 2. Лёгкий путь (попробовать сначала)

1. Если модуль не грузится из-за IBT — `ibt=off` в GRUB_CMDLINE_LINUX_DEFAULT,
   `sudo update-grub`, перезагрузка.
2. Если модуль есть, но сессия падает — на экране входа выбрать
   **Ubuntu on Xorg** (Wayland с 340.108 не работает, nvidia-drm отключён).
3. Если apt в сломанном состоянии — сначала проверь, чем сломан:
   `dpkg --audit` показывает недонастроенный nvidia-340 (состояние `iF`)
   — НЕ запускай `sudo dpkg --configure -a` сразу. postinst запустит
   dkms-сборку против ВСЕХ установленных ядер и упадёт на соседнем,
   где исходники не подготовлены (проверено: 3 подряд crash-файла
   build-fail за вечер). Сперва успешная dkms-сборка с `-k` против
   текущего ядра (см. hook-notes.md и README), и только потом
   `dpkg --configure -a` — либо purge пакета, после которого configure
   безопасен.

## Шаг 3. Реальный кейс: purge драйвера и полное восстановление

Проверено на практике 2026-12-06. Ситуация: GNOME падает в логин-цикл
после незавершённой установки/сборки драйвера. Восстановление:

    # 1. Полностью снести драйвер (это безопасно: nouveau подхватит карту)
    sudo dkms remove -m nvidia-340 -v 340.108 --all || true
    sudo apt purge 'nvidia-*' 'libnvidia-*' || true

    # 2. Разблокировать apt. Сначала — сохранить улики (правило 20:
    #    до изменения состояния), потом удалять crash-файлы.
    mkdir -p ~/IdeaProjects/acko-ai/nvidia340-ubuntu7/logs/raw
    cp /var/crash/*.crash ~/IdeaProjects/acko-ai/nvidia340-ubuntu7/logs/raw/ 2>/dev/null
    sudo rm -f /var/crash/*.crash
    sudo dpkg --configure -a
    sudo apt --fix-broken install

    # 3. Вернуться на рабочий стол (nouveau) — и дальше
    #    спокойной пересобрать драйвер по README
    sudo update-initramfs -u
    sudo reboot

После ребута логинишься в **Ubuntu on Xorg** — окружение живо даже без
NVIDIA-драйвера. Дальше пересборка из README:

    sudo add-apt-repository ppa:kelebek333/nvidia-legacy   # если нет в sources
    sudo apt install nvidia-340
    sudo dkms build -m nvidia-340 -v 340.108
    sudo dkms install -m nvidia-340 -v 340.108
    sudo reboot

ВНИМАНИЕ: «проверено» выше относится к purge-части кейса. Наивная
пересборка (`apt install nvidia-340` без подготовки) на этой машине
ПАДАЛА: make.log в logs/raw/ показывает сбои conftest при отсутствии
post-патчевых фиксов (0048-post-ppapatches-fixes.sh не применялся
в build-копии, PRE_BUILD не срабатывал). Рабочая последовательность
сборки — в hook-notes.md; сборка только с `-k` против текущего ядра.

После ребута — `nvidia-smi` должен показать GT 330M и драйвер 340.108.

## Ключевой вывод кейса

purge драйвера — не катастрофа, а штатный «выход» из незавершённой
установки: nouveau гарантированно даёт графику, а dkms-пересборка
восстанавливает всё за один заход. Не бойтесь сносить драйвер целиком —
бойтесь оставлять систему в полуустановленном состоянии.

## P.S. Аварийный откат пользователю — кратко, только если не пускает вообще:
```bash
sudo dkms remove -m nvidia-340 -v 340.108 --all
sudo apt purge 'nvidia-*' 'libnvidia-*'
# Пересборка после этого — только из репозитория проекта,
# а не повторным apt install (см. оговорку выше)
sudo rm -rf /usr/src/nvidia-340*
sudo rm -rf /lib/modprobe.d/nvidia* 2>/dev/null
sudo rm -f /etc/X11/xorg.conf.d/*nvidia*
# sudo update-initramfs -u
sudo update-initramfs -u -k all
sudo reboot
```