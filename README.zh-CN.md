# OmniCore SDR Linux

[English](README.md) · **简体中文**

**OmniCore SDR（Zynq-7020 + AD9361 + CH32H417 USB3）的 Linux 系统**：把原来的裸机 SDK 命令固件原样搬到 Linux 用户态运行，USB3/OCH 的使用方式与裸机完全一致，同时多出一条以太网 libiio 通路，可以直接接 SDR++、IIO Oscilloscope、GNU Radio、pyadi-iio、MATLAB 等生态工具。

- 当前版本 **1.6.0**（2026-12-29），对应固件 [OmniCore-SDR-Firmware v2026.12.29](https://github.com/Liren66/OmniCore-SDR-Firmware/releases/tag/v2026.12.29)（`a9270f4`，`bit-9f77092d32c6`，`SDK_CMD_1.4_20261225_OC122_IQ8ALL`；FPGA `CH32H417_IP` 1.3 `0x01030003` + `OC_SYNC_AXI` 1.0 + `OC_HOP_ENGINE_AXI` 1.1 + `axi_ad9361` 硬件双门控 IQ8），bitstream 与裸机固件相同；**以太网 `libiio` 新增 8-bit IQ 模式**（`iq_mode` sysfs `16bit`/`8bit`，千兆网口连续零断档采样率达 **1R 50.0 MSPS / 2R 25.0 MSPS**），并将 Linux 内核 `ad9361` 驱动的**内部本振范围拓展至 `47 MHz – 6.2 GHz`**（与 USB 3.0 `omnicored` 模式一致，移植 `v2026.12.26` 全部 4 项 RFPLL 修复）。
- **USB 传输为成帧格式，需要 OmniCore Host 0.6.0 及以上；多板同步 `och sync` 需要 0.7.0；硬件跳频功能需要 0.9.0+；UHSIF 自动训练 `och uhsif-train` 需要 1.0.1+；8-bit 零直流偏置收发推荐 1.0.3+；全模式 8-bit USB IQ 与 122.88 MSPS 1R1T 超频需要 1.1.0+（`1.1.1+` 修复超频宽带 BBF 顺序；`47 MHz – 6.2 GHz` 内部 LO 需 `1.1.2+`；常规采样率自动抽取/插值 FIR 推荐 [OmniCore Host 1.1.3](https://github.com/Liren66/OmniCore-SDR-Host/releases/tag/v1.1.3)）。** 镜像内置 `iperf3` 便于千兆网口吞吐测试；旧版 OCH（0.5.x 及以前）请继续使用 1.2.2 镜像。
- 一条命令（Docker）编出整卡镜像：U-Boot 2024.01 + ADI Linux 2023_R2（6.1）+ Debian 12 armhf。
- 1.3.0 已完成实板刷卡验证（USB3、硬件时间戳、多板同步单板回环、libiio 全部通过），测试结果见下文和 [docs/TEST_RESULTS.md](docs/TEST_RESULTS.md)。

![系统架构](docs/images/architecture.svg)

## 目录

- [主要功能](#主要功能)
- [特色功能](#特色功能)
- [性能一览](#性能一览)
- [快速开始](#快速开始)（刷卡、启动、网络、**登录方式**）
- [使用](#使用)
- [编译](#编译)
- [配置](#配置)
- [测试结果](#测试结果)
- [注意事项](#注意事项)
- [目录结构](#目录结构)
- [致谢](#致谢)
- [许可证](#许可证)
- [版本历史](#版本历史)

## 主要功能

- **USB3 / OCH 与裸机一致**：omnicored 把 SDK 的 `console_commands/`、`platform_xilinx/`、no-OS AD9361 驱动和 CH32H417_IP 驱动**原样编译**，只替换 Xilinx BSP 头文件（`omnicored/shim/`）：
  `Xil_In32/Out32`→`/dev/mem`，`XSpiPs`→spidev，`XGpioPs`→GPIO 字符设备，`XScuGic`→UIO 中断，`XUartNs550`→8250 tty，`XAdcPs`→内核 xadc。OCH 命令协议、封装、EVT、溢出恢复都与裸机相同，`och` 主机工具无需任何修改。
- **成帧传输、硬件时间戳与多板同步（1.3.0）**：与裸机固件 v2026.11.07.2 相同。每个 16 KiB USB 块带 16 字节头和 64 位样点时间；外部 / 内部 PPS 对时、定时 RX、定时 TX；多板同步（REF_OUT 菊花链共享 10 MHz、TRIG / AD9361_SYNC、AD9361 MCS、公共时间装载，或公共 10 MHz + PPS）。同步 IP `OC_SYNC_AXI` 由 omnicored 经 `/dev/mem` 访问，用法见 [固件文档](https://github.com/Liren66/OmniCore-SDR-Firmware/blob/main/docs/multi-board-sync.md)。
- **以太网 libiio 8-bit IQ 模式与 `47 MHz – 6.2 GHz` 本振拓展（1.6.0）**：同步固件 v2026.12.29（`bit-9f77092d32c6`），在 `cf-ad9361-lpc` 与 `cf-ad9361-dds-core-lpc` 新增粘性 sysfs 属性 `iq_mode`（`16bit` / `8bit`，`iq_mode_available`）与 `0x05`（`voltage0 + voltage2`）扫描掩码，由 FPGA 双门控（`iq8_en && en_i && !en_q`）保护 16-bit 客户端不受影响，RX 采用对称奇偶舍入 `round12to8`，千兆网口连续零断档采样率达 **1R 50.0 MSPS / 2R 25.0 MSPS**；同时将全部 4 项 RFPLL 修复与 **`47 MHz – 6.2 GHz`** 内部本振范围移植至 Linux 内核 `ad9361` 驱动。
- **全模式 8-bit USB IQ 与 122.88 MSPS 1R1T 超频（1.5.0）**：同步固件 v2026.12.25（`CH32H417_IP` 1.3 `0x01030003` + `SDK_CMD_1.4_20261225_OC122_IQ8ALL`），单通道 FIFO 深化至 `4096×96`，全面支持 `1R/1T/2R/2T/1T1R/2R1T/2T1R/2T2R` 全模式 8-bit USB IQ（`iq8_all_modes=1`）及 AD9361 单通道 `1R1T` 122.88 MSPS LVDS DDR 超频（`overclock_122m=1`），配合 [OmniCore Host 1.1.0](https://github.com/Liren66/OmniCore-SDR-Host/releases/tag/v1.1.0) 使用。
- **8-bit RX `IQ8` 对称奇偶舍入（1.4.2）**：同步固件 v2026.12.07（`CH32H417_IP` 1.3 `0x01030002` rev16），将 8-bit 接收 12→8 压缩由直接截断 `[11:4]` 改为饱和奇偶舍入（`round12to8`），消除约 `-45 dBFS`（`+30 dB`）的虚假 0 Hz 直流尖峰；配合 OmniCore Host 1.0.3 可实现 8-bit 全双工收发零直流偏置。
- **UHSIF `IDELAYE2` 校准与逐位自动训练（1.4.1）**：同步固件 v2026.12.03.1（`CH32H417_IP` 1.3 `0x01030002`），全 38 路 CH32H417 UHSIF 输入接入 200 MHz `IDELAYCTRL` 校准 `IDELAYE2`（消除 `ZHOLD_DELAY`），支持运行时全局及逐位 `IDELAYE2` 自动训练与硬件 RX PRBS-32 校验（`uhsif_train=1`，默认保持抽头 `24`）；`omnicored` 在训练期间阻止 `libiio` 抢占。
- **硬件高速跳频与默认关闭 FIR（1.4.0）**：集成固件 v2026.12.02 的 `OC_HOP_ENGINE_AXI` v1.1（`0x43C40000`，由 omnicored 经 `/dev/mem` 访问）及 `sdr_hop` 命令，支持 70 MHz–6 GHz 样点精确同步跳频（单向最高 20,000 跳/秒、双向 FDD 最高 10,000 跳/秒，支持不停流热切换）；启动时默认关闭 AD9361 内部可编程 FIR，并在硬件跳频占用 PL SPI MUX 期间阻止 libiio 抢占。
- **以太网工具内置 `iperf3`**：支持直接运行 `iperf3 -s` / `iperf3 -c` 排查千兆以太网链路吞吐。
- **以太网 libiio**：标准 ADI 内核驱动（ad9361 / cf_axi_adc / cf_axi_dds）+ iiod，端口 30431，mDNS 广播 `_iio._tcp`（主机名 `omnicore-sdr.local`），`/etc/libiio.ini` 上报 `hw_model = OmniCore SDR` 与每卡唯一 `hw_serial`（`iio_info -s` 与 SDR++ 可直接自动识别为 `OmniCore SDR`）。RX、TX（DDS DMA）都可用。
- **同一颗 AD9361 自动仲裁**：上电默认 USB 模式；USB 空闲时 libiio 连接自动接管；任何 OCH 命令都能把 AD9361 收回来。
- **整卡镜像**：SD 卡启动，首次启动自动把 rootfs 扩展到整卡、生成 SSH 主机密钥、固定 MAC 和唯一 libiio 序列号。
- **可追溯**：固件提交、bitstream sha256、构建日期写进 `/etc/omnicore-sdr-release`，`omnicored -V` 报告 `bitstream bit-<sha256 前 12 位>`；`system_info?` 与裸机一致，报告 `fpga=CH32H417_IP_0x01030003`。

## 特色功能

### 1. OCH 优先的模式切换

![模式切换](docs/images/mode-switch.svg)

- libiio 只能在 USB 空闲（无推流、无 TX、3 s 内无 OCH 命令）时接管，约 2.0 s（其中 AD9361 LVDS 接口校准约 1.4 s）。USB 正忙时 libiio 客户端收到 `Device or resource busy (16)`，USB 推流不受任何影响。
- IIO 模式（或切换途中）收到 **任何 OCH 命令**：命令先排队 → 断开所有 libiio 客户端 → 收回 AD9361（冷启动默认参数，SDK 内存中的 FIR/RX 校正/LO 源目标保留）→ 按顺序执行排队的命令。实测 1.4–2.1 s，在 OCH 默认 5 s 超时之内，OCH 端看起来只是这一条命令慢了一点。
- `owner?` 命令随时可查当前归属：`owner=usb|libiio|switching clients=N iio=enabled och_preempt=1`。
- 驱动绑定/解绑在工作线程里做，切换期间主循环照常服务 CH32 串口和 VCXO。

### 2. libiio 零拷贝（1.2.0）

![数据路径](docs/images/zero-copy.svg)

1.1.0 的数据路径是：iiod 用 `write()` 从**不可缓存**的 DMA 内存逐字节拷进本地 TCP，再由 omnicored 的 splice 代理转发。CPU1 被拷贝占满，吞吐卡在 58 MB/s 左右。1.2.0 把这条路径改成了真正的零拷贝：

- **内核补丁**（`patches/linux/`）：IIO DMA 块改用 `vm_insert_page` 映射给用户态，页可以交给网络栈；在网络栈释放这些页（数据被 TCP 确认）之前，不把块交回 DMA、也不释放，保证重传数据正确。
- **iiod 补丁**（`patches/iiod/`，基于 libiio v0.24）：数据在 DMA 块里时用 `vmsplice()` + `splice()` 直接挂进 socket；`iiod -i` 可以按连接运行；打开缓冲区前先检查设备是否被占用。
- **omnicored**：去掉本地代理，每个 libiio 连接 fork 一个 iiod，连接直接作为它的 stdin/stdout。
- **CMA 放在低端内存**（`boot.cmd` 的 `cma=128M@0-0x30000000`）：GEM 网卡没有 HIGHDMA 能力，高端内存的页会在 GSO 分段时被再拷一遍。

结果：吞吐 +35%，iiod 所在 CPU1 的负载从约 85% 降到约 20%，瓶颈变成网卡中断和千兆链路本身。

### 3. 实时性与启动时间

- USB 模式主循环 `SCHED_FIFO 50`、`mlockall`、绑 CPU1；CH32/UART/SPI/PPS 中断也绑 CPU1，网口和 SD 中断留在 CPU0。IIO 模式降回普通调度。
- omnicored 不等 `basic.target`，journald 起来就启动；U-Boot 不等待；网口提前自协商；关掉了没用的定时任务。重启后 **OCH 16.7 s 可用**（1.0.0 为 24.7 s）。

### 4. 掉电保护

内核以只读挂载根分区，`systemd-fsck`（`fsck.repair=yes`）检查后再按 fstab 挂成可写，`errors=remount-ro`；`/boot`（FAT）平时只读；`/tmp` 和 journald 在内存里。板子随时断电都不会写坏系统。

### 5. 精简内核

只保留板上存在的硬件：去掉 HDMI/DRM、FB、声卡、USB、摄像头、无线、触摸屏，PHY 只留 Realtek。zImage 8.79 → 7.30 MB，模块 154 → 2 个。保留 debugfs（AD9361 的 IIO 调试属性如 `loopback` 在 debugfs 里）。

## 性能一览

| 项目 | 实测（1.4.3 复测，其余来自 1.3.0 / 1.2.0） |
|---|---|
| USB3（OCH bench，30 s，与裸机相同） | 2T2R 12 bit 44 MSPS、1T2R 58.5 MSPS、2T1R 58 MSPS、2RX 61.44 MSPS、2T2R 8 bit 61.44 MSPS；0 故障 |
| libiio RX 吞吐（以太网，1.4.3） | `iio_throughput` 32M 样点：单路 85.6–90.5 MB/s、双路 96.8–100.4 MB/s；1 GiB 连续采集最高 **105.1 MB/s** |
| **libiio 单路 RX 连续采样率（1.4.3）** | **27.0 MSPS 稳定**（1 GiB / 256 块连续 0 断档，实测 105.1 MB/s）；28.0 MSPS 出现 184 次断档（吞吐封顶 105.7 MB/s） |
| **libiio 双路 RX 连续采样率（1.4.3）** | **13.5 MSPS 稳定**（1 GiB / 128 块连续 0 断档，实测 104.3 MB/s）；14.0 MSPS 出现 50 次断档（105.2 MB/s） |
| **libiio 单路 RX 8-bit 连续采样率（1.6.0）** | **50.0 MSPS 稳定**（134.2 MB，0 误码 / 0 断档）；52.0 MSPS 出现 10 次断档 |
| **libiio 双路 RX 8-bit 连续采样率（1.6.0）** | **25.0 MSPS 稳定**（134.2 MB，0 误码 / 0 断档）；26.0 MSPS 出现 2 次断档 |
| libiio 接管 / OCH 抢回 | 约 2.3 s / 1.4 s（1.2.0：2.0 s / 1.4–2.1 s） |
| 重启到可用 | OCH 16.4 s，ping 32.4 s，SSH 33.1 s，libiio 39.1 s |

![吞吐](docs/images/throughput.svg)

![单路采样率](docs/images/samplerate.svg)

> libiio 默认 16-bit 模式下每个 I/Q 分量占 16 bit（单路复样点 4 字节、双路 8 字节），千兆以太网有效负载上限约 108 MB/s（864 Mbps），单路连续无丢样上限约 **27 MSPS**、双路约 **13.5 MSPS**（SDR++ 等实时解调软件因缓冲区较小建议日常使用 20–25 MSPS）；开启 `iq_mode=8bit` 后样点带宽减半（单路 2 字节、双路 4 字节），实测连续零断档上限提升至单路 **50.0 MSPS**、双路 **25.0 MSPS**。需要满速率（61.44 MSPS、2×2）时请走 USB3。
> 吞吐与 PC 端网卡及 libiio 版本有关（1.4.3 数据为 Windows 11 + 千兆网卡 + libiio 0.26 实测；1.2.0 基线为 Windows 11 + Intel I219 + libiio 0.24）。

![CPU 负载](docs/images/cpu-load.svg)

![启动时间](docs/images/boot-timeline.svg)

## 快速开始

### 1. 刷卡

现成镜像在 [Releases](../../releases) 里：`omnicore-sdr-1.6.0-sd.img.xz`（约 78 MB，解压后 866 MiB，首次启动自动扩展到整卡），≥ 2 GB 的 SD 卡即可。

```bash
sha256sum -c omnicore-sdr-1.6.0-sd.img.xz.sha256
xz -dc omnicore-sdr-1.6.0-sd.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
```

Windows 用 balenaEtcher 或 Rufus 直接选 `.img.xz` 写入即可，不用先解压。自己编译的镜像在 `out/omnicore-sdr-sd.img`。

### 2. 启动

拨码开关 S3 控制 MIO4：拨到 3V3 一侧 = MIO[5:3]=110 = **SD 启动**；另一侧 = QSPI 启动（原裸机固件）。U-Boot 先 `fpga loadb` 加载 `system_top.bit`，再启动 Linux。

启动串口会显示与 OCH 相同的 **OmniCore SDR** ASCII 标识，串口登录提示也会显示。SSH 连接认证前显示一行版本；登录后以**蓝色**显示 OmniCore SDR 标识，并附版本、固件和内核信息。

> 认证前的 SSH 横幅不加颜色：Linux / macOS 的 OpenSSH 客户端会把其中的控制字符转义成 `\033[...` 文本。登录后的 `/etc/motd` 原样输出，所有客户端都能显示颜色。

首次启动会多花约 16 s（扩展 rootfs、生成 SSH 主机密钥和固定 MAC），OCH 不受影响。重新刷卡后 SSH 主机密钥会变，PC 端需先删除旧记录（`ssh-keygen -R 192.168.2.1`）。

### 3. 网络

- dhcpcd 先尝试 DHCP，**5 s 内拿不到地址则使用 `192.168.2.1/24`**（Pluto 习惯）。直连 PC 时把 PC 网卡设成 `192.168.2.x/24`（例如 `192.168.2.11`）。
- 拿到 DHCP 地址时不会再挂 192.168.2.1（避免与路由器冲突）。
- mDNS：`omnicore-sdr.local`。MAC 地址首次启动随机生成后固定在该卡上。

### 4. 登录方式

| 方式 | 说明 |
|---|---|
| SSH | `ssh OmniCore@192.168.2.1`（或 `OmniCore@omnicore-sdr.local`），端口 22，允许密码登录 |
| 串口控制台 | UART0（MIO14/15，经 FT2232 B 通道，与 JTAG 共用 Type-C），115200 8N1 |
| 账号 | `OmniCore` / `root`（用户名区分大小写，UID 0，直接拥有管理员权限） |

仅 `OmniCore` 可登录，主目录为 `/root`；旧的 `OmniCore-SDR` 用户已移除。系统内部保留锁定且无登录 shell 的 `root` 记录以兼容 Debian，不能使用 `root` 登录。登录后 `whoami` 显示 `OmniCore`，`id -u` 为 `0`，无需 sudo 即可管理系统。

> **请尽快修改默认密码**（`passwd`），或者放入公钥后关闭密码登录（`/etc/ssh/sshd_config` 的 `PasswordAuthentication no`）。

版本信息：`cat /etc/omnicore-sdr-release`、`uname -r`（`6.1.70-OmniCore-SDR`）、`omnicored -V`。

## 使用

### OCH（USB3）

与裸机固件完全相同（需要 OCH 0.6.0 及以上），例如：

```bash
och info
och selftest
och bench --rx --tx --channels 1,2 --sample-rate 30.72M --seconds 10
och get system.info          # firmware=SDK_CMD_1.4_20261225_OC122_IQ8ALL、fpga=CH32H417_IP_0x01030003、console_rx=irq
och sync --devices M,S1      # 多板同步（OCH 0.7.0），单板可用 och sync --loopback --no-mcs 自测
```

多板同步、硬件时间戳只在 USB（OCH）模式下工作；libiio 接管期间时间基准不保证连续，切回 USB 后需重新同步。

### libiio（以太网）

```bash
iio_info -u ip:192.168.2.1
iio_attr -u ip:192.168.2.1 -c ad9361-phy RX_LO frequency 2400000000
iio_attr -u ip:192.168.2.1 -i -c ad9361-phy voltage0 sampling_frequency 20000000
iio_readdev -u ip:192.168.2.1 -b 1048576 -s 20000000 cf-ad9361-lpc voltage0 voltage1 > rx.bin
```

**8-bit IQ 模式（1.6.0+）**：在 RX/TX 上设置 `iq_mode` 为 `8bit` 并只启用 I 通道名（1R 用 `voltage0`，2R 用 `voltage0 voltage2`），数据以交错有符号 `int8 [I, Q]` 打包传输：

```bash
iio_attr -u ip:192.168.2.1 -d cf-ad9361-lpc iq_mode 8bit
iio_readdev -u ip:192.168.2.1 -b 1048576 -s 50000000 cf-ad9361-lpc voltage0 > rx_1r_i8.bin
iio_readdev -u ip:192.168.2.1 -b 1048576 -s 25000000 cf-ad9361-lpc voltage0 voltage2 > rx_2r_i8.bin
iio_attr -u ip:192.168.2.1 -d cf-ad9361-dds-core-lpc iq_mode 8bit   # TX 端同理
```

GNU Radio / pyadi-iio / IIO Oscilloscope 的 URI 都填 `ip:192.168.2.1`。

- 第一次连接要等约 2 s 接管 AD9361（libiio 默认超时 5 s，够用）；之后每个新连接约 0.1 s。
- TX 衰减初值为 89.75 dB（静音），发射前需在 libiio 端设置 `hardwaregain`。
- 最后一个客户端断开 5 s 后自动切回 USB 模式；RF 参数恢复为冷启动默认值，OCH 打开设备时会重新下发。
- 不需要 libiio 时可在配置里设 `iio_enable = 0`。

### 查看日志

```bash
journalctl -u omnicored -f     # 每次切换的耗时、RF 初始化耗时和 SPI 传输次数
```

journald 只存在内存里（`Storage=volatile`），重启后不保留。

## 编译

需要 Docker（不需要 Xilinx 工具，不需要在主机上装交叉编译器）。把固件仓库放在旁边：

```text
OminCore-SDR-LINUX/
├── OmniCore-SDR-Firmware/   # git clone https://github.com/Liren66/OmniCore-SDR-Firmware
└── omnicore-linux/          # 本仓库
```

```bash
cd omnicore-linux
./build.sh                       # 全部阶段 -> out/omnicore-sdr-sd.img
./build.sh kernel                # 只编内核
./build.sh rootfs image          # 只重做 rootfs 和镜像
./build.sh clean                 # 删除 build/ 和 out/
```

- 阶段：`uboot kernel dtb omnicored rootfs image`。
- 环境变量：
  - `FIRMWARE_DIR`：默认 `../OmniCore-SDR-Firmware`。
  - `APT_MIRROR`：默认 `mirrors.ustc.edu.cn`。
  - `JOBS`：并行编译数。
  - `STRICT_FIRMWARE=1`：固件提交与 `FIRMWARE_LOCK` 不一致时直接失败（默认只告警）。
- 源码由构建脚本自动拉取到 `.cache/`：ADI Linux `2023_R2`、U-Boot `v2024.01`、libiio `v0.24`。`patches/linux/` 和 `patches/iiod/` 会自动打上，已经打过的补丁会跳过。修改补丁后需要先还原缓存，例如 `git -C .cache/linux checkout -- .`。
- rootfs 阶段需要 qemu-arm binfmt：`build.sh` 会自动注册（直到主机重启）。

产物在 `out/`：

| 文件 | 说明 |
|---|---|
| `omnicore-sdr-sd.img` (+`.sha256`) | 整卡镜像：p1 FAT32 BOOT 256 MiB，p2 ext4 rootfs |
| `boot/` | BOOT 分区文件：`BOOT.bin`（U-Boot SPL + ps7_init）`u-boot.img` `boot.scr` `zImage` `devicetree.dtb` `system_top.bit` |

组件版本：
- U-Boot v2024.01：SPL 直接使用固件仓库的 `ps7_init_gpl.c`，不需要 FSBL。
- ADI Linux 2023_R2（6.1.70），加 `patches/linux`。
- Debian 12 bookworm armhf，libiio 0.24。
- iiod：libiio v0.24 加 `patches/iiod` 交叉编译，装在 `/usr/local/sbin/iiod`。

## 配置

`/etc/omnicore/omnicored.conf`：

| 键 | 默认 | 说明 |
|---|---|---|
| `tty` | `/dev/ttyS1` | PL UART16550（CH32 命令链路，3.125 MBd） |
| `spi_hz` | 2604166 | USB 模式 SPI 时钟；0 = 与裸机相同（651 kHz）。2.6 MHz 与内核驱动一致 |
| `iio_enable` | 1 | 0 = 只做 USB/OCH，不监听 libiio |
| `listen_port` | 30431 | libiio 端口 |
| `iiod` | `/usr/local/sbin/iiod` | 每个连接运行的 iiod；Debian 的 `/usr/sbin/iiod` 也能用，但没有零拷贝 |
| `quiet_ms` | 3000 | OCH 最后一条命令后多久才允许 libiio 接管 |
| `grace_ms` | 5000 | libiio 全部断开后多久切回 USB |
| `och_preempt` | 1 | OCH 命令收回 AD9361；0 = 回 `ERR busy owner=libiio` |
| `rt_priority` | 50 | USB 模式主循环的 SCHED_FIFO 优先级；0 = 普通调度 |
| `cpu` / `irq_cpu` | 1 / 1 | 主循环（及 iiod）所在 CPU / CH32、UART、SPI、PPS 中断所在 CPU；-1 = 不绑定 |

改完 `systemctl restart omnicored`。

## 测试结果

全部在实板上测得：libiio 吞吐、连续采样率与设备发现于 **1.4.3**（Windows 11，libiio 0.26）复测；整卡 USB/时间基准/多板同步验证来自 1.3.0（OCH 0.7.0）；首次启动数据来自 1.2.0（OCH 0.4.8）。详细数据、测试方法和历次结果见 **[docs/TEST_RESULTS.md](docs/TEST_RESULTS.md)**，测试脚本在 [tests/](tests/)。

| 项目 | 结果 |
|---|---|
| 首次启动 | 通过：15.8 s 完成扩容/密钥/MAC，OCH 在内核时间 8.6 s 可用，无失败单元 |
| 重启到可用 | OCH 16.4 s、ping 32.4 s、SSH 33.1 s、libiio 39.1 s |
| USB 自检（RX PRBS / TX 回环） | 通过 |
| USB 60 s 全双工 | 184.5 MB/s（30.72M 12 bit）/ 245.9 MB/s（61.44M 8 bit），0 丢样、0 错误 |
| USB3 吞吐上限（30 s） | 2T2R 12 bit 44、1T2R 58.5、2T1R 58、2RX 61.44、2T2R 8 bit 61.44 MSPS，0 故障（与裸机相同） |
| 硬件时间戳 / 多板同步单板回环 | `hw_timestamp_test` 通过；`och sync --loopback --no-mcs` 时间装载与间隔精确 |
| libiio 接管 / OCH 抢回 | 2.02–2.06 s / 1.38–2.03 s |
| USB 推流时连 libiio | 拒绝，错误码 16（EBUSY），推流不受影响 |
| libiio 吞吐（1.4.3） | 单路 RX（2 通道）85.6–90.5 MB/s（1 GiB 连续 **105.1 MB/s**）；双路 RX（4 通道）96.8–100.4 MB/s（1 GiB 连续 **104.3 MB/s**） |
| libiio 连续零断档采样率（1.4.3，1 GiB） | 单路 RX **27.0 MSPS**（0 断档，28.0 MSPS 断档 184 次）；双路 RX **13.5 MSPS**（0 断档，14.0 MSPS 断档 50 次） |
| libiio 8-bit 连续零断档采样率（1.6.0，134.2 MB） | 单路 RX **50.0 MSPS**（0 误码 / 0 断档，52.0 MSPS 断档 10 次）；双路 RX **25.0 MSPS**（0 误码 / 0 断档，26.0 MSPS 断档 2 次） |
| libiio 8-bit 数字回环与单音 FFT（1.6.0） | `TX16→RX8` / `TX8→RX8` 0 误码；单音 FFT 峰值精确、DC `-156.5 / -168.6 dBc` |
| libiio 内部 LO 拓展（1.6.0） | `47 MHz – 6200 MHz` 全频段 `\|err\| ≤ 2 Hz`、`VCO_LOCK=1`、`CP_OVRG=0`；越界频点（`46 / 6201 MHz`）拒绝并保留原频点 |
| libiio 自动发现（1.4.3） | `iio_info -s` 输出 `192.168.2.1 (OmniCore SDR), serial=<sn> [ip:omnicore-sdr.local]`，SDR++ 自动识别 |
| 数据完整性（TX→RX 数字回环计数器，逐样点） | 0 错误 |
| IIO TX 双音回环 | 通过 |
| 10 轮切换长测（接管 → 采集 → OCH 抢回 → 自检 → USB 推流） | 10/10 通过（接管 2.01–2.06 s，OCH 抢回 1.83–2.06 s） |
| 两个客户端同时读同一设备 | 后来的收到 EBUSY，先来的不受影响 |
| 健壮性（中途杀客户端、反复建拆缓冲区） | 无内核告警，CMA 全部归还 |

**关于偶尔失败的切换轮次**：从 libiio 切回 USB 后立刻开始推流，开头偶尔会出现几次 RX overflow，固件会自动重同步，通常 1 s 内恢复。测试脚本把“恢复超过 1 s”判为失败，所以长测里偶尔会有一轮失败（历次约 0–2/10）。这是 1.0.0 起就有的现象，与 Linux 侧改动无关（同一内核上用新、旧用户态交替对照，次数相当），不影响后续推流，属于正常现象。

## 注意事项

- 开机到 OCH 可用要十几秒（Linux 启动），裸机约 1 s。期间 `och info` 会超时，等待即可。
- 内核启动时会按设备树先初始化一次 AD9361，随后 omnicored 接管，按 SDK 流程重新复位初始化。
  - 设备树中的 AD9361 参数与 `board_config.c` 一致：LVDS、`rx_data_delay=4`、`tx_fb_clock_delay=7`、`lvds_invert` 0xFF/0x0F、DCXO 8/5920。
- 一个已经打开设备、但超过 `quiet_ms` 没发命令的 OCH 程序，可能被 libiio 接管。它的下一条命令会收回 AD9361，但之前下发的 RF 配置已经变成冷启动默认值。
- 每个 libiio 连接是独立的 iiod 进程，所以两个客户端不能同时读同一个设备的数据流（后来的收到 EBUSY）。同一客户端的上下文连接与 RX、TX 缓冲区连接互不影响。
- 以太网 PHY 为 RTL8211FD（`phy-mode = "rgmii-id"`）；PHYRSTB 接 PS_POR#，无需 GPIO 复位。
- SD 卡经 TXS0108 电平转换、无卡检测：U-Boot 和 Linux 都把 SD 时钟限制在 25 MHz，并禁止 1.8 V 信令。
- QSPI W25Q256（32 MB）在 Linux 下为 `/dev/mtd0`。
- 板子没有 RTC，镜像里也没有 NTP 客户端，系统时间不准；看日志时以单调时间（`journalctl -o short-monotonic`）为准。

## 目录结构

```text
build.sh                   主机入口（docker build + run）
VERSION / FIRMWARE_LOCK    本仓库版本 / 已验证的固件提交
docker/Dockerfile          构建环境（Debian bookworm + arm 交叉工具链 + debootstrap/qemu）
scripts/                   build-all.sh / rootfs.sh / build-iiod.sh / image.sh / version-files.sh
patches/linux/             内核补丁：IIO DMA 块零拷贝、axi-ad9361 8-bit IQ 模式、AD9361 47 MHz–6.2 GHz 本振拓展
patches/iiod/              iiod 补丁：零拷贝发送、按连接运行、占用检查
dts/                       Linux 设备树；dts/u-boot/ U-Boot 设备树
configs/                   kernel.fragment / uboot.fragment / boot.cmd
omnicored/                 守护进程：omnicored.c（仲裁 + 按连接启动 iiod）hal.c hal_tty.c shim/（BSP 头替换）
rootfs-overlay/            systemd 单元、dhcpcd、avahi、omnicored.conf、首次启动脚本
tests/                     板上测试脚本（PowerShell + Python，在 Windows PC 上运行）
docs/                      测试结果、图片（docs/images/make_figures.py 生成）
```

## 致谢

- 特别感谢 Evariste Courtois（F5OEO）的开源项目 **[Tezuka (`F5OEO/tezuka_fw`)](https://github.com/F5OEO/tezuka_fw)**，率先在 Zynq/AD936x 平台上探索并验证了基于 `libiio` / 千兆以太网的 8-bit 复数 IQ（`CS8`）高速传输思路，为 OmniCore SDR Linux 的 8-bit IQ 模式（`iq_mode=8bit`）提供了重要启发。
- 感谢上游开源项目：[Analog Devices Linux (`analogdevicesinc/linux`)](https://github.com/analogdevicesinc/linux)、[`libiio`](https://github.com/analogdevicesinc/libiio)、[U-Boot](https://github.com/u-boot/u-boot) 与 [Debian](https://www.debian.org/)。

## 许可证

本项目可由项目著作权人自主授权、且未另行注明许可的原创代码、脚本、配置和文档，采用
**GNU General Public License v3.0 only（SPDX：`GPL-3.0-only`）**。
完整协议见 [LICENSE](LICENSE)，组件适用范围见 [第三方与组件许可说明](THIRD_PARTY_NOTICES.md)。

设备树保留原有 GPL v2 / GPL v2 或后续版本的声明；Linux 内核与 iiod 的补丁沿用对应上游许可。
构建时引入的 U-Boot、ADI Linux、libiio、Debian 软件包，以及 Firmware 仓库中的 SDK、驱动和位流，
均保留各自许可条件。本项目的 GPL-3.0 声明不替代这些条款，也不表示整卡镜像或组合后的
`omnicored` 已统一采用 GPL-3.0 或完成全部依赖的许可兼容性确认。

## 版本历史

| 版本 | 内容 |
|---|---|
| 1.6.0 | 跟进固件 v2026.12.29（`a9270f4`，`bit-9f77092d32c6`）：以太网 `libiio` 新增硬件双门控 **8-bit IQ 模式**（`iq_mode` sysfs，千兆网口连续 **1R 50.0 MSPS / 2R 25.0 MSPS**）；移植 `v2026.12.26` 全部 4 项 RFPLL 修复，Linux 内核 `ad9361` 内部本振范围拓展至 **`47 MHz – 6.2 GHz`** |
| 1.5.2 | 跟进固件 v2026.12.26（`de619bf`，位流不变）：`omnicored` USB 3.0 模式拓展 AD9361 内部 LO 至 `47 MHz – 6.2 GHz`（含 RFPLL 修复），推荐配合 OCH 1.1.2 |
| 1.5.1 | 跟进固件 v2026.12.25.1（`74324ab`，位流不变）：修复 `122.88 MSPS` 超频下 `rx/tx_rf_bandwidth=`、`TX_QUAD_CAL` 与 `digital_self_test!` 期间宽带模拟 BBF / TIA / TX 二级滤波器与 `0x3F6=0x03` 保持，推荐配合 OCH 1.1.1 |
| 1.5.0 | 跟进固件 v2026.12.25（`4af2d43`，`CH32H417_IP` 1.3 `0x01030003` + `SDK_CMD_1.4_20261225_OC122_IQ8ALL`）：全模式 8-bit USB IQ（`iq8_all_modes=1`，单通道 FIFO 深化至 `4096×96`）与 AD9361 122.88 MSPS `1R1T` LVDS DDR 超频（`overclock_122m=1`），需配合 OCH 1.1.0+ |
| 1.4.3 | 新增 `/etc/libiio.ini` 上下文属性（`hw_model = OmniCore SDR`、`fw_version = v1.4.3` 及首次启动生成的每卡唯一 `hw_serial`），使 `iio_info -s` 输出 `<ip> (OmniCore SDR), serial=<sn>`，完善 SDR++ 等上位机自动发现识别 |
| 1.4.2 | 跟进固件 v2026.12.07（`9468bff`，`CH32H417_IP` 1.3 `0x01030002` rev16）：RX `IQ8` 由 `[11:4]` 直接截断改为饱和奇偶舍入（`round12to8`），根除 8-bit 接收约 `-45 dBFS` 虚假 0 Hz 直流尖峰；8-bit 收发零偏置需配合 OCH 1.0.3+ |
| 1.4.1 | 跟进固件 v2026.12.03.1（`c74f44d`，`CH32H417_IP` 1.3 `0x01030002`）：CH32H417 UHSIF 全 38 路 `IDELAYE2` 实时校准（消除 `ZHOLD_DELAY`）、逐位 `IDELAYE2` 运行时自动训练与硬件 RX PRBS-32 校验（`uhsif_train=1`）；`omnicored` 训练期防抢占；`och uhsif-train` 需 OCH 1.0.1+ |
| 1.4.0 | 跟进固件 v2026.12.02（`SDK_CMD_1.3_20261202_HOP`）：新增 `OC_HOP_ENGINE_AXI` 1.1 硬件超宽带高速跳频（10k/20k 跳/秒 + 在线热切换）、上电默认关闭 AD9361 FIR；rootfs 预装 `iperf3`；硬件跳频需 OCH 0.9.0+（推荐 0.9.1） |
| 1.3.1 | SSH 登录后以蓝色显示 OmniCore SDR 标识；认证前横幅改为一行版本（兼容 Linux / macOS 客户端） |
| 1.3.0 | 跟进固件 v2026.11.07.2：成帧 USB 传输、硬件时间戳、事件合并、多板同步（`OC_SYNC_AXI`）；设备树开启 AD9361 CLK_OUT（与 `board_config.c` 一致）；需要 OCH 0.6.0+ |
| 1.2.2 | 统一登录账号为 `OmniCore` / `root`（UID 0）；关闭旧 root 登录并移除旧普通用户；保留开机和 SSH 标识 |
| 1.2.1 | 开机、串口登录和 SSH 连接显示与 OCH 相同的 OmniCore SDR ASCII 标识；统一标识源文件 `configs/banner.txt` |
| 1.2.0 | libiio 零拷贝（内核 + iiod 补丁，每个连接一个 iiod，低端内存 CMA），libiio 吞吐 58 → 80 MB/s；单路 RX 可连续 20 MSPS |
| 1.1.0 | OCH 优先抢占；EBUSY 拒绝；USB 模式实时调度和中断绑定；splice 代理；启动提速（OCH 24.7 → 16.6 s）；掉电保护；精简内核；FIRMWARE_LOCK 与 bitstream 追溯 |
| 1.0.0 | 首个版本：SDK 命令固件在 Linux 上运行，USB/OCH 与 libiio 共存 |
