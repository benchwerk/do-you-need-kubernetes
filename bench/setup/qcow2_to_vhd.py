"""Convert an Ubuntu cloud image (qcow2, zlib-compressed clusters) into a fixed VHD that Hyper-V can import.
Standard library only, so the Windows host needs no qemu-img.

  python qcow2_to_vhd.py ubuntu-24.04-server-cloudimg-amd64.img base.vhd

Handles qcow2 v2/v3 without backing files, snapshots or encryption (what Ubuntu publishes). Then, elevated:
  Convert-VHD base.vhd base.vhdx -VHDType Dynamic
"""
import os
import struct
import sys
import time
import uuid
import zlib


def qcow2_to_raw(src, out):
    f = open(src, "rb")
    h = f.read(112)
    magic, version, backing_off, _, cluster_bits, size, crypt, l1_size, l1_off = struct.unpack(">4sIQIIQIIQ", h[:48])
    assert magic == b"QFI\xfb", "not a qcow2 file"
    assert backing_off == 0 and crypt == 0, "backing files and encryption are not supported"
    if version >= 3 and struct.unpack(">I", h[100:104])[0] > 104:
        assert h[104] == 0, "only zlib compression is supported"
    cs = 1 << cluster_bits
    l2_entries = cs // 8
    f.seek(l1_off)
    l1 = struct.unpack(f">{l1_size}Q", f.read(8 * l1_size))
    x = 62 - (cluster_bits - 8)
    written = 0
    out.truncate(size)
    for i, l1e in enumerate(l1):
        l2_off = l1e & 0x00FFFFFFFFFFFE00
        if not l2_off:
            continue
        f.seek(l2_off)
        l2 = struct.unpack(f">{l2_entries}Q", f.read(cs))
        for j, e in enumerate(l2):
            vpos = (i * l2_entries + j) * cs
            if vpos >= size or e == 0:
                continue
            if e & (1 << 62):  # compressed cluster
                off = e & ((1 << x) - 1)
                nsec = ((e >> x) & ((1 << (cluster_bits - 8)) - 1)) + 1
                f.seek(off)
                comp = f.read(nsec * 512 - (off & 511))
                data = zlib.decompressobj(-12).decompress(comp, cs)
            else:
                if e & 1:  # zero cluster
                    continue
                off = e & 0x00FFFFFFFFFFFE00
                if not off:
                    continue
                f.seek(off)
                data = f.read(cs)
            if not data.strip(b"\0"):
                continue
            out.seek(vpos)
            out.write(data[: min(cs, size - vpos)])
            written += 1
    return size, written


def chs(total_sectors):
    """Disk geometry, as in the VHD specification (appendix)."""
    total_sectors = min(total_sectors, 65535 * 16 * 255)
    if total_sectors >= 65535 * 16 * 63:
        spt, heads = 255, 16
        cth = total_sectors // spt
    else:
        spt = 17
        cth = total_sectors // spt
        heads = max((cth + 1023) // 1024, 4)
        if cth >= heads * 1024 or heads > 16:
            spt, heads = 31, 16
            cth = total_sectors // spt
        if cth >= heads * 1024:
            spt, heads = 63, 16
            cth = total_sectors // spt
    return cth // heads, heads, spt


def vhd_footer(size):
    cyl, heads, spt = chs(size // 512)
    ts = int(time.time()) - 946684800
    footer = bytearray(struct.pack(">8sIIQI4sI4sQQHBBII16sB", b"conectix", 2, 0x00010000, 0xFFFFFFFFFFFFFFFF, ts,
                                   b"bwrk", 0x00010000, b"Wi2k", size, size, cyl, heads, spt, 2, 0,
                                   uuid.uuid4().bytes, 0))
    footer += b"\0" * (512 - len(footer))
    csum = (~sum(footer)) & 0xFFFFFFFF
    footer[64:68] = struct.pack(">I", csum)
    return bytes(footer)


if __name__ == "__main__":
    src, dst = sys.argv[1], sys.argv[2]
    with open(dst, "wb") as out:
        size, n = qcow2_to_raw(src, out)
        size = (size + (1 << 20) - 1) // (1 << 20) * (1 << 20)  # whole MiB
        out.truncate(size)
        out.seek(size)
        out.write(vhd_footer(size))
    with open(dst, "rb") as chk:
        chk.seek(512)
        gpt = chk.read(8)
    print(f"{dst}: {size / 2**30:.2f} GiB virtual, {n} data clusters, GPT header {'found' if gpt == b'EFI PART' else 'MISSING'}")
