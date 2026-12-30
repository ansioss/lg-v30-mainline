# Build, Flash & Wireless OTA Guide (`lg-joan`)

This guide covers building Nura (`postmarketOS`) images and Mainline Linux `7.3.0+` kernels from source for the LG V30 (`lg-joan`: `H930`, `US998`, `H932`), installing onto internal UFS 2.1 or microSD, configuring the Hi-Res DAP power tools, and performing guarded wireless OTA kernel upgrades.

---

## 1. Variant & Package Selection

| `pmbootstrap` Device | Target Hardware | Default DTB | Firmware Package |
|---|---|---|---|
| `lg-joan` | `LG-H930` (EU), `US998`, `H932PR`, and other non-H932 models | `qcom/msm8998-lg-joan-h930` | `firmware-lg-joan-h930` |
| `lg-joan-h932` | Exact T-Mobile `LG-H932` only (distinct secure-boot signing keys) | `qcom/msm8998-lg-joan-h932` | `firmware-lg-joan-h932` |

> [!NOTE]
> `linux-lg-joan` (`>= 7.3.0-r4`) installs all four Device Trees under `/boot/dtbs/qcom/`: `msm8998-lg-joan.dtb`, `msm8998-lg-joan-h930.dtb` (`LG_joan_h930`), `msm8998-lg-joan-h932.dtb` (`LG_joan_h932`), and `msm8998-lg-joan-us998.dtb` (`LG_joan_us998`). `device-lg-joan` (`1-r43`) defaults `deviceinfo_dtb` to `qcom/msm8998-lg-joan-h930` and leaves `deviceinfo_flash_kernel_on_update` unset by default so microSD builds never overwrite internal UFS `boot` accidentally. Note that the default packaged `firmware-lg-joan` ships a generic `ath10k` `board.bin`, so `ath10k` uses the variant tag only when a multi-variant `board-2.bin` is provided in `/lib/firmware/updates/ath10k/WCN3990/hw1.0/`; `US998` users can select `deviceinfo_dtb="qcom/msm8998-lg-joan-us998"` in `/etc/deviceinfo` before running `boot-deploy`.

---

## 2. Building Images with `pmbootstrap`

### 2.1 Initialize `pmaports-lg-joan`

`pmbootstrap` requires the upstream `pmaports` remote to exist locally so it can read `channels.cfg`:

```sh
git clone -b joan/v7.3 https://github.com/ansioss/pmaports-lg-joan.git
cd pmaports-lg-joan
git remote add upstream https://gitlab.nura.eco/nura/pmaports.git
git fetch --depth 1 upstream main
cd ..

pmbootstrap -p "$PWD/pmaports-lg-joan" init
pmbootstrap config aports "$PWD/pmaports-lg-joan"
```

During `pmbootstrap init`, choose:
- **Vendor:** `lg`
- **Codename:** `joan` (for `H930` / `US998` / `H932PR`) or `joan-h932` (for exact T-Mobile `H932`)
- **User interface:** `plasma-mobile` (recommended, with `systemd` enabled) or `phosh` (`systemd`)

### 2.2 Internal UFS 2.1 Build (`4096 B` Logical Sectors)

The LG V30's internal UFS 2.1 flash uses `4096`-byte logical sectors (`deviceinfo_rootfs_image_sector_size="4096"`):

```sh
pmbootstrap install --split
```

This produces:
- `boot.img` inside the rootfs chroot (`<= 32,108,544 B` LG `aboot` download ceiling)
- `lg-joan-boot.img` (for `cache` / `/boot`; add `nofail,x-systemd.device-timeout=15s` to `/boot` in `/etc/fstab` for boot resilience)
- `lg-joan-root.img` (for `userdata` / `/`, auto-expands on first boot)

### 2.3 Non-Destructive microSD Build (`512 B` Logical Sectors)

microSD cards expose `512`-byte sectors, so `--sector-size 512` is mandatory when generating a combined card image:

```sh
pmbootstrap install --no-split --sector-size 512
# Output: <pmbootstrap-work>/chroot_native/home/pmos/rootfs/lg-joan.img
```

Write `lg-joan.img` to the microSD card (`dd of=/dev/sdX bs=4M conv=fsync`) and boot `boot.img` either tethered via `fastboot boot boot.img` (`H930` / `US998`) or from `laf` (after backing up `laf` and `lafbak`).

> [!WARNING]
> If building `--android-recovery-zip`, always run `pmbootstrap zap` first so the chroot does not carry stale disk-image `UUID=` entries into the recovery zip's `/etc/fstab` or kernel command line.

---

## 3. Out-of-Tree Kernel Development (`linux-lg-joan`)

Always compile out-of-tree (`O=`) starting from `config-lg-joan.aarch64` rather than `defconfig`:

```sh
git clone -b joan/v7.3 https://github.com/ansioss/linux-lg-joan.git
mkdir -p build-joan
cp pmaports-lg-joan/device/testing/linux-lg-joan/config-lg-joan.aarch64 build-joan/.config

make -C linux-lg-joan O="$PWD/build-joan" ARCH=arm64 \
     CROSS_COMPILE=aarch64-linux-gnu- \
     CC="ccache aarch64-linux-gnu-gcc" \
     -j"$(nproc)" Image.gz modules dtbs

# Static DTB MMIO-overlap sanity check:
./scripts/dtb-check-reg-overlaps.sh build-joan/arch/arm64/boot/dts/qcom/msm8998-lg-joan-h930.dtb
```

---

