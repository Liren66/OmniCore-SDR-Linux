# 测试结果

1.2.0 及更早版本的射频、吞吐和启动测试在实板上测得。测试环境：

- 板子：OmniCore SDR（Zynq-7020 + AD9361 + CH32H417），没有接外部参考。
- PC：Windows 11、Intel I219-V 千兆网卡、OCH 0.4.8（libusbK）、libiio 0.24 Windows 工具。
- 网线直连，板子地址 192.168.2.1。
- 测试脚本见 [tests/](../tests/)。

## 1.6.0 实板 libiio 8-bit IQ 模式与 47 MHz – 6.2 GHz 本振实测（2026-12-29）

固件 v2026.12.29（`a9270f4`），bitstream sha256 `9f77092d32c6…`（`bit-9f77092d32c6`），内核 `6.1.70-OmniCore-SDR`。PC：Windows 11，千兆网线直连 `192.168.2.1`，USB 3.0（`OMNICORE1972907D`）。

- **sysfs 与双门控安全**：
  - `cf-ad9361-lpc` 与 `cf-ad9361-dds-core-lpc` 均暴露 `iq_mode`（`16bit` / `8bit`）与 `iq_mode_available`（`16bit 8bit`）；非法值 `12bit` 被干净拒绝。
  - `iq_mode` 设为粘性属性，在连续多次 `iio_readdev` / TX 会话之间保持不变。
  - 开启 `iq_mode=8bit` 同时使用双通道 `voltage0 + voltage1` 采集时，FPGA 双门控（`iq8_en && en_i && !en_q`）确保 16-bit 数据路径完全不受影响：`err_I=0, err_Q=0`。
- **8-bit 数字回环（逐比特校验）**：
  - `TX16 → RX8`（`round12to8` 奇偶舍入）：1R `4/4 块，0 字节错误`；2R `4/4 块，0 字节错误`。
  - `TX8 → RX8`（有符号 int8 计数器）：1T1R `0 步进错误，0 断档`；2T2R `0 步进错误，0 断档`。
  - `TX8 → RX8`（复单音 FFT）：RX1 峰值 bin `128/128`（DC `-156.5 dBc`）；RX2 峰值 bin `256/256`（DC `-168.6 dBc`）。
- **千兆网口 8-bit 连续零断档采样率（每项 134.2 MB，AD9361 数字回环）**：

| 采样率 | 模式（通道） | 字节/样点 | 采集量 | 步进错误 | 断档（`gaps`） |
|---|---|---:|---:|---:|---:|
| **50.0 MSPS** | 1R 8-bit（`voltage0`） | 2 B | 134.2 MB | **0** | **0** |
| 52.0 MSPS | 1R 8-bit（`voltage0`） | 2 B | 134.2 MB | 0 | **10** |
| **25.0 MSPS** | 2R 8-bit（`voltage0+voltage2`） | 4 B | 134.2 MB | **0** | **0** |
| 26.0 MSPS | 2R 8-bit（`voltage0+voltage2`） | 4 B | 134.2 MB | 0 | **2** |

- **Linux 内核 `ad9361` 内部本振范围拓展（`47 MHz – 6200 MHz`）**：
  - 在 `RX_LO` 与 `TX_LO` 上遍历 `47, 50, 70, 100, 1000, 2400, 5800, 6000, 6100, 6200 MHz`，全部满足 **`|err| ≤ 2 Hz`**、**`VCO_LOCK=1`**、**`CP_OVRG=0`**。
  - 越界频点 `46 MHz` 与 `6201 MHz` 均被拒绝并保持原锁定频点不变。
- **回归验证**：
  - 16-bit libiio `iio_integrity.ps1`（`13.5 MSPS 4ch`）：`0 错误，0 断档`。
  - 16-bit libiio `iio_tx_loopback.ps1`：RX1 `+316.5 dB` / RX2 `+316.3 dB`，PASS。
  - USB 3.0 `och info`、`och selftest`（`rx_prbs pass`, `tx_loopback pass`）、`och bench`（`2T2R 30.72M 12-bit 5s`，合计 `368.64 MB/s`）：RX/TX 均 **0 故障**。

