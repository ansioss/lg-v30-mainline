# LG V30 (`lg-joan`) — Mainline Linux 7.3 & Hi-Res Quad-DAC OS

[![Status](https://img.shields.io/badge/Status-Development_Preview_(Source--Only)-F59E0B)](#project-status)
[![Kernel](https://img.shields.io/badge/Linux-7.3.0--r5_Mainline-FCC624?logo=linux&logoColor=black)](https://github.com/ansioss/linux-lg-joan)
[![SoC](https://img.shields.io/badge/SoC-Snapdragon_835_(MSM8998)-E11D48?logo=qualcomm&logoColor=white)](docs/h930-hi-res-dap-and-power-architecture.md)
[![Quad-DAC](https://img.shields.io/badge/Quad--DAC-ESS_SABRE_ES9218P_·_384_kHz_/_2.0_Vrms-10B981)](docs/h930-hi-res-dap-and-power-architecture.md#1-ess-sabre-es9218p-quad-dac-engine)
[![Storage](https://img.shields.io/badge/Storage-UFS_2.1_HS--Gear3_+_microSD-8B5CF6)](docs/h930-hi-res-dap-and-power-architecture.md#2-ufs-21-hs_gear3-rate-b--interconnect-bandwidth)
[![UI](https://img.shields.io/badge/UI-KDE_Plasma_Mobile_6.8_%7C_Phosh-1D99F3?logo=kde&logoColor=white)](https://github.com/ansioss/pmaports-lg-joan)
[![License](https://img.shields.io/badge/License-GPL--2.0_/_MIT-3B82F6)](#credits--provenance)

A fast, power-efficient, user-friendly **Mainline Linux 7.3** operating system (`Nura` / `postmarketOS` + `KDE Plasma Mobile 6.8` + `PipeWire`) for the **LG V30 (`joan`)** — engineered from silicon registers up to gesture physics as a modern Linux handheld and **ESS SABRE `ES9218P` Hi-Res DAP**.

<a id="project-status"></a>

> [!IMPORTANT]
> **Development Preview (Source-Only):** Built from source via `pmbootstrap` (no prebuilt release images yet). Hardware-verified daily on `LG-H930`; cellular voice-call audio, an occasional cellular boot RX stall, and the TEE fingerprint sensor remain work-in-progress.

---

## Why Mainline Linux 7.3 vs. Legacy Android (`Linux 4.4`)?

| Area | Legacy Android / Custom ROMs (`Linux 4.4`) | This Port (`Mainline Linux 7.3` + `Plasma Mobile 6.8`) |
|---|---|---|
| **Audio Pipeline** | `AudioFlinger` resamples apps to `48 kHz` unless bypassed per app | **System-wide native `PipeWire` clock switching (`44.1 – 384 kHz`, `24-bit`)** |
| **Quad-DAC Silicon** | Custom ROMs often lose `2.0 Vrms` `HiFi2`, `HPAHiQ`, or THD trims | **Full `45.1584 MHz (M/1)` XO, `< 1 ppm` DPLL stability, `HPAHiQ`, auto `2.0 Vrms HiFi2` & C2/C3 THD** |
| **Kernel & Drivers** | Frozen on EOL `Linux 4.4` vendor blobs (`/dev/kgsl-3d0`, `/dev/ion`) | **Upstream `Linux 7.3` DRM/KMS, Mesa Freedreno, `systemd`, desktop Linux apps** |
| **Browser & Media** | Requires patched APKs for ad-free background playback | **Full desktop Firefox extensions (`uBlock Origin`, `SponsorBlock`) + `194 fps` Venus decode** |
| **Battery Longevity** | Cycles cell at `4.40 V` / `3.3 A` fast-charge ceiling | **`80 %` wall-power bypass (`~0 mA` cell current), KDE Charge Limit slider & `2.6 A` cap** |

---

## Supported LG V30 Variants (Zero-Fork Multi-Model Architecture)

| Model | Region / Variant | `pmbootstrap` Device | DTB (`qcom/msm8998-lg-joan-*`) | Install & Boot Path |
|---|---|---|---|---|
| **`LG-H930` / `H930G` / `H930D`** | Europe / Global (`64` & `128 GB`) | `lg-joan` | `-h930` *(default)* | microSD Dual-Boot or UFS (`fastboot`) — **hardware-verified** |
| **`LG-H930DS`** | V30+ Dual-SIM (`128 GB`) | `lg-joan` | `-h930ds` *(Dual-SIM model ID)* | microSD Dual-Boot or UFS (`joan-select-variant h930ds`) |
| **`US998`** *(+ WTF-unlocked `H931`/`H933`/`VS996`/`LS998`/`AS998`)* | North America Unlocked / Crossflashed | `lg-joan-us998` | `-us998` *(default)* | microSD Dual-Boot or UFS (`fastboot`) |
| **`LG-H932`** | T-Mobile USA (distinct RSA keys) | `lg-joan-h932` | `-h932` *(default)* | Recovery zip / rooted `dd` (`firmware-lg-joan-h932`) |

---

## Engineering Highlights & Refinements

### 1. Audiophile ESS SABRE `ES9218P` Quad-DAC
- **Native `44.1 – 384 kHz` clock switching** — `PipeWire` switches single-stream sample rates natively in `24-bit` I2S (`64·fs` BCLK) across apps without fixed-rate resampling.
- **Full `45.1584 MHz (M/1)` crystal & `< 1 ppm` DPLL stability** — Tightened `DPLL Bandwidth = 2` cuts `44.1 kHz` `dpll_num` ASRC rate variation `64×` (`61.3 → 0.95 ppm`), paired with `HPAHiQ` Class-AB bias and uncolored ESS reference filtering.
- **Pre-FIR intersample headroom (`-2.75 dB`)** — Default `0.729` 32-bit IEEE float stream gain *before* the `ES9218P`'s `8×` oversampling filter prevents typical `0 dBFS` intersample harshness, keeping vocals and soundstage clean.
- **Automatic 3-tier impedance staging** — `< 60 Ω` IEMs → `HiFi1` (`-14 dB`), `60–799 Ω` studio cans → **true `2.0 Vrms` `HiFi2`** (`0 dB`), `≥ 800 Ω` → `AUX` (`-6 dB`) with per-channel C2/C3 THD cancellation.
- **Hardware volume, L/R balance & pop-free bypass** — Independent `0.5 dB` L/R silicon attenuation, ESS double-`RESETb` corner-sample wake, soft-mute filter fades, and `~0 mA` idle Low Power Bypass.
- **Jack micro-bounce, cold-boot & studio-TRS hardening** — Holds `2.0 Vrms` across `< 1.5 s` 3.5 mm contact chatter while moving, detects cold-booted headphones, and settles heavy studio TRS plugs.
- **Deadlock-free Hexagon ADSP & screen-off efficiency** — Fixes `Q6ASM` off-by-one pointer stalls and session leaks, uses a full-period DSP reserve + `2048`-frame deep buffer (`4–8×` fewer wakeups), and inhibits `s2idle` only while audio is actively playing.

### 2. Responsive Mobile UX (`KDE Plasma Mobile 6.8`)
- **Instant `< 0.3 s` OLED wake** — Skips redundant `~600 ms` `FTS3670` touch recalibration on resume, backed by touch + rear-power-key CPU/GPU boosting (`joan-touch-boostd`) and LPDDR4X library prewarming (`joan-app-preload`).
- **Native *Quad-DAC & Hardware* Kirigami 6 app** — Idle-paused control center with touch filter sheets and safety-gated Expert controls for live `Ω` / `kHz` / `DPLL` telemetry, 8 ESS filters, `1 Vrms / 2 Vrms` gain, charge limit, Qi status, lock mode, 5 GHz country code, and DTB variant selection.
- **Android-style edge gestures & `60 fps` physics** — 3-stage right-edge Back (*close keyboard → close menu → back*), left-edge Forward, preserved stationary multi-touch fingers, and a $C^1$-spring / momentum task switcher.
- **LockScreen media card, volume OSD & flexible unlock** — Cover-glow media card with animated wave scrubber (auto-paused at `0 %` GPU/CPU when screen blanks), LockScreen volume OSD pill, `4 %` volume steps, `30 s` lock timeout during playback, and instant swipe-only or lazy-PIN unlock (`joan-lock-mode {swipe|pin}`).
- **Mobile-tuned Firefox & `+1.2 GB` RAM headroom** — Top URL bar, touch Pull-to-Refresh, eager JS bytecode cache, `vm.swappiness=25` keeping `kwin_wayland` out of `zram`, bogus unattached USB toasts suppressed, optional SIM-less DAP profile (`joan-dap-profile`), and Waydroid subpackage support.

### 3. Silicon, Power, Display & Storage Fixes
- **24/7 desk-power bypass & battery care** — `80 %` `[inhibit-charge]` wall-power bypass (`~0 mA` battery current), native KDE Charge Limit slider (`50–100 %`), `2.6 A` thermal FCC ceiling, and fail-safe `500 mA` USB SDP clamping.
- **Event-driven `IDTP9223` Qi wireless charging** — Interrupt/charger-driven Qi receiver (`DCIN` wake) with **zero periodic idle I2C polling** so the shared `ES9218P` Quad-DAC bus stays quiet off-pad.
- **True `1.369 GHz` DSI PLL & USB-C DisplayPort** — Fixes a `2×` 10nm DSI0 PLL VCO overclock (`2.738 → 1.369 GHz`), adds `SW43402` QHD (`1440×2880`) & FHD (`1080×2160`) DSC modes, and supports runtime USB3 ↔ DisplayPort Alt-Mode switching.
- **Full-speed `UFS 2.1 HS-Gear3` (`4 KiB` sectors)** — MSM8998 QMP PHY `HS_GEAR3 Rate B` tables, scoped SMD-RPM interconnect voting, Samsung `PA_SAVECONFIGTIME` quirk, runtime auto-`HIBERN8`, weekly SCSI `UNMAP` (`fstrim`), and BFQ for microSD.
- **Event-driven runtime & `s2idle` power efficiency** — `uclamp_min_rt=0` (`~95 %` `300 MHz` CPU residency while streaming Hi-Res Quad-DAC audio), zero-polling `inotify`/`netlink` daemons, `806 MHz` screen-off Gold cap + `cgroup.freeze` background app freezer, `qcom-wdt`/`noirq` `vMPM`/`XO_A` `s2idle`, bounded `IPA v3.1`, `ath10k` WoWLAN + EAPOL rekey wake, and clean shutdown (`joan-qcom-shutdown`).
- **Zero-PII factory MACs & automatic 5 GHz Wi-Fi** — Reads factory IEEE Wi-Fi & Bluetooth MACs from the device's `FTM` partition (`joan-ftm-mac`), sets 5 GHz regulatory domain from timezone/config (`joan-regdomain`), extracts firmware on-device (`joan-extract-modem-fw`), and checks Pie baseband prerequisites (`joan-check-bootloader`).

---

## Hardware Support Overview (`Linux 7.3.0 #6-lg-joan`)

| Subsystem | Hardware | Status | Notes |
|---|---|---|---|
| **CPU, EAS & Thermal** | Kryo 280 (`Bins 0–3`, up to `2.46 / 2.59 GHz`) | Working | Per-bin OSM/CPRh DVFS (`2.46 GHz` Bin 2, `2.59 GHz` Bin 0), 53-OPP EAS, SPM AVS fix, TSENS + VADC/RRADC thermal |
| **Display, Touch & GPU** | `1440×2880` P-OLED, `FTS3670`, Adreno 540 | Working | `< 0.3 s` wake, `1.369 GHz` DSI PLL, QHD/FHD DSC, `257–710 MHz` + `VDD_MX` voting (`GLES 3.1`) |
| **USB-C & DisplayPort** | DWC3 USB3 + QMP DP PHY (`TLMM 100/80`) | Working / Testing | USB host/gadget + runtime USB3 ↔ DP Alt-Mode (`VDO 0x0c46`, external adapter test pending) |
| **Hi-Fi Quad-DAC** | ESS SABRE `ES9218P` (`45.1584 MHz` XO) | Working | `44.1–384 kHz` 24-bit, `Full M/1`, `< 1 ppm` DPLL stability, `-2.75 dB` pre-FIR headroom, auto `2.0 Vrms HiFi2` |
| **Audio Codec & Amp** | `WCD9340` SLIMbus + `TFA9872` SmartPA | Working | Async speaker start, earpiece, 3 mics, balanced MBHC IRQs/MICBIAS2 & studio-TRS Z-det |
| **Storage** | `UFS 2.1` (`4 KiB`) + microSD (`512 B`) | Working | `HS_GEAR3 Rate B`, SMD-RPM bandwidth voting, Samsung quirk, auto-`HIBERN8`, SCSI `UNMAP` |
| **Power, `s2idle` & Qi** | `PM8998` + `PMI8998` + `IDTP9223` Qi | Working / Testing | Deep `s2idle`, `1.8 A` DCP / `2.6 A` FCC, KDE charge limit + `80 %` bypass; DAC-safe Qi driver (pad load test pending) |
| **Wi-Fi, BT, NFC & FM** | `WCN3990` + `NXP PN547` + `DW7800` | Working / Partial | FTM Wi-Fi/BT MACs, auto 5 GHz regdomain, WoWLAN, haptics, NFC poll (`neard`), V4L2 FM RX (`/dev/radio0`, audio bench pending) |
| **Cameras, Video & LTE** | `IMX351` + `S5K3M3` + `HI553`, Venus, `X16` | Working / Partial | 3 cameras in `libcamera`/Megapixels + `VL53L0X` ToF + torch; `194 fps` 1080p Venus decode; `464XLAT` LTE |

---

## Quick Start & LineageOS Dual-Boot

Full instructions for LineageOS migration, UFS/microSD flashing, runtime CLI tools, and wireless OTA upgrades live in **[`docs/build-and-flash-guide.md`](docs/build-and-flash-guide.md)**.

```sh
# 1. Clone pmaports-lg-joan and register upstream pmaports (required for channels.cfg)
git clone -b joan/v7.3 https://github.com/ansioss/pmaports-lg-joan.git
git -C pmaports-lg-joan remote add upstream https://gitlab.nura.eco/nura/pmaports.git
git -C pmaports-lg-joan fetch --depth 1 upstream main

# 2. Initialize pmbootstrap (vendor: lg | codename: joan, joan-us998, or joan-h932 | ui: plasma-mobile)
pmbootstrap -p "$PWD/pmaports-lg-joan" init
pmbootstrap config aports "$PWD/pmaports-lg-joan"

# 3a. microSD Dual-Boot alongside LineageOS (leaves UFS system/vendor/cache/userdata untouched):
pmbootstrap install --no-split --sector-size 512
./tools/flash-joan.sh --mode sdcard --sdcard /dev/sdX --boot-backup ./boot-lineageos.img --flash-boot

# 3b. Or permanent internal UFS 2.1 install (4096-byte sectors, Treble-repartitioned GPT safe):
pmbootstrap install --split
./tools/flash-joan.sh --mode ufs --variant h930   # h930 | h930ds | us998 | h932
```

<details>
<summary><strong>On-Device CLI Cheatsheet (<code>Quad-DAC &amp; Hardware</code> GUI also included)</strong></summary>

```sh
joan-dap-ctl status --json                        # Live DAC (Ohm, kHz, DPLL), battery, USB & Qi JSON telemetry
sudo joan-dap-ctl set-dac --filter 5 --gain 0     # Switch ESS filter (0..7), gain (0=Auto,1=1V,2=2V), --dpll-bw 2
sudo joan-charge-limit limit 80                   # Set charge stop % (40..95), 'full' (100%), or 'bypass'
sudo joan-lock-mode swipe                         # Gesture-only LockScreen ('swipe') or lazy keypad ('pin')
sudo joan-dap-profile enable                      # Mask cellular daemons for lowest-power Wi-Fi Hi-Res DAP use
sudo joan-select-variant h930ds                   # Switch target DTB between h930, h930ds, us998, and h932
joan-check-bootloader                             # Inspect running DTB model, MPSS baseband string & GPT layout
```

</details>

---

## Repositories & Documentation

| Repository / Document | Purpose |
|---|---|
| [`ansioss/linux-lg-joan`](https://github.com/ansioss/linux-lg-joan) (`joan/v7.3`) | Mainline Linux `7.3.0` kernel (`msm8998-lg-joan` + `-h930`, `-h930ds`, `-h932`, `-us998` DTBs) |
| [`ansioss/pmaports-lg-joan`](https://github.com/ansioss/pmaports-lg-joan) (`joan/v7.3`) | Nura / `postmarketOS` packages (`linux-lg-joan`, `device-lg-joan*`, `alsa-ucm-conf-lg-joan`) |
| [`docs/h930-hi-res-dap-and-power-architecture.md`](docs/h930-hi-res-dap-and-power-architecture.md) | Register-level `ES9218P` clock/jitter/FIR proofs, `UFS HS-Gear3`, `s2idle`, Qi & power design |
| [`docs/build-and-flash-guide.md`](docs/build-and-flash-guide.md) | Build, LineageOS Dual-Boot, Treble-GPT UFS flashing, DAP CLI/GUI & wireless OTA guide |
| [`docs/joan-hardware-support-matrix.md`](docs/joan-hardware-support-matrix.md) | Component-by-component hardware verification matrix and open items |
| [`tools/ota-safety/README.md`](tools/ota-safety/README.md) & [`docs/README.md`](docs/README.md) | Wireless single-slot OTA rollback guard (`600 s` dead-man timer) & historical bring-up archive |

---

## Credits & Provenance

- **H930 / H930DS / Multi-Variant Engineering, `ES9218P` Hi-Fi Quad-DAC Engine, Low-Power Management & KDE Plasma Mobile `6.8` Integration:** **AnsiOSS** ([`ansioss`](https://github.com/ansioss)).
- **Foundational MSM8998 / LG V30 (`US998`) Mainline Bring-Up:** Lance and contributors ([`ShapeShifter499/lg-v30-port`](https://github.com/ShapeShifter499/lg-v30-port), [`linux-lg-v30-joan`](https://github.com/ShapeShifter499/linux-lg-v30-joan), [`pmaports-lge-joan`](https://github.com/ShapeShifter499/pmaports-lge-joan)), with hardware sequences referenced from LineageOS `android_kernel_lge_msm8998` (`GPL-2.0`), community `kernel86-64` MSM8998 work (`GPL-2.0`), and upstream Linux / Nura (`postmarketOS`).

No proprietary firmware binaries are tracked in the current trees. See [`LICENSE`](LICENSE), [`PROVENANCE.md`](PROVENANCE.md), and [`CONTRIBUTING.md`](CONTRIBUTING.md) for historical archive notes, authorship provenance, and SPDX licensing (`GPL-2.0-only` / `BSD-3-Clause` kernel & DTS, `MIT` / `GPL-2.0-or-later` Plasma Mobile & userspace helpers, `BSD-3-Clause` UCM).
