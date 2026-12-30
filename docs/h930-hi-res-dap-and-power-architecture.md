# LG V30 (`lg-joan` / `H930`) Mainline 7.3 Hi-Res Quad-DAC DAP & Power Architecture

This document specifies the hardware-verified architecture, silicon register proofs, and Mainline Linux `7.3.0` + Nura (`postmarketOS`) userspace integration powering the **LG V30 (`LG-H930`, `MSM8998`)** as a lossless `384 kHz` Hi-Res Digital Audio Player (DAP) with full `HS_GEAR3` UFS 2.1 throughput, deep `s2idle` system sleep, and automated battery-longevity management.

---

## 1. ESS SABRE ES9218P Quad-DAC Engine

### 1.1 Dedicated `45.1584 MHz` Local Audio Crystal & Clock Gearing

On `lg-joan` (`arch/arm64/boot/dts/qcom/msm8998-lg-joan.dts`), the ESS SABRE `ES9218P` sits at `0-0048` (`&blsp1_i2c1`, `i2c@c175000`, BLSP1 QUP1) with `power-gpios` on `PM8998 GPIO 10`, `reset-gpios` (`RESETb`) on `PMI8998 GPIO 2`, `hph-sw` on `PM8998 GPIO 12`, and its analog stage supplied by `PM8998 L19` (`3296–3300 mV` DT window, `3.296 V` on the `8 mV` SMD regulator grid, `regulator-always-on`).

Crucially, the `ES9218P` is clocked by a dedicated local **`45.1584 MHz` (`1024 × 44.1 kHz`)** crystal oscillator rather than a Qualcomm SoC MCLK divider. Live silicon proof from `ES9218P` `DPLL_NUMBER` (`Regs #66..#69`, little-endian 32-bit ratio `DPLL_NUM = (fs * 2^32) / f_SYSCLK`) read back on `LG-H930` during `48 kHz` playback (`0x0116A433 = 18,261,043`):

```text
f_SYSCLK = (48000 Hz * 2^32) / 18261043 = 11.289521 MHz = 45.1584 MHz / 4 (-7.0 ppm vs nominal 11.2896 MHz)
```

In `sound/soc/codecs/es9218p.c`, clock gearing and oversampling filter bandwidth are controlled via **`Reg #29` (`0x1d`, `ES9218P_AUTO_CLK_GEAR`)** and **`Reg #07` (`ES9218P_FILTER_BAND_SYSTEM_MUTE`)**:

| Sample Rate (`fs`) | Driver Writes `Reg #29` (default `Full M/1`) | `Reg #07` (default filter `5`: Apodizing Fast Roll-Off 2) | Notes & `Reg #64` (`0x40`) Lock Readback |
|---|---|---|---|
| `44.1 – 192 kHz` | `0x00` (`Full 45.1584 MHz M/1`, or `0x06` in `'Auto'`) | `0xa0` (`5 << 5`, `OSF` active, `Reg #44 = 0x00`, unmuted) | Full `45.1584 MHz` master clock, **`Reg #12 = 0x2a` (`DPLL BW = 2`, `< 1 ppm` `dpll_num` rate span)**, `-2.75 dB` pre-OSF 32-bit float default stream headroom; `DAC DPLL Lock = 1` & `DAC Measured Rate mHz` exposed in ALSA |
| `352.8 / 384 kHz` | `0x00` (auto-gear off → full `M/1` `45.1584 MHz`) | `0xa8` (`0xa0 \| BIT(3)` `bypass_osf`) | `OSF` bypass (`BIT(3)`) requires only `CLK > 24 × fs`; `Reg #64 (0x40) = 0xd1` (`DPLL_LOCKED`) |

*(Full `45.1584 MHz (M/1)` (`Reg #29 = 0x00`) is the default; users can optionally switch between `'Full 45.1584 MHz (M/1)'` and `'Auto (M/1..M/4)'` via the `'DAC Clock Gear'` ALSA control.)*

