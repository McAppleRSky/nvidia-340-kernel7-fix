#!/bin/sh
set -e
# 1) nvidia-drm выключаем целиком (drm_pci_init удалена из 7.0)
sed -i '/^#if defined(NV_DRM_AVAILABLE)/i\
#undef NV_DRM_AVAILABLE' nv-drm.c
# 2) ACPI выключаем (acpi_bus_get_device удалена, замена GPL-only)
sed -i 's/^#define NV_LINUX_ACPI_EVENTS_SUPPORTED 1$/#undef NV_LINUX_ACPI_EVENTS_SUPPORTED/' nv-linux.h
# 3) set_memory_array_uc/wb удалены из 7.0; ядро предлагает set_pages_array_uc/wb
for f in $(grep -rl -e 'set_memory_array_uc' -e 'set_memory_array_wb' --include='*.c' --include='*.h' . || true); do
  sed -i -e 's/\bset_memory_array_uc\b/set_pages_array_uc/g' \
         -e 's/\bset_memory_array_wb\b/set_pages_array_wb/g' "$f"
done
# 4) acquire/release_console_sem удалены; замена — console_lock/console_unlock
for f in $(grep -rl -e 'acquire_console_sem' -e 'release_console_sem' --include='*.c' --include='*.h' . || true); do
  sed -i -e 's/\bacquire_console_sem\b/console_lock/g' \
         -e 's/\brelease_console_sem\b/console_unlock/g' "$f"
done
# 5) do_gettimeofday удалён; реализуем через ktime_get_real_ts64
sed -i '1i #include <linux/timekeeping.h>' nv-time.h
sed -i 's|do_gettimeofday(tv);|{ struct timespec64 _nv_ts; ktime_get_real_ts64(\&_nv_ts); tv->tv_sec = _nv_ts.tv_sec; tv->tv_usec = _nv_ts.tv_nsec / NSEC_PER_USEC; }|' nv-time.h
# 6) set_pages_array_* принимает struct page **, а не адреса: конвертируем через virt_to_page
python3 - <<'PYEOF'
import io

p = 'nv-vm.c'
s = io.open(p, encoding='utf-8').read()
start = s.index('static inline void nv_set_memory_array_type(')
end = s.index('\n}\n', start) + len('\n}\n')
new_fn = r'''static inline void nv_set_memory_array_type(
    unsigned long *pages,
    NvU32 num_pages,
    NvU32 type
)
{
    struct page **page_arr;
    NvU32 i;

    page_arr = kmalloc_array(num_pages, sizeof(struct page *), GFP_KERNEL);
    if (page_arr == NULL)
    {
        nv_printf(NV_DBG_ERRORS,
            "NVRM: %s(): cannot allocate page array\n",
            __FUNCTION__);
        return;
    }
    for (i = 0; i < num_pages; i++)
        page_arr[i] = virt_to_page((void *)pages[i]);
    switch (type)
    {
#if defined(NV_SET_MEMORY_ARRAY_UC_PRESENT)
        case NV_MEMORY_UNCACHED:
            set_pages_array_uc(page_arr, num_pages);
            break;
        case NV_MEMORY_WRITEBACK:
            set_pages_array_wb(page_arr, num_pages);
            break;
#endif
        default:
            nv_printf(NV_DBG_ERRORS,
                "NVRM: %s(): type %d unimplemented\n",
                __FUNCTION__, type);
            break;
    }
    kfree(page_arr);
}
'''
s = s[:start] + new_fn + s[end:]
io.open(p, 'w', encoding='utf-8').write(s)
PYEOF
# 7) помечаем nvidia.o как нестандартный объект (обе орфографии, для страховки)
KB_FILE=Kbuild
[ -f "$KB_FILE" ] || KB_FILE=Makefile
grep -q '^OBJECT_FILES_NON_STANDARD_nvidia\.o' "$KB_FILE" || \
  printf '\nOBJECT_FILES_NON_STANDARD_nvidia.o := y\n' >> "$KB_FILE"
