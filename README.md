# OmniCore SDR Linux

**English** · [简体中文](README.zh-CN.md)

**Linux image for OmniCore SDR (Zynq-7020 + AD9361 + CH32H417 USB 3.0)**: runs the original bare-metal SDK command firmware unchanged in Linux userspace, so USB 3.0 / OCH behaves identically to bare metal while adding an Ethernet `libiio` path compatible with SDR++, IIO Oscilloscope, GNU Radio, pyadi-iio, MATLAB, and the rest of the IIO ecosystem.

- Current release: **1.6.0** (2026-12-29), paired with firmware [OmniCore-SDR-Firmware v2026.12.29](https://github.com/Liren66/OmniCore-SDR-Firmware/releases/tag/v2026.12.29) (`a9270f4`, `bit-9f77092d32c6`, `SDK_CMD_1.4_20261225_OC122_IQ8ALL`; FPGA `CH32H417_IP` 1.3 `0x01030003` + `OC_SYNC_AXI` 1.0 + `OC_HOP_ENGINE_AXI` 1.1 + `axi_ad9361` hardware dual-gated IQ8). Uses the exact same bitstream as bare metal, adds **Ethernet `libiio` 8-bit IQ mode** (`iq_mode` sysfs `16bit`/`8bit`, zero-gap continuous Gigabit Ethernet streaming up to **1R 50.0 MSPS / 2R 25.0 MSPS**), and extends the Linux kernel `ad9361` driver's **internal LO range to `47 MHz – 6.2 GHz`** (matching USB 3.0 `omnicored` mode, porting all 4 RFPLL fixes from `v2026.12.26`).
- **USB transport is framed and requires OmniCore Host 0.6.0 or later; multi-board sync (`och sync`) needs 0.7.0; hardware hopping needs 0.9.0+; UHSIF auto-training (`och uhsif-train`) needs 1.0.1+; zero-DC-bias 8-bit IQ recommends 1.0.3+; all-mode 8-bit USB IQ and 122.88 MSPS 1R1T overclock need 1.1.0+ (`1.1.1+` preserves wideband BBF ordering during overclock; `47 MHz – 6.2 GHz` internal LO needs `1.1.2+`; automatic decimation/interpolation FIR for standard rates recommends [OmniCore Host 1.1.3](https://github.com/Liren66/OmniCore-SDR-Host/releases/tag/v1.1.3)).** `iperf3` is preinstalled for Gigabit Ethernet throughput diagnostics. For legacy OCH (0.5.x and earlier), keep using image `1.2.2`.
- Single-command Docker build producing a complete SD-card image: U-Boot 2024.01 + ADI Linux 2023_R2 (6.1) + Debian 12 armhf.
- Release `1.3.0` was full-card flash-verified on hardware (USB 3.0, hardware timestamps, single-board sync loopback, and `libiio` all passed). Detailed logs and historical results are in [docs/TEST_RESULTS.md](docs/TEST_RESULTS.md) (currently in Chinese).

![System architecture](docs/images/architecture.svg)

## Contents

- [Key Features](#key-features)
- [Highlights](#highlights)
- [Performance](#performance)
- [Quick Start](#quick-start) (flashing, boot, network, **login**)
- [Usage](#usage)
- [Building](#building)
- [Configuration](#configuration)
- [Test Results](#test-results)
- [Notes](#notes)
- [Directory Structure](#directory-structure)
- [Acknowledgments](#acknowledgments)
- [License](#license)
- [Version History](#version-history)

## Key Features

- **USB 3.0 / OCH parity with bare metal**: `omnicored` compiles the SDK's `console_commands/`, `platform_xilinx/`, no-OS AD9361 driver, and `CH32H417_IP` driver **unchanged**, replacing only the Xilinx BSP headers (`omnicored/shim/`):
  `Xil_In32/Out32` → `/dev/mem`, `XSpiPs` → `spidev`, `XGpioPs` → GPIO char device, `XScuGic` → UIO IRQ, `XUartNs550` → 8250 tty, `XAdcPs` → kernel XADC. OCH protocol, framing, EVT messages, and overflow recovery match bare metal; the `och` host tool requires no changes.
- **Framed transport, hardware timestamps & multi-board sync (1.3.0)**: matches bare-metal firmware `v2026.11.07.2`. Every 16 KiB USB block carries a 16-byte header and 64-bit sample timestamp; supports external/internal PPS time alignment, timed RX/TX, and multi-board sync (REF_OUT daisy-chained 10 MHz, TRIG / AD9361_SYNC, AD9361 MCS, common time load, or shared 10 MHz + PPS). `OC_SYNC_AXI` is accessed by `omnicored` via `/dev/mem`; see the [firmware multi-board sync guide](https://github.com/Liren66/OmniCore-SDR-Firmware/blob/main/docs/multi-board-sync.md) (in Chinese).
- **Ethernet `libiio` 8-bit IQ mode & `47 MHz – 6.2 GHz` internal LO (1.6.0)**: synced with firmware `v2026.12.29` (`bit-9f77092d32c6`). Adds sticky sysfs attributes `iq_mode` (`16bit` / `8bit`, `iq_mode_available`) and the `0x05` (`voltage0 + voltage2`) scan mask on `cf-ad9361-lpc` and `cf-ad9361-dds-core-lpc`, protected by FPGA dual-gating (`iq8_en && en_i && !en_q`) so 16-bit clients remain unaffected. RX uses symmetric round-half-to-even (`round12to8`), reaching **1R 50.0 MSPS / 2R 25.0 MSPS** continuous zero-gap streaming over Gigabit Ethernet. Also ports all 4 RFPLL fixes and the **`47 MHz – 6.2 GHz`** internal LO range into the Linux kernel `ad9361` driver.
- **All-mode 8-bit USB IQ & 122.88 MSPS 1R1T overclock (1.5.0)**: synced with firmware `v2026.12.25` (`CH32H417_IP` 1.3 `0x01030003` + `SDK_CMD_1.4_20261225_OC122_IQ8ALL`), deepening single-channel FIFOs to `4096×96` to support 8-bit USB IQ across all 8 channel combinations (`1R/1T/2R/2T/1T1R/2R1T/2T1R/2T2R`, `iq8_all_modes=1`) and single-channel `1R1T` 122.88 MSPS LVDS DDR overclock (`overclock_122m=1`) with [OmniCore Host 1.1.0+](https://github.com/Liren66/OmniCore-SDR-Host/releases/tag/v1.1.0).
- **8-bit RX `IQ8` symmetric round-half-to-even (1.4.2)**: synced with firmware `v2026.12.07` (`CH32H417_IP` 1.3 `0x01030002` rev16), replacing floor truncation `[11:4]` with saturating round-half-to-even (`round12to8`) to eliminate the ~`-45 dBFS` (`+30 dB`) spurious 0 Hz DC spike; pair with OmniCore Host 1.0.3+ for zero-DC-bias 8-bit full duplex.
- **UHSIF `IDELAYE2` calibration & per-bit auto-training (1.4.1)**: synced with firmware `v2026.12.03.1` (`CH32H417_IP` 1.3 `0x01030002`). All 38 CH32H417 UHSIF inputs use 200 MHz `IDELAYCTRL`-calibrated `IDELAYE2` taps (eliminating `ZHOLD_DELAY`), with runtime global/per-bit auto-training and hardware RX PRBS-32 checking (`uhsif_train=1`, default tap `24`); `omnicored` blocks `libiio` preemption during training.
- **Hardware fast frequency hopping & FIR off by default (1.4.0)**: integrates `OC_HOP_ENGINE_AXI` v1.1 (`0x43C40000`, accessed via `/dev/mem`) and `sdr_hop` commands from firmware `v2026.12.02` for sample-exact hopping across 70 MHz–6 GHz (up to 20,000 hops/s single-direction, 10,000 hops/s FDD duplex, live glitch-free timing hot-switching); AD9361 internal programmable FIR defaults off at boot, and `libiio` preemption is blocked while the PL SPI MUX is owned by hopping.
- **Preinstalled `iperf3`**: run `iperf3 -s` / `iperf3 -c` directly to diagnose Gigabit Ethernet link throughput.
- **Ethernet `libiio`**: standard ADI kernel drivers (`ad9361` / `cf_axi_adc` / `cf_axi_dds`) + `iiod` on port `30431`, mDNS `_iio._tcp` (`omnicore-sdr.local`), and `/etc/libiio.ini` reporting `hw_model = OmniCore SDR` with a unique per-card `hw_serial` (auto-discovered as `OmniCore SDR` by `iio_info -s` and SDR++). Both RX and TX (DDS DMA) are supported.
- **Automatic arbitration on the shared AD9361**: boots in USB mode; `libiio` takes over automatically when USB is idle; any OCH command preempts and reclaims the AD9361.
- **Ready-to-flash SD image**: boots from SD card; first boot automatically expands rootfs to fill the card, generates SSH host keys, pins a MAC address, and generates a unique `libiio` serial number.
- **Traceability**: firmware commit, bitstream SHA-256, and build date are recorded in `/etc/omnicore-sdr-release`; `omnicored -V` reports `bitstream bit-<first 12 hex chars>`; `system_info?` matches bare metal and reports `fpga=CH32H417_IP_0x01030003`.

## Highlights

### 1. OCH-Priority Mode Switching

![Mode switching](docs/images/mode-switch.svg)

- `libiio` can only take over while USB is idle (no streaming, no TX, no OCH command in the last 3 s). Handover takes ~2.0 s (~1.4 s is AD9361 LVDS interface calibration). While USB is busy, `libiio` clients receive `Device or resource busy (16)` and USB streaming continues undisturbed.
- Receiving **any OCH command** during IIO mode (or mid-switch) queues the command, disconnects all `libiio` clients, reclaims the AD9361 (cold-boot defaults, preserving FIR/RX correction/LO source targets in SDK memory), and executes the queued commands in order. Measured at 1.4–2.1 s (within OCH's default 5 s timeout), appearing to OCH simply as one slightly slower command.
- `owner?` queries current ownership at any time: `owner=usb|libiio|switching clients=N iio=enabled och_preempt=1`.
- Driver bind/unbind runs in a worker thread so the main loop continues servicing the CH32 UART and VCXO during switching.

### 2. `libiio` Zero-Copy (1.2.0)

![Data path](docs/images/zero-copy.svg)

In `1.1.0`, `iiod` used `write()` to copy byte-by-byte from **uncacheable** DMA memory into a local TCP socket relayed by `omnicored`'s splice proxy, saturating CPU1 at ~58 MB/s. Release `1.2.0` turned this into true zero-copy:

- **Kernel patch** (`patches/linux/`): maps IIO DMA blocks into userspace via `vm_insert_page` so pages can be passed straight to the network stack; blocks are neither returned to DMA nor freed until the network stack releases those pages (TCP ACKed), preserving retransmission integrity.
- **`iiod` patch** (`patches/iiod/`, based on `libiio v0.24`): uses `vmsplice()` + `splice()` directly into the client socket when data resides in a DMA block; supports per-connection `iiod -i`; checks whether the device is busy before opening a buffer.
- **`omnicored`**: removes the local proxy and forks one `iiod` per `libiio` connection with the socket attached directly as stdin/stdout.
- **CMA in low memory** (`cma=128M@0-0x30000000` in `boot.cmd`): the GEM Ethernet MAC lacks `HIGHDMA`, so highmem pages would otherwise be copied again during GSO segmentation.

Result: +35% throughput, CPU1 (`iiod`) load dropped from ~85% to ~20%, shifting the bottleneck to Ethernet interrupts and the Gigabit link itself.

### 3. Real-Time Priority & Boot Time

- In USB mode the main loop runs at `SCHED_FIFO 50`, `mlockall`, pinned to CPU1; CH32/UART/SPI/PPS interrupts are also pinned to CPU1 while Ethernet and SD interrupts stay on CPU0. In IIO mode it drops back to normal scheduling.
- `omnicored` starts right after `journald` without waiting for `basic.target`; U-Boot has zero boot delay; Ethernet auto-negotiation starts early; unused timers are disabled. Reboot to **OCH ready in 16.7 s** (down from 24.7 s in `1.0.0`).

### 4. Power-Loss Safety

The kernel mounts rootfs read-only, runs `systemd-fsck` (`fsck.repair=yes`), then remounts read-write per `fstab` with `errors=remount-ro`. `/boot` (FAT) stays read-only during normal operation; `/tmp` and `journald` reside in RAM. Removing power at any time will not corrupt the filesystem.

### 5. Trimmed Kernel

Retains only on-board hardware: removes HDMI/DRM, FB, audio, USB host, camera, wireless, and touchscreen; keeps only the Realtek Ethernet PHY. `zImage` shrank from 8.79 MB to 7.30 MB and modules from 154 to 2. `debugfs` remains enabled (AD9361 IIO debug attributes such as `loopback` live there).

## Performance

| Metric | Measured (1.4.3 retest; others from 1.3.0 / 1.2.0) |
|---|---|
| USB 3.0 (`och bench`, 30 s, same as bare metal) | 2T2R 12-bit 44 MSPS, 1T2R 58.5 MSPS, 2T1R 58 MSPS, 2RX 61.44 MSPS, 2T2R 8-bit 61.44 MSPS; 0 faults |
| `libiio` RX throughput (Ethernet, 1.4.3) | `iio_throughput` 32M samples: 1R 85.6–90.5 MB/s, 2R 96.8–100.4 MB/s; 1 GiB continuous up to **105.1 MB/s** |
| **`libiio` 1R RX continuous rate (1.4.3, 16-bit)** | **27.0 MSPS stable** (1 GiB / 256 blocks, 0 gaps, 105.1 MB/s); 28.0 MSPS had 184 gaps (capped at 105.7 MB/s) |
| **`libiio` 2R RX continuous rate (1.4.3, 16-bit)** | **13.5 MSPS stable** (1 GiB / 128 blocks, 0 gaps, 104.3 MB/s); 14.0 MSPS had 50 gaps (105.2 MB/s) |
| **`libiio` 1R RX 8-bit continuous rate (1.6.0)** | **50.0 MSPS stable** (134.2 MB, 0 step errors / 0 gaps); 52.0 MSPS had 10 gaps |
| **`libiio` 2R RX 8-bit continuous rate (1.6.0)** | **25.0 MSPS stable** (134.2 MB, 0 step errors / 0 gaps); 26.0 MSPS had 2 gaps |
| `libiio` takeover / OCH reclaim | ~2.3 s / 1.4 s (1.2.0: 2.0 s / 1.4–2.1 s) |
| Reboot to ready | OCH 16.4 s, ping 32.4 s, SSH 33.1 s, `libiio` 39.1 s |

![Throughput](docs/images/throughput.svg)

![Single-channel sample rate](docs/images/samplerate.svg)

> In default 16-bit `libiio` mode each I/Q component occupies 16 bits (4 bytes/complex sample for 1R, 8 bytes for 2R). With a Gigabit Ethernet payload ceiling of ~108 MB/s (864 Mbps), continuous zero-gap streaming tops out at **27 MSPS** (1R) and **13.5 MSPS** (2R) — real-time apps like SDR++ with smaller buffers should typically use 20–25 MSPS. Enabling `iq_mode=8bit` halves per-sample bandwidth (2 bytes for 1R, 4 bytes for 2R), pushing measured zero-gap limits to **50.0 MSPS** (1R) and **25.0 MSPS** (2R). Use USB 3.0 for full rate (61.44 MSPS, 2×2).
> Throughput depends on the host NIC and `libiio` version (1.4.3 measured on Windows 11 + Gigabit NIC + `libiio 0.26`; 1.2.0 baseline on Windows 11 + Intel I219 + `libiio 0.24`).

![CPU load](docs/images/cpu-load.svg)

![Boot timeline](docs/images/boot-timeline.svg)

## Quick Start

### 1. Flash the SD Card

Download the prebuilt image from [Releases](../../releases): `omnicore-sdr-1.6.0-sd.img.xz` (~78 MB compressed, 866 MiB uncompressed, automatically expanded to the full card on first boot). Any ≥ 2 GB SD card works.

```bash
sha256sum -c omnicore-sdr-1.6.0-sd.img.xz.sha256
xz -dc omnicore-sdr-1.6.0-sd.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
```

On Windows, select the `.img.xz` file directly in balenaEtcher or Rufus (no manual decompression required). Locally built images are written to `out/omnicore-sdr-sd.img`.

### 2. Boot

DIP switch S3 controls MIO4: switched toward 3V3 = `MIO[5:3]=110` = **SD boot**; the opposite side boots from QSPI (original bare-metal firmware). U-Boot loads `system_top.bit` via `fpga loadb` and then boots Linux.

The boot serial console and login prompt display the same **OmniCore SDR** ASCII banner as OCH. SSH displays a single-line plain version banner before authentication, and a **blue** OmniCore SDR banner with version, firmware, and kernel details after login.

> The pre-authentication SSH banner omits ANSI colors because Linux/macOS OpenSSH clients escape control characters as literal `\033[...`. Post-login `/etc/motd` prints verbatim and renders in color on all clients.

First boot takes ~16 s longer (rootfs expansion, SSH host key generation, and MAC pinning); OCH is unaffected. Re-flashing regenerates SSH host keys, so remove the stale entry on your PC first (`ssh-keygen -R 192.168.2.1`).

### 3. Network

- `dhcpcd` attempts DHCP first; if no lease arrives within **5 s**, it falls back to **`192.168.2.1/24`** (Pluto convention). When connecting directly to a PC, configure the PC NIC on `192.168.2.x/24` (e.g., `192.168.2.11`).
- When a DHCP lease is obtained, `192.168.2.1` is not added (avoids conflicts with routers).
- mDNS: `omnicore-sdr.local`. The MAC address is randomly generated on first boot and pinned to the card.

### 4. Login

| Method | Details |
|---|---|
| SSH | `ssh OmniCore@192.168.2.1` (or `OmniCore@omnicore-sdr.local`), port 22, password login enabled |
| Serial console | UART0 (MIO14/15 via FT2232 channel B, shared with JTAG over Type-C), 115200 8N1 |
| Credentials | `OmniCore` / `root` (case-sensitive username, UID 0, direct administrator privileges) |

Only `OmniCore` can log in (home directory `/root`); the legacy `OmniCore-SDR` user has been removed. An internal locked `root` entry with no login shell is retained for Debian compatibility and cannot be used to log in. After login, `whoami` reports `OmniCore` and `id -u` reports `0`.

> **Change the default password promptly** (`passwd`), or install an SSH public key and disable password login (`PasswordAuthentication no` in `/etc/ssh/sshd_config`).

Version inspection: `cat /etc/omnicore-sdr-release`, `uname -r` (`6.1.70-OmniCore-SDR`), `omnicored -V`.

## Usage

### OCH (USB 3.0)

Identical to bare-metal firmware (requires OCH 0.6.0+):

```bash
och info
och selftest
och bench --rx --tx --channels 1,2 --sample-rate 30.72M --seconds 10
och get system.info          # firmware=SDK_CMD_1.4_20261225_OC122_IQ8ALL, fpga=CH32H417_IP_0x01030003, console_rx=irq
och sync --devices M,S1      # multi-board sync (OCH 0.7.0); single board: och sync --loopback --no-mcs
```

Multi-board sync and hardware timestamps operate only in USB (OCH) mode. Time-base continuity is not guaranteed across `libiio` takeovers; re-sync after returning to USB.

### `libiio` (Ethernet)

```bash
iio_info -u ip:192.168.2.1
iio_attr -u ip:192.168.2.1 -c ad9361-phy RX_LO frequency 2400000000
iio_attr -u ip:192.168.2.1 -i -c ad9361-phy voltage0 sampling_frequency 20000000
iio_readdev -u ip:192.168.2.1 -b 1048576 -s 20000000 cf-ad9361-lpc voltage0 voltage1 > rx.bin
```

**8-bit IQ mode (1.6.0+)**: set `iq_mode` to `8bit` on RX/TX and enable only the I channel names (`voltage0` for 1R, `voltage0 voltage2` for 2R). Samples are transferred as interleaved signed `int8 [I, Q]`:

```bash
iio_attr -u ip:192.168.2.1 -d cf-ad9361-lpc iq_mode 8bit
iio_readdev -u ip:192.168.2.1 -b 1048576 -s 50000000 cf-ad9361-lpc voltage0 > rx_1r_i8.bin
iio_readdev -u ip:192.168.2.1 -b 1048576 -s 25000000 cf-ad9361-lpc voltage0 voltage2 > rx_2r_i8.bin
iio_attr -u ip:192.168.2.1 -d cf-ad9361-dds-core-lpc iq_mode 8bit   # same for TX
```

Use URI `ip:192.168.2.1` in GNU Radio, `pyadi-iio`, and IIO Oscilloscope.

- The first connection waits ~2 s to take over the AD9361 (within `libiio`'s 5 s default timeout); subsequent connections take ~0.1 s.
- TX attenuation defaults to 89.75 dB (muted); set `hardwaregain` from `libiio` before transmitting.
- Five seconds after the last client disconnects, ownership automatically returns to USB mode with cold-boot RF defaults (OCH re-applies configuration when opened).
- Set `iio_enable = 0` in the config file to disable `libiio`.

### Logs

```bash
journalctl -u omnicored -f     # handover duration, RF init timing, and SPI transfer counts
```

`journald` is stored in RAM only (`Storage=volatile`) and is cleared on reboot.

## Building

Requires Docker only (no Xilinx tools and no host cross-compiler). Place the firmware checkout alongside this repository:

```text
OminCore-SDR-LINUX/
├── OmniCore-SDR-Firmware/   # git clone https://github.com/Liren66/OmniCore-SDR-Firmware
└── omnicore-linux/          # this repository
```

```bash
cd omnicore-linux
./build.sh                       # all stages -> out/omnicore-sdr-sd.img
./build.sh kernel                # kernel only
./build.sh rootfs image          # rootfs and SD image only
./build.sh clean                 # remove build/ and out/
```

- Stages: `uboot kernel dtb omnicored rootfs image`.
- Environment variables:
  - `FIRMWARE_DIR`: default `../OmniCore-SDR-Firmware`.
  - `APT_MIRROR`: default `mirrors.ustc.edu.cn`.
  - `JOBS`: parallel make jobs.
  - `STRICT_FIRMWARE=1`: fail if firmware commit differs from `FIRMWARE_LOCK` (warns by default).
- Upstream trees are fetched automatically into `.cache/`: ADI Linux `2023_R2`, U-Boot `v2024.01`, `libiio v0.24`. Patches under `patches/linux/` and `patches/iiod/` are applied automatically (already-applied patches are skipped). Reset the cached tree before re-applying modified patches, e.g. `git -C .cache/linux checkout -- .`.
- The `rootfs` stage requires `qemu-arm` binfmt; `build.sh` registers it automatically until host reboot.

Outputs in `out/`:

| File | Description |
|---|---|
| `omnicore-sdr-sd.img` (+`.sha256`) | Full SD image: p1 FAT32 BOOT (256 MiB), p2 ext4 rootfs |
| `boot/` | BOOT partition files: `BOOT.bin` (U-Boot SPL + `ps7_init`), `u-boot.img`, `boot.scr`, `zImage`, `devicetree.dtb`, `system_top.bit` |

Component versions:
- U-Boot `v2024.01`: SPL uses `ps7_init_gpl.c` directly from the firmware repository (no FSBL required).
- ADI Linux `2023_R2` (`6.1.70`) with `patches/linux/`.
- Debian 12 `bookworm` armhf, `libiio 0.24`.
- `iiod`: `libiio v0.24` cross-compiled with `patches/iiod/`, installed at `/usr/local/sbin/iiod`.

## Configuration

`/etc/omnicore/omnicored.conf`:

| Key | Default | Description |
|---|---|---|
| `tty` | `/dev/ttyS1` | PL UART16550 (CH32 command link, 3.125 MBd) |
| `spi_hz` | 2604166 | USB-mode SPI clock; `0` = match bare metal (651 kHz). 2.6 MHz matches the kernel driver |
| `iio_enable` | 1 | `0` = USB/OCH only, do not listen for `libiio` |
| `listen_port` | 30431 | `libiio` TCP port |
| `iiod` | `/usr/local/sbin/iiod` | `iiod` binary executed per connection; Debian's `/usr/sbin/iiod` works without zero-copy |
| `quiet_ms` | 3000 | Idle time after the last OCH command before `libiio` may take over |
| `grace_ms` | 5000 | Delay after all `libiio` clients disconnect before returning to USB |
| `och_preempt` | 1 | OCH commands reclaim the AD9361; `0` returns `ERR busy owner=libiio` |
| `rt_priority` | 50 | `SCHED_FIFO` priority for the USB-mode main loop; `0` = normal scheduling |
| `cpu` / `irq_cpu` | 1 / 1 | CPU affinity for main loop (and `iiod`) / CH32, UART, SPI, PPS IRQs; `-1` = unpinned |

Apply changes with `systemctl restart omnicored`.

## Test Results

All measurements were taken on hardware: `libiio` throughput, continuous rates, and auto-discovery were retested in **1.4.3** (Windows 11, `libiio 0.26`); full-card USB/timestamp/sync checks are from `1.3.0` (OCH 0.7.0); first-boot metrics are from `1.2.0` (OCH 0.4.8). Full logs, methods, and historical runs are in **[docs/TEST_RESULTS.md](docs/TEST_RESULTS.md)** (Chinese); scripts are under [tests/](tests/).

| Test | Result |
|---|---|
| First boot | Pass: expansion/keys/MAC finished in 15.8 s; OCH ready at kernel time 8.6 s; no failed units |
| Reboot to ready | OCH 16.4 s, ping 32.4 s, SSH 33.1 s, `libiio` 39.1 s |
| USB self-test (RX PRBS / TX loopback) | Pass |
| USB 60 s full duplex | 184.5 MB/s (30.72M 12-bit) / 245.9 MB/s (61.44M 8-bit), 0 drops, 0 errors |
| USB 3.0 throughput ceiling (30 s) | 2T2R 12-bit 44, 1T2R 58.5, 2T1R 58, 2RX 61.44, 2T2R 8-bit 61.44 MSPS, 0 faults (matches bare metal) |
| Hardware timestamps / single-board sync loopback | `hw_timestamp_test` pass; `och sync --loopback --no-mcs` exact time load and spacing |
| `libiio` takeover / OCH reclaim | 2.02–2.06 s / 1.38–2.03 s |
| `libiio` connect while USB streaming | Rejected with `EBUSY (16)`; USB stream unaffected |
| `libiio` throughput (1.4.3) | 1R RX (2ch) 85.6–90.5 MB/s (1 GiB continuous **105.1 MB/s**); 2R RX (4ch) 96.8–100.4 MB/s (1 GiB continuous **104.3 MB/s**) |
| `libiio` continuous zero-gap rate (1.4.3, 1 GiB) | 1R RX **27.0 MSPS** (0 gaps; 28.0 MSPS had 184 gaps); 2R RX **13.5 MSPS** (0 gaps; 14.0 MSPS had 50 gaps) |
| `libiio` 8-bit continuous zero-gap rate (1.6.0, 134.2 MB) | 1R RX **50.0 MSPS** (0 errors / 0 gaps; 52.0 MSPS had 10 gaps); 2R RX **25.0 MSPS** (0 errors / 0 gaps; 26.0 MSPS had 2 gaps) |
| `libiio` 8-bit digital loopback & tone FFT (1.6.0) | `TX16→RX8` / `TX8→RX8` 0 errors; exact tone peak, DC `-156.5 / -168.6 dBc` |
| `libiio` extended internal LO (1.6.0) | `47 MHz – 6200 MHz` full-band `\|err\| ≤ 2 Hz`, `VCO_LOCK=1`, `CP_OVRG=0`; out-of-range (`46 / 6201 MHz`) rejected preserving prior LO |
| `libiio` auto-discovery (1.4.3) | `iio_info -s` prints `192.168.2.1 (OmniCore SDR), serial=<sn> [ip:omnicore-sdr.local]`; recognized by SDR++ |
| Data integrity (TX→RX digital loopback counter) | 0 errors |
| IIO TX dual-tone loopback | Pass |
| 10-round switch soak (takeover → capture → reclaim → selftest → USB stream) | 10/10 pass (takeover 2.01–2.06 s, reclaim 1.83–2.06 s) |
| Two concurrent readers on the same device | Second receives `EBUSY`; first unaffected |
| Robustness (kill client mid-stream, repeated buffer create/destroy) | No kernel warnings; all CMA returned |

**Occasional failed switch-back rounds**: starting USB streaming immediately after switching back from `libiio` can occasionally show a few initial RX overflows that auto-resync within ~1 s. The test script flags recovery > 1 s as a failure (0–2/10 rounds across releases). This behavior has existed since `1.0.0`, is unrelated to the Linux changes (identical rate when alternating old/new userspace on the same kernel), and does not affect subsequent streaming.

## Notes

- Boot to OCH ready takes ~16 s (Linux startup) vs ~1 s on bare metal; `och info` timeouts during boot are expected.
- The kernel probes the AD9361 using the device tree before `omnicored` takes over and resets/re-initializes it through the SDK path.
  - Device-tree AD9361 parameters match `board_config.c`: LVDS, `rx_data_delay=4`, `tx_fb_clock_delay=7`, `lvds_invert` `0xFF`/`0x0F`, DCXO `8`/`5920`.
- An open OCH session idle longer than `quiet_ms` may be preempted by `libiio`. Its next command reclaims the AD9361, though prior RF settings will have reverted to cold-boot defaults.
- Each `libiio` connection runs its own `iiod` process, so two clients cannot read the same device stream concurrently (the second receives `EBUSY`). Context, RX buffer, and TX buffer connections from the same client coexist normally.
- Ethernet PHY is RTL8211FD (`phy-mode = "rgmii-id"`); `PHYRSTB` is tied to `PS_POR#`, needing no GPIO reset.
- The SD slot uses a TXS0108 level shifter without card detect; both U-Boot and Linux cap SD clock at 25 MHz and disable 1.8 V signaling.
- QSPI W25Q256 (32 MB) is exposed as `/dev/mtd0`.
- There is no on-board RTC or NTP client, so wall-clock time is unset; inspect logs with monotonic timestamps (`journalctl -o short-monotonic`).

## Directory Structure

```text
build.sh                   Host entry point (docker build + run)
VERSION / FIRMWARE_LOCK    Repository version / validated firmware commit
docker/Dockerfile          Builder image (Debian bookworm + arm cross-toolchain + debootstrap/qemu)
scripts/                   build-all.sh / rootfs.sh / build-iiod.sh / image.sh / version-files.sh
patches/linux/             Kernel patches: IIO DMA zero-copy, axi-ad9361 8-bit IQ mode, AD9361 47 MHz–6.2 GHz LO
patches/iiod/              iiod patches: zero-copy sends, per-connection mode, busy check
dts/                       Linux device tree; dts/u-boot/ U-Boot device tree
configs/                   kernel.fragment / uboot.fragment / boot.cmd
omnicored/                 Daemon: omnicored.c (arbitration + per-conn iiod), hal.c, hal_tty.c, shim/ (BSP headers)
rootfs-overlay/            systemd units, dhcpcd, avahi, omnicored.conf, first-boot script
tests/                     Hardware test scripts (PowerShell + Python, run on Windows PC)
docs/                      Test results and figures (generated by docs/images/make_figures.py)
```

## Acknowledgments

- Special thanks to Evariste Courtois (F5OEO) and the **[Tezuka (`F5OEO/tezuka_fw`)](https://github.com/F5OEO/tezuka_fw)** project for pioneering high-rate 8-bit complex IQ (`CS8`) streaming over `libiio` / Gigabit Ethernet on Zynq/AD936x platforms, which directly inspired OmniCore SDR Linux's 8-bit IQ mode (`iq_mode=8bit`).
- Thanks also to upstream open-source projects: [Analog Devices Linux (`analogdevicesinc/linux`)](https://github.com/analogdevicesinc/linux), [`libiio`](https://github.com/analogdevicesinc/libiio), [U-Boot](https://github.com/u-boot/u-boot), and [Debian](https://www.debian.org/).

## License

Original code, scripts, configurations, and documentation authored by this repository's copyright holders and not otherwise marked are licensed under the **GNU General Public License v3.0 only (SPDX: `GPL-3.0-only`)**. See [LICENSE](LICENSE) for full terms and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for component-level licensing scope.

Device trees retain their original GPL v2 / GPL v2-or-later notices; Linux kernel and `iiod` patches follow their respective upstream licenses. U-Boot, ADI Linux, `libiio`, Debian packages, and the SDK, drivers, and bitstream pulled from the Firmware repository all remain under their own license terms. This repository's GPL-3.0 notice does not replace those terms and does not imply that the full SD image or combined `omnicored` binary is uniformly licensed under GPL-3.0 or has completed full dependency license compatibility review.

## Version History

| Version | Highlights |
|---|---|
| 1.6.0 | Synced firmware `v2026.12.29` (`a9270f4`, `bit-9f77092d32c6`): added hardware dual-gated **8-bit IQ mode** for Ethernet `libiio` (`iq_mode` sysfs, continuous **1R 50.0 MSPS / 2R 25.0 MSPS** over Gigabit Ethernet); ported all 4 RFPLL fixes to extend Linux kernel `ad9361` internal LO range to **`47 MHz – 6.2 GHz`** |
| 1.5.2 | Synced firmware `v2026.12.26` (`de619bf`, bitstream unchanged): extended AD9361 internal LO to `47 MHz – 6.2 GHz` (with RFPLL fixes) in `omnicored` USB 3.0 mode; recommended with OCH 1.1.2 |
| 1.5.1 | Synced firmware `v2026.12.25.1` (`74324ab`, bitstream unchanged): preserved wideband analog BBF / TIA / TX secondary filter and `0x3F6=0x03` across `rx/tx_rf_bandwidth=`, `TX_QUAD_CAL`, and `digital_self_test!` during `122.88 MSPS` overclock; recommended with OCH 1.1.1 |
| 1.5.0 | Synced firmware `v2026.12.25` (`4af2d43`, `CH32H417_IP` 1.3 `0x01030003` + `SDK_CMD_1.4_20261225_OC122_IQ8ALL`): all-mode 8-bit USB IQ (`iq8_all_modes=1`, single-channel FIFO deepened to `4096×96`) and AD9361 122.88 MSPS `1R1T` LVDS DDR overclock (`overclock_122m=1`); requires OCH 1.1.0+ |
| 1.4.3 | Added `/etc/libiio.ini` context attributes (`hw_model = OmniCore SDR`, `fw_version = v1.4.3`, and per-card unique `hw_serial` generated on first boot) so `iio_info -s` prints `<ip> (OmniCore SDR), serial=<sn>` for automatic discovery in SDR++ |
| 1.4.2 | Synced firmware `v2026.12.07` (`9468bff`, `CH32H417_IP` 1.3 `0x01030002` rev16): replaced RX `IQ8` floor truncation `[11:4]` with saturating round-half-to-even (`round12to8`), eliminating the ~`-45 dBFS` 0 Hz DC spike; pair with OCH 1.0.3+ for zero-bias 8-bit duplex |
| 1.4.1 | Synced firmware `v2026.12.03.1` (`c74f44d`, `CH32H417_IP` 1.3 `0x01030002`): calibrated `IDELAYE2` on all 38 CH32H417 UHSIF inputs (removing `ZHOLD_DELAY`), per-bit runtime auto-training, and hardware RX PRBS-32 check (`uhsif_train=1`); `omnicored` prevents preemption during training; `och uhsif-train` needs OCH 1.0.1+ |
| 1.4.0 | Synced firmware `v2026.12.02` (`SDK_CMD_1.3_20261202_HOP`): added `OC_HOP_ENGINE_AXI` 1.1 hardware fast hopping (10k/20k hops/s + live hot-switching), AD9361 FIR off by default; preinstalled `iperf3`; hopping needs OCH 0.9.0+ (recommended 0.9.1) |
| 1.3.1 | Blue OmniCore SDR ASCII banner after SSH login; single-line plain pre-auth banner (compatible with Linux/macOS clients) |
| 1.3.0 | Synced firmware `v2026.11.07.2`: framed USB transport, hardware timestamps, event coalescing, multi-board sync (`OC_SYNC_AXI`); enabled AD9361 `CLK_OUT` in device tree (matching `board_config.c`); requires OCH 0.6.0+ |
| 1.2.2 | Unified login account to `OmniCore` / `root` (UID 0); disabled legacy `root` login and removed old non-root user; preserved boot and SSH banners |
| 1.2.1 | Added the OCH OmniCore SDR ASCII banner to boot console, serial login, and SSH from unified source `configs/banner.txt` |
| 1.2.0 | `libiio` zero-copy (kernel + `iiod` patches, one `iiod` per connection, lowmem CMA); throughput raised 58 → 80 MB/s; 1R continuous 20 MSPS |
| 1.1.0 | OCH-priority preemption; `EBUSY` rejection; USB-mode RT scheduling and IRQ affinity; splice proxy; faster boot (OCH 24.7 → 16.6 s); power-loss safety; trimmed kernel; `FIRMWARE_LOCK` and bitstream traceability |
| 1.0.0 | Initial release: bare-metal SDK command firmware running on Linux with USB/OCH and `libiio` coexistence |