## 1.4.3 实板 libiio 发现、吞吐与连续采样率复测（2026-12-08）

固件 v2026.12.07（`9468bff`，`CH32H417_IP` 1.3 `0x01030002` rev16），bitstream sha256 `c1f4e53a047e…`（`bit-c1f4e53a047e`）。PC：Windows 11，libiio 0.26，OCH 1.0.3，千兆网线直连 `192.168.2.1`。

- **设备自动发现（`/etc/libiio.ini`）**：`iio_info -s` 输出 `0: 192.168.2.1 (OmniCore SDR), serial=OMNICORE68AA950A [ip:omnicore-sdr.local]`，符合 SDR++（`plutosdr_source`）正则解析规则，自动识别为 `(ip) OmniCore SDR [<serial>]`。
- **原始吞吐（`iio_throughput.ps1`，32M 样点，`-b 1048576`，3 轮）**：
  - 单路 RX（2 通道）：`90.5 / 85.6 / 89.3 MB/s`
  - 双路 RX（4 通道）：`96.8 / 100.1 / 100.4 MB/s`
- **连续零断档采样率（`iio_integrity.ps1 -GapsOnly`，块大小 1M 复样点，AD9361 数字回环逐块校验）**：

| 采样率 | 通道 | 所需数据率 | 采集量 / 块数 | 实测平均吞吐 | 断档（`gaps`） |
|---|---|---:|---|---:|---:|
| 20.0 MSPS | 单路 RX（2ch） | 80.0 MB/s | 256 MiB / 64 块 | 74.1 MB/s | 0 |
| 22.0 MSPS | 单路 RX（2ch） | 88.0 MB/s | 256 MiB / 64 块 | 80.9 MB/s | 0 |
| 24.0 MSPS | 单路 RX（2ch） | 96.0 MB/s | 256 MiB / 64 块 | 87.1 MB/s | 0 |
| 25.0 MSPS | 单路 RX（2ch） | 100.0 MB/s | 1 GiB / 256 块 | 97.5 MB/s | 0 |
| 26.0 MSPS | 单路 RX（2ch） | 104.0 MB/s | 1 GiB / 256 块 | 101.4 MB/s | 0 |
| **27.0 MSPS** | 单路 RX（2ch） | **108.0 MB/s** | 1 GiB / 256 块 | **105.1 MB/s** | **0** |
| 28.0 MSPS | 单路 RX（2ch） | 112.0 MB/s | 1 GiB / 256 块 | 105.7 MB/s | **184** |
| 12.0 MSPS | 双路 RX（4ch） | 96.0 MB/s | 1 GiB / 128 块 | 93.0 MB/s | 0 |
| 13.0 MSPS | 双路 RX（4ch） | 104.0 MB/s | 1 GiB / 128 块 | 100.6 MB/s | 0 |
| **13.5 MSPS** | 双路 RX（4ch） | **108.0 MB/s** | 1 GiB / 128 块 | **104.3 MB/s** | **0** |
| 14.0 MSPS | 双路 RX（4ch） | 112.0 MB/s | 1 GiB / 128 块 | 105.2 MB/s | **50** |

结论：在当前千兆网口直连环境下，单路与双路均在 **108 MB/s（864 Mbps）** 有效数据率处达到零断档极限（单路 **27.0 MSPS**、双路 **13.5 MSPS**），继续提升至 112 MB/s 时触及约 105–106 MB/s 的 TCP 实测上限并持续丢样。

## 1.3.0 整卡验证（刷卡后，2026-11-07）