Across `Q6ASM` / `LPASS` (`sound/soc/qcom/qdsp6/q6asm-dai.c`, `q6dsp-lpass-ports.c`) and the machine driver (`sound/soc/qcom/sdm845.c`), `QUATERNARY_MI2S_RX` supports `8–384 kHz` (`24.576 MHz` BCLK at `384 kHz`, two `32-bit` slots) using ALSA `S32_LE` for `Q6ASM`'s `24-bit Q31`-in-`32-bit` PCM framing (24 valid MSB audio bits). Evaluating the front-end format mask width prior to clearing the back-end mask ensures `ES9218P Reg #01 = 0x80` (32-bit I2S word length) rather than 16-bit truncation (`0x00`).

### 1.2 Impedance-Driven Output Tiers (`HiFi1` `1.0 Vrms` / `HiFi2` `2.0 Vrms` / `AUX`)

The LG V30 analog jack path pairs `WCD9340` Multi-Button Headset Control (`MBHC`) impedance measurement with the `ES9218P` internal analog bypass switch and dual-mode charge-pump headphone amplifier:

1. **Idle / Unplugged (`Low Power Bypass`):** With no active Hi-Fi stream, `ES9218P` holds `RESETb` asserted (`regmap` cache-only) and routes the jack switch to `WCD9340` so plug insertion and headset button IRQs remain active at near-zero quiescent draw (a manual `'Low-Fi'` codec mode with `Reg #32 = 0x00` when idle is also exposed for diagnostics).
2. **Insertion & Impedance Measurement (`drivers/mfd/wcd934x.c`, `sound/soc/codecs/wcd-mbhc-v2.c`):**
   - `WCD934X_MBHC_NEW_FSM_STATUS` (`0x0725`) and `WCD934X_MBHC_NEW_ADC_RESULT` (`0x0726`) are marked volatile in `wcd934x_is_volatile_register()` so `regmap` never caches stale impedance ADC taps.
   - `WCD_MBHC_L_DET_EN` is armed **last** during `wcd_mbhc_start()`, allowing headphones already plugged in before cold boot or sound-card rebind to fire a clean `96 ms` hardware-debounced insertion interrupt.
   - Heavy 3-pole studio TRS plugs (e.g. *Beyerdynamic DT 770 PRO*) can briefly short tip/ring against the sleeve (`<= 2 Ω`) or float (`>= 100 kΩ`) while sliding into the jack; `wcd_mbhc_compute_impedance()` performs up to `4 × 150 ms` settle retries on invalid measurements (aborting immediately via `plug_edge` if unplugged) with zero added latency for normal plugs.
3. **Automatic & Manual Gain Tier Selection (`es9218p.c`):**
   - In `'Auto'` mode, `es9218p` requires valid stereo readings (`2 Ω < Z_L, Z_R < 100 kΩ`), takes `Z = min(Z_L, Z_R)`, preserves verified impedance across brief (`< 1.5 s`) 3.5 mm contact micro-bounces while `dac_on` holds the internal bypass switch open, and selects one of three active output tiers (`ES9218P_HIGH_Z_MIN_OHMS = 60`, `ES9218P_AUX_MIN_OHMS = 800`) matching LG's GPL-2.0 downstream sequences:

| Load Class | `'Auto'` Threshold & Tested Reference Load | `Reg #32` (`AMP_CONFIG`) | `Reg #47` / `Reg #48` (`CP` / `HPAHiQ`) | `Reg #03` (`AVC` Default) | Per-Channel C2/C3 THD Bytes (`Regs #22..#25` L / `Regs #53..#56` R) | Nominal Default Output |
|---|---|---|---|---|---|---|
| **IEM (`NORMAL`)** | `< 60 Ω`, or no valid stereo reading (*KZ ZS10 PRO 2*: `48 / 48 Ω`) | `0x02` (`HiFi1`) | `0x78` / `0x4f` | `0x4e` (`-14.0 dB`) | L `18 00 90 fc`, R `28 00 90 fc` | `1.0 Vrms - 14 dB ≈ 0.20 Vrms` |
| **High-Z (`ADVANCED`)** | `60 – 799 Ω` (*Beyerdynamic DT 770 PRO 80 Ω*: `75–79 Ω`) | `0x03` (**`HiFi2`**) | `0x7f` / `0x4f` | `0x40` (**`0.0 dB`**) | L `1c 02 46 00`, R `ea 01 64 00` | **`2.0 Vrms`** |
| **Aux Line-Out (`AUX`)** | `>= 800 Ω` line receiver | `0x02` (`HiFi1`) | `0x78` / `0x4f` | `0x46` (`-6.0 dB`) | L/R `18 01 11 fe` | `1.0 Vrms - 6 dB ≈ 0.50 Vrms` |

