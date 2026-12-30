#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 AnsiOSS <ansioss@posteo.de>
# SPDX-License-Identifier: MIT
# Turnkey LG V30 (lg-joan: H930, H930DS, US998, H932) flasher & non-destructive
# microSD Dual-Boot helper (including LineageOS 20/21/22/23 Treble-GPT setups).
set -euo pipefail
export PATH="$PATH:/usr/sbin:/sbin"

ABOOT_MAX_BYTES=32108544
UFS_CACHE_MAX_BYTES=536870912
UFS_USERDATA_MAX_BYTES=55834574848
MODE=""
VARIANT="h930"
SD_DEV=""
SD_IMG=""
BOOT_PART_IMG=""
ROOT_PART_IMG=""
BOOT_IMG=""
BOOT_BACKUP=""
FB_SERIAL=""
CONFIRM_JOAN_SERIAL=""
FLASH_BOOT_NOW=0
ALLOW_USB_DISK=0
DRY_RUN=0
ASSUME_YES=0

TMP_DIR=""
cleanup_tmp() {
	[[ -n "$TMP_DIR" && -d "$TMP_DIR" ]] && rm -rf "$TMP_DIR" || true
}
trap cleanup_tmp EXIT

ensure_tmp_dir() {
	if [[ -z "$TMP_DIR" ]]; then
		TMP_DIR=$(mktemp -d /tmp/joan-flash.XXXXXX)
	fi
}

assert_safe_new_output() {
	local out_path="$1"
	[[ ! -e "$out_path" && ! -L "$out_path" ]] || \
		die "Refusing to overwrite existing file '$out_path'; pass --boot-img explicitly or remove '$out_path' first"
	local out_canon ref ref_canon
	out_canon=$(readlink -m "$out_path")
	for ref in "$BOOT_BACKUP" "$SD_IMG" "$BOOT_PART_IMG" "$ROOT_PART_IMG"; do
		[[ -n "$ref" ]] || continue
		ref_canon=$(readlink -m "$ref")
		[[ "$out_canon" != "$ref_canon" ]] || \
			die "Auto-extracted boot output '$out_path' collides with input/backup path '$ref'"
	done
}

usage() {
	cat <<'EOF'
Usage:
  1) microSD Dual-Boot alongside LineageOS (leaves UFS system/vendor/cache/userdata untouched):
     ./tools/flash-joan.sh --mode sdcard \
         --sdcard /dev/sdX \
         --boot-backup ./boot-lineageos.img \
         [--flash-boot] \
         [--allow-usb-disk] \
         [--image /path/to/lg-joan.img] \
         [--boot-img /path/to/boot.img] \
         [--variant h930|h930ds|us998|h932] \
         [--serial <fastboot-id>] [--confirm-joan-serial <fastboot-id>] \
         [--dry-run] [--yes]

  2) Full Internal UFS 2.1 Installation (4096 B sectors, Treble-GPT safe):
     ./tools/flash-joan.sh --mode ufs \
         [--variant h930|h930ds|us998|h932] \
         [--boot-part-img /path/to/lg-joan-boot.img] \
         [--root-part-img /path/to/lg-joan-root.img] \
         [--boot-img /path/to/boot.img] \
         [--boot-backup ./boot-lineageos.img] \
         [--serial <fastboot-id>] [--confirm-joan-serial <fastboot-id>] \
         [--dry-run] [--yes]

Notes:
  - If --image or --boot-part-img / --root-part-img / --boot-img are omitted,
    flash-joan.sh auto-discovers the image in
    $(pmbootstrap config work)/chroot_native/home/pmos/rootfs/ and extracts
    the matching kernel boot.img directly from the image's /boot partition.
  - On LG's joan ABL bootloader, 'fastboot boot' reports OKAY as a no-op and
    boots PARTLABEL=boot, and 'fastboot getvar' can wedge aboot EP0 (so this
    tool never sends fastboot getvar). Passing --flash-boot flashes boot.img to
    'boot' after verifying --boot-backup ./boot-lineageos.img (<= 32,108,544 B)
    so you can restore LineageOS anytime via: fastboot flash boot ./boot-lineageos.img
EOF
}

die() {
	printf 'flash-joan.sh: ERROR: %s\n' "$*" >&2
	exit 1
}

info() {
	printf '[flash-joan] %s\n' "$*"
}

run_cmd() {
	if (( DRY_RUN == 1 )); then
		printf '[dry-run] '
		printf '%q ' "$@"
		printf '\n'
	else
		"$@"
	fi
}

confirm_or_abort() {
	local prompt="$1"
	if (( ASSUME_YES == 1 || DRY_RUN == 1 )); then
		return 0
	fi
	printf '%s [y/N]: ' "$prompt"
	local ans=""
	read -r ans
	case "$ans" in
		y|Y|yes|YES) ;;
		*) die "Aborted by user." ;;
	esac
}

variant_pkg_stem() {
	case "$1" in
		h930|h930ds) printf 'lg-joan\n' ;;
		us998) printf 'lg-joan-us998\n' ;;
		h932) printf 'lg-joan-h932\n' ;;
		*) die "Unknown variant $1" ;;
	esac
}

