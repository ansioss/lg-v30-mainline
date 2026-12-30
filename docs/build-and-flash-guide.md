# Build, Flash & Wireless OTA Guide (`lg-joan`)

This guide covers building Nura (`postmarketOS`) images and Mainline Linux `7.3.0+` kernels from source for the LG V30 (`lg-joan`: `H930`, `US998`, `H932`), installing onto internal UFS 2.1 or microSD, configuring the Hi-Res DAP power tools, and performing guarded wireless OTA kernel upgrades.

---

## 1. Variant & Package Selection

| `pmbootstrap` Device | Target Hardware | Default DTB | Firmware Package |
|---|---|---|---|
| `lg-joan` | European/Global `LG-H930`, `H930DS` (V30+ Dual-SIM), `H930G`/`H930D` | `qcom/msm8998-lg-joan-h930` (`-h930ds` selectable) | `firmware-lg-joan-h930` |
| `lg-joan-us998` | North American `US998` and WTF-crossflashed `H931`/`H933`/`VS996`/`LS998`/`AS998` | `qcom/msm8998-lg-joan-us998` | `firmware-lg-joan-h930` |
| `lg-joan-h932` | Exact T-Mobile `LG-H932` only (distinct secure-boot signing keys) | `qcom/msm8998-lg-joan-h932` | `firmware-lg-joan-h932` |

> [!NOTE]
> `linux-lg-joan` (`>= 7.3.0-r5`) installs all five Device Trees under `/boot/dtbs/qcom/`: `msm8998-lg-joan.dtb`, `msm8998-lg-joan-h930.dtb` (`LG_joan_h930`), `msm8998-lg-joan-h930ds.dtb` (Dual-SIM model ID), `msm8998-lg-joan-h932.dtb` (`LG_joan_h932`), and `msm8998-lg-joan-us998.dtb` (`LG_joan_us998`). All three device packages share `device-lg-joan-common` (`1-r44`) and leave `deviceinfo_flash_kernel_on_update` unset by default so microSD builds never overwrite internal UFS `boot` accidentally. On a running device, `sudo joan-select-variant {h930|h930ds|us998|h932}` (or the **Quad-DAC & Hardware** app) switches `deviceinfo_dtb` in place.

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
- **Codename:** `joan` (`H930` / `H930DS`), `joan-us998` (`US998` / WTF-crossflashed models), or `joan-h932` (exact T-Mobile `H932`)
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

