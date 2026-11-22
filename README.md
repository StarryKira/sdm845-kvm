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

启动链：`XBL → TZ → QHEE(hyp，EL2) → ABL(EL1) → Linux`。这台机器**没有 U‑Boot**：ABL 直接启动 `boot_a`
（Android boot image v0：`Image.gz` + 追加的 DTB + initrd），`/boot/extlinux` 根本没被用到。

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

## 注意

- `patch_dts.py` 里写死了 phandle（apps_smmu `0x32`、CPU0 `0x19`、CPU4 `0x1d` 等），只适用于 `dts/turbox-base.dts`。
  换了别的基础 DTB 要先核对一遍，脚本里的断言会拦住大部分不匹配的情况。
- 用 kexec 测试时**不要**传 `--dtb` 原始 dtb：它缺少 ABL 补进去的内存节点，新内核会卡住。
- msm 驱动在重负载下偶尔会报一次 GPU 挂起并自动复位。原厂 EL1 下同样会出现，不是 EL2 造成的。
- HEVC 硬件编码输出 1920×1088（按 16 像素对齐），需要的话用 `-vf crop=1920:1080:0:0` 裁掉。
- `arch_timer: VHE-capable CPU without EL2 virtual timer interrupt`：SDM845 的 EL2 虚拟定时器 PPI 不确定，
  所以没有补；内核用 EL2 物理定时器，功能正常。

[qtestsign]: https://github.com/msm8916-mainline/qtestsign