expected_dtb_model_substr() {
	case "$1" in
		h930) printf 'LG V30 (H930)\n' ;;
		h930ds) printf 'LG V30+ / Dual-SIM (H930DS)\n' ;;
		us998) printf 'LG V30 (US998)\n' ;;
		h932) printf 'LG V30 (H932)\n' ;;
		*) printf 'LG V30\n' ;;
	esac
}

auto_discover_pmb_rootfs_dir() {
	if command -v pmbootstrap >/dev/null 2>&1; then
		local work
		work=$(pmbootstrap config work 2>/dev/null || true)
		if [[ -n "$work" && -d "$work/chroot_native/home/pmos/rootfs" ]]; then
			printf '%s\n' "$work/chroot_native/home/pmos/rootfs"
			return 0
		fi
	fi
	return 1
}

verify_android_boot_header() {
	local img="$1"
	local label="$2"
	local max_bytes="$3"
	[[ -f "$img" ]] || die "$label not found: $img"
	local sz
	sz=$(stat -Lc '%s' "$img")
	local magic
	magic=$(dd if="$img" bs=1 count=8 2>/dev/null || true)
	[[ "$magic" == "ANDROID!" ]] || die "$img is not an Android boot image (missing ANDROID! magic)"

	local ksz rsz ssz page want_sz
	ksz=$(od -An -tu4 -j8 -N4 "$img" | tr -d ' ')
	rsz=$(od -An -tu4 -j16 -N4 "$img" | tr -d ' ')
	ssz=$(od -An -tu4 -j24 -N4 "$img" | tr -d ' ')
	page=$(od -An -tu4 -j36 -N4 "$img" | tr -d ' ')
	(( page >= 2048 )) || die "$img has implausible page size ($page)"
	(( ksz >= 4194304 )) || die "$img kernel payload too small ($ksz B)"
	want_sz=$(( page + ((ksz + page - 1) / page) * page + ((rsz + page - 1) / page) * page + ((ssz + page - 1) / page) * page ))
	(( sz >= want_sz )) || die "$img is truncated ($sz B < header expected $want_sz B)"
	(( want_sz <= max_bytes )) || die "$img ANDROID! payload ($want_sz B) exceeds LG aboot fastboot limit ($max_bytes B)"
	if (( sz > max_bytes )); then
		die "$img is $sz bytes, exceeding LG aboot fastboot download limit ($max_bytes B). Trim zero padding to header size ($want_sz B) via: head -c $want_sz $(printf '%q' "$img") > trimmed-boot.img"
	fi
	info "Verified $label ($img): ANDROID! header OK, $sz B <= $max_bytes B."
}

verify_boot_dtb_matches_variant() {
	local img="$1"
	local variant="$2"
	local ksz page want
	ksz=$(od -An -tu4 -j8 -N4 "$img" | tr -d ' ')
	page=$(od -An -tu4 -j36 -N4 "$img" | tr -d ' ')
	want=$(expected_dtb_model_substr "$variant")
	# Inspect strictly the kernel+appended-DTB slice (offset page, length ksz)
	# in Python (avoids 17M 1-byte dd syscalls and grep -q SIGPIPE under pipefail).
	python3 - "$img" "$page" "$ksz" "$variant" "$want" <<'PY' || \
		die "$img kernel+DTB payload does not match selected variant '$variant' (expected '$want')"
import sys

img, page_s, ksz_s, variant, want = sys.argv[1:6]
with open(img, "rb") as fh:
    fh.seek(int(page_s))
    payload = fh.read(int(ksz_s))

if variant == "h930ds":
    ok = (b"LG V30 (H930)" in payload) or (b"LG V30+ / Dual-SIM (H930DS)" in payload)
else:
    ok = want.encode("utf-8") in payload
sys.exit(0 if ok else 1)
PY
}

read_boot_img_cmdline() {
	local img="$1"
	dd if="$img" bs=1 skip=64 count=512 2>/dev/null | tr -d '\000' || true
}

require_ext_fs_uuid() {
	local img="$1"
	[[ -f "$img" ]] || die "Partition image not found: $img"
	local magic
	magic=$(od -An -tx1 -j1080 -N2 "$img" 2>/dev/null | tr -d ' \n' || true)
	[[ "$magic" == "53ef" ]] || die "$img is not a valid ext2/ext4 filesystem image (superblock magic=$magic)"
	command -v blkid >/dev/null 2>&1 || die "'blkid' (util-linux) is required to verify ext2/ext4 partition UUIDs"
	local uuid
	uuid=$(blkid -s UUID -o value "$img" 2>/dev/null || true)
	[[ -n "$uuid" ]] || die "Failed to read ext2/ext4 filesystem UUID from $img via blkid"
	printf '%s\n' "$uuid"
}

extract_boot_from_ext_img() {
	local part_img="$1"
	local out_boot="$2"
	command -v debugfs >/dev/null 2>&1 || die "'debugfs' (e2fsprogs) is required to extract boot.img from $part_img"
	rm -f "$out_boot"
	debugfs -R "dump boot.img $out_boot" "$part_img" >/dev/null 2>&1 || true
	[[ -s "$out_boot" ]] || return 1
}