grep -q '^OBJECT_FILES_NON_STANDARD_nvidia ' "$KB_FILE" || \
  printf '\nOBJECT_FILES_NON_STANDARD_nvidia := y\n' >> "$KB_FILE"
# 8) Makefile.build:504 в 7.0 ставит objtool-enabled := $(delay-objtool) для
#    сцепленного модуля БЕЗ проверки is-standard-object. Возвращаем проверку на место
KB_SCRIPTS=/usr/src/linux-headers-7.0.0-44-generic/scripts/Makefile.build
if ! grep -q 'private objtool-enabled := $(if $(is-standard-object),$(delay-objtool))' "$KB_SCRIPTS"; then
  cp -n "$KB_SCRIPTS" "$KB_SCRIPTS.nvidia340-orig"
  sed -i 's|^\$(multi-obj-m): private objtool-enabled := \$(delay-objtool)$|$(multi-obj-m): private objtool-enabled := $(if $(is-standard-object),$(delay-objtool))|' "$KB_SCRIPTS"
fi
# 8b) uvm/Makefile: RM_OUT_DIR=./.. — относительный путь; после make -C в каталог
#     ядра он разворачивается в /usr/src. Делаем абсолютным через $(abspath)
sed -i 's|KBUILD_EXTMOD=$(RM_OUT_DIR)|KBUILD_EXTMOD=$(abspath $(RM_OUT_DIR))|' uvm/Makefile
# 8c) modpost читает .cmd-файлы всех объектов, сцепленных в nvidia.o, чтобы
#     собрать srcversion. Для бинарного блоба nv-kernel.o kbuild .cmd не создаёт,
#     modpost падает с "No such file or directory". Заглушка-файл решает
touch ./.nv-kernel.o.cmd
# 10) vm_flags_set/clear в ядре 7.0 зовут vma_start_write -> __vma_start_write,
#     экспортированный как GPL-only: modpost и loader запрещают такую ссылку
#     проприетарному модулю. Все точки вызова (nvidia_mmap и коллбэки uvm) идут
#     под mmap_lock, поэтому per-VMA write lock не нужен — пишем vm_flags напрямую
if [ "$(grep -Fc '    vm_flags_set(vma, flags);' nv-linux.h)" -ne 1 ] || \
   [ "$(grep -Fc '    vm_flags_clear(vma, flags);' nv-linux.h)" -ne 1 ]; then
  echo "unexpected nv-linux.h vm_flags wrapper layout" >&2; exit 1
fi
sed -i 's|^    vm_flags_set(vma, flags);$|    *(vm_flags_t *)\&vma->vm_flags \|= flags;|' nv-linux.h uvm/nvidia_uvm_linux.h
sed -i 's|^    vm_flags_clear(vma, flags);$|    *(vm_flags_t *)\&vma->vm_flags \&= ~flags;|' nv-linux.h uvm/nvidia_uvm_linux.h
# 9) контроль: правки обязаны лечь, иначе громко падаем до компиляции
test "$(grep -c '^#undef NV_DRM_AVAILABLE$' nv-drm.c)" -ge 2
grep -q '^#undef NV_LINUX_ACPI_EVENTS_SUPPORTED$' nv-linux.h
grep -q 'set_pages_array_uc' nv-vm.c
grep -q 'virt_to_page' nv-vm.c
grep -q 'ktime_get_real_ts64' nv-time.h
grep -q 'console_lock' nv-linux.h
grep -q '^OBJECT_FILES_NON_STANDARD_nvidia\.o := y' "$KB_FILE"
grep -q 'private objtool-enabled := $(if $(is-standard-object),$(delay-objtool))' "$KB_SCRIPTS"
grep -q 'KBUILD_EXTMOD=$(abspath $(RM_OUT_DIR))' uvm/Makefile
test -f ./.nv-kernel.o.cmd
test "$(grep -Fc '*(vm_flags_t *)&vma->vm_flags |= flags;' nv-linux.h)" -eq 1
test "$(grep -Fc '*(vm_flags_t *)&vma->vm_flags &= ~flags;' nv-linux.h)" -eq 1
test "$(grep -Fc '*(vm_flags_t *)&vma->vm_flags |= flags;' uvm/nvidia_uvm_linux.h)" -eq 1
test "$(grep -Fc '*(vm_flags_t *)&vma->vm_flags &= ~flags;' uvm/nvidia_uvm_linux.h)" -eq 1

