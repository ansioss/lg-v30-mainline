# LG V30 (`lg-joan`) — Mainline Linux 7.3 & Hi-Res Quad-DAC DAP Port

[![Status](https://img.shields.io/badge/Status-Development_Preview_(Source--Only)-F59E0B)](#project-status)
[![Kernel](https://img.shields.io/badge/Linux-7.3.0--r4_Mainline-FCC624?logo=linux&logoColor=black)](https://github.com/ansioss/linux-lg-joan)
[![SoC](https://img.shields.io/badge/SoC-Snapdragon_835_(MSM8998)-E11D48?logo=qualcomm&logoColor=white)](docs/h930-hi-res-dap-and-power-architecture.md)
[![Quad-DAC](https://img.shields.io/badge/Quad--DAC-ESS_SABRE_ES9218P_·_384_kHz_/_2.0_Vrms-10B981)](docs/h930-hi-res-dap-and-power-architecture.md#1-ess-sabre-es9218p-quad-dac-engine)
[![Storage](https://img.shields.io/badge/Storage-UFS_2.1_HS--Gear3_+_microSD-8B5CF6)](docs/h930-hi-res-dap-and-power-architecture.md#2-ufs-21-hs_gear3-rate-b--interconnect-bandwidth)
[![UI](https://img.shields.io/badge/UI-KDE_Plasma_Mobile_6.8_%7C_Phosh_·_PipeWire-1D99F3?logo=kde&logoColor=white)](https://github.com/ansioss/pmaports-lg-joan)
[![License](https://img.shields.io/badge/License-GPL--2.0_/_MIT-3B82F6)](#credits--provenance)

**Goal:** Turn the LG V30 (`joan`) into a reliable, power-efficient, user-friendly Mainline Linux handheld and audiophile Hi-Res DAP — combining upstream kernel drivers and bit-exact `ES9218P` Quad-DAC playback with a responsive, modern mobile UI.

<a id="project-status"></a>

> [!IMPORTANT]
> **Project Status — Active Development Preview (Source-Only):**
> This port runs a **native Mainline Linux operating system** (`Nura` / `postmarketOS`, `KDE Plasma Mobile 6.8` or `Phosh`, `systemd`, `PipeWire`) and is currently published **as source code only** (`pmbootstrap` build — **no prebuilt end-user release images are published yet**). The Hi-Res Quad-DAC DAP pipeline, KDE Plasma Mobile `6.8` UX, internal UFS 2.1 `HS_GEAR3` storage, Wi-Fi/Bluetooth, display/GPU, `s2idle` power management, and battery charge-limit controls are hardware-verified on `LG-H930`; several smartphone subsystems (cellular voice call audio, occasional cellular boot-time RX stall, TEE fingerprint sensor) remain work-in-progress.

---

## Why Native Mainline Linux 7.3 + PipeWire vs. Legacy Android / Downstream 4.4?

| Dimension | Legacy Android / LineageOS (`Linux 4.4` HAL) | This Port (`Mainline Linux 7.3` + `Plasma Mobile 6.8` / `PipeWire`) |
|---|---|---|
| **Sample-Rate Integrity** | Android `AudioFlinger` resamples standard app audio to `48 kHz` unless bypassed by proprietary player drivers | **System-wide bit-exact `PipeWire` clock switching** (`44.1 / 48 / 88.2 / 96 / 176.4 / 192 / 352.8 / 384 kHz`) for every application |
| **I2S Word Width & Clocking** | Vendor HAL mixer chains prone to `16-bit` truncation or opaque policy routing | **Verified `24-bit` Q31-in-32-bit I2S (`Reg #01 = 0x80`, `64·fs` BCLK)** locked at **`Full M/1` (`45.1584 MHz`)** to the local audio crystal (`DAC DPLL Lock = 1`) |
| **Analog Output Stage & THD** | Custom ROM DAC ports frequently lose `HiFi2` `2.0 Vrms` handoff, `HPAHiQ` bias, or regional harmonic trims | **`HPAHiQ` (`Reg #48 = 0x4f`) Class-AB bias**, `Apodizing Fast Roll-Off 2` (`-0.5 dB` trim), automatic `HiFi1` (`< 60 Ω`) / **`TRUE HiFi2` `2.0 Vrms`** (`60–799 Ω`), and per-channel C2/C3 THD cancellation |
| **Mobile UI & Responsiveness** | Aging vendor blobs locked to downstream `Linux 4.4` (`/dev/kgsl-3d0`, `/dev/ion`, vendor QMI/audio HALs) | **`< 0.3 s` instant OLED wake** (`FTS3670` fast-wake + CPU/GPU touch boost), `60 fps` spring/momentum task switcher, Android-style edge gestures, LockScreen media card & volume OSD |
| **Battery & 24/7 Desk Power** | Continuous `4.40 V` trickle/top-off cycling at `3.3 A` fast-charge ceiling | **Cell-friendly `2.6 A` FCC cap**, writable `pmi8998_fg` **KDE Charge Limit thresholds** + `80 %` `[inhibit-charge]` wall-power bypass (`~0 mA` cell current) |

---

## Key Engineering Highlights

- **ESS SABRE ES9218P Quad-DAC (`45.1584 MHz` Local Audio Crystal, `24-bit` up to `384 kHz`):**
  - Clocked by a dedicated local **`45.1584 MHz` (`1024 × 44.1 kHz`)** crystal oscillator on `0-0048` (`PM8998 L19` `3.296 V` analog rail), running at **`Full 45.1584 MHz (M/1)`** clock gear (`Reg #29 = 0x00`), linear `Apodizing Fast Roll-Off 2` (`Reg #07 = 0xa0`, `Reg #44 = 0x00`; `0xa8` `bypass_osf` at `352.8 / 384 kHz`), `-0.5 dB` intersample-clipping master trim, soft-mute fades across live filter/tier transitions, and live `DAC DPLL Lock` / `DAC Measured Rate mHz` ALSA telemetry.
  - Impedance-driven `'Auto'` analog gain staging (`WCD9340` volatile MBHC ADC/FSM readback, cold-boot plug detection, `4 × 150 ms` studio-TRS settle retry, and `< 1.5 s` active 3.5 mm contact micro-bounce hold):
    - **`< 60 Ω` IEMs** (*KZ ZS10 PRO 2*, `48 Ω`) → `HiFi1` (`1.0 Vrms` rail, `-14 dB` default `AVC` → `~0.20 Vrms`, `NORMAL` C2/C3 THD bytes).
    - **`60–799 Ω` Studio Headphones** (*Beyerdynamic DT 770 PRO 80 Ω*, `75–79 Ω`) → **`TRUE HiFi2` (`2.0 Vrms`**, `0.0 dB` `AVC`, `ADVANCED` C2/C3 THD bytes).
    - **`>= 800 Ω` Aux Line-Out** → `HiFi1` (`-6.0 dB` default `AVC` → `~0.50 Vrms`, `AUX` C2/C3 THD bytes; protects `600 Ω` studio cans in `HiFi2`).
- **Fluid KDE Plasma Mobile 6.8 UX & Instant Screen Wake:**
  - `Input: stmfts` skips redundant per-wake `FTS3670` factory CX auto-tune and repeat identity reads (`~600 ms` saved inside `drm_panel_prepare()`), paired with `joan-touch-boostd` (touch + rear power/volume button CPU/GPU boost) and `joan-app-preload` (idle-I/O LPDDR4X library prewarming).
  - `device-lg-joan-plasma-mobile` delivers `4×` (`360×720`) logical OLED scaling, `60 fps` $C^1$-spring & horizontal-momentum app switcher, Android-style 3-stage right-edge Back (OSK → menu → back) & left-edge Forward gestures, Firefox top URL bar + touch Pull-to-Refresh + eager JS bytecode cache, Android-14 LockScreen media card (album art, blurred glow, squiggly scrubber) & LockScreen volume OSD pill, `4 %` volume steps, `30 s` screen lock even during active playback, and `joan-lock-mode {swipe|pin}`.
- **Internal UFS 2.1 (`HS_GEAR3 Rate B`), `s2idle` & Factory FTM MACs:**
  - MSM8998 QMP UFS PHY `HS_GEAR3 Rate B` SERDES tables, scoped `ufs-qcom` SMD-RPM `avg_bw` interconnect voting, Samsung `KLUCG4J1ED-B0C1` `PA_SAVECONFIGTIME` quirk, runtime auto-`HIBERN8`, and weekly SCSI `UNMAP` (`fstrim`).
  - Clean `s2idle` (`qcom-wdt`, `noirq` `vMPM`, active-only `XO_A`, `PM8998` DRMS, `IPA v3.1` GSI rollback), verified `500 mA` SDP input-current clamping, writable `pmi8998_fg` `charge_control_{start,end}_threshold`, and `joan-ftm-mac` restoring factory IEEE Wi-Fi & Bluetooth MACs from LG's `FTM` partition (`"BSP Forever"`).

---

## Repository Architecture

| Repository | Active Branch | Role |
|---|---|---|
| [`ansioss/lg-v30-mainline`](https://github.com/ansioss/lg-v30-mainline) | `master` | Architecture documentation, build/flash guide, hardware support matrix, single-slot wireless OTA safety harness ([`tools/ota-safety/`](tools/ota-safety/README.md)), and bring-up tools |
| [`ansioss/linux-lg-joan`](https://github.com/ansioss/linux-lg-joan) | `joan/v7.3` | Mainline Linux `7.3.0` kernel for `lg-joan` (`msm8998-lg-joan` + `-h930`, `-h932`, `-us998` variant DTBs) |
| [`ansioss/pmaports-lg-joan`](https://github.com/ansioss/pmaports-lg-joan) | `joan/v7.3` | Self-contained Nura (`postmarketOS`) `pmaports` tree (`linux-lg-joan 7.3.0-r4`, `alsa-ucm-conf-lg-joan 1.0-r21`, `device-lg-joan 1-r43`, `device-lg-joan-h932 1-r18`) |

---

## Hardware Support Overview (`Linux 7.3.0 #5-lg-joan`)

Full per-component measurements and open items are tracked in [`docs/joan-hardware-support-matrix.md`](docs/joan-hardware-support-matrix.md) and [`docs/h930-hi-res-dap-and-power-architecture.md`](docs/h930-hi-res-dap-and-power-architecture.md).

| Subsystem | Hardware | Status | Notes |
|---|---|---|---|
| **SoC / CPU / EAS** | Kryo 280 (`4× 1.90 GHz` + `4× 2.36/2.46 GHz`) | Working | OSM + CPRh per-speed-bin DVFS, Energy-Aware Scheduling (53 OPPs), TSENS + skin thermal |
| **Display, Touch & GPU** | `1440×2880` P-OLED (`SW43402` DSC), `FTS3670`, Adreno 540 | Working | `< 0.3 s` fast wake (`stmfts`), `257–710 MHz` devfreq + `VDD_MX` OPP voting (`GLES 3.1`), `4×` Plasma Mobile scaling |
| **Hi-Fi Quad-DAC** | ESS SABRE `ES9218P` + `45.1584 MHz` XO | Working | `44.1–384 kHz` 24-bit I2S (`Full M/1`), auto `HiFi1` (`< 60 Ω`) / **`HiFi2` `2.0 Vrms`** (`60–799 Ω`) / `AUX` (`>= 800 Ω`), DPLL lock/rate controls |
| **Audio Codec & Amp** | Qualcomm `WCD9340` + NXP `TFA9872` | Working | Tertiary MI2S speaker (`TFA9872`, async `SWS` start), `WCD9340` SLIMbus earpiece/mics; balanced MBHC IRQs/MICBIAS2 & studio-TRS Z-det (`joan-adsp-watchdog` guards rare QRTR race) |
| **Internal Storage** | UFS 2.1 (`4 KiB` sectors) & microSD (`512 B`) | Working | `HS_GEAR3 Rate B` QMP PHY + scoped `avg_bw` ICC vote + Samsung `PA_SAVECONFIGTIME` quirk + runtime `HIBERN8` + SCSI `UNMAP` |
| **Power & `s2idle`** | `PM8998` + `PMI8998` | Working | Clean `s2idle` (`qcom-wdt`, `vMPM`, `XO_A`, `IPA v3.1`), verified BC1.2 `1.8 A` `DCP` / `2.6 A` FCC, native KDE charge thresholds + `80 %` bypass |
| **Connectivity** | `WCN3990` Wi-Fi/BT/FM, `X16` LTE, `PN547` NFC | Working / Partial | Wi-Fi (`LG_joan_*` DT tags, factory `FTM` Wi-Fi/BT MACs, WoWLAN); BT; NFC (`neard`); LTE data (`464XLAT`, occasional boot RX stall); V4L2 FM RX (`/dev/radio0`) |
| **Cameras & Video** | `IMX351` + `S5K3M3` + `HI553`, Venus | Working / Partial | `libcamera` / Megapixels raw streaming + DNG/EGL patches; Venus hardware H.264/VP9 decode (`194 fps` @ 1080p) |

---

## Quick Start: Build from Source

Complete instructions for UFS (`4096 B` sector) vs. microSD (`512 B` sector) images, out-of-tree kernel compilation, variant DTBs, and wireless single-slot OTA updates live in **[`docs/build-and-flash-guide.md`](docs/build-and-flash-guide.md)**.

```sh
# 1. Clone the pmaports fork and register upstream pmaports for channels.cfg
git clone -b joan/v7.3 https://github.com/ansioss/pmaports-lg-joan.git
cd pmaports-lg-joan
git remote add upstream https://gitlab.nura.eco/nura/pmaports.git
git fetch --depth 1 upstream main
cd ..

# 2. Configure pmbootstrap (vendor: lg, codename: joan or joan-h932, ui: plasma-mobile)
pmbootstrap -p "$PWD/pmaports-lg-joan" init
pmbootstrap config aports "$PWD/pmaports-lg-joan"

# 3a. Build internal UFS split images (4096-byte sectors)
pmbootstrap install --split

# 3b. Or build a non-destructive microSD image (512-byte sectors)
pmbootstrap install --no-split --sector-size 512
```

---

## Documentation & Tooling

- **[`docs/h930-hi-res-dap-and-power-architecture.md`](docs/h930-hi-res-dap-and-power-architecture.md)** — Register-level reference on the `ES9218P` `45.1584 MHz` clock proof, impedance/gain/THD tables, `WCD9340` MBHC fixes, `FTS3670` fast screen wake, UFS `HS_GEAR3` + interconnect voting, `s2idle` wakeup hierarchy, and battery charge-inhibit controls.
- **[`docs/build-and-flash-guide.md`](docs/build-and-flash-guide.md)** — End-to-end `pmbootstrap` build, UFS/microSD flashing, out-of-tree kernel workflow, `joan-lock-mode` / `joan-dap-profile` / `joan-charge-limit` usage, hardware recovery, and wireless OTA procedures.
- **[`tools/ota-safety/README.md`](tools/ota-safety/README.md)** — Single-slot wireless OTA safety harness (`10-joan-preflight`, `joan-ota-verify`, `joan-ota-bootcount`, `joan-ota-deadman`).
- **[`docs/joan-hardware-support-matrix.md`](docs/joan-hardware-support-matrix.md)** — Detailed hardware block status matrix.
- **[`docs/README.md`](docs/README.md)** & **[`docs/status-history.md`](docs/status-history.md)** — Index of historical bring-up notes, test packets, and SoC/display/camera investigation records.

<details>
<summary><strong>Repository Layout</strong></summary>

| Path | Purpose |
|---|---|
| `docs/` | Architecture specifications, build/flash guide, hardware matrix, and historical bring-up archive |
| `tools/ota-safety/` | `boot-deploy` preflight hook, Android boot image/UUID verifier, bootloop guard, and 600 s dead-man rollback |
| `scripts/` | `boot.img` pack/unpack helpers (`scripts/lib/bootimg.sh`), DTB overlap checker (`scripts/dtb-check-reg-overlaps.sh`), repo health check (`scripts/check.sh`), and tethered RAM-boot utilities |
| `initramfs/` | Minimal BusyBox USB-gadget bring-up initramfs (`172.16.42.1`) and static `wdkill` helper |
| `tools/` | Low-level `aarch64` DRM/register probes (`msmprobe`, `msmsubmit`), memory-map verifiers (`tools/memmap`), and bench scripts |

</details>

---

## Credits & Provenance

This port builds on the foundational MSM8998 / LG V30 (`US998`) mainline bring-up by Lance and contributors in [`ShapeShifter499/lg-v30-port`](https://github.com/ShapeShifter499/lg-v30-port), [`ShapeShifter499/linux-lg-v30-joan`](https://github.com/ShapeShifter499/linux-lg-v30-joan), and [`ShapeShifter499/pmaports-lge-joan`](https://github.com/ShapeShifter499/pmaports-lge-joan), alongside hardware references from LineageOS `joan` (`android_kernel_lge_msm8998`, `GPL-2.0`) and upstream Linux / Nura (`postmarketOS`).

No proprietary firmware binaries are stored in this repository; see [`PROVENANCE.md`](PROVENANCE.md) and [`CONTRIBUTING.md`](CONTRIBUTING.md) for detailed authorship provenance, licensing (`GPL-2.0-only` kernel/DTS derivations, `GPL-2.0-or-later` KDE Plasma Mobile QML components, `MIT` / `BSD-3-Clause` packaging & scripts), and contribution guidelines.