inspect_disk_img_partitions() {
	# Outputs: "<p1_offset_bytes> <p1_size_bytes> <p2_ext_uuid>" and slices p1 into $2.
	local disk_img="$1"
	local out_p1="$2"
	python3 - "$disk_img" "$out_p1" <<'PY'
import struct, sys, uuid
from pathlib import Path

img_path = Path(sys.argv[1])
out_p1 = Path(sys.argv[2])
sz = img_path.stat().st_size

with img_path.open("rb") as fh:
    head = fh.read(4096)
    if len(head) < 512 or head[510:512] != b"\x55\xaa":
        sys.exit("missing MBR/protective-MBR signature (0x55aa)")

    parts = []
    e1 = head[446:462]
    ptype1 = e1[4]
    if ptype1 == 0xEE:
        # GPT header at LBA 1 (512B sectors)
        fh.seek(512)
        gpt_hdr = fh.read(92)
        if gpt_hdr[:8] != b"EFI PART":
            sys.exit("missing GPT header signature")
        part_lba, num_ents, ent_sz = struct.unpack_from("<QII", gpt_hdr, 72)
        fh.seek(part_lba * 512)
        for _ in range(min(num_ents, 16)):
            ent = fh.read(ent_sz)
            if len(ent) < 56:
                break
            if ent[:16] != b"\x00" * 16:
                first_lba, last_lba = struct.unpack_from("<QQ", ent, 32)
                if last_lba >= first_lba > 0:
                    parts.append((first_lba * 512, (last_lba - first_lba + 1) * 512))
    else:
        for i in range(4):
            ent = head[446 + i * 16 : 462 + i * 16]
            pt = ent[4]
            lba_start, lba_cnt = struct.unpack_from("<II", ent, 8)
            if pt != 0 and lba_start > 0 and lba_cnt > 0:
                parts.append((lba_start * 512, lba_cnt * 512))

    if len(parts) < 2:
        sys.exit(f"expected at least 2 partitions (/boot and /) in {img_path}, found {len(parts)}")

    p1_off, p1_sz = parts[0]
    p2_off, p2_sz = parts[1]
    if p1_sz < 8 * 1024 * 1024 or p1_off + p1_sz > sz or p2_off + p2_sz > sz:
        sys.exit("partition bounds out of range in disk image")

    # Read partition 2 ext4 superblock directly at p2_off + 1024
    fh.seek(p2_off + 1024)
    sb2 = fh.read(256)
    if len(sb2) < 120 or struct.unpack_from("<H", sb2, 56)[0] != 0xEF53:
        sys.exit("partition 2 does not contain a valid ext4 superblock")
    p2_uuid = str(uuid.UUID(bytes=sb2[104:120]))

    # Stream partition 1 (/boot) out to out_p1
    fh.seek(p1_off)
    rem = p1_sz
    with out_p1.open("wb") as out_fh:
        while rem > 0:
            chunk = fh.read(min(4 * 1024 * 1024, rem))
            if not chunk:
                sys.exit("unexpected EOF slicing partition 1")
            out_fh.write(chunk)
            rem -= len(chunk)

print(f"{p1_off} {p1_sz} {p2_uuid}")
PY
}

read_block_identity() {
	# Prints: "<real_dev>|<maj>:<min>|<diskseq>|<size_bytes>|<rm>|<tran>|<hw_serial>"
	local raw_dev="$1"
	local real_dev kname sys_dir majmin diskseq dsize rm tran hw_id
	[[ -b "$raw_dev" ]] || die "Not a block device: $raw_dev"
	real_dev=$(readlink -f "$raw_dev")
	[[ -b "$real_dev" ]] || die "Canonical path is not a block device: $real_dev"
	kname=$(basename "$real_dev")
	sys_dir="/sys/class/block/$kname"
	[[ -d "$sys_dir" ]] || die "Missing sysfs block entry $sys_dir"
	[[ ! -f "$sys_dir/partition" ]] || die "$real_dev is a partition (must be a whole removable disk)"

	majmin=$(cat "$sys_dir/dev" | tr -d '[:space:]')
	diskseq=$(cat "$sys_dir/diskseq" 2>/dev/null | tr -d '[:space:]' || echo "0")
	dsize=$(( $(cat "$sys_dir/size" | tr -d '[:space:]') * 512 ))
	rm=$(cat "$sys_dir/removable" | tr -d '[:space:]')
	tran=$(lsblk -ndo TRAN "$real_dev" 2>/dev/null | tr -d '[:space:]' || true)
	hw_id=""
	for attr in "$sys_dir/device/cid" "$sys_dir/device/serial"; do
		if [[ -r "$attr" ]]; then
			hw_id=$(tr -d '\r\n[:space:]' <"$attr")
			[[ -n "$hw_id" ]] && break
		fi
	done
	printf '%s|%s|%s|%s|%s|%s|%s\n' "$real_dev" "$majmin" "$diskseq" "$dsize" "$rm" "$tran" "$hw_id"
}