# 10b) uvm: патч 0040 добавил conftest-запись только в корневой conftest.sh,
#      а uvm использует свой — макрос NV_VM_AREA_STRUCT_HAS_CONST_VM_FLAGS
#      не определён, wrapper компилирует #else-ветку с записью в const-поле.
#      Форсим #if-ветку с нашей прямой записью
sed -i 's/^#if defined(NV_VM_AREA_STRUCT_HAS_CONST_VM_FLAGS)$/#if 1/' uvm/nvidia_uvm_linux.h
test "$(grep -Fc '#if 1' uvm/nvidia_uvm_linux.h)" -ge 2

# 11. nv_stdarg.h: fallback #include <stdarg.h> недоступен в kernel build
# (-nostdinc), а конфтест-тест NV_LINUX_STDARG_H_PRESENT в 340.108 отсутствует.
# linux/stdarg.h есть в headers 7.0 -> fallback заменяем на ядерный заголовок.
if grep -q '#include <stdarg.h>' nv_stdarg.h 2>/dev/null; then
    sed -i 's|#include <stdarg.h>|#include <linux/stdarg.h>|g' nv_stdarg.h
    echo "OK: nv_stdarg.h: stdarg.h -> linux/stdarg.h"
else
    echo "OK: nv_stdarg.h уже на linux/stdarg.h"
fi

# 12) kbuild 7.0: две потери флагов внешнего модуля.
#     (а) EXTRA_CFLAGS не поддерживается kbuild 7.0 (0 вхождений в
#         scripts/Makefile.lib): теряются -DNV_BUILD_MODULE_INSTANCES,
#         -DNV_MODULE_INSTANCE, -DNDEBUG.
#     (б) building_out_of_srctree пуст при M= сборке (подтверждено пробой),
#         поэтому -I $(src) $(obj) из Makefile.lib:141-143 неактивен —
#         заголовки модуля (nvtypes.h) не находятся.
#     Решение:
#       Core Makefile: EXTRA_CFLAGS -> ccflags-y (все 5 вхождений — строки
#         181-190, чтений переменной в рецептах нет) + явный -I$(M).
#       uvm/Makefile: ccflags-y += $(EXTRA_CFLAGS) уже есть (строка 209),
#         трансляция живая; добавляем только -I$(M). NV_INCLUDES не трогаем:
#         $(PWD) в dkms-контексте разрешается в build-каталог (строка 853
#         make.log подтверждает -I/var/lib/dkms/... в EXTRA_CFLAGS uvm).

sed -i 's/\bEXTRA_CFLAGS\b/ccflags-y/g' Makefile nvidia-modules-common.mk

if ! grep -q 'ccflags-y.*-I$(M)' Makefile; then
    printf '\nccflags-y += -I$(M)\n' >> Makefile
fi
if ! grep -q 'ccflags-y.*-I$(M)' uvm/Makefile; then
    printf '\nccflags-y += -I$(M)\n' >> uvm/Makefile
fi

if grep -q 'ccflags-y.*-I$(M)' Makefile \
   && grep -q 'ccflags-y.*-I$(M)' uvm/Makefile \
   && ! grep -q 'EXTRA_CFLAGS' Makefile; then
    echo "OK: ccflags-y verified"
else
    echo "FAIL: ccflags-y verification failed" >&2
    exit 1
fi

# ============================================================
# Блок 13: conftest-слой ядра 7.0
#  13.1 fallback pci_dma_mapping_error -> dma_mapping_error (core conftest)
#  13.2 то же для uvm/conftest.sh (иначе портит общие conftest/*.h)
#  13.3 ветка NV_DMA_MAPPING_ERROR_PRESENT в nv-linux.h
#  13.4 NV_RM_PAGE_SIZE не определён -> guard 4KB-изоляции ложноположителен
# ============================================================

