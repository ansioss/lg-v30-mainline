#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Lance <Gero3977@gmail.com>
# SPDX-FileCopyrightText: 2026 AnsiOSS <ansioss@posteo.de>
# SPDX-License-Identifier: MIT
# Static check: do any two /soc@0 nodes claim overlapping MMIO?
#
# Mainline gives each device its own platform device, and
# devm_platform_ioremap_resource() calls request_mem_region(), so two
# nodes whose windows overlap will see the second one fail -EBUSY.
#
# Works either via `fdtget` (device-tree-compiler) or a built-in pure-Python
# Flattened Device Tree (0xd00dfeed) parser when `fdtget` is not installed.
#
# Exit 0 = clean (or only known-benign overlaps), 1 = real overlap found, 2 = invalid input.
set -uo pipefail
DTB="${1:-}"
[[ -n "$DTB" && -r "$DTB" ]] || { echo "usage: $0 <dtb>" >&2; exit 2; }

DTB="$DTB" python3 - <<'PY'
import os, shutil, struct, subprocess, sys

D = os.environ["DTB"]


def parse_soc_regs_fdtget(dtb_path: str):
    def fdt(*a):
        return subprocess.run(["fdtget", dtb_path, *a], capture_output=True, text=True)

    lk = fdt("-l", "/soc@0")
    if lk.returncode != 0:
        return None, 0
    kids = lk.stdout.split()
    regs = []
    for k in kids:
        o = fdt("-t", "x", f"/soc@0/{k}", "reg")
        if o.returncode != 0:
            continue
        v = o.stdout.split()
        if len(v) % 2:
            continue
        for i in range(0, len(v), 2):
            try:
                b, s = int(v[i], 16), int(v[i + 1], 16)
            except ValueError:
                continue
            if s > 0 and b > 0:
                regs.append((k, b, b + s - 1))
    return regs, len(kids)


def parse_soc_regs_native_fdt(dtb_path: str):
    blob = open(dtb_path, "rb").read()
    if len(blob) < 40:
        return None, 0
    magic, totalsize, off_struct, off_strings, _rsv, version, _last_comp, _boot_cpu, sz_strings, sz_struct = (
        struct.unpack_from(">10I", blob, 0)
    )
    if magic != 0xD00DFEED or totalsize > len(blob):
        return None, 0

    FDT_BEGIN_NODE, FDT_END_NODE, FDT_PROP, FDT_NOP, FDT_END = 1, 2, 3, 4, 9
    pos = off_struct
    end = off_struct + sz_struct if sz_struct else totalsize

    def cstr(buf, offset):
        z = buf.index(0, offset)
        return buf[offset:z].decode("utf-8", "replace"), z + 1

    path_stack = []
    soc_addr_cells = 1
    soc_size_cells = 1
    kids = []
    kid_regs = {}

    while pos + 4 <= end:
        tok = struct.unpack_from(">I", blob, pos)[0]
        pos += 4
        if tok == FDT_BEGIN_NODE:
            name, pos = cstr(blob, pos)
            pos = (pos + 3) & ~3
            path_stack.append(name)
            if len(path_stack) == 3 and path_stack[1] == "soc@0":
                kids.append(name)
        elif tok == FDT_END_NODE:
            if path_stack:
                path_stack.pop()
        elif tok == FDT_PROP:
            plen, nameoff = struct.unpack_from(">II", blob, pos)
            pos += 8
            pval = blob[pos : pos + plen]
            pos = (pos + plen + 3) & ~3
            pname, _ = cstr(blob, off_strings + nameoff)
            if len(path_stack) == 2 and path_stack[1] == "soc@0":
                if pname == "#address-cells" and plen == 4:
                    soc_addr_cells = struct.unpack(">I", pval)[0]
                elif pname == "#size-cells" and plen == 4:
                    soc_size_cells = struct.unpack(">I", pval)[0]
            elif len(path_stack) == 3 and path_stack[1] == "soc@0" and pname == "reg":
                kid_regs[path_stack[2]] = pval
        elif tok == FDT_NOP:
            continue
        elif tok == FDT_END:
            break
        else:
            return None, 0

    stride = (soc_addr_cells + soc_size_cells) * 4
    if stride <= 0:
        return None, 0
    regs = []
    for k, raw in kid_regs.items():
        if len(raw) % stride != 0:
            continue
        for off in range(0, len(raw), stride):
            cells = struct.unpack_from(f">{soc_addr_cells + soc_size_cells}I", raw, off)
            b = 0
            for c in cells[:soc_addr_cells]:
                b = (b << 32) | c
            s = 0
            for c in cells[soc_addr_cells:]:
                s = (s << 32) | c
            if b > 0 and s > 0:
                regs.append((k, b, b + s - 1))
    return regs, len(kids)


if shutil.which("fdtget"):
    regs, num_kids = parse_soc_regs_fdtget(D)
else:
    regs, num_kids = parse_soc_regs_native_fdt(D)

if not regs or num_kids == 0:
    print(f"  ERROR: failed to extract /soc@0 reg windows from {D}", file=sys.stderr)
    sys.exit(2)

regs.sort(key=lambda r: r[1])


def benign(a, b):
    x, y = sorted((a[0].split("@")[0], b[0].split("@")[0]))
    # 1. Same QUP hardware exposed as either i2c or spi at one address; at
    #    most one is ever enabled, so they cannot collide.
    if a[1] == b[1] and x == "i2c" and y == "spi":
        return True
    # 2. MSM8998 BIMC interconnect@1000000 intentionally encloses the BWMON
    #    performance counter windows (pmu@1008000: 0x1008000 and 0x1001000);
    #    drivers/soc/qcom/icc-bwmon.c maps without request_mem_region conflict.
    if {x, y} in ({"interconnect", "pmu"}, {"bwmon", "memory-controller"}):
        outer, inner = (a, b) if (a[2] - a[1]) >= (b[2] - b[1]) else (b, a)
        if outer[1] <= inner[1] and inner[2] <= outer[2]:
            return True
    return False


real, skipped = [], 0
for i, a in enumerate(regs):
    for b in regs[i + 1 :]:
        if b[1] > a[2]:
            break
        if a[2] < b[1] or a[1] > b[2]:
            continue
        if benign(a, b):
            skipped += 1
        else:
            real.append((a, b))

print(f"  scanned {len(regs)} reg ranges across {num_kids} /soc@0 nodes")
print(f"  benign alias/sub-window pairs skipped: {skipped}")
if not real:
    print("  RESULT: PASS - no overlapping MMIO windows")
    sys.exit(0)
print(f"  RESULT: FAIL - {len(real)} real overlap(s)")
for a, b in real:
    print(f"    {a[0]:<28} 0x{a[1]:08x}-0x{a[2]:08x}")
    print(f"    {b[0]:<28} 0x{b[1]:08x}-0x{b[2]:08x}")
    print()
sys.exit(1)
PY