## 4. Wireless Single-Slot OTA Kernel Upgrades (`device-lg-joan`)

Because `lg-joan` (`H930` / `US998`) flashes a single `boot` partition (`PARTLABEL=boot`, `/dev/sde1`) without A/B slots, never `dd` a build-host `boot.img` directly onto a live installation (build-host images embed random `pmos_boot_uuid` / `pmos_root_uuid` values that will not match the live device's `/etc/fstab`).

Instead, install [`tools/ota-safety/`](../tools/ota-safety/README.md) once on the device and upgrade via `apk add`, which runs `boot-deploy` locally against the live `/etc/fstab` UUIDs:

```sh
# 0. On permanent internal-UFS installs, ensure /etc/deviceinfo opts into boot flashing:
grep -q '^deviceinfo_flash_kernel_on_update="true"' /etc/deviceinfo || \
    echo 'deviceinfo_flash_kernel_on_update="true"' | sudo tee -a /etc/deviceinfo

# 1. Back up the running confirmed boot.img + modules and upgrade synchronously:
sudo cp -f /boot/boot.img /var/lib/joan-ota/boot-good.img
sudo tar -czf /var/lib/joan-ota/modules-good.tar.gz -C / lib/modules/"$(uname -r)"
sudo systemd-run --wait --collect --unit=joan-apk-ota apk add --allow-untrusted \
    /tmp/joan-ota/linux-lg-joan-*.apk \
    /tmp/joan-ota/alsa-ucm-conf-lg-joan-*.apk \
    /tmp/joan-ota/device-lg-joan-*.apk

# 2. Verify Android boot header, size (<= 32,108,544 B), target DTB model, live UUIDs, and /dev/sde1 SHA-256:
sudo /usr/local/sbin/joan-ota-verify /boot/boot.img

# 3. Arm the 600 s dead-man rollback and trigger a clean detached reboot over Wi-Fi SSH:
sudo rm -f /var/lib/joan-ota/boots && sudo touch /var/lib/joan-ota/armed && sync
sudo systemd-run --unit=joan-do-reboot --on-active=1s systemctl reboot

# 4. After reconnecting over Wi-Fi SSH on the new kernel, disarm the rollback timer:
sudo rm -f /var/lib/joan-ota/armed /var/lib/joan-ota/boots /etc/modprobe.d/joan-ota-audio-hold.conf
```

---

## 5. Hi-Res DAP Runtime Controls (`device-lg-joan`)

- **Quad-DAC Gain Profile & Telemetry (ALSA Mixer):**
  - Default on session startup (`es9218p` driver defaults + `joan.conf` `BootSequence`, with `HiFi.conf` resetting `'Headphone Gain Profile'` to `'Auto'`): `'Auto'` (`< 60 Ω` → `HiFi1` `-14 dB` default, `60–799 Ω` → `HiFi2` `2.0 Vrms`, `>= 800 Ω` → `AUX` `-6 dB` default), `Full 45.1584 MHz (M/1)` clock gear, `Apodizing Fast Roll-Off 2`, and `-0.5 dB` master trim (`39`).
  - Manual override when needed (e.g. low-sensitivity planar IEMs; automatically resets to `'Auto'` on headphone unplug):
    `amixer -c 0 cset name='Headphone Gain Profile' 'High Impedance (2Vrms)'`
  - Live lock & rate readback:
    `amixer -c 0 cget name='DAC DPLL Lock'` and `amixer -c 0 cget name='DAC Measured Rate mHz'`
- **KDE Plasma Mobile Lockscreen Mode (`joan-lock-mode`):**
  - `sudo joan-lock-mode {swipe|pin|status}` toggles between gesture-only swipe unlock (`nopasswdlogin` PAM group, while keeping the user's `sudo`/SSH password intact) and full PIN/password authentication with lazy keypad loading.
- **Battery Charge Thresholds & 80 % Wall-Power Bypass (`pmi8998_fg` + `joan-charge-limit`):**
  - `qcom-battery` (`pmi8998_fg`) exposes writable `charge_control_start_threshold` and `charge_control_end_threshold` attributes integrating directly with KDE Plasma Mobile's System Settings Charge Limit slider; whenever the KDE slider sets an end threshold `< 100 %`, the kernel enforces it directly and `joan-charge-limit` yields to it (falling back to `/etc/joan-dap.conf`'s `CHARGE_STOP_PCT=80` / `CHARGE_START_PCT=75` when the kernel threshold is left at `100 %`).
- **Dedicated SIM-less DAP Service Profile (`joan-dap-profile`):**
  - `sudo joan-dap-profile enable|disable|status` masks or restores cellular userspace daemons (`ModemManager`, `81voltd`, `joan-imsd`, `clatd`, `joan-clat-retry`) and optional `venus_{core,dec,enc}` module autoloading while keeping Wi-Fi (`rmtfs` + `tqftpserv` must remain enabled for `WCN3990`) and Bluetooth active.
- **Hardware Reset & Vendor Partition Hygiene:**
  - Holding `Power + Volume Down` for `~10 s` triggers a PMIC hardware reset if a test kernel ever hangs early. Note that after an abnormal kernel panic recorded in `ramoops`/`pstore`, LG's `ABL` bootloader may append `maxcpus=5` on the very next boot until a clean reboot clears the crash latch. Before transferring or retiring a device, consider scrubbing legacy LG Android diagnostic partitions (`mpt`, `rct`, `pstore`) while never modifying `ftm` (factory Wi-Fi/BT MACs and calibration) or `modemst1`/`modemst2`/`fsg`.