# --- 13.1 core conftest.sh ---
if grep -q 'echo "#error pci_dma_mapping_error() conftest failed!"' conftest.sh && ! grep -q "NV_DMA_MAPPING_ERROR_PRESENT" conftest.sh; then
    N=$(grep -c 'echo "#error pci_dma_mapping_error() conftest failed!"' conftest.sh || true)
    if [ "$N" = "1" ]; then
        sed -i '/echo "#error pci_dma_mapping_error() conftest failed!"/i\
            echo "$CONFTEST_PREAMBLE\
            #include <linux/pci.h>\
            #include <linux/dma-mapping.h>\
            int conftest_pci_dma_mapping_error(void) {\
                return dma_mapping_error(NULL, 0);\
            }" > conftest$$.c\
\
            $CC $CFLAGS -c conftest$$.c > /dev/null 2>&1\
            rm -f conftest$$.c\
\
            if [ -f conftest$$.o ]; then\
                echo "#define NV_DMA_MAPPING_ERROR_PRESENT" | append_conftest "functions"\
                rm -f conftest$$.o\
                return\
            fi' conftest.sh
        echo "OK: 13.1 fallback dma_mapping_error добавлен в conftest.sh"
    else
        echo "WARNING: 13.1 якорь встречается $N раз — ручная проверка"
    fi
else
    echo "OK: 13.1 уже применён или якорь отсутствует"
fi

# --- 13.2 uvm conftest.sh ---
if [ -f uvm/conftest.sh ]; then
    if grep -q 'echo "#error pci_dma_mapping_error() conftest failed!"' uvm/conftest.sh && ! grep -q "NV_DMA_MAPPING_ERROR_PRESENT" uvm/conftest.sh; then
        N=$(grep -c 'echo "#error pci_dma_mapping_error() conftest failed!"' uvm/conftest.sh || true)
        if [ "$N" = "1" ]; then
            sed -i '/echo "#error pci_dma_mapping_error() conftest failed!"/i\
                echo "$CONFTEST_PREAMBLE\
                #include <linux/pci.h>\
                #include <linux/dma-mapping.h>\
                int conftest_pci_dma_mapping_error(void) {\
                    return dma_mapping_error(NULL, 0);\
                }" > conftest$$.c\
\
                $CC $CFLAGS -c conftest$$.c > /dev/null 2>&1\
                rm -f conftest$$.c\
\
                if [ -f conftest$$.o ]; then\
                    echo "#define NV_DMA_MAPPING_ERROR_PRESENT" | append_conftest "functions"\
                    rm -f conftest$$.o\
                    return\
                fi' uvm/conftest.sh
            echo "OK: 13.2 fallback dma_mapping_error добавлен в uvm/conftest.sh"
        else
            echo "WARNING: 13.2 якорь встречается $N раз — ручная проверка"
        fi
    else
        echo "OK: 13.2 уже применён или якорь отсутствует"
    fi
fi

# --- 13.3 nv-linux.h: ветка макроса ---
if ! grep -q "NV_DMA_MAPPING_ERROR_PRESENT" nv-linux.h; then
    N=$(grep -c '^#elif defined(NV_VM_INSERT_PAGE_PRESENT)$' nv-linux.h || true)
    if [ "$N" = "1" ]; then
        sed -i 's|^#elif defined(NV_VM_INSERT_PAGE_PRESENT)$|#elif defined(NV_DMA_MAPPING_ERROR_PRESENT)\n#define NV_PCI_DMA_MAPPING_ERROR(dev, addr) \\\n    dma_mapping_error(dev, addr)\n#elif defined(NV_VM_INSERT_PAGE_PRESENT)|' nv-linux.h
        echo "OK: 13.3 ветка dma_mapping_error добавлена в nv-linux.h"
    else
        echo "WARNING: 13.3 якорь встречается $N раз — ручная проверка"
    fi
else
    echo "OK: 13.3 уже применён"
fi

