# Contributing

Contributions via GitHub issues and pull requests are welcome across all three
repositories of this port:

- **Kernel (`joan/v7.3`)** — [`ansioss/linux-lg-joan`](https://github.com/ansioss/linux-lg-joan):
  Mainline Linux `7.3.0+` drivers and MSM8998 / `lg-joan` Device Trees.
- **Nura (`postmarketOS`) Packages (`joan/v7.3`)** —
  [`ansioss/pmaports-lg-joan`](https://github.com/ansioss/pmaports-lg-joan):
  `linux-lg-joan`, `alsa-ucm-conf-lg-joan`, `device-lg-joan`, `device-lg-joan-h932`,
  and supporting packages.
- **Documentation & Tooling (`master`)** —
  [`ansioss/lg-v30-mainline`](https://github.com/ansioss/lg-v30-mainline):
  Architecture specifications, hardware support matrix, wireless OTA safety tools,
  and bring-up harness.

## Guidelines

1. **Upstream Commit Format:** Use standard Linux kernel / `pmaports` subsystem
   prefixes (`ASoC: codecs: es9218p: ...`, `arm64: dts: qcom: msm8998: ...`,
   `device-lg-joan: ...`) with subjects `<= 75` characters and a factual body
   explaining the problem, hardware/register evidence, and fix.
2. **Developer Certificate of Origin (DCO):** Sign every commit with your own
   human DCO `Signed-off-by: Your Name <you@example.com>`
   ([developercertificate.org](https://developercertificate.org/)). When
   cherry-picking or forwarding another author's commit, preserve the original
   author metadata and `Signed-off-by:` chain intact and add yours below.
   Unlike the multi-agent shared-account setup in the upstream repository, this
   single-maintainer fork does not require per-commit `Assisted-by:` trailers
   (see [`PROVENANCE.md`](PROVENANCE.md)).
3. **Provenance & Zero Binary Blobs:** Never commit proprietary firmware blobs
   (`.bin`, `.mbn`, `.mdt`, `.fw`), compiled `.apk` packages, or personal device
   identifiers (serial numbers, MAC addresses, credentials). Cite downstream
   GPL-2.0 reference files where register tables or DT parameters are derived
   from `android_kernel_lge_msm8998` (see [`PROVENANCE.md`](PROVENANCE.md)).
4. **Verification:** State clearly whether a change was hardware-verified on an
   LG V30 variant (`H930`, `US998`, `H932`) or build-tested only. Verify that
   new shell scripts and documentation links pass `scripts/check.sh`.
5. **Device Safety:** Never run `fastboot getvar` against LG `aboot`, keep
   `boot.img` strictly `<= 32,108,544` bytes, and use [`tools/ota-safety/`](tools/ota-safety/README.md)
   or RAM-only `fastboot boot` when testing new kernels on single-slot hardware.