Write `lg-joan.img` to the microSD card and flash `boot.img` (note: on LG's `joan` `ABL` bootloader, `fastboot boot` reports `OKAY` as a no-op and boots the flashed `boot` partition, so back up your current `boot` image first!):

### 2.4 Coming from LineageOS (20–23): Zero-Risk microSD Dual-Boot & Treble-GPT UFS Helper (`tools/flash-joan.sh`)

Most LG V30 devices today arrive from LineageOS (`20`/`21`/`22`/`23`) with a **Treble-repartitioned GPT** (extra `vendor` partition shifting `/dev/sdaXX` numbers) or an older Oreo `US99820a` unlock baseband:

- **Partition-number independence:** Images mount `/boot` and `/` strictly by filesystem `UUID` / `LABEL` (`pmOS_boot`, `pmOS_root`), so Treble-repartitioned UFS layouts work out of the box without reverting to stock KDZ GPT.
- **Android 9 Pie baseband prerequisite:** Mainline `7.3` expects LG's Android 9 Pie firmware stack (`30b`/`30c`/`30q`/`31a` `xbl`, `tz`, `hyp`, `pmic`, `modem` with `adsp`, `cdsp`, `slpi_v2`, `venus`, `ipa_fws`). Run `joan-check-bootloader` once booted (or verify your Pie modem/TZ stack in TWRP before flashing). When packaged firmware is absent, `joan-extract-modem-fw.service` automatically populates `/lib/firmware/updates/qcom/msm8998/joan/` (plus top-level `wlanmdsp.mbn`, `ipa_fws.*`, and `qcom/a540_zap.*` symlinks) from the device's internal UFS `PARTLABEL=modem` (`modem_a`) partition on first boot.
- **Automated host helper (`tools/flash-joan.sh`):**
  ```sh
  # Option A — microSD Dual-Boot (leaves LineageOS system/vendor/cache/userdata untouched;
  #            verifies your LineageOS boot backup and flashes boot.img so you can switch back
  #            anytime via: fastboot flash boot ./boot-los.img):
  ./tools/flash-joan.sh --mode sdcard --sdcard /dev/sdX --boot-backup ./boot-los.img --flash-boot

  # Option B — Permanent internal UFS 2.1 install (verifies ANDROID! header <= 32,108,544 B and
  #            ext4 UUIDs, then flashes cache -> userdata -> boot by partition name, Treble-GPT safe):
  ./tools/flash-joan.sh --mode ufs --variant h930   # or h930ds / us998 / h932
  ```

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

# 1. Stage SHA-256-verified APKs in a root-owned 0700 directory (use device-lg-joan-1-r44.apk
#    on H930/H930DS or device-lg-joan-us998-1-r1.apk on US998), upgrade, verify, arm & reboot:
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

After reconnecting over Wi-Fi SSH on the newly booted kernel, disarm the rollback timer:

```sh
sudo rm -f /var/lib/joan-ota/armed /var/lib/joan-ota/boots /etc/modprobe.d/joan-ota-audio-hold.conf
```

---

## 5. Hi-Res DAP & Hardware Runtime Controls (`device-lg-joan-common` & `-plasma-mobile`)

- **Kirigami 6 GUI (`Quad-DAC & Hardware` / `joan-dap-settings`) & Backend CLI (`joan-dap-ctl`):**
  - On KDE Plasma Mobile, launch **Quad-DAC & Hardware** from the app drawer (timer-paused when inactive) to view live headphone impedance (`Ω`), sample rate (`kHz`), `DPLL Lock (BW 2)`, battery/USB/Qi telemetry, and configure all 8 ESS digital filters, `Auto / 1 Vrms / 2 Vrms` gain, `Full 45.1584 MHz (M/1)` clock gear, `HPAHiQ`, `80 / 85 / 90 / 100 %` charge presets or wall-power bypass (`40–100 %` via CLI), LockScreen swipe/PIN, `2 / 4 / 5 %` volume step, 5 GHz Wi-Fi country code, SIM-less DAP mode, and `H930 / H930DS / US998 / H932` DTB variant.
  - Persistent preferences live in `/etc/joan-dap.conf` and are restored on session startup by `joan-dap-restore.service` (`joan-dap-ctl status --json` / `sudo joan-dap-ctl set-dac ...`).
- **Quad-DAC Gain Profile, Low-Jitter DPLL & Pre-OSF Headroom:**
  - Default on startup: `'Auto'` (`< 60 Ω` → `HiFi1` `-14 dB`, `60–799 Ω` → **`HiFi2` `2.0 Vrms`**, `>= 800 Ω` → `AUX` `-6 dB`), `Full 45.1584 MHz (M/1)` clock gear, tight **`DAC DPLL Bandwidth = 2` (`Reg #12 = 0x2a`, `< 1 ppm` `dpll_num` rate variation at `44.1 kHz`)**, `Apodizing Fast Roll-Off 2`, and `-2.75 dB` (`0.729`) default 32-bit IEEE float stream headroom upstream of the `ES9218P`'s `8×` FIR stage.
  - Manual override when needed (forced `High Impedance (2Vrms)` resets to `'Auto'` on headphone unplug):
    `amixer -c 0 cset name='Headphone Gain Profile' 'High Impedance (2Vrms)'`
  - Live lock & rate readback:
    `amixer -c 0 cget name='DAC DPLL Lock'` and `amixer -c 0 cget name='DAC Measured Rate mHz'`
- **Automatic 5 GHz Wi-Fi Regulatory Domain (`joan-regdomain`):**
  - `joan-regdomain.service` sets the kernel 802.11 country code from `WIFI_REGDOM` in `/etc/joan-dap.conf` (or automatically from `/etc/localtime` when `WIFI_REGDOM=AUTO`, e.g. `Europe/Berlin` → `DE`), unlocking regional 5 GHz DFS/VHT80 channels without hardcoding a country.
- **KDE Plasma Mobile Lockscreen Mode (`joan-lock-mode`):**
  - `sudo joan-lock-mode {swipe|pin|status}` toggles between gesture-only swipe unlock (`nopasswdlogin` PAM group, while keeping the user's `sudo`/SSH password intact) and full PIN/password authentication with lazy keypad loading.
- **Battery Charge Thresholds & 80 % Wall-Power Bypass (`pmi8998_fg` + `joan-charge-limit`):**
  - `qcom-battery` (`pmi8998_fg`) exposes writable `charge_control_start_threshold` and `charge_control_end_threshold` attributes integrating directly with KDE Plasma Mobile's System Settings Charge Limit slider; whenever the KDE slider sets an end threshold `< 100 %`, the kernel enforces it directly and `joan-charge-limit` yields to it (falling back to `/etc/joan-dap.conf`'s `CHARGE_STOP_PCT=80` / `CHARGE_START_PCT=75` when the kernel threshold is left at `100 %`).
- **Dedicated SIM-less DAP Service Profile (`joan-dap-profile`):**
  - `sudo joan-dap-profile enable|disable|status` masks or restores cellular userspace daemons (`ModemManager`, `81voltd`, `joan-imsd`, `clatd`, `joan-clat-retry`) and optional `venus_{core,dec,enc}` module autoloading while keeping Wi-Fi (`rmtfs` + `tqftpserv` must remain enabled for `WCN3990`) and Bluetooth active.
- **Hardware Reset & Vendor Partition Hygiene:**
  - Holding `Power + Volume Down` for `~10 s` triggers a PMIC hardware reset if a test kernel ever hangs early. Note that after an abnormal kernel panic recorded in `ramoops`/`pstore`, LG's `ABL` bootloader may append `maxcpus=5` on the very next boot until a clean reboot clears the crash latch. Before transferring or retiring a device, consider scrubbing legacy LG Android diagnostic partitions (`mpt`, `rct`, `pstore`) while never modifying `ftm` (factory Wi-Fi/BT MACs and calibration) or `modemst1`/`modemst2`/`fsg`.