- **Analog Volume Clamping & Pop-Free Restaging:** On fresh headphone insertion in `'Auto'` mode, `es9218p` clamps `ANALOG_VOL_CTRL` (`Reg #03`) down to the newly detected tier's safe default attenuation (`-14 dB` for IEMs, `-6 dB` for AUX) if a hotter analog gain was previously set, while `joan.conf` initializes digital `Headphone Playback Volume` at `195` (`-30 dB`) on boot. Transitions between `HiFi1` and `HiFi2` restage the charge pump through `es9218p_amp_power_down()` / Low Power Bypass so `+14 dB` rail jumps never hit a live output stage.
- **ALSA UCM2, Pre-OSF Float Headroom & Low-Jitter DPLL (`alsa-ucm-conf-lg-joan 1.0-r22`, `es9218p.c`):**
  - On MSM8998, LPASS derives `44.1 kHz` `64·fs` BCLK (`2.8224 MHz`) from the `19.2 MHz` SoC XO via a fractional `M/N:D` divider (`1000/147`), inducing `61.3 ppm` (`2.70 Hz`) `dpll_num` modulation at LG's wide default `DPLL Bandwidth = 8` (`Reg #12 = 0x8a`). Tightening default `DPLL Bandwidth` to **`2` (`Reg #12 = 0x2a`)** reduces measured ASRC rate variation `64×` to **`< 1 ppm` (`0.042 Hz`)** against the local `45.1584 MHz` crystal.
  - Per the ES9218P functional pipeline (*Datasheet v1.8, Fig. 3*), the `8× Oversampling FIR Filter` precedes internal `Volume Control` and `Master Trim`, so `0.00 dBFS` brickwall-mastered streams can clip intersample Gibbs peaks inside the `8×` FIR before hardware attenuation applies. `56-joan-hifi-headphones.conf` sets `node.stream.default-playback-volume = 0.729` (`-2.75 dB` in 32-bit IEEE float prior to `S32_LE` packing, with `state.default-volume = "1.0"` on role loopbacks and one-time user `stream-properties` migration in `joan-dap-ctl`), preserving `> 141 dB` 24-bit dynamic range while preventing typical intersample FIR saturation.
  - `50-joan-hires-dap.conf` enables lossless PipeWire clock switching across `44.1 / 48 / 88.2 / 96 / 176.4 / 192 / 352.8 / 384 kHz`, while `q6asm-dai.c` / `q6asm.c` unwind failed format-block opens and reset `queue_ptr` / `dsp_buf` / `hw_ptr` on stream re-prepare.

---

## 2. UFS 2.1 `HS_GEAR3 Rate B` & Interconnect Bandwidth

Earlier mainline kernels ran internal UFS 2.1 (`4096 B` logical sectors) at `~82 MB/s`. Two independent limiters were fixed:

1. **MSM8998 QMP UFS PHY `HS_GEAR3` SERDES Tables (`drivers/phy/qualcomm/phy-qcom-qmp-ufs.c`):**
   Added MSM8998 `HS_GEAR3` SERDES, TX, and RX calibration tables paired with the SDM845-derived 2-lane `Rate B` PCS sequence so `ufshcd` negotiates `HS-G3B` while retaining runtime auto-`HIBERN8` link idle.
