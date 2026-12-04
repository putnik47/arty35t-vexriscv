#!/bin/bash
# Запускается в WSL после сборки buildroot (~/buildroot): компилирует device
# tree (initrd-end — по размеру rootfs.cpio.gz) и копирует образы в
# linux_images/ репозитория. Дальше на Windows:
#   python make_linux_image.py -o linux_flash.bin --entry 0x40F00000 --arg1 0x40EF0000 \
#     linux_images/opensbi.bin@0x40F00000 linux_images/rv32.dtb@0x40EF0000 \
#     linux_images/Image@0x40000000 linux_images/rootfs.cpio.gz@0x41000000
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
BR=${BR:-$HOME/buildroot}/output/images
OUT=$REPO/linux_images
mkdir -p "$OUT"
cp "$BR/fw_jump.bin" "$OUT/opensbi.bin"
cp "$BR/Image" "$OUT/Image"
# rootfs: gzip (по умолчанию) или COMP=none — cpio без сжатия. Ядро на 100 МГц
# распаковывает gzip ~13 с; несжатый cpio почти не требует распаковки, но с
# нынешним rootfs (11,4 МБ) во flash не помещается. Урезанное ядро (linux_trim.config) понимает только gzip.
COMP=${COMP:-gz}
rm -f "$OUT"/rootfs.cpio.gz "$OUT"/rootfs.cpio.xz "$OUT"/rootfs.cpio
if [ "$COMP" = none ]; then
    cp "$BR/rootfs.cpio" "$OUT/rootfs.cpio"
    RFS="$OUT/rootfs.cpio"
else
    gzip -9 -n -c "$BR/rootfs.cpio" > "$OUT/rootfs.cpio.gz"
    RFS="$OUT/rootfs.cpio.gz"
fi
SIZE=$(stat -c %s "$RFS")
END=$(printf "0x%x" $((0x41000000 + SIZE)))
sed "s/linux,initrd-end = <0x41000000>;/linux,initrd-end = <$END>;/" "$HERE/arty35t_linux.dts" > "$OUT/rv32.dts"
dtc -q -I dts -O dtb -o "$OUT/rv32.dtb" "$OUT/rv32.dts"
ls -l "$OUT"
echo "initrd 0x41000000..$END"