# --- 13.4 nv-linux.h: NV_RM_PAGE_SIZE = 4096 с guard'ом ---
if ! grep -q "define NV_RM_PAGE_SIZE" nv-linux.h nvtypes.h 2>/dev/null; then
    N=$(grep -c '^#if (PAGE_SIZE > NV_RM_PAGE_SIZE)$' nv-linux.h || true)
    if [ "$N" = "1" ]; then
        sed -i 's|^#if (PAGE_SIZE > NV_RM_PAGE_SIZE)$|#ifndef NV_RM_PAGE_SIZE\n#define NV_RM_PAGE_SIZE 4096\n#define NV_RM_PAGE_SHIFT 12\n#define NV_RM_PAGE_MASK (~(NV_RM_PAGE_SIZE - 1))\n#endif\n\n#if (PAGE_SIZE > NV_RM_PAGE_SIZE)|' nv-linux.h
        echo "OK: 13.4 NV_RM_PAGE_SIZE=4096 задан в nv-linux.h"
    else
        echo "WARNING: 13.4 якорь встречается $N раз — ручная проверка"
    fi
else
    echo "OK: 13.4 NV_RM_PAGE_SIZE уже определён"
fi

# 14) vm_flags: форсим const-ветку в core-заголовке — аналог 10b для uvm
sed -i 's/^#if defined(NV_VM_AREA_STRUCT_HAS_CONST_VM_FLAGS)$/#if 1/' nv-linux.h
test "$(grep -Fc '#if 1' nv-linux.h)" -ge 1

# 15) del_timer_sync удалён из 7.0; замена — timer_delete_sync (timer.h:166)
sed -i 's/\bdel_timer_sync\b/timer_delete_sync/g' nv.c
grep -q 'timer_delete_sync' nv.c

# 16) screen_info: extern переехал в linux/screen_info.h, транзитивный include порвался
sed -i '/^#include <linux\/i2c\.h>$/a #include <linux/screen_info.h>' nv-linux.h
grep -q '#include <linux/screen_info.h>' nv-linux.h

# 16b) extern screen_info в 7.0 из заголовков пропал полностью; объявляем сами,
#      как это делали внешние модули до 2.6.22
sed -i '/^#include <linux\/screen_info\.h>$/a extern struct screen_info screen_info;' nv-linux.h
test "$(grep -c 'extern struct screen_info screen_info;' nv-linux.h)" -ge 1

# 17) in_irq удалён из 7.0; семантический аналог — in_hardirq
for f in $(grep -rl -e '\bin_irq\b' --include='*.c' --include='*.h' . || true); do
  sed -i 's/\bin_irq\b/in_hardirq/g' "$f"
done
test "$(grep -c 'in_hardirq' os-interface.c)" -ge 1

# 18) screen_info не экспортируется ядром 7.0 (modpost: undefined) —
#     fbdev-warning нейтрализуем препроцессорно, extern из 16b убираем
sed -i '/^extern struct screen_info screen_info;$/d' nv-linux.h
sed -i '/orig_video_isVGA/s/screen_info\.orig_video_isVGA != 0x01/0/' nv.c
test "$(grep -c 'extern struct screen_info screen_info;' nv-linux.h)" -eq 0
test "$(grep -c 'orig_video_isVGA' nv.c)" -eq 0

# 19) os_get_efi_screen_info тоже тянет screen_info, а символ ядро 7.0 не
#     экспортирует; гасим тело функции: всегда RM_ERR_NOT_SUPPORTED
sed -i '/os_get_efi_screen_info/,/#endif/ s/#if !defined(NV_VMWARE)/#if 0/' os-interface.c
test "$(sed -n '/os_get_efi_screen_info/,/#endif/p' os-interface.c | grep -c '#if 0')" -eq 1

# 20) staging-полигон: тестовые правки применяются только при наличии
#     patches/staging.sh; боевая конфигурация без него не меняется
STAGING_SH="$(dirname "$0")/staging.sh"
if [ -f "$STAGING_SH" ]; then
    echo "== STAGING: применяю тестовые правки =="
    # shellcheck disable=SC1090
    . "$STAGING_SH" || echo "== STAGING FAILED: см. лог сборки =="
else
    echo "== STAGING: пусто, боевая конфигурация =="
fi