2. **Scoped SMD-RPM Interconnect Average Bandwidth Vote & Samsung Quirk (`drivers/ufs/host/ufs-qcom.c`, `drivers/soc/qcom/icc-bwmon.c`):**
   On MSM8998 SMD-RPM fabrics (`drivers/interconnect/qcom/icc-rpm.c`), RPM bus master/slave requests aggregate `sum_avg` (`avg_bw`). Scoping active `avg_bw` UFS votes to `qcom,msm8998-ufshc` (with rollback on partial `icc_set_bw()` failure) lifts BIMC/SNOC/A1NOC fabric requests during UFS I/O and drops back to `0` when idle, paired with `UFS_DEVICE_QUIRK_HOST_PA_SAVECONFIGTIME` for Samsung `KLUCG4J1ED-B0C1` UFS 2.1 flash and `icc-bwmon` threshold scaling / suspend quiescing.
3. **Native SCSI `UNMAP` Maintenance (`60-ufs-unmap.rules`, `joan-fstrim.timer`):**
   Enables `provisioning_mode=unmap` on internal UFS data LUNs paired with a weekly `fstrim` timer.

---

## 3. System Sleep (`s2idle`), Wakeup Hierarchy & Battery Longevity

### 3.1 Clean `s2idle` Entry and Resume on MSM8998

- **Bootloader-Armed APSS Hardware Watchdog (`drivers/watchdog/qcom-wdt.c`):**
  LG's bootloader hands off to Linux with the APSS hardware watchdog already running (`30 s` default timeout); `qcom-wdt` stops the counter across `suspend` and restarts/pets it on `resume`.
- **Opt-In `system-pc` DT Idle State & `vMPM` `noirq` Arming (`Documentation/devicetree/bindings/cpu/idle-states.yaml`, `dt_idle_states.c`, `irq-qcom-mpm.c`, `msm8998.dtsi`, `msm8998-lg-joan.dts`):**
  Schema-documents and honors `idle-state-disabled-by-default` (`CPUIDLE_FLAG_OFF`) on the cluster `system-pc` state, arms `vMPM` over `noirq` system sleep when no `genpd` is attached, switches `GCC`/`GPUCC`/`MMCC`/`CPUfreq` XO references to `RPM_SMD_XO_A_CLK_SRC` (active-only), and enables `DRMS` load switching on `PM8998 L1/L2/L12/L13/L24`.
- **Fast `FTS3670` Screen Wake, 10nm DSI PLL Fix & USB-C DisplayPort (`stmfts.c`, `dsi_phy_10nm.c`, `panel-lg-sw43402.c`, `phy-qcom-qmp-usbc.c`):**
  - Skips redundant per-wake `FTS3670` factory CX auto-tune (`~600 ms` saved) and omits `INPUT_MT_DROP_UNUSED` on delta-event FIFOs so stationary multi-touch fingers never drop.
  - Fixes a `2.0×` 10nm DSI0 PLL VCO overclock (`2.738 GHz` → true `1.369 GHz`), adds `SW43402` QHD (`1440×2880`) and FHD (`1080×2160`) DSC SCR1 modes, and completes MSM8998 USB-C DisplayPort Alt-Mode (`VDO = 0x0c46`) with runtime USB3↔DP QMP PHY switching.
- **IPA v3.1 Symmetric Endpoint Suspend & Bounded ISR (`drivers/net/ipa/`):**
  Stops active GSI channels across system sleep on IPA v3.1 (`200 ms` stop timeout), clears `ENDP_SUSPEND` unconditionally on failed resume, bounds ISR storm loops, and performs per-endpoint unwind before returning `-EBUSY`.
- **WCN3990 Wi-Fi WoWLAN, EAPOL Rekey & Regional Variant DTBs (`ath10k_snoc`, `msm8998-lg-joan-{h930,h930ds,h932,us998}.dts`):**
  Ships dedicated `-h930`, `-h930ds` (Dual-SIM model ID), `-h932`, and `-us998` DTBs carrying `qcom,calibration-variant` strings, automatic 5 GHz country-code provisioning (`joan-regdomain`), balanced WoWLAN wakeup IRQ depth tracking, Ethernet-decap pattern copy + narrow `0x888e` EAPOL GTK-rekey wakeup across `s2idle` (when `disconnect`, `magic_pkt`, or `any` WoWLAN is active and a pattern slot is free), and clean Wi-Fi/remoteproc teardown before reboot/poweroff (`joan-qcom-shutdown`).
