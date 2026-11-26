# OmniCore SDR Linux

**English** · [简体中文](README.zh-CN.md)

**Linux for OmniCore SDR (Zynq-7020 + AD9361 + CH32H417 USB3)**: the bare-metal SDK command firmware runs unchanged in Linux user space, so USB3/OCH works exactly as it does on bare metal, and you also get an Ethernet libiio path that plugs straight into ADI ecosystem tools such as IIO Oscilloscope, GNU Radio, pyadi-iio, and MATLAB.

- Current version **1.3.1** (2026-11-07), matching firmware [OmniCore-SDR-Firmware v2026.11.07.2](https://github.com/Liren66/OmniCore-SDR-Firmware/releases/tag/v2026.11.07.2) (`ce7921c`, `SDK_CMD_1.2_20261107_SYNC`; FPGA `CH32H417_IP` 1.3 + `OC_SYNC_AXI` 1.0). The bitstream is the same as the bare-metal firmware.
- **USB transfer is framed and needs OmniCore Host 0.6.0 or later; multi-board sync (`och sync`) needs 0.7.0.** For older OCH (0.5.x and earlier), keep using the 1.2.2 image.
- One command (Docker) builds the full SD card image: U-Boot 2024.01 + ADI Linux 2023_R2 (6.1) + Debian 12 armhf.
- 1.3.0 has been verified on real boards from a freshly flashed card (USB3, hardware timestamps, single-board multi-board-sync loopback, and libiio all pass); results below and in [docs/TEST_RESULTS.md](docs/TEST_RESULTS.md) (in Chinese).

![System architecture](docs/images/architecture.svg)

## Contents

- [Main features](#main-features)
- [Highlights](#highlights)
- [Performance at a glance](#performance-at-a-glance)
- [Quick start](#quick-start) (flashing, boot, network, **login**)
- [Usage](#usage)
- [Building](#building)
- [Configuration](#configuration)
- [Test results](#test-results)
- [Notes](#notes)
- [Layout](#layout)
- [Version history](#version-history)
- [License](#license)

## Main features

- **USB3 / OCH identical to bare metal**: omnicored compiles the SDK's `console_commands/`, `platform_xilinx/`, the no-OS AD9361 driver, and the CH32H417_IP driver **unchanged**, replacing only the Xilinx BSP headers (`omnicored/shim/`):
  `Xil_In32/Out32`→`/dev/mem`, `XSpiPs`→spidev, `XGpioPs`→GPIO character device, `XScuGic`→UIO interrupts, `XUartNs550`→8250 tty, `XAdcPs`→kernel xadc. The OCH command protocol, framing, EVT, and overflow recovery are the same as bare metal; the `och` host tool needs no changes.
- **Framed transfer, hardware timestamps, and multi-board sync (1.3.0)**: same as bare-metal firmware v2026.11.07.2. Every 16 KiB USB block has a 16-byte header and a 64-bit sample time; time set from external / internal PPS, timed RX, timed TX; multi-board sync (10 MHz shared over a REF_OUT daisy chain, TRIG / AD9361_SYNC, AD9361 MCS, common time load, or a shared 10 MHz + PPS). omnicored accesses the sync IP `OC_SYNC_AXI` through `/dev/mem`; usage is in the [firmware docs](https://github.com/Liren66/OmniCore-SDR-Firmware/blob/main/docs/multi-board-sync.md).
- **Ethernet libiio**: standard ADI kernel drivers (ad9361 / cf_axi_adc / cf_axi_dds) + iiod on port 30431, mDNS advertising `_iio._tcp`, hostname `omnicore-sdr.local`. Both RX and TX (DDS DMA) work.
- **Automatic arbitration of the single AD9361**: USB mode by default at power-on; a libiio connection takes over automatically when USB is idle; any OCH command takes the AD9361 back.
- **Full SD card image**: boots from SD; on first boot it grows the rootfs to fill the card and generates SSH host keys and a fixed MAC.
- **Traceable**: firmware commit, bitstream sha256, and build date are written to `/etc/omnicore-sdr-release`; `omnicored -V` reports `bitstream bit-<first 12 hex digits of sha256>`; `system_info?` matches bare metal and reports `fpga=CH32H417_IP_0x01030001`.

## Highlights

### 1. OCH-first mode switching

![Mode switching](docs/images/mode-switch.svg)

- libiio can take over only when USB is idle (no streaming, no TX, no OCH command in the last 3 s); takeover takes about 2.0 s (of which about 1.4 s is AD9361 LVDS interface calibration). While USB is busy, a libiio client gets `Device or resource busy (16)` and USB streaming is unaffected.
- In IIO mode (or mid-switch), on **any OCH command**: the command is queued → all libiio clients are disconnected → the AD9361 is reclaimed (cold-start defaults; the FIR, RX correction, and LO source targets held in SDK memory are kept) → the queued commands run in order. Measured 1.4–2.1 s, within OCH's default 5 s timeout, so on the OCH side it just looks like that one command was a bit slow.
- `owner?` reports the current owner at any time: `owner=usb|libiio|switching clients=N iio=enabled och_preempt=1`.
- Driver bind/unbind runs in a worker thread, so the main loop keeps serving the CH32 serial link and VCXO during a switch.

### 2. libiio zero copy (1.2.0)

![Data path](docs/images/zero-copy.svg)

In 1.1.0, iiod used `write()` to copy byte by byte from **uncached** DMA memory into a local TCP socket, which omnicored's splice proxy then forwarded. CPU1 was saturated by copying and throughput stalled around 58 MB/s. 1.2.0 turns this into real zero copy:

- **Kernel patch** (`patches/linux/`): IIO DMA blocks are mapped to user space with `vm_insert_page`, so the pages can be handed to the network stack; a block is not returned to DMA or freed until the network stack releases those pages (the data has been ACKed by TCP), so retransmitted data stays correct.
- **iiod patch** (`patches/iiod/`, based on libiio v0.24): data in DMA blocks is attached directly to the socket with `vmsplice()` + `splice()`; `iiod -i` runs per connection; the device is checked for an existing owner before a buffer is opened.
- **omnicored**: the local proxy is gone; each libiio connection forks its own iiod with the connection as its stdin/stdout.
- **CMA in low memory** (`cma=128M@0-0x30000000` in `boot.cmd`): the GEM NIC is not HIGHDMA-capable, so high-memory pages would be copied again during GSO segmentation.

Result: +35% throughput, load on CPU1 (where iiod runs) drops from about 85% to about 20%, and the bottleneck becomes NIC interrupts and the Gigabit link itself.

### 3. Real-time behavior and boot time

- In USB mode the main loop runs `SCHED_FIFO 50` with `mlockall`, pinned to CPU1; the CH32/UART/SPI/PPS interrupts are pinned to CPU1 too, while Ethernet and SD interrupts stay on CPU0. IIO mode drops back to normal scheduling.
- omnicored does not wait for `basic.target` and starts as soon as journald is up; U-Boot does not wait; the Ethernet link negotiates early; unused timers are disabled. After reboot **OCH is usable in 16.7 s** (24.7 s in 1.0.0).

### 4. Power-loss protection

The kernel mounts the root partition read-only; after `systemd-fsck` (`fsck.repair=yes`) checks it, it is remounted read-write per fstab with `errors=remount-ro`. `/boot` (FAT) is normally read-only; `/tmp` and journald live in RAM. Pulling power at any time won't corrupt the system.

### 5. Slim kernel

Only hardware present on the board is kept: HDMI/DRM, framebuffer, sound, USB, cameras, wireless, and touchscreens are removed, and only the Realtek PHY driver remains. zImage 8.79 → 7.30 MB, modules 154 → 2. debugfs is kept (AD9361 IIO debug attributes such as `loopback` live there).

## Performance at a glance

| Item | Measured (1.3.0; 1.2.0 where noted) |
|---|---|
| USB3 (OCH bench, 30 s, same as bare metal) | 2T2R 12-bit 44 MSPS, 1T2R 58.5 MSPS, 2T1R 58 MSPS, 2RX 61.44 MSPS, 2T2R 8-bit 61.44 MSPS; 0 faults |
| libiio RX throughput (Ethernet) | Single RX (2 channels) 72–78 MB/s; dual RX (4 channels) 89–101 MB/s |
| **libiio single-RX continuous sample rate** | **20 MSPS stable** (1.3.0: 1 GiB continuous, 0 gaps; 1.2.0: 2 GiB); 21 MSPS also runs continuously but is near the limit; 22 MSPS cannot keep up (1.2.0) |
| libiio dual-RX continuous sample rate | 10 MSPS (0 gaps) |
| libiio takeover / OCH reclaim | About 2.3 s / 1.4 s (1.2.0: 2.0 s / 1.4–2.1 s) |
| Reboot to ready | OCH 16.4 s, ping 32.4 s, SSH 33.1 s, libiio 39.1 s |

![Throughput](docs/images/throughput.svg)

![Single-RX sample rate](docs/images/samplerate.svg)

> In IIO DMA, libiio samples take 16 bits per I/Q component (4 bytes per complex sample), so Ethernet tops out at about 20 MSPS for one RX and about 10 MSPS for two. For full rate (61.44 MSPS, 2×2), use USB3.
> Throughput also depends on the PC (the figures above are from Windows 11 with an Intel I219 Gigabit NIC).

![CPU load](docs/images/cpu-load.svg)

![Boot timeline](docs/images/boot-timeline.svg)

## Quick start

### 1. Flash the card

Prebuilt images are in [Releases](../../releases): `omnicore-sdr-1.3.1-sd.img.xz` (about 80 MB, 865 MiB uncompressed, grows to fill the card on first boot). Any SD card of 2 GB or more works.

```bash
sha256sum -c omnicore-sdr-1.3.1-sd.img.xz.sha256
xz -dc omnicore-sdr-1.3.1-sd.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
```

On Windows, pick the `.img.xz` directly in balenaEtcher or Rufus; no need to decompress first. Images you build yourself are at `out/omnicore-sdr-sd.img`.

### 2. Boot

DIP switch S3 controls MIO4: toward 3V3 = MIO[5:3]=110 = **SD boot**; the other side = QSPI boot (original bare-metal firmware). U-Boot loads `system_top.bit` with `fpga loadb`, then boots Linux.

The boot console shows the same **OmniCore SDR** ASCII banner as OCH, and so does the serial login prompt. SSH shows a one-line version before authentication; after login it shows the OmniCore SDR banner in **blue** with version, firmware, and kernel information.

> The pre-authentication SSH banner is not colored: the OpenSSH client on Linux / macOS escapes its control characters into literal `\033[...` text. The post-login `/etc/motd` is printed as is, so every client shows the colors.

<p align="center"><img src="docs/images/ssh-login.png" width="640" alt="SSH login: one-line version before authentication, blue OmniCore SDR banner after login"></p>

The first boot takes about 16 s longer (growing the rootfs, generating SSH host keys and a fixed MAC); OCH is not affected. After reflashing, the SSH host key changes, so remove the old entry on the PC first (`ssh-keygen -R 192.168.2.1`).

### 3. Network

- dhcpcd tries DHCP first; **if it gets no address within 5 s it uses `192.168.2.1/24`** (the Pluto convention). For a direct PC connection, set the PC NIC to `192.168.2.x/24` (for example `192.168.2.11`).
- When a DHCP address is obtained, 192.168.2.1 is not added (to avoid clashing with the router).
- mDNS: `omnicore-sdr.local`. The MAC address is generated randomly on first boot and then fixed for that card.

### 4. Login

| Method | Details |
|---|---|
| SSH | `ssh OmniCore@192.168.2.1` (or `OmniCore@omnicore-sdr.local`), port 22, password login allowed |
| Serial console | UART0 (MIO14/15, through FT2232 channel B, sharing the Type-C port with JTAG), 115200 8N1 |
| Account | `OmniCore` / `root` (user name is case-sensitive; UID 0, so it has administrator rights directly) |

Only `OmniCore` can log in; its home directory is `/root`. The old `OmniCore-SDR` user has been removed. A locked `root` entry with no login shell is kept internally for Debian compatibility; you cannot log in as `root`. After login, `whoami` shows `OmniCore` and `id -u` is `0`, so you can manage the system without sudo.

> **Change the default password soon** (`passwd`), or add your public key and turn off password login (`PasswordAuthentication no` in `/etc/ssh/sshd_config`).

Version information: `cat /etc/omnicore-sdr-release`, `uname -r` (`6.1.70-OmniCore-SDR`), `omnicored -V`.

## Usage

### OCH (USB3)

Exactly the same as with the bare-metal firmware (needs OCH 0.6.0 or later), for example:

```bash
och info
och selftest
och bench --rx --tx --channels 1,2 --sample-rate 30.72M --seconds 10
och get system.info          # firmware=SDK_CMD_1.2_20261107_SYNC, fpga=CH32H417_IP_0x01030001, console_rx=irq
och sync --devices M,S1      # multi-board sync (OCH 0.7.0); on a single board, self-test with och sync --loopback --no-mcs
```

Multi-board sync and hardware timestamps work only in USB (OCH) mode; the time base is not guaranteed continuous while libiio has control, so resync after switching back to USB.

### libiio (Ethernet)

```bash
iio_info -u ip:192.168.2.1
iio_attr -u ip:192.168.2.1 -c ad9361-phy RX_LO frequency 2400000000
iio_attr -u ip:192.168.2.1 -i -c ad9361-phy voltage0 sampling_frequency 20000000
iio_readdev -u ip:192.168.2.1 -b 1048576 -s 20000000 cf-ad9361-lpc voltage0 voltage1 > rx.bin
```

In GNU Radio / pyadi-iio / IIO Oscilloscope, use the URI `ip:192.168.2.1`.

- The first connection waits about 2 s while it takes over the AD9361 (libiio's default 5 s timeout is enough); each new connection after that takes about 0.1 s.
- TX attenuation starts at 89.75 dB (muted); set `hardwaregain` from libiio before transmitting.
- 5 s after the last client disconnects, the board switches back to USB mode; RF settings return to cold-start defaults, and OCH sends them again when it opens the device.
- If you don't need libiio, set `iio_enable = 0` in the configuration.

### Logs

```bash
journalctl -u omnicored -f     # time taken by each switch, RF init time, and SPI transfer counts
```

journald is kept in memory only (`Storage=volatile`) and does not survive a reboot.

## Building

You need Docker (no Xilinx tools, no cross compiler on the host). Put the firmware repository next to this one:

```text
OminCore-SDR-LINUX/
├── OmniCore-SDR-Firmware/   # git clone https://github.com/Liren66/OmniCore-SDR-Firmware
└── omnicore-linux/          # this repository
```

```bash
cd omnicore-linux
./build.sh                       # all stages -> out/omnicore-sdr-sd.img
./build.sh kernel                # kernel only
./build.sh rootfs image          # redo rootfs and image only
./build.sh clean                 # remove build/ and out/
```

- Stages: `uboot kernel dtb omnicored rootfs image`.
- Environment variables:
  - `FIRMWARE_DIR`: defaults to `../OmniCore-SDR-Firmware`.
  - `APT_MIRROR`: defaults to `mirrors.ustc.edu.cn`.
  - `JOBS`: number of parallel build jobs.
  - `STRICT_FIRMWARE=1`: fail if the firmware commit differs from `FIRMWARE_LOCK` (by default it only warns).
- The build scripts fetch sources into `.cache/`: ADI Linux `2023_R2`, U-Boot `v2024.01`, libiio `v0.24`. `patches/linux/` and `patches/iiod/` are applied automatically, skipping patches already applied. After changing a patch, restore the cache first, for example `git -C .cache/linux checkout -- .`.
- The rootfs stage needs qemu-arm binfmt; `build.sh` registers it automatically (until the host reboots).

Outputs are in `out/`:

| File | Description |
|---|---|
| `omnicore-sdr-sd.img` (+`.sha256`) | Full card image: p1 FAT32 BOOT 256 MiB, p2 ext4 rootfs |
| `boot/` | BOOT partition files: `BOOT.bin` (U-Boot SPL + ps7_init) `u-boot.img` `boot.scr` `zImage` `devicetree.dtb` `system_top.bit` |

Component versions:
- U-Boot v2024.01: the SPL uses `ps7_init_gpl.c` from the firmware repository directly; no FSBL needed.
- ADI Linux 2023_R2 (6.1.70), plus `patches/linux`.
- Debian 12 bookworm armhf, libiio 0.24.
- iiod: libiio v0.24 plus `patches/iiod`, cross-compiled and installed at `/usr/local/sbin/iiod`.

## Configuration

`/etc/omnicore/omnicored.conf`:

| Key | Default | Description |
|---|---|---|
| `tty` | `/dev/ttyS1` | PL UART16550 (CH32 command link, 3.125 MBd) |
| `spi_hz` | 2604166 | SPI clock in USB mode; 0 = same as bare metal (651 kHz). 2.6 MHz matches the kernel driver |
| `iio_enable` | 1 | 0 = USB/OCH only, don't listen for libiio |
| `listen_port` | 30431 | libiio port |
| `iiod` | `/usr/local/sbin/iiod` | iiod run per connection; Debian's `/usr/sbin/iiod` also works, but without zero copy |
| `quiet_ms` | 3000 | How long after the last OCH command before libiio may take over |
| `grace_ms` | 5000 | How long after all libiio clients disconnect before switching back to USB |
| `och_preempt` | 1 | OCH commands reclaim the AD9361; 0 = reply `ERR busy owner=libiio` |
| `rt_priority` | 50 | SCHED_FIFO priority of the USB-mode main loop; 0 = normal scheduling |
| `cpu` / `irq_cpu` | 1 / 1 | CPU for the main loop (and iiod) / CPU for CH32, UART, SPI, and PPS interrupts; -1 = no pinning |

After editing, run `systemctl restart omnicored`.

## Test results

All measured on real boards (PC: Windows 11, libiio 0.24). 1.3.0 was verified end to end from a freshly flashed card (OCH 0.7.0); first-boot data is from 1.2.0 (OCH 0.4.8). Detailed data, methods, and past results are in **[docs/TEST_RESULTS.md](docs/TEST_RESULTS.md)** (in Chinese); test scripts are in [tests/](tests/).

| Item | Result |
|---|---|
| First boot | Pass: grow / keys / MAC done in 15.8 s, OCH usable at kernel time 8.6 s, no failed units |
| Reboot to ready | OCH 16.4 s, ping 32.4 s, SSH 33.1 s, libiio 39.1 s |
| USB self-test (RX PRBS / TX loopback) | Pass |
| USB 60 s full duplex | 184.5 MB/s (30.72M 12-bit) / 245.9 MB/s (61.44M 8-bit), 0 samples lost, 0 errors |
| USB3 throughput limits (30 s) | 2T2R 12-bit 44, 1T2R 58.5, 2T1R 58, 2RX 61.44, 2T2R 8-bit 61.44 MSPS, 0 faults (same as bare metal) |
| Hardware timestamps / single-board multi-board-sync loopback | `hw_timestamp_test` passes; `och sync --loopback --no-mcs` time load and interval exact |
| libiio takeover / OCH reclaim | 2.02–2.06 s / 1.38–2.03 s |
| libiio connect while USB is streaming | Refused with error 16 (EBUSY); streaming unaffected |
| libiio throughput | Single RX 72–74 MB/s, dual RX 75–81 MB/s |
| Data integrity (TX→RX digital loopback counter, per sample) | 0 errors |
| IIO TX two-tone loopback | Pass |
| 10-round switching soak (takeover → capture → OCH reclaim → self-test → USB streaming) | 10/10 pass (takeover 2.01–2.06 s, OCH reclaim 1.83–2.06 s) |
| Two clients reading the same device at once | The later one gets EBUSY; the first is unaffected |
| Robustness (killing clients mid-stream, repeatedly creating and destroying buffers) | No kernel warnings; all CMA returned |

**About the occasional failed switching round**: when streaming starts right after switching from libiio back to USB, a few RX overflows sometimes appear at the start; the firmware resyncs automatically, usually within 1 s. The test script counts "recovery longer than 1 s" as a failure, so the soak occasionally has a failed round (about 0–2/10 across runs). This has been present since 1.0.0 and is unrelated to the Linux-side changes (alternating new and old user space on the same kernel gives similar counts); it does not affect later streaming and is expected.

## Notes

- Power-on to OCH ready takes a dozen or so seconds (Linux boot), versus about 1 s on bare metal. `och info` times out during that window; just wait.
- The kernel initializes the AD9361 once from the device tree at boot; omnicored then takes over and resets and re-initializes it following the SDK flow.
  - The AD9361 settings in the device tree match `board_config.c`: LVDS, `rx_data_delay=4`, `tx_fb_clock_delay=7`, `lvds_invert` 0xFF/0x0F, DCXO 8/5920.
- An OCH program that has the device open but sends no command for longer than `quiet_ms` can be taken over by libiio. Its next command reclaims the AD9361, but RF settings it sent earlier have reverted to cold-start defaults.
- Each libiio connection is its own iiod process, so two clients cannot stream from the same device at once (the later one gets EBUSY). A single client's context connection and its RX and TX buffer connections don't interfere with each other.
- The Ethernet PHY is an RTL8211FD (`phy-mode = "rgmii-id"`); PHYRSTB is tied to PS_POR#, so no GPIO reset is needed.
- The SD card goes through a TXS0108 level shifter with no card detect: U-Boot and Linux both limit the SD clock to 25 MHz and disable 1.8 V signaling.
- The QSPI W25Q256 (32 MB) is `/dev/mtd0` under Linux.
- The board has no RTC and the image has no NTP client, so the system clock is wrong; when reading logs, go by monotonic time (`journalctl -o short-monotonic`).

## Layout

```text
build.sh                   Host entry point (docker build + run)
VERSION / FIRMWARE_LOCK    This repository's version / verified firmware commit
docker/Dockerfile          Build environment (Debian bookworm + ARM cross toolchain + debootstrap/qemu)
scripts/                   build-all.sh / rootfs.sh / build-iiod.sh / image.sh / version-files.sh
patches/linux/             Kernel patch: IIO DMA block zero copy
patches/iiod/              iiod patch: zero-copy send, per-connection mode, owner check
dts/                       Linux device tree; dts/u-boot/ U-Boot device tree
configs/                   kernel.fragment / uboot.fragment / boot.cmd
omnicored/                 Daemon: omnicored.c (arbitration + per-connection iiod) hal.c hal_tty.c shim/ (BSP header replacements)
rootfs-overlay/            systemd units, dhcpcd, avahi, omnicored.conf, first-boot script
tests/                     On-board test scripts (PowerShell + Python, run on a Windows PC)
docs/                      Test results, figures (generated by docs/images/make_figures.py)
```

## License

Original code, scripts, configuration, and documentation in this project that the copyright holders can license themselves, and that are not marked otherwise, are released under
**GNU General Public License v3.0 only (SPDX: `GPL-3.0-only`)**.
See [LICENSE](LICENSE) for the full text, and the [third-party and component notices](THIRD_PARTY_NOTICES.md) for which terms apply to what.

The device trees keep their original GPL v2 / GPL v2-or-later notices; the Linux kernel and iiod patches follow the corresponding upstream licenses.
U-Boot, ADI Linux, libiio, and Debian packages pulled in at build time, as well as the SDK, drivers, and bitstream from the Firmware repository,
all keep their own license terms. This project's GPL-3.0 notice does not replace those terms, and does not mean that the full card image or the combined
`omnicored` is licensed under GPL-3.0 as a whole, or that license compatibility of every dependency has been confirmed.

## Version history

| Version | Changes |
|---|---|
| 1.3.1 | Show the OmniCore SDR banner in blue after SSH login; the pre-authentication banner is now a one-line version (works with Linux / macOS clients) |
| 1.3.0 | Follow firmware v2026.11.07.2: framed USB transfer, hardware timestamps, event coalescing, multi-board sync (`OC_SYNC_AXI`); enable AD9361 CLK_OUT in the device tree (matching `board_config.c`); needs OCH 0.6.0+ |
| 1.2.2 | Single login account `OmniCore` / `root` (UID 0); old root login disabled and old regular user removed; boot and SSH banners kept |
| 1.2.1 | Boot, serial login, and SSH show the same OmniCore SDR ASCII banner as OCH; single banner source file `configs/banner.txt` |
| 1.2.0 | libiio zero copy (kernel + iiod patches, one iiod per connection, low-memory CMA); libiio throughput 58 → 80 MB/s; single RX continuous at 20 MSPS |
| 1.1.0 | OCH-first preemption; EBUSY refusal; real-time scheduling and IRQ pinning in USB mode; splice proxy; faster boot (OCH 24.7 → 16.6 s); power-loss protection; slim kernel; FIRMWARE_LOCK and bitstream traceability |
| 1.0.0 | First release: SDK command firmware on Linux, with USB/OCH and libiio side by side |
