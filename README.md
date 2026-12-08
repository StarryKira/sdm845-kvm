# sdm845-kvm

在 **Thundercomm TurboX SDA845 SOM（cloud box）** 上让 Linux 从 EL2 启动，启用 **KVM（VHE）**，
同时保住 CPU 调频、温控、Adreno 630 GPU 和 Venus 硬件编解码。

| 项目 | 状态 |
|---|---|
| 内核启动级别 | EL2（8 核），`kvm: VHE mode initialized successfully` |
| `/dev/kvm` | 可用，`qemu-system-aarch64 -enable-kvm -cpu host` 已验证 |
| CPU 空闲态、热插拔、cpufreq | 正常（`qcom-cpufreq-hw`，大核 2.65 GHz） |
| 温控 | Linux 在 90/95 °C 降频（cpufreq cooling），110 °C 关机；**没有 LMh 硬件限流** |
| GPU（Adreno 630） | 可用（freedreno / turnip），不加载 zap shader |
| Venus 硬件编解码 | 可用（V4L2 M2M，ffmpeg `*_v4l2m2m`），1080p 转码约 42 fps |
| modem / adsp / cdsp / slpi | **不可用**（PAS 固件加载 -22） |
| WCN3990 Wi‑Fi / 蓝牙 | **不可用**（PMIC GPIO 的 SPMI 写入被拒） |
| SPI / I2C 的 GPI DMA | 不可用，退回 FIFO 模式 |

## 原理