固件 v2026.11.07.2（`ce7921c`，`SDK_CMD_1.2_20261107_SYNC`），bitstream sha256 `fda1b3ad2b49…`（`bit-fda1b3ad2b49`）。镜像 sha256 为 `90de0018c136e8f73c2f3527ab128af90160fa40fab33368aef26a4fd4eadab6`，写卡后整卡读回逐字节一致。PC：Windows 11，OCH 0.7.0，libiio 0.24，网线直连 192.168.2.1，USB3，未接外部参考。

| 项目 | 结果 |
|---|---|
| 启动 | SD 启动后 OCH 可连接；`owner?` 为 `usb`，`system_info?` 报告 `SDK_CMD_1.2_20261107_SYNC`、`fpga=CH32H417_IP_0x01030001`、`transport=framed16k`、`sync=1`、`console_rx=irq` |
| 硬件时间戳（`hw_timestamp_test`） | 通过：时间设置、内部 PPS、2 s 成帧连续时间戳（0 断档、0 时间错位）、定时 RX 精确起始与迟到标记、定时 TX 回环延迟恒为 11 样点 |
| USB3 吞吐（OCH bench 30 s） | 2T2R 12 bit 44 MSPS、1T2R 58.5 MSPS、2T1R 58 MSPS、2T2R 8 bit 61.44 MSPS 均 0 故障；2RX 61.44 MSPS 第一次在 8–9 s 有 3 个 RX GAP，随后连续 3 次各 30 s 均 0 故障 |
| 多板同步（单板回环） | `och sync --loopback --no-mcs --monitor 1`：在 TRIG 沿装载时间，SYNC 间隔恒为 40000000，相邻沿样点时间相差恰好 30720000；测得 40 MHz 为 40001008 Hz |
| AD9361 MCS 步骤 | `mcs_step=0..5` 正常执行；之后 USB 自检（RX PRBS、TX 回环）通过，30.72 MSPS 2×2 bench 0 故障 |
| libiio 接管 / OCH 抢回 | 2.32 s / 1.41 s；被抢回的采集正常结束，之后 USB 自检通过 |
| USB 推流时连 libiio | 被拒，错误码 16（EBUSY），推流通过 |
| libiio 吞吐 | 2 通道 71.7–77.9 MB/s，4 通道 89.2–101.0 MB/s |
| 数据完整性（计数器回环，8 个 DMA 块，838 万样点） | 0 错误（4 通道 30.72 MSPS 超出以太网带宽，块间断档 3 处属预期） |
| libiio 连续性 | 20 MSPS 单路 RX 1 GiB：0 断档 |
| IIO TX 双音回环 | RX1 只在 +fs/32、RX2 只在 +fs/16，通过；`CH32H417_IP` 1.3 在 USB TX 关闭时仍把 ADI DMA 样点送往 DAC |

| 重启到可用（`boot_timing.ps1`） | OCH 16.4 s、ping 32.4 s、SSH 33.1 s、libiio 39.1 s；systemd 内核 3.26 s + 用户态 9.59 s；RF 初始化 1247 ms |
| USB 60 s 全双工（`soak.ps1`） | 30.72 MSPS 12 bit：184.5 MB/s；61.44 MSPS 8 bit：245.9 MB/s；0 丢样、0 错误 |
| 10 轮切换长测（`soak.ps1`） | 10/10 通过：接管 2.01–2.06 s，LO 回读正确，8 MiB IIO 采集，OCH 抢回 1.83–2.06 s，自检通过，5 s 全双工 bench 0 故障 |
| 系统状态 | CMA 128 MiB 在 0x27c00000（低端内存）；无内核告警；无失败单元；测试后无残留 iiod |

未测：多块板子实际组网同步。

## 1.3.1 SSH 标识（2026-11-07）

1.3.1 与 1.3.0 只差 SSH 标识和版本字符串：内核、设备树、U-Boot、位流与 omnicored 代码都相同，版本字符串随 `VERSION` 变化。

