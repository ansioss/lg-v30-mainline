# Single-Slot Wireless OTA Safety Harness (`tools/ota-safety/`)

On internal-UFS `device-lg-joan` installations (`LG-H930` / `US998`, with
`deviceinfo_flash_kernel_on_update="true"` set in `/etc/deviceinfo`), the phone
has only a single `boot` slot without A/B redundancy, and aging USB-C connectors
make cable-free Wi-Fi upgrades desirable. These helpers add fail-closed
preflight verification and automatic userspace rollback for wireless `apk`
kernel upgrades.

> [!IMPORTANT]
> **Supported Variant Scope:** This harness targets internal UFS installations
> of **`device-lg-joan`** (`H930`, `H930DS`) and **`device-lg-joan-us998`**
> (`US998`, WTF-unlocked North American variants). It positively verifies that
> both `/` and `PARTLABEL=boot` reside on MSM8998 internal UFS (`*.ufshc`),
> refuses to overwrite `boot` when `/` is mounted from a microSD card
> (`/dev/mmcblk*`) or unknown mapper, and does not run on **`device-lg-joan-h932`**
> (`laf` boot layout).

## Components

1. **`10-joan-preflight`** (`/etc/boot-deploy/hooks/10-joan-preflight`):
   Aborts `boot-deploy` before creating or flashing `boot.img` unless `/` and
   `PARTLABEL=boot` are backed by internal UFS (`*.ufshc`), `/boot` is mounted,
   `/etc/fstab` carries explicit `UUID=` entries for `/` and `/boot`,
   `/var/lib/joan-ota/boot-good.img` exists with valid `ANDROID!` magic, and
   battery state of charge is `>= 30 %`.
2. **`joan-ota-verify`** (`/usr/local/sbin/joan-ota-verify`):
   Verifies after `apk add` completes (failing closed if `apk` is still running)
   and before rebooting that `/boot/boot.img` fits LG `aboot`'s `32,108,544 B`
   ceiling, embeds the configured target `deviceinfo_dtb` model string inside
   the kernel+DTB payload slice and live `pmos_boot_uuid`/`pmos_root_uuid`, and
   matches `PARTLABEL=boot` byte-for-byte via `sha256sum`.
3. **`joan-ota-bootcount` + `joan-ota-deadman` (+ optional `joan-ota-audio-try`)**:
   While `/var/lib/joan-ota/armed` exists, `joan-ota-bootcount` blacklists the
   three audio modules (`snd_soc_es9218p`, `snd_soc_sdm845`, `snd_soc_wcd934x`)
   before `udev` if a **second** unconfirmed boot occurs, and `joan-ota-deadman`
   restores `boot-good.img` back to `PARTLABEL=boot` (re-checking `armed`
   immediately before `dd` and cleaning up any temporary audio hold) if SSH
   confirmation does not remove `armed` within `600 s`.

## One-Time Installation on an Internal-UFS Device

```sh
# Ensure /etc/deviceinfo enables automatic boot-partition flashing on internal UFS:
grep -q '^deviceinfo_flash_kernel_on_update="true"' /etc/deviceinfo || \
    echo 'deviceinfo_flash_kernel_on_update="true"' | sudo tee -a /etc/deviceinfo

sudo install -Dm755 10-joan-preflight /etc/boot-deploy/hooks/10-joan-preflight
sudo install -Dm755 -t /usr/local/sbin \
    joan-ota-verify joan-ota-deadman joan-ota-bootcount joan-ota-audio-try
sudo install -Dm644 -t /etc/systemd/system \
    joan-ota-deadman.service joan-ota-bootcount.service joan-ota-audio-try.service
sudo mkdir -p /var/lib/joan-ota
sudo systemctl daemon-reload
sudo systemctl enable joan-ota-deadman.service joan-ota-bootcount.service joan-ota-audio-try.service
```

## Wireless Upgrade Workflow

```sh
# 1. Stage SHA-256-verified single-revision APKs in a root-owned 0700 directory,
#    snapshot confirmed boot.img + modules, upgrade, verify, arm & reboot atomically:
(
  set -eu
  DEV_PKG=device-lg-joan-1-r44.apk   # or device-lg-joan-us998-1-r1.apk on US998
  sudo install -d -m 0700 -o root -g root /var/cache/joan-ota
  sudo sh -c 'cd /var/cache/joan-ota && sha256sum -c SHA256SUMS'
  sudo cp -f /boot/boot.img /var/lib/joan-ota/boot-good.img
  sudo tar -czf /var/lib/joan-ota/modules-good.tar.gz -C / lib/modules/"$(uname -r)"
  sudo systemd-run --wait --collect --unit=joan-apk-ota apk add --allow-untrusted \
      /var/cache/joan-ota/linux-lg-joan-7.3.0-r5.apk \
      /var/cache/joan-ota/alsa-ucm-conf-lg-joan-1.0-r22.apk \
      /var/cache/joan-ota/device-lg-joan-common-1-r44.apk \
      "/var/cache/joan-ota/$DEV_PKG" \
      /var/cache/joan-ota/device-lg-joan-plasma-mobile-1-r44.apk
  sudo /usr/local/sbin/joan-ota-verify /boot/boot.img
  sudo rm -f /var/lib/joan-ota/boots
  sudo touch /var/lib/joan-ota/armed
  sudo test -e /var/lib/joan-ota/armed
  sync
  sudo systemd-run --unit=joan-do-reboot --on-active=1s systemctl reboot
)
```

After reconnecting over Wi-Fi SSH on the newly booted kernel, disarm rollback:

```sh
sudo rm -f /var/lib/joan-ota/armed /var/lib/joan-ota/boots \
           /etc/modprobe.d/joan-ota-audio-hold.conf
```

## Limitations

- `joan-ota-deadman` runs in userspace (`multi-user.target`): if a kernel change
  panics early before `systemd` reaches userspace, hold `Power + Volume Down`
  for `~10 s` to force a PMIC hardware reset or recover via `fastboot` / recovery.
- Because `linux-lg-joan` `7.3.0-r*` revisions share `/lib/modules/7.3.0/`,
  saving `/var/lib/joan-ota/modules-good.tar.gz` alongside `boot-good.img`
  allows restoring matching kernel modules if `boot-good.img` rolls back across
  an ABI change.
