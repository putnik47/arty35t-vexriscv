"""Собирает образ для flash (с адреса --base, у lboot.c это 0x18_0000), который читает lboot.c:

  +0  магия 0x42584E4C ("LNXB")   +4  число образов N
  +8  адрес перехода              +12 аргумент a1 (адрес device tree)
  +16 N записей по 16 байт: смещение (от начала образа), адрес загрузки,
      длина (кратна 4), сумма 32-битных слов
  затем сами образы, каждый с границы 4 КБ.

  python make_linux_image.py -o linux_flash.bin --entry 0x40F00000 --arg1 0x40EF0000 \
      opensbi.bin@0x40F00000 rv32.dtb@0x40EF0000 Image@0x40000000 rootfs.cpio.gz@0x41000000
"""
import argparse
import struct

MAGIC = 0x42584E4C
FLASH_SIZE = 16 * 1024 * 1024


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("-o", "--out", required=True)
    ap.add_argument("--entry", required=True, type=lambda s: int(s, 0))
    ap.add_argument("--arg1", default="0", type=lambda s: int(s, 0))
    ap.add_argument("--base", default="0x180000", type=lambda s: int(s, 0), help="адрес таблицы во flash")
    ap.add_argument("images", nargs="+", help="файл@адрес_загрузки")
    a = ap.parse_args()

    blobs = []
    for spec in a.images:
        path, addr = spec.rsplit("@", 1)
        data = open(path, "rb").read()
        data += b"\0" * (-len(data) % 4)
        blobs.append((path, int(addr, 0), data))

    off = (16 + 16 * len(blobs) + 4095) & ~4095
    table = struct.pack("<4I", MAGIC, len(blobs), a.entry, a.arg1)
    placed = []
    for path, addr, data in blobs:
        s = sum(struct.unpack("<%dI" % (len(data) // 4), data)) & 0xFFFFFFFF
        table += struct.pack("<4I", off, addr, len(data), s)
        placed.append((off, data))
        print("  %-40s -> 0x%08x  %8d bytes  sum %08x  flash 0x%06x" % (path, addr, len(data), s, a.base + off))
        off = (off + len(data) + 4095) & ~4095

    out = bytearray(table)
    for o, data in placed:
        out += b"\xff" * (o - len(out))
        out += data
    if a.base + len(out) > FLASH_SIZE:
        raise SystemExit("образ не влезает во flash: %d байт" % len(out))
    open(a.out, "wb").write(out)
    print("OK: %s, %d bytes (flash 0x%06x..0x%06x), entry 0x%08x a1 0x%08x"
          % (a.out, len(out), a.base, a.base + len(out), a.entry, a.arg1))


if __name__ == "__main__":
    main()