- **Android-Style Runtime & Screen-Off Efficiency (`60-joan-ram.conf`, `joan-touch-boostd`, `joan-audio-inhibit`):**
  Sets `kernel.sched_util_clamp_min_rt_default = 0` so PipeWire/KWin real-time threads do not clamp `schedutil` to `100 %` max frequency (`~95 %` `300 MHz` residency measured during screen-off `2.0 Vrms` Quad-DAC streaming), replaces timer polling with `inotify` (`/dev/snd`) and `NETLINK_KOBJECT_UEVENT` (`backlight`/`drm`), caps Gold cores to `806.4 MHz` while blanked, and freezes non-audio background `app-*` cgroups (`cgroup.freeze = 1`, thawing in `< 1 ms` on Power-key wake).

### 3.2 BC1.2 Charger Current Clamping, 80 % Wall-Power Bypass & SIM-less DAP Mode

- **Fail-Safe BC1.2 Input Current Limit (`drivers/power/supply/qcom_smbx.c` & `pmi8998_fg.c`):**
  Drops USB `ICL` immediately to `<= 500 mA` (`SDP` ceiling / board limit / user limit) on plug edges and prior to pending `APSD` retries (`-EAGAIN`), elevates to `1.5 A` (`CDP`) or `1.8 A` (`DCP` via `qcom,usb-icl-ua`; measured `+1.69 A` live on `LG-H930`) strictly after re-verified `APSD` completion under `set_lock`, and defers fuel-gauge registration until required channels are ready.
- **80 % Battery Longevity, Wall-Power Bypass & Event-Driven Qi Wireless Charging (`idtp9223`, `pmi8998_fg`, `qcom_smbx`, `joan-charge-limit`):**
  Exposes writable `charge_control_{start,end}_threshold` on `qcom-battery` for KDE Plasma Mobile's native Charge Limit slider alongside `joan-charge-limit` (`80 %` `inhibit-charge` wall-power bypass, `~0 mA` cell current). Adds the event-driven `IDTP9223` Qi wireless power receiver driver (`0-0061` on `i2c@c175000` + `PMI8998` `DCIN` / `dc-plugin` wake IRQ) engineered with **zero periodic idle I2C polling** off-pad (probing only on boot, `DCIN`/charger notifications, or Qi pad IRQ) so the shared `ES9218P` Quad-DAC bus stays quiet during normal playback.
- **Dedicated DAP Service Profile (`joan-dap-profile`):**
  Provides an `enable|disable|status` CLI that masks or unmasks cellular userspace daemons (`ModemManager`, `81voltd`, `joan-imsd`, `clatd`, `joan-clat-retry`) and optional `venus_{core,dec,enc}` module autoloading on Wi-Fi-only DAP setups without affecting Wi-Fi or Bluetooth.

---

## 4. Build & Wireless Single-Slot OTA Tooling

- **[`docs/build-and-flash-guide.md`](build-and-flash-guide.md):** Complete `pmbootstrap` build, `4096 B` UFS / `512 B` microSD flashing, and out-of-tree kernel compilation instructions.
- **[`tools/ota-safety/`](../tools/ota-safety/README.md):** Guarded single-slot wireless OTA safety harness for `device-lg-joan` (`10-joan-preflight` `boot-deploy` hook, `joan-ota-verify` Android boot header, `/proc/device-tree/model` & live `pmos_boot_uuid`/`pmos_root_uuid` SHA-256 readback verifier, 2nd-unconfirmed-boot `joan-ota-bootcount` audio-autoload loop breaker, and `600 s` `joan-ota-deadman` automatic `boot-good.img` rollback).