启动链：`XBL → TZ → QHEE(hyp，EL2) → ABL(EL1) → Linux`。原厂没有 U‑Boot：ABL 直接启动 `boot_a`
（Android boot image v0：`Image.gz` + 追加的 DTB + initrd）。现在也可以在 `boot_a` 里放 U‑Boot，
用 extlinux 启动多个系统，见下面的 [U‑Boot](#u-boot) 一节。

高通的 hyp（QHEE）占着 EL2，所以内核只能在 EL1 启动（`kvm: HYP mode not available`）。
这块板子的固件 Secure Boot **没有熔断**（TZ `GET_SECURE_STATE` 返回 `0x7f`，hyp 用的是
"Generated Test Root CA" 签名），所以可以刷用 [qtestsign] 重新签名的 hyp。

1. **QHEE 打补丁**（`hook/qhee_hook.S`）：原厂 QHEE 照常完成全部初始化（SMMU、stage‑2 等），只把
   "lower EL / AArch64 / sync" 这个异常向量槽（`0x85755400`，原本只有一条 `b 0x85754a00`，后面
   124 字节是空的）换成一个钩子。收到 `HVC`，且 `x0=0xC6004242`、`x2=0x4C32454C` 时，钩子会关掉 EL2 的 MMU 和缓存，
   以 EL2h 跳到 `x1`，QHEE 从此退场。其余所有异常原样交还给 QHEE。
2. **内核前置 shim**（`shim/el2shim.S`）：伪装成 arm64 `Image`，开机先发上面的 HVC 进入 EL2，
   再跳到放在 +2 MiB 处的真正内核。HVC 不被支持时就在 EL1 照常启动。
3. **副核和 CPU 空闲态**：Linux 进了 EL2 以后，SMC 不再被 QHEE 拦截。PSCI `CPU_ON`/`CPU_SUSPEND` 直接交给 TZ，
   TZ 会在 EL2 把 CPU 带到 Linux 的入口。
4. **设备树补丁**（`tools/patch_dts.py`）。没有 QHEE 时，凡是要往 TZ 传内存缓冲区的 SCM 调用
   （assign_mem、PAS、LMh）都返回 -22，所以要绕开它们：
   - `cpufreq-hw` 去掉 LMh 中断，禁用两个 LMh 节点，给 CPU 温控区加上 cpufreq `cooling-maps`
     （上游设备树把 CPU 温控交给了 LMh）。
   - GPU 删掉 `zap-shader` 节点，msm 驱动会改为直接写 `RBBM_SECVID_TRUST_CNTL`。
   - Venus 加上 `video-firmware { iommus = <&apps_smmu 0x10b2 0>; }`，不经过 TZ 启动固件（和 cheza 的做法一样）。

## 目录

```
build.sh                 一键构建（在板子上运行）
hook/qhee_hook.S         QHEE 向量槽钩子（≤128 字节）
shim/el2shim.S           内核前置 shim
tools/repack.py          提取签名 ELF 的段，可选在指定地址打补丁，生成普通 ELF 供 qtestsign 签名
tools/fixid.py           把 MBN v5 hash 段的 image_id 改回 4（和原厂一致，不在哈希范围内）
tools/mkshim.py          把 shim 和内核 Image 拼起来
tools/patch_dts.py       设备树补丁（phandle 只适用于这块板子的 turbox.dtb）
tools/mkboot.py          以现有 boot.img 为模板重建（换内核字段，可选换 ramdisk 和 cmdline）
dts/turbox-base.dts      原版 /boot/dtbs/turbox.dtb 反编译出来的源码
firmware/hyp.stock.img       原厂 QHEE（hyp_a 和 hyp_b 内容相同）  sha256 ff5ece6a…8927
firmware/hyp.qhee-hook.mbn   打了钩子并重新签名的 QHEE（现在 hyp_a 里刷的就是它）  sha256 7e82959e…7019
tests/gputest/           不接显示器的 GLES 渲染校验
tests/secst/             查询 TZ 安全状态（熔丝）的内核模块
experiments/hypstub845/  完全替换 QHEE 的极简 stub —— **开不了机**，只作记录
uboot/0001-turbox-sdm845.patch  U-Boot 补丁（上游 eb7af371cb8c）：板级配置、环境变量、去掉提前扫描 UFS
uboot/mk-uboot.sh        编译 U-Boot 并打包成 boot_a 镜像（可选直接刷写）
rootfs/                  要装进根文件系统的文件：ufs-nopm（必需）、switch-os、udev 规则、extlinux 示例
```

## 使用

在板子上（需要 `gcc`、`binutils`、`device-tree-compiler`、`python3-cryptography`、`git`、`kexec-tools`）：

```sh
./build.sh hyp          # out/hyp.qhee-hook.mbn：和 firmware/ 里的那份逐字节相同
./build.sh boot         # out/boot_a.el2.img：用 /boot 里的当前内核和 initrd
./build.sh kexec        # 先用 kexec 试启动，不写入任何分区；卡住了断电重启即可恢复
./build.sh flash-boot   # 写入 boot_a 并读回校验
```

`hyp_a` 只能用 EDL（9008）刷写：

```sh
edl w hyp_a firmware/hyp.qhee-hook.mbn --loader=prog_ufs_firehose_sdm845_ddr.elf
```

### 升级内核

装好新内核和 initrd 之后：`KVER=<新版本> ./build.sh boot && ./build.sh kexec`，确认 `dmesg` 里有
`CPU: All CPU(s) started at EL2` 以后，再执行 `./build.sh flash-boot`。**不重新打包的话，会悄悄退回 EL1（没有 KVM）**。

### 恢复

| 情况 | 处理 |
|---|---|
| 新的 boot 镜像开不了机 | 用 EDL 把之前的 boot_a 备份写回 `boot_a` |
| 想完全回到原厂状态 | 用 EDL 把 `firmware/hyp.stock.img` 写回 `hyp_a`，并写回原版 boot_a |
| `hyp_a` 被 OTA 或重刷固件覆盖 | 系统会在 EL1 正常开机（shim 收不到 HVC 回应，直接继续启动），重刷 `hyp.qhee-hook.mbn` 即可 |

## U-Boot

`boot_a` 里放的是 `gzip(el2shim + u-boot-nodtb.bin)` + 打过补丁的 DTB，ramdisk 只是 4 KiB 占位。
ABL 加载后，shim 照常进入 EL2，U-Boot 就跑在 EL2。之后：

1. 倒计时 2 秒（串口按任意键可以停在 `=>` 提示符）；
2. `ufs init; scsi scan`，按分区名找到 `rootfs`（Debian）、`fnos_root`（fnOS）、`tbboot`；
3. 从 `tbboot` 分区的 `/bootsel.txt` 读 `tb_os=debian|fnos`；
4. 用 `sysboot` 启动该系统的 `/boot/extlinux/extlinux.conf`，失败就换另一个系统，再失败就停在提示符。

extlinux 里**不要写 `fdt` 行**：U-Boot 把 ABL 修正过、打了 EL2 补丁的 DTB 直接交给内核。
U-Boot 下的 Linux 和 ABL 直接启动时完全一样：8 核 EL2、KVM VHE、GPU/Venus 正常，dmesg 报错也一样。
内核也不用再和 shim 一起重新打包，更新内核以后只要更新 extlinux.conf 即可（Debian 用 `u-boot-menu` 自动生成）。

构建（在板子上）：

```sh
git clone https://github.com/u-boot/u-boot.git /root/u-boot && cd /root/u-boot
git checkout eb7af371cb8c9964d0551f3b94c7f138debb0cb7
git apply /root/sdm845-kvm/uboot/0001-turbox-sdm845.patch
yes "" | make O=.out qcom_defconfig turbox.config
cd /root/sdm845-kvm
./build.sh boot                 # 需要 out/el2shim.bin、out/turbox-el2.dtb、out/boot_a.template.img
uboot/mk-uboot.sh               # out/boot_a.uboot.img
uboot/mk-uboot.sh --flash       # 写入 boot_a 并读回校验
```

切换下次启动的系统：`switch-os fnos|debian|status`（`rootfs/switch-os`，只改 `bootsel.txt`，不动 `boot_a`）。

几个要点：

- **上游的 `board_late_init()` 会在 bootcmd 之前扫描 UFS**（`scsi_scan_new` 和 capsule 更新），在 ABL 下会让 U-Boot
  卡死且没有任何输出。补丁把这两步去掉了，改由 bootcmd 来做 `ufs init; scsi scan`。
- U-Boot 必须保留串口设备（UART9 `serial@a84000`，115200），没有串口它起不来。串口 RX 连续收太多字符会丢，
  在 `=>` 下粘贴长命令要放慢。
- `drivers/iommu/qcom-hyp-smmu.c`：EL2 下也要继续管理 SMMU（QHEE 已经初始化过 SMMU，之后被 shim 替换掉了）。
- U-Boot 的 bootargs 上限是 512 字节（`CONFIG_SYS_CBSIZE`），超过时 `sysboot` 报 `bootarg overflow`，然后换另一个系统启动。
- `cmd/tbdump.c` 是没有串口时期的调试命令（把控制台记录拷进内存），现在已经用不到，留着无害。
- **用了 U-Boot 以后，不要再执行 `./build.sh flash-boot`**，它会把 U-Boot 覆盖成直接启动的镜像。
  另外，`out/boot_a.template.img` 不存在时，`build.sh` 会用当前的 `boot_a` 生成模板；如果那时 `boot_a` 已经是
  U-Boot，模板里就只有 4 KiB 的占位 ramdisk。所以请保留第一次生成的模板。
- 恢复：串口在倒计时时按任意键，然后 `ufs init; scsi scan; run tb_find; setenv tb_try_os debian; run tb_try`；
  U-Boot 本身坏了就用 EDL 把直接启动的 boot 镜像写回 `boot_a`。

## 根文件系统必须带 ufs-nopm

这台机器上 **UFS 控制器的省电必须全部关掉**（`clkgate_enable`、`clkscale_enable`、`auto_hibern8`、`rpm_lvl`、`spm_lvl`
全写 0）。否则 UFS 一空闲，进入时钟门控或 hibern8，SoC 就会直接死掉：有时硬重启，有时卡死，**没有任何日志**。
fnOS 起初开机十几秒就循环重启，原因就是根文件系统里少了这个。

任何要在这台机器上跑的系统都要装：

```sh
install -m755 rootfs/ufs-nopm.initramfs-hook /etc/initramfs-tools/scripts/local-top/ufs-nopm
install -m755 rootfs/ufs-nopm /usr/local/sbin/ufs-nopm
install -m644 rootfs/ufs-nopm.service /etc/systemd/system/ && systemctl enable ufs-nopm.service
update-initramfs -u      # fnOS 禁用了 update-initramfs，要用 mkinitramfs -o /boot/initrd.img-<版本> <版本>
```

开机 `dmesg` 里应该有 `ufs-nopm: applied on .../1d84000.ufshc`。

### fnOS

- `rootfs/extlinux.fnos.conf` 放到 fnOS 的 `/boot/extlinux/extlinux.conf`，明确指定我们的内核，不受 fnOS 自己的内核影响。
- `rootfs/10-turbox-hide-ufs-luns.rules` 放到 `/etc/udev/rules.d/`：删掉 UFS LUN1–5（xbl/abl/tz/modem/dsp 等固件分区），
  否则 fnOS 的存储管理会以读写方式挂载其中的 vfat/ext4 固件分区。
- fnOS 自带内核包 `linux-image-*-trim`（不支持 SDM845），建议 `apt-mark hold`，并建一个空的 `/boot/grub`，
  免得它的 `zz-update-grub` 钩子因为缺目录而失败。
- ophub 来源的 rootfs 里，`/etc/device_info` 写的是 rockchip/rk35xx，fnOS 更新会按瑞芯微设备推送。目前没有发现
  写引导程序的逻辑，但要留意。

## 注意

- `patch_dts.py` 里写死了 phandle（apps_smmu `0x32`、CPU0 `0x19`、CPU4 `0x1d` 等），只适用于 `dts/turbox-base.dts`。
  换了别的基础 DTB 要先核对一遍，脚本里的断言会拦住大部分不匹配的情况。
- 用 kexec 测试时**不要**传 `--dtb` 原始 dtb：它缺少 ABL 补进去的内存节点，新内核会卡住。
- msm 驱动在重负载下偶尔会报一次 GPU 挂起并自动复位。原厂 EL1 下同样会出现，不是 EL2 造成的。
- HEVC 硬件编码输出 1920×1088（按 16 像素对齐），需要的话用 `-vf crop=1920:1080:0:0` 裁掉。
- `arch_timer: VHE-capable CPU without EL2 virtual timer interrupt`：SDM845 的 EL2 虚拟定时器 PPI 不确定，
  所以没有补；内核用 EL2 物理定时器，功能正常。

[qtestsign]: https://github.com/msm8916-mainline/qtestsign