- 认证前横幅改为一行 `OmniCore SDR  |  OmniCore-SDR Linux 1.3.1`。实测：Windows OpenSSH 客户端原样输出横幅中的 ANSI 转义；Linux / macOS 的 OpenSSH 会把控制字符转义成文本，所以认证前不加颜色。
- 登录后 `/etc/motd` 以 `ESC[1;94m`（亮蓝）输出 OmniCore SDR 标识。把镜像中的 `/etc/motd`、`/etc/issue.net` 放到实板上，交互登录收到的原始字节包含 `ESC[1;94m` 和 `ESC[0m`，Windows Terminal 显示为蓝色。镜像中这两个文件的 md5 与实板测试所用文件一致（`e85a65bc…`、`ae0a215f…`）。
- 镜像 sha256 `da05a4e45a4723dbd37c34244ff7df4e295106c76f9274cbf0b4159d34db1b62`；回环挂载检查 rootfs 中的版本文件和标识文件。整卡 1.3.1 未再刷卡，上表实板数据来自 1.3.0 卡。

## 1.2.2 账号与镜像验证（2026-10-29）

- 从 1.2.1 构建目录增量构建 `omnicored rootfs image`，并再次执行 `rootfs image`，确认账号迁移及重复构建均成功。
- `tests/login.sh` 在临时 rootfs 副本中运行镜像同版本的 ARM OpenSSH：`OmniCore / root` 实际密码登录成功，`whoami` 为 `OmniCore`、UID 为 `0`、主目录为 `/root`，`sudo -n id -u` 返回 `0`。
- `root`、旧普通账号 `OmniCore-SDR` 和小写 `omnicore` 的登录均被拒绝。系统内部的 `root` 记录仍为 UID 0，但密码锁定且 shell 为 nologin；唯一未锁定的登录账号为 `OmniCore`。
- sudoers 语法和文件所有权检查通过；配置覆盖层统一使用目标 UID/GID 0，不继承构建机账号的文件所有权。
- 最终镜像的分区表、ext4 文件系统、BOOT 脚本、账号/密码数据库、SSH/sudo 配置及版本文件检查通过。开机和 SSH 标识保持不变。
- 本次未重新刷卡或执行实板启动、射频回归。

## 1.2.1 镜像构建与欢迎信息验证（2026-10-29）

- 在远程 Linux 构建机完成 `omnicored rootfs image`；固件仍为 `c288940`，bitstream 仍为 `bit-0e8a3b5309e8`。
- 检查最终整卡镜像：分区表、ext4 文件系统、BOOT 分区的 `boot.scr`、rootfs 内的串口/SSH 欢迎信息、版本文件和守护进程均通过。
- 启动脚本输出与 `configs/banner.txt` 一致；串口 `/etc/issue` 对反斜杠转义，避免 agetty 破坏 ASCII 标识。
- 在构建容器中通过 QEMU 运行镜像内 ARM 版 OpenSSH，实际连接确认认证前显示标识和 1.2.1 版本；命令标准输出保持为空。临时测试密钥在结束后删除，不进入镜像。
- `omnicored -V` 报告 1.2.1；压缩镜像完成完整性及 SHA-256 校验。
- 本次未重新刷卡或进行实板启动、射频回归；下列实板数据来自 1.2.0 及更早版本。

## 1. 1.2.0 整卡验证（刷卡后，2026-10-27）

镜像 sha256 为 `ccf4c4d960049da04f766be3d8dca2a4938809d6d100e4672872717264241394`，写卡后读回校验一致。

