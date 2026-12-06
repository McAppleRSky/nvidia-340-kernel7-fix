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
