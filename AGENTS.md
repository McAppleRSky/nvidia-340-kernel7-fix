# Задача: восстановить NVIDIA 340.108 на Ubuntu с ядром 7.0

Контекст машины: Toshiba Satellite P500, GeForce GT 330M, ядро 7.0.0-44-generic,
gcc 15.2. Драйвер ранее был снесён (`apt purge 'nvidia-*' 'libnvidia-*'`).
Этот репозиторий содержит полностью проверенное решение — следуй ему точно.

## Перед началом

1. Прочитай README.md в корне — основная инструкция и таблица симптомов.
2. Прочитай docs/gnome-crash-recovery.md — разделы «Диагностика» и
   «Реальный кейс» (2026-12-06).

## Подготовка системы

3. Проверь окружение:
   - `ls /var/crash/` — если есть *.crash, удали: `sudo rm -f /var/crash/*.crash`
   - `sudo dpkg --configure -a` — убедись, что apt в порядке
   - `uname -r` — зафиксируй ядро. Если оно отличается от 7.0.0-44-generic,
     обнови путь к headers внутри patches/0048-post-ppapatches-fixes.sh
     (см. «Грабли» в README).

## Установка

4. Поставь пакет из PPA:
   - `sudo add-apt-repository ppa:kelebek333/nvidia-legacy`
   - `sudo apt update`
   - `sudo apt install nvidia-340`
   - ЗАПРЕЩЕНО соглашаться на `apt autoremove`, если он предлагает снести
     dkms, libcuda1-340, nvidia-settings — это ломает систему.

## Возврат пост-патча и подключение к сборке

5. Верни пост-патч из репозитория:
   - `sudo cp patches/0048-post-ppapatches-fixes.sh /usr/src/nvidia-340-340.108/patches/`

6. Определи, как 0048 подключается к сборке dkms:
   - `grep -r 0048 /usr/src/nvidia-340-340.108/ /var/lib/dkms/nvidia-340/ 2>/dev/null`
   - Если хук найден — скрипт запускается сам при dkms build, ничего делать не надо.
   - Если не найден — перед сборкой выполни вручную:
     `cd /usr/src/nvidia-340-340.108 && sudo sh patches/0048-post-ppapatches-fixes.sh`
   - В ОБОИХ случаях запиши найденный способ в docs/hook-notes.md
     (создай файл, если его нет): что именно нашёл grep, какая механика
     подключения, дата.

## Сборка

7. Собери и установи:
   - `sudo dkms build -m nvidia-340 -v 340.108`
   - `sudo dkms install -m nvidia-340 -v 340.108`
   - `sudo dpkg --configure -a`

8. Если сборка падает — открой
   `/var/lib/dkms/nvidia-340/340.108/build/make.log`, найди `error:` и `ERROR:`,
   сравни с таблицей симптомов в README.md. Не выдумывай патчи: если ошибка
   не описана в таблице — остановись и опиши её пользователю.

## Финиш

9. Перед `sudo reboot` — спроси пользователя. После перезагрузки выполни
   `nvidia-smi`: ожидание — GeForce GT 330M, драйвер 340.108.
10. Если модуль не грузится из-за IBT — предложи `ibt=off` в
    GRUB_CMDLINE_LINUX_DEFAULT, затем `sudo update-grub` и перезагрузку.
11. Итоговый отчёт: вывод nvidia-smi, содержимое docs/hook-notes.md,
    любые отклонения от документации.