| 项目 | 结果 |
|---|---|
| 首次启动 | 通过：`omnicore-firstboot` 15.8 s 完成。rootfs 扩到 30 GB，生成 SSH 主机密钥和固定 MAC；OCH 在内核时间 8.6 s 可用；没有失败的单元 |
| 系统配置 | CMA 在 0x27c00000（低端内存）；根分区可写、`/boot` 只读；`/usr/local/sbin/iiod` 已安装；`fpga=bit-0e8a3b5309e8`、`console_rx=irq` |
| 重启到可用 | OCH 16.7 s、ping 34.0 s、SSH 34.7 s、libiio 40.7 s；systemd 内核 3.2 s + 用户态 10.0 s |
| USB 自检 | RX PRBS、TX 回环都通过 |
| USB 60 s 全双工 | 30.72 MSPS 12 bit：184.3 MB/s；61.44 MSPS 8 bit：245.7 MB/s；0 丢样、0 错误 |
| libiio 接管 | 2.02–2.06 s |
| OCH 抢回（IIO 采集中发 OCH 命令） | 1.38–2.03 s，命令成功，之后自检通过 |
| USB 推流时连 libiio | 被拒，错误码 16（EBUSY），推流通过 |
| libiio 吞吐 | 单路 RX（2 通道）71.5–73.7 MB/s，双路 RX（4 通道）74.9–79.8 MB/s |
| 数据完整性（计数器回环，8 个 DMA 块，838 万样点） | 0 错误 |
| IIO TX 双音回环 | RX1 只在 +fs/32、RX2 只在 +fs/16，通过 |
| 10 轮切换长测 | 10/10 通过（接管 2.03–2.06 s，OCH 抢回 1.79–2.05 s） |
| 两个客户端同时读同一设备 | 第二个收到 EBUSY；第一个不受影响，完整读完 1 GiB |
| 收尾 | 没有残留 iiod 进程，没有内核告警，CMA 全部归还 |

## 2. libiio 单路 / 双路能连续跑多快

方法：

- AD9361 数字回环，DDS 循环发计数器；RX 端在给定采样率下连续采集。
- 每个 DMA 块 1 Mi 样点，检查块与块之间计数器是否连续。
- 断档说明以太网跟不上采样率，DMA 在块之间溢出了。

| 采样率 | 通道 | 所需数据率 | 采集量 | 平均吞吐 | 断档 |
|---|---|---|---|---|---|
| 15.36 MSPS | 单路 RX | 61.4 MB/s | 1 GiB | 60.4 MB/s | 0 |
| 17.5 MSPS | 单路 RX | 70.0 MB/s | 1 GiB | 68.7 MB/s | 0 |
| 18.5 MSPS | 单路 RX | 74.0 MB/s | 1 GiB | 72.6 MB/s | 0 |
| 20 MSPS | 单路 RX | 80.0 MB/s | 2 GiB（27 s） | 79.2 MB/s | 0 |
| 21 MSPS | 单路 RX | 84.0 MB/s | 1 GiB | 82.1 MB/s | 0 |
| 22 MSPS | 单路 RX | 88.0 MB/s | 1 GiB | 82.5 MB/s | **158** |
| 10 MSPS | 双路 RX | 80.0 MB/s | 1 GiB | 77.8 MB/s | 0 |

平均吞吐里包含了建立连接和启动缓冲区的时间，所以略低于所需数据率。

结论：
- 单路 RX 推荐 ≤ 20 MSPS，21 MSPS 已贴近上限。
- 双路 RX 推荐 ≤ 10 MSPS。
- 满速率（61.44 MSPS、2×2）请走 USB3。

## 3. 零拷贝前后对比（1.1.0 → 1.2.0）

| 项目 | 1.1.0（splice 代理） | 1.2.0（零拷贝） |
|---|---|---|
| libiio 单路 RX | 56.7 MB/s | 72.2 MB/s |
| libiio 双路 RX | 59.4 MB/s | 79.5 MB/s |
| iiod 所在 CPU1 负载 | 约 85%（拷贝） | 约 20% |
| CPU0（网卡中断） | 约 42% | 约 74% |
| OCH 抢回 | 1.8–2.1 s | 1.4–2.1 s（不用再 systemctl 停 iiod） |

### 定位过程

1. **裸 TCP**：板子用 Python 往 PC 发裸 TCP，能到 75–85 MB/s，说明千兆链路和网卡不是瓶颈。经过 /dev/mem 采样，网卡发送环只排了平均 3.5 帧。
2. **perf 热点**：iiod 的 `arm_copy_from_user` 单项占双核合计的 25%，也就是 CPU1 的一半时间在从不可缓存的 DMA 内存拷数据，另有约 10% 是每个包的 cache 清理。

