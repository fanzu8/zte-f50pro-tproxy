#!/usr/bin/env python3
"""Build the Magisk-patched init_boot image for F50 Pro B28 slot A.

WARNING: Root/flashing research tool for your own device only. Modifying the
boot/AVB chain may brick the device, lose calibration/IMEI data, void warranty,
or violate local laws and device terms. Back up first; use at your own risk.

Base: vendor/tai/bin/magisk.img (community B28 Magisk 28103 init_boot, built from
the same stock init_boot_b SHA1 dad886d6e5b2055568d3dab88371faa842e088bf).
Edits (in-place in cpio, byte length preserved):
  1. overlay.d/sbin/start_adbip.sh: /product/bin/magisk -> /debug_ramdisk/magisk
     (oyzer0/zte-f50pro-flash fix-init-boot.py logic: compensate +6 bytes by
     shrinking a comment, so the cpio entry size and layout stay identical).
  2. Neutralize `setprop persist.sys.usb.config adb` so USB NCM is not switched
     away from the stock config; TCP ADB is still started via service.adb.tcp.port.
Then recompress the ramdisk (LZ4 legacy) and rebuild the Android boot image while
keeping the original AVB0 blob page-aligned and the AVBf footer valid.

AVB signature is stale on purpose: flash the AVB-disabled TrustOS (derived from
this device's own sml_a + trustos_a) first.
"""
import os
import struct
import subprocess
import sys
import tempfile

PAGE = 4096
OLD = b"/product/bin/magisk"
NEW = b"/debug_ramdisk/magisk"
TARGET = "overlay.d/sbin/start_adbip.sh"
ANCHOR = b"# Enable Android USB Debug, Network ADB and Disable ADB Secure"
USB_LINE = b"setprop persist.sys.usb.config adb"


def decompress(blob):
    with tempfile.NamedTemporaryFile(suffix=".lz4", delete=False) as f:
        f.write(blob)
        path = f.name
    try:
        return subprocess.run(["lz4", "-d", "-c", path], capture_output=True, check=True).stdout
    finally:
        os.unlink(path)


def compress(cpio):
    return subprocess.run(["lz4", "-l", "-9", "-c"], input=cpio, capture_output=True, check=True).stdout


def find_entry(cpio, wanted):
    i = 0
    while cpio[i:i + 6] == b"070701":
        def g(o):
            return int(cpio[i + o:i + o + 8], 16)
        namesize, size = g(94), g(54)
        name = cpio[i + 110:i + 110 + namesize - 1].decode("latin1")
        if name == wanted:
            return i + 110 + namesize, size
        if name == "TRAILER!!!":
            return None
        i = (i + 110 + namesize + 3) & ~3
        i = (i + size + 3) & ~3
    return None


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: make_root_init_boot.py INPUT.img OUTPUT.img")
    src, out = sys.argv[1], sys.argv[2]
    img = bytearray(open(src, "rb").read())
    assert img[:8] == b"ANDROID!", "not an Android boot image"
    rd_size = struct.unpack_from("<I", img, 12)[0]
    cpio = bytearray(decompress(bytes(img[PAGE:PAGE + rd_size])))

    hit = find_entry(bytes(cpio), TARGET)
    if not hit:
        raise SystemExit(f"{TARGET} not found")
    off, size = hit
    old = bytes(cpio[off:off + size])

    # 1) magisk path fix, keep total entry size identical
    new = old.replace(OLD, NEW)
    counts = old.count(OLD)
    if counts == 0:
        raise SystemExit("no /product/bin/magisk found")
    delta = len(new) - len(old)
    if delta:
        if ANCHOR not in new or len(ANCHOR) <= delta:
            raise SystemExit("anchor comment missing/too short")
        new = new.replace(ANCHOR, ANCHOR[:len(ANCHOR) - delta], 1)
    assert len(new) == len(old), "length drift after path fix"

    # 2) neutralize `setprop persist.sys.usb.config adb` by commenting it out in place
    lines = new.split(b"\n")
    changed_usb = 0
    for idx, line in enumerate(lines):
        if line.strip() == USB_LINE:
            if not line.startswith(b"#"):
                lines[idx] = b"#" + line[1:]
                changed_usb += 1
    new = b"\n".join(lines)
    assert len(new) == len(old), "length drift after usb line edit"
    assert changed_usb == 1, f"unexpected usb config line count: {changed_usb}"

    cpio[off:off + size] = new
    print(f"patched path x{counts}, neutralized usb.config line x{changed_usb}")

    rd_new = compress(bytes(cpio))
    print(f"ramdisk {rd_size} -> {len(rd_new)} bytes")

    vb_off = img.find(b"AVB0")
    if vb_off < 0:
        raise SystemExit("no AVB0 marker")
    vb = img[vb_off:vb_off + 2304]
    page_end = PAGE + ((len(rd_new) + PAGE - 1) // PAGE) * PAGE
    total = len(img)
    if page_end + len(vb) > total - 64:
        raise SystemExit("does not fit in partition")

    final = bytearray(b"\0") * total
    hdr = bytearray(img[:PAGE])
    struct.pack_into("<I", hdr, 12, len(rd_new))
    final[:PAGE] = hdr
    final[PAGE:PAGE + len(rd_new)] = rd_new
    final[page_end:page_end + len(vb)] = vb
    footer = bytearray(img[-64:])
    assert footer[:4] == b"AVBf"
    struct.pack_into(">QQQ", footer, 12, page_end, page_end, len(vb))
    final[-64:] = footer
    open(out, "wb").write(bytes(final))
    print(f"wrote {out}, AVB0 @ {hex(page_end)}, AVBf @ {hex(total - 64)}")


if __name__ == "__main__":
    main()