validate_removable_disk() {
	local raw_dev="$1"
	local min_bytes="$2"
	local ident real_dev majmin diskseq dsize rm tran hw_id
	ident=$(read_block_identity "$raw_dev")
	IFS='|' read -r real_dev majmin diskseq dsize rm tran hw_id <<<"$ident"

	local dtype
	dtype=$(lsblk -ndo TYPE "$real_dev" | tr -d '[:space:]') || die "lsblk TYPE failed on $real_dev"
	[[ "$dtype" == "disk" ]] || die "$real_dev has type '$dtype' (must be a whole removable 'disk')"

	# Strict RM=1 requirement (never allow non-removable internal eMMC RM=0 even if TRAN=mmc).
	if [[ "$rm" != "1" ]]; then
		if (( ALLOW_USB_DISK == 1 )) && [[ "$tran" == "usb" ]]; then
			info "Note: allowing USB reader disk $real_dev with RM=0 via --allow-usb-disk." >&2
		else
			die "Refusing to write to non-removable disk $real_dev (RM=$rm, TRAN=${tran:-unknown}); pass --allow-usb-disk only for USB microSD readers reporting RM=0"
		fi
	fi

	local sub_types mnt_raw mnts
	sub_types=$(lsblk -no TYPE "$real_dev") || die "lsblk children failed on $real_dev"
	if printf '%s\n' "$sub_types" | grep -Eq '^(lvm|crypt|raid|md)'; then
		die "Refusing to write to $real_dev: contains active LVM/crypt/RAID volume"
	fi
	mnt_raw=$(lsblk -no MOUNTPOINT "$real_dev") || die "lsblk MOUNTPOINT failed on $real_dev"
	mnts=$(printf '%s\n' "$mnt_raw" | sed '/^[[:space:]]*$/d')
	if [[ -n "$mnts" ]]; then
		die "Partitions on $real_dev are currently mounted or active ($mnts). Unmount them first."
	fi

	(( dsize >= min_bytes )) || die "$real_dev ($dsize B) is smaller than source image ($min_bytes B)"
	(( dsize <= 2199023255552 )) || die "$real_dev ($dsize B > 2 TiB) exceeds microSD capacity guard"

	printf '%s\n' "$ident"
}

write_image_bound_fd() {
	# Opens the target disk ONCE with O_WRONLY|O_EXCL, verifies fstat(fd) maj:min,
	# diskseq, size, removable flag, and CID/serial on that exact open descriptor,
	# then writes the image and fsyncs before closing.
	local target_dev="$1"
	local src_img="$2"
	local exp_majmin="$3"
	local exp_diskseq="$4"
	local exp_dsize="$5"
	local exp_rm="$6"
	local exp_hwid="$7"

	if (( DRY_RUN == 1 )); then
		printf '[dry-run] atomic O_EXCL write %q -> %q (maj:min=%s diskseq=%s size=%s)\n' \
			"$src_img" "$target_dev" "$exp_majmin" "$exp_diskseq" "$exp_dsize"
		return 0
	fi

	sudo python3 - "$target_dev" "$src_img" "$exp_majmin" "$exp_diskseq" "$exp_dsize" "$exp_rm" "$exp_hwid" <<'PY'
import os, stat, sys
from pathlib import Path

dev, src, exp_mm, exp_seq, exp_sz, exp_rm, exp_hw = sys.argv[1:8]
fd = os.open(dev, os.O_WRONLY | os.O_EXCL)
try:
    st = os.fstat(fd)
    if not stat.S_ISBLK(st.st_mode):
        sys.exit(f"flash-joan.sh: ERROR: opened descriptor for {dev} is not a block device")
    mm = f"{os.major(st.st_rdev)}:{os.minor(st.st_rdev)}"
    if mm != exp_mm:
        sys.exit(f"flash-joan.sh: ERROR: block major:minor changed ({exp_mm} -> {mm}); aborting")

    sys_dir = Path(f"/sys/dev/block/{mm}")
    if (sys_dir / "partition").exists():
        sys.exit(f"flash-joan.sh: ERROR: {dev} resolved to a partition instead of whole disk")
    cur_seq = (sys_dir / "diskseq").read_text().strip() if (sys_dir / "diskseq").exists() else "0"
    cur_sz = str(int((sys_dir / "size").read_text().strip()) * 512)
    cur_rm = (sys_dir / "removable").read_text().strip()
    cur_hw = ""
    for attr in ("cid", "serial"):
        p = sys_dir / "device" / attr
        if p.exists():
            cur_hw = "".join(p.read_text(errors="ignore").split())
            if cur_hw:
                break

    if cur_seq != exp_seq or cur_sz != exp_sz or cur_rm != exp_rm or cur_hw != exp_hw:
        sys.exit(
            f"flash-joan.sh: ERROR: media identity changed before O_EXCL lock "
            f"(seq {exp_seq}->{cur_seq}, size {exp_sz}->{cur_sz}, hw '{exp_hw}'->'{cur_hw}'); aborting"
        )

    total = os.path.getsize(src)
    written = 0
    with open(src, "rb") as src_fh:
        while True:
            buf = src_fh.read(4 * 1024 * 1024)
            if not buf:
                break
            view = memoryview(buf)
            off = 0
            while off < len(buf):
                n = os.write(fd, view[off:])
                if n <= 0:
                    sys.exit("flash-joan.sh: ERROR: short write to target block device")
                off += n
            written += len(buf)
            pct = (written * 100) // total if total else 100
            sys.stderr.write(f"\r[flash-joan] Writing {dev}: {written // (1024 * 1024)} / {total // (1024 * 1024)} MiB ({pct}%)")
            sys.stderr.flush()
    os.fsync(fd)
    sys.stderr.write("\n")
finally:
    os.close(fd)
PY
}