### 试过但放弃的方案

| 方案 | 结果 |
|---|---|
| 可缓存 DMA 块 + 正确的 cache 维护 | 更慢（57 vs 65 MB/s）。PL310 L2 只能逐行维护，8 MB 块的失效比省下的拷贝还贵 |
| 只去掉本地代理（每个连接一个 iiod，仍然拷贝） | 只有 +8% |
| BPF JIT、调 TCP 拥塞参数、换中断核、改网卡队列长度 | 都在噪声范围内 |

### 零拷贝实现中踩到的坑

已在补丁中处理：

- **CMA 在高端内存**：GEM 网卡没有 `NETIF_F_HIGHDMA`，`skb_segment` 会把高端内存的页整包再拷一遍，所以要把 CMA 放到低端内存。
- **经过本地回环代理**：TCP 接收端合并 skb 时会把数据再拷一遍，所以数据必须直达客户端 socket。
- **原版 `iiod -i`**：遇到 EOF 会死循环、空转吃满一个核，而且 SIGTERM 杀不掉。
- **`splice()` 写到已关闭的 socket**：会触发 SIGPIPE，而 iiod 的 SIGPIPE 处理函数会停掉整个服务。
- **第二个客户端打开同一设备**：libiio 本地后端会先写 sysfs 关闭缓冲区，再发现设备节点被占用，结果把正在读流的另一个 iiod 打断。

### 健壮性

- 传输中途杀客户端 10 次、反复建拆缓冲区 20 次，前后完整性都是 0 错误。
- 没有内核告警，CMA 全部归还。
- 完整性测试本身也证明了延迟提交机制在工作：如果 DMA 块在 TCP 还没发完时就被重新写入，接收端会看到计数器在块内跳变。

## 4. 历次重启时间

| | 1.0.0 | 1.1.0 | 1.2.0 |
|---|---|---|---|
| OCH 可用 | 24.7 s | 16.6 s | 16.7 s |
| ping 通 | 37.1 s | 33.6 s | 34.0 s |
| libiio 可用 | 43.8 s | 40.4 s | 40.7 s |

以上均为软重启（从发出 reboot 命令开始计时），冷上电没有测。

## 5. 关于偶尔失败的切换轮次（正常现象）

**现象**：长测每轮在 libiio 和 USB 之间切换一次，切回 USB 后立即跑 5 s 全双工 bench。推流开头偶尔会出现几次 RX overflow，固件会自动重同步，通常在 1 s 内恢复。bench 的稳定性规则要求“开头的 overflow 在 1 s 内恢复”，偶尔有一轮恢复稍慢（overflow 4–7 次）就会被判失败。

**历次统计**：
- 1.0.0：9/10 通过。
- 1.1.0：10/10 和 9/10。
- 1.2.0（含开发过程中的 5 次 10 轮测试）：每次失败 0、1、2、0、0 轮。

**判断依据**：
- 在同一个内核上，用新、旧用户态交替各跑 10 轮：新的 0/10 失败、共 10 次 overflow；旧的 1/10 失败、共 13 次。说明和这次的改动无关。
- 两个 60 s 长推流都是 0 丢样、0 错误。
- 失败那一轮之后的推流和自检全部正常。

这属于切换后推流起步阶段的已知现象，不影响使用。

## 6. 其他

- **SPI 时钟**：RF 初始化约 4500 次 SPI 传输，651 kHz 时 1321 ms，2.6 MHz 时 1200 ms，20.8 MHz 时 1131 ms。SPI 不是 RF 初始化的瓶颈，剩下的时间是 AD9361 的校准。默认用 2.6 MHz，与内核驱动在同一总线上的时钟一致。
- **采样率切换**：在同一个 IIO 会话里连续改采样率（30.72 → 17 → 20 → 15.36 → 30.72 MSPS），每次的数据完整性都是 0 错误。
