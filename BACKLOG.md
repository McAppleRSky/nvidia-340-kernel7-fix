
## [беклог] Инверсия драйверов (nvidia <-> nouveau)

GPU один (10de:0a29), владелец всегда один — взаимное исключение.

Слои переключения:
1. Модули в памяти: rmmod nouveau -> modprobe nvidia (и обратно:
   rmmod nvidia nvidia_drm nvidia_uvm -> modprobe nouveau)
2. Автозагрузка: /etc/modprobe.d/blacklist-nouveau.conf + update-initramfs -u
   (удалить файл — nouveau вернётся в автозагрузку)
3. X-сервер: /etc/X11/xorg.conf с Driver "nvidia" (без него — fbdev без ускорения)

Откат при чёрном экране: TTY -> rmmod nvidia nvidia_drm nvidia_uvm ->
modprobe nouveau -> systemctl start <DM>.
На P500 (BIOS, без UEFI/GOP) гонки с efifb/simpledrm нет — после rmmod
nouveau GPU свободен гарантированно. +работа с локальным агентом, такой как zoo плагин в vs code. +стейджи с тестовой зборкой без изменения стабильной. +фикс известных проблем nouveau при работе с устаревшим оборудованием. +согласование BACKLOG.md и docs/backlog-nouveau-legacy-gpu.md .