preflight_fastboot_target() {
	# Avoid sending explicit 'fastboot getvar' probe commands directly (LG V30 aboot
	# has historically wedged on standalone getvar probes); verify the connected
	# target positively through Linux sysfs USB descriptors instead.
	command -v fastboot >/dev/null 2>&1 || die "'fastboot' is not installed in PATH"
	if (( DRY_RUN == 1 )); then
		[[ -n "$FB_SERIAL" ]] || FB_SERIAL="dry-run-device"
		return 0
	fi

	local lines count
	lines=$(fastboot devices | awk 'NF >= 2 && $2 == "fastboot" { print $1 }')
	if [[ -n "$FB_SERIAL" ]]; then
		printf '%s\n' "$lines" | grep -Fxq "$FB_SERIAL" || \
			die "Requested fastboot serial '$FB_SERIAL' is not connected in fastboot mode"
	else
		count=$(printf '%s\n' "$lines" | sed '/^$/d' | wc -l)
		(( count > 0 )) || die "No device detected in fastboot mode (connect phone in bootloader mode or pass --serial)"
		(( count == 1 )) || die "Multiple fastboot devices connected; disambiguate with --serial <id>"
		FB_SERIAL=$(printf '%s\n' "$lines" | head -n 1)
	fi

	local usb_vid="" usb_mfg="" usb_prod="" d s
	for d in /sys/bus/usb/devices/*; do
		[[ -r "$d/serial" ]] || continue
		s=$(tr -d '\r\n' <"$d/serial" 2>/dev/null || true)
		if [[ "$s" == "$FB_SERIAL" ]]; then
			usb_vid=$(tr -d '\r\n[:space:]' <"$d/idVendor" 2>/dev/null || true)
			usb_mfg=$(tr -d '\r\n' <"$d/manufacturer" 2>/dev/null || true)
			usb_prod=$(tr -d '\r\n' <"$d/product" 2>/dev/null || true)
			break
		fi
	done

	[[ -n "$usb_vid" ]] || \
		die "Could not locate Linux USB sysfs descriptor for fastboot serial '$FB_SERIAL'; refusing unverified target"
	case "${usb_vid,,}" in
		18d1|1004) ;;
		*) die "Fastboot device $FB_SERIAL has unexpected USB vendor ID '$usb_vid' (expected 1004 LG or 18d1 Android)" ;;
	esac

	local ident_blob="${usb_prod,,} ${FB_SERIAL,,}"
	# Reject non-V30 LG models (e.g. G6/lucye, V20/elsa, G7/judyln) and generic unverified devices.
	if [[ "$ident_blob" =~ (g6|lucye|v20|elsa|g7|judy|v40|storm|g8|alphalm|v50|flashlm|nexus|pixel) ]]; then
		die "Fastboot device $FB_SERIAL ('$usb_mfg $usb_prod') is not an LG V30 (joan); aborting"
	fi
	if ! [[ "$ident_blob" =~ (joan|lg-v30|lgv30|h930|h931|h932|h933|us998|vs996|as998|ls998|l-01k|lgv35) ]]; then
		if [[ -n "$CONFIRM_JOAN_SERIAL" && "$CONFIRM_JOAN_SERIAL" == "$FB_SERIAL" ]]; then
			info "Operator explicitly confirmed LG V30 identity for generic USB descriptor serial '$FB_SERIAL'."
		else
			die "Fastboot device $FB_SERIAL (VID=$usb_vid, mfg='${usb_mfg:-?}', product='${usb_prod:-?}') does not expose an LG V30 (joan/H930/US998) model token in USB descriptors; verify physical device and pass --confirm-joan-serial $(printf '%q' "$FB_SERIAL") if its bootloader omits model strings"
		fi
	fi

	# Reject explicit cross-variant mismatch whenever USB descriptors/serial name a specific V30 model.
	case "$VARIANT" in
		h930|h930ds)
			[[ "$ident_blob" != *us998* && "$ident_blob" != *vs996* && "$ident_blob" != *h931* && "$ident_blob" != *h933* && "$ident_blob" != *as998* && "$ident_blob" != *ls998* && "$ident_blob" != *h932* ]] || \
				die "Fastboot USB identity ('$usb_mfg $usb_prod $FB_SERIAL') contradicts --variant $VARIANT"
			;;
		us998)
			[[ "$ident_blob" != *h930* && "$ident_blob" != *h932* ]] || \
				die "Fastboot USB identity ('$usb_mfg $usb_prod $FB_SERIAL') contradicts --variant $VARIANT"
			;;
	esac
	info "Bound to verified LG V30 fastboot device $FB_SERIAL (VID=$usb_vid${usb_mfg:+, mfg=$usb_mfg}${usb_prod:+, product=$usb_prod})."
}

check_part_image_ceiling() {
	local label="$1"
	local img="$2"
	local limit="$3"
	local sz
	sz=$(stat -Lc '%s' "$img")
	(( sz <= limit )) || die "$img ($sz B) exceeds LG V30 '$label' partition ceiling ($limit B)"
}

while (( $# > 0 )); do
	case "$1" in
		--mode) MODE="${2:-}"; shift 2 ;;
		--variant) VARIANT="${2:-}"; shift 2 ;;
		--sdcard|--device) SD_DEV="${2:-}"; shift 2 ;;
		--image) SD_IMG="${2:-}"; shift 2 ;;
		--boot-part-img) BOOT_PART_IMG="${2:-}"; shift 2 ;;
		--root-part-img) ROOT_PART_IMG="${2:-}"; shift 2 ;;
		--boot-img) BOOT_IMG="${2:-}"; shift 2 ;;
		--boot-backup) BOOT_BACKUP="${2:-}"; shift 2 ;;
		--serial) FB_SERIAL="${2:-}"; shift 2 ;;
		--confirm-joan-serial) CONFIRM_JOAN_SERIAL="${2:-}"; shift 2 ;;
		--flash-boot) FLASH_BOOT_NOW=1; shift ;;
		--allow-usb-disk) ALLOW_USB_DISK=1; shift ;;
		--dry-run) DRY_RUN=1; shift ;;
		--yes|-y) ASSUME_YES=1; shift ;;
		--help|-h) usage; exit 0 ;;
		*) die "Unknown option: $1 (try --help)" ;;
	esac
done

case "$VARIANT" in
	h930|h930ds|us998|h932) ;;
	*) die "Unsupported --variant '$VARIANT' (expected: h930, h930ds, us998, h932)" ;;
esac

STEM=$(variant_pkg_stem "$VARIANT")

case "$MODE" in
	sdcard)
		[[ -n "$SD_DEV" ]] || die "--mode sdcard requires --sdcard /dev/sdX (or --device /dev/sdX)"
		[[ -n "$BOOT_BACKUP" ]] || die "--mode sdcard requires --boot-backup ./boot-lineageos.img (<= 32,108,544 B Android boot backup so you can restore LineageOS anytime)"
		verify_android_boot_header "$BOOT_BACKUP" "LineageOS/stock boot backup" "$ABOOT_MAX_BYTES"

		if [[ -z "$SD_IMG" ]]; then
			pmb_dir=$(auto_discover_pmb_rootfs_dir || true)
			[[ -n "$pmb_dir" && -f "$pmb_dir/${STEM}.img" ]] || \
				die "Could not auto-locate ${STEM}.img via pmbootstrap; pass --image /path/to/${STEM}.img"
			SD_IMG="$pmb_dir/${STEM}.img"
		fi
		[[ -f "$SD_IMG" ]] || die "microSD image not found: $SD_IMG"

		img_sz=$(stat -Lc '%s' "$SD_IMG")
		(( img_sz >= 268435456 )) || die "$SD_IMG looks too small ($img_sz B); expected full 512B-sector microSD image."

		ensure_tmp_dir
		TMP_SD_BOOT_PART="$TMP_DIR/sd-p1.img"
		part_meta=$(inspect_disk_img_partitions "$SD_IMG" "$TMP_SD_BOOT_PART") || \
			die "Failed to parse /boot and / partitions inside $SD_IMG"
		read -r _p1_off _p1_sz sd_root_uuid <<<"$part_meta"
		sd_boot_uuid=$(require_ext_fs_uuid "$TMP_SD_BOOT_PART")

		if [[ -z "$BOOT_IMG" ]]; then
			if (( FLASH_BOOT_NOW == 1 || DRY_RUN == 1 )); then
				TMP_BOOT="$TMP_DIR/boot.img"
				extract_boot_from_ext_img "$TMP_SD_BOOT_PART" "$TMP_BOOT" || \
					die "Could not auto-extract boot.img from partition 1 of $SD_IMG; pass --boot-img /path/to/boot.img"
				BOOT_IMG="$TMP_BOOT"
			else
				OUT_SD_BOOT="./pmos-boot-${VARIANT}.img"
				assert_safe_new_output "$OUT_SD_BOOT"
				STAGE_BOOT="$TMP_DIR/stage-sd-boot.img"
				extract_boot_from_ext_img "$TMP_SD_BOOT_PART" "$STAGE_BOOT" || \
					die "Could not auto-extract boot.img from partition 1 of $SD_IMG; pass --boot-img /path/to/boot.img"
				mv -n "$STAGE_BOOT" "$OUT_SD_BOOT"
				[[ -s "$OUT_SD_BOOT" ]] || die "Refusing to overwrite existing $OUT_SD_BOOT"
				BOOT_IMG="$OUT_SD_BOOT"
			fi
			info "Auto-extracted kernel boot.img from partition 1 of $SD_IMG -> $BOOT_IMG."
		fi

		verify_android_boot_header "$BOOT_IMG" "target kernel boot.img" "$ABOOT_MAX_BYTES"
		verify_boot_dtb_matches_variant "$BOOT_IMG" "$VARIANT"
		cmdline=$(read_boot_img_cmdline "$BOOT_IMG")
		[[ "$cmdline" == *"pmos_boot_uuid=$sd_boot_uuid"* ]] || \
			die "UUID mismatch: $BOOT_IMG cmdline lacks pmos_boot_uuid=$sd_boot_uuid (from $SD_IMG p1)"
		[[ "$cmdline" == *"pmos_root_uuid=$sd_root_uuid"* ]] || \
			die "UUID mismatch: $BOOT_IMG cmdline lacks pmos_root_uuid=$sd_root_uuid (from $SD_IMG p2)"

		if (( FLASH_BOOT_NOW == 1 )); then
			[[ "$VARIANT" != "h932" ]] || die "T-Mobile LG-H932 disables fastboot flashing; flash boot.img to 'laf' via recovery."
			preflight_fastboot_target
		fi

		REAL_SD_DEV="$SD_DEV"
		DEV_MAJMIN="0:0"
		DEV_DISKSEQ="0"
		DEV_DSIZE="$img_sz"
		DEV_RM="1"
		DEV_HWID=""
		if [[ -b "$SD_DEV" ]] || (( DRY_RUN == 0 )); then
			ident=$(validate_removable_disk "$SD_DEV" "$img_sz")
			IFS='|' read -r REAL_SD_DEV DEV_MAJMIN DEV_DISKSEQ DEV_DSIZE DEV_RM _ DEV_HWID <<<"$ident"
		fi

		info "Mode            : microSD Dual-Boot (internal UFS system/vendor/cache/userdata untouched)"
		info "Target variant  : $VARIANT ($STEM)"
		info "microSD device  : $REAL_SD_DEV (maj:min=$DEV_MAJMIN diskseq=$DEV_DISKSEQ)"
		info "Source image    : $SD_IMG ($img_sz bytes, boot UUID $sd_boot_uuid, root UUID $sd_root_uuid)"
		info "Kernel boot.img : $BOOT_IMG"
		info "Verified backup : $BOOT_BACKUP"
		confirm_or_abort "Write $SD_IMG to removable disk $REAL_SD_DEV? ALL DATA ON $REAL_SD_DEV WILL BE OVERWRITTEN"

		write_image_bound_fd "$REAL_SD_DEV" "$SD_IMG" "$DEV_MAJMIN" "$DEV_DISKSEQ" "$DEV_DSIZE" "$DEV_RM" "$DEV_HWID"
		run_cmd sudo sync
		if command -v partprobe >/dev/null 2>&1; then
			run_cmd sudo partprobe "$REAL_SD_DEV" || true
		fi

		if (( FLASH_BOOT_NOW == 1 )); then
			confirm_or_abort "Flash $BOOT_IMG to 'boot' on $FB_SERIAL? (Restore LineageOS anytime: fastboot flash boot $(printf '%q' "$BOOT_BACKUP"))"
			run_cmd fastboot -s "$FB_SERIAL" flash boot "$BOOT_IMG"
			run_cmd fastboot -s "$FB_SERIAL" reboot
		else
			info "microSD write complete. Insert card into LG V30, then flash the verified kernel boot image (or re-run with --flash-boot):"
			if [[ "$VARIANT" == "h932" ]]; then
				info "  (LG-H932: flash $BOOT_IMG to 'laf' in TWRP after backing up laf/lafbak)"
			else
				info "  fastboot flash boot $(printf '%q' "$BOOT_IMG") && fastboot reboot"
				info "  (Restore internal LineageOS anytime: fastboot flash boot $(printf '%q' "$BOOT_BACKUP"))"
			fi
			if [[ "$VARIANT" == "h930ds" ]]; then
				info "After first boot, select H930DS DTB via: sudo joan-select-variant h930ds"
			fi
		fi
		;;

	ufs)
		if [[ -z "$BOOT_PART_IMG" || -z "$ROOT_PART_IMG" ]]; then
			pmb_dir=$(auto_discover_pmb_rootfs_dir || true)
			[[ -n "$pmb_dir" ]] || die "Pass --boot-part-img and --root-part-img (or run from an environment with pmbootstrap)"
			[[ -n "$BOOT_PART_IMG" ]] || BOOT_PART_IMG="$pmb_dir/${STEM}-boot.img"
			[[ -n "$ROOT_PART_IMG" ]] || ROOT_PART_IMG="$pmb_dir/${STEM}-root.img"
		fi
		[[ -f "$BOOT_PART_IMG" ]] || die "--boot-part-img not found: $BOOT_PART_IMG"
		[[ -f "$ROOT_PART_IMG" ]] || die "--root-part-img not found: $ROOT_PART_IMG"

		if [[ -n "$BOOT_BACKUP" ]]; then
			verify_android_boot_header "$BOOT_BACKUP" "LineageOS/stock boot backup" "$ABOOT_MAX_BYTES"
		fi

		boot_fs_uuid=$(require_ext_fs_uuid "$BOOT_PART_IMG")
		root_fs_uuid=$(require_ext_fs_uuid "$ROOT_PART_IMG")

		if [[ -z "$BOOT_IMG" ]]; then
			ensure_tmp_dir
			if [[ "$VARIANT" == "h932" ]] && (( DRY_RUN == 0 )); then
				OUT_H932_BOOT="./pmos-boot-lg-joan-h932.img"
				assert_safe_new_output "$OUT_H932_BOOT"
				STAGE_H932="$TMP_DIR/stage-h932-boot.img"
				extract_boot_from_ext_img "$BOOT_PART_IMG" "$STAGE_H932" || \
					die "Could not auto-extract boot.img from $BOOT_PART_IMG; pass --boot-img /path/to/boot.img"
				mv -n "$STAGE_H932" "$OUT_H932_BOOT"
				[[ -s "$OUT_H932_BOOT" ]] || die "Refusing to overwrite existing $OUT_H932_BOOT"
				BOOT_IMG="$OUT_H932_BOOT"
				info "Extracted kernel image to $BOOT_IMG for recovery flashing."
			else
				TMP_BOOT="$TMP_DIR/boot.img"
				extract_boot_from_ext_img "$BOOT_PART_IMG" "$TMP_BOOT" || \
					die "Could not auto-extract boot.img from $BOOT_PART_IMG; pass --boot-img /path/to/boot.img"
				BOOT_IMG="$TMP_BOOT"
				info "Extracted kernel boot.img directly from $BOOT_PART_IMG."
			fi
		fi
		verify_android_boot_header "$BOOT_IMG" "target kernel boot.img" "$ABOOT_MAX_BYTES"
		verify_boot_dtb_matches_variant "$BOOT_IMG" "$VARIANT"
		check_part_image_ceiling "cache" "$BOOT_PART_IMG" "$UFS_CACHE_MAX_BYTES"
		check_part_image_ceiling "userdata" "$ROOT_PART_IMG" "$UFS_USERDATA_MAX_BYTES"

		cmdline=$(read_boot_img_cmdline "$BOOT_IMG")
		[[ "$cmdline" == *"pmos_boot_uuid=$boot_fs_uuid"* ]] || \
			die "UUID mismatch: $BOOT_IMG cmdline lacks pmos_boot_uuid=$boot_fs_uuid"
		[[ "$cmdline" == *"pmos_root_uuid=$root_fs_uuid"* ]] || \
			die "UUID mismatch: $BOOT_IMG cmdline lacks pmos_root_uuid=$root_fs_uuid"

		info "Mode            : Full Internal UFS 2.1 Install (4096 B sectors, Treble-GPT compatible)"
		info "Target variant  : $VARIANT ($STEM)"
		info "pmOS /boot img  : $BOOT_PART_IMG (UUID $boot_fs_uuid) -> UFS 'cache'"
		info "pmOS / root img : $ROOT_PART_IMG (UUID $root_fs_uuid) -> UFS 'userdata'"
		info "Kernel boot.img : $BOOT_IMG -> UFS 'boot'"
		if [[ "$VARIANT" == "h932" ]]; then
			info "Note: T-Mobile LG-H932 disables fastboot flashing. Push these 3 verified files to /tmp in TWRP and write:"
			info "  adb push $(printf '%q' "$BOOT_PART_IMG") /tmp/pmos-boot.img && adb shell dd if=/tmp/pmos-boot.img of=/dev/block/by-name/cache bs=4M conv=fsync"
			info "  adb push $(printf '%q' "$ROOT_PART_IMG") /tmp/pmos-root.img && adb shell dd if=/tmp/pmos-root.img of=/dev/block/by-name/userdata bs=4M conv=fsync"
			info "  adb push $(printf '%q' "$BOOT_IMG") /tmp/boot.img && adb shell dd if=/tmp/boot.img of=/dev/block/by-name/laf bs=4M conv=fsync   # keep TWRP in 'boot'!"
			exit 0
		fi

		preflight_fastboot_target
		info "Pre-flight reminder: device must run Android 9 Pie XBL/TZ/Modem firmware (30b/30c/30q)."
		confirm_or_abort "Flash internal UFS 'cache', 'userdata', and 'boot' on $FB_SERIAL? THIS WIPES USERDATA"

		# Flash cache & userdata BEFORE switching 'boot' so a transfer failure leaves previous boot intact.
		run_cmd fastboot -s "$FB_SERIAL" flash cache "$BOOT_PART_IMG"
		run_cmd fastboot -s "$FB_SERIAL" flash userdata "$ROOT_PART_IMG"
		run_cmd fastboot -s "$FB_SERIAL" flash boot "$BOOT_IMG"
		run_cmd fastboot -s "$FB_SERIAL" reboot
		if [[ "$VARIANT" == "h930ds" ]]; then
			info "Once booted, select H930DS DTB via GUI ('Quad-DAC & Hardware') or: sudo joan-select-variant h930ds"
		fi
		;;

	*)
		usage >&2
		exit 1
		;;
esac
