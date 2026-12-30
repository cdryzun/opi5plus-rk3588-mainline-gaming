# Stage 2: 原生 ARM64 游戏 / 开源模拟器工具包

目标板：Orange Pi 5 Plus (RK3588, Mali-G610, 4 GB RAM, 32 GB eMMC)，Debian trixie arm64，主线 Mesa（`/opt/mesa-main`，Panfrost/PanVK/Zink）。
本目录是 Stage 2 的全部交付物：交叉编译脚本、板端基准脚本、打包脚本和版本记录。版本、来源、许可证见 [VERSIONS.md](VERSIONS.md)。

实测状态：本套件已在 Orange Pi 5 Plus（RK3588，Linux `7.0.14-opi5p+` + Mesa `26.3.3` Panfrost/PanVK 1.4.363）完成真机验收（`vkQuake 1.38.0` 经 `autoexec.cfg` 补跑 `125.1 fps`、`SuperTuxKart 1.5` 修复 XML 属性并关闭 VSync 后实测 OpenGL ES `128.84 fps` / `7,474` 帧 vs Vulkan `147.51 fps` / `8,558` 帧、且 Vulkan 退出码 `0` 与峰值 RSS 降 `32.5%`、`PPSSPPHeadless v2.0.2` 4/4 3D demo、独立 `smoke` `1/1` 与去重后 12 组正式 GPU 测试 `24/45` 通过），完整数据见 [仓库根目录 README](../README.md)。

## 0. 交付物

| 文件（位于 `http_share/`） | 内容 | 大小 |
| :--- | :--- | :--- |
| `stage2-games-arm64.tar.zst` | `bin/{vkquake,supertuxkart,PPSSPPHeadless}`、`scripts/`、Quake 1 shareware `pak0.pak`、pspautotests 子集和 4 个 3D demo、文档 | 20.2 MiB 压缩（解压后 69 MiB） |
| `stage2-games-arm64.deps` | 板端运行所需 Debian trixie arm64 包名，一行一个 | 443 B |
| `stage2-data.tar.zst` | SuperTuxKart 1.5 全量数据（`/opt/mgs-stage2/data/stk/data/`） | 650.3 MiB 压缩（解压后 774 MiB） |

两个 tar 的成员都以 `opt/mgs-stage2/` 为根，用 `tar -C / --zstd -xf` 解压。

板端占用：`stage2-games-arm64` 解压后 69 MiB（其中 `bin/` 36 MiB：`vkquake` 2.5 MiB、`supertuxkart` 14 MiB、`PPSSPPHeadless` 20 MiB；`data/quake` 18 MiB；`data/pspautotests` 15 MiB），STK 数据解压后 774 MiB，合计 842 MiB。`run_stage2_games.sh` 要求 `/` 可用空间 >= 5 GiB，是对运行期日志、截图、shader cache 的余量要求，不是安装体积。

## 1. 板端安装

```bash
BASE=http://198.51.100.10:18888          # http_share
curl -fsSO $BASE/stage2-games-arm64.deps
sudo apt-get install -y --no-install-recommends $(grep -v '^UNRESOLVED' stage2-games-arm64.deps)
curl -fsSO $BASE/stage2-games-arm64.tar.zst && sudo tar -C / --zstd -xf stage2-games-arm64.tar.zst
curl -fsSO $BASE/stage2-data.tar.zst        && sudo tar -C / --zstd -xf stage2-data.tar.zst   # 仅跑 STK 时需要
sha256sum -c <(curl -fs $BASE/SHA256SUMS | grep stage2-)                                      # 可选校验
```

Mesa 由 Stage 1 提供：脚本内部执行 `source /opt/mesa-main/mesa-env.sh on`（不存在则告警并回落到系统 Mesa）。
vkquake 和 supertuxkart 需要调用方先起好 Wayland 合成器并导出 `WAYLAND_DISPLAY`、`XDG_RUNTIME_DIR`。`PPSSPPHeadless` 是离屏 Vulkan，不需要合成器。

## 2. 调用方式

### 2.1 总控（推荐入口）

```bash
# Stage 0 底座镜像默认由 weston-panel.service 在 orangepi 用户下监听 wayland-0
export XDG_RUNTIME_DIR=/run/user/$(id -u orangepi) WAYLAND_DISPLAY=wayland-0
/opt/mgs-stage2/scripts/run_stage2_games.sh --outdir /var/tmp/stage2-run1 --pkg-dir /opt/mgs-stage2
#   --only vkquake,stk_opengl,stk_vulkan,ppsspp    只跑部分项
#   --stk-time 60                                  STK --profile-time 秒数
```

行为：开头断言 `df` 可用空间 >= 5 GiB（不足写 `stage2_results.json` 后以退出码 3 结束）；每项独立 `timeout`，失败不中断；记录每项的退出码、耗时、峰值 RSS（`/usr/bin/time -v`）、`/proc/vmstat` 的 `pswpin/pswpout` 前后差值、dmesg OOM 关键字计数差值；汇总到 `stage2_results.json`，原始输出在 `raw/<item>/`，系统快照在 `system_before.txt` / `system_after.txt`（含 swap、zram `mm_stat`、dmesg 中的 oom/panthor/panfrost 行）。
dmesg 需要 root 才能读，非 root 时 OOM 计数恒为 0，`system_after.txt` 里会是空的，这时应用 `journalctl -k` 人工核对。

`stage2_results.json` 结构：

```json
{"stage":"stage2-games","items":[{"name":"vkquake_timedemo","exit_code":0,"duration_s":..,"peak_rss_kib":..,
  "swap_in_pages":..,"swap_out_pages":..,"oom_events_delta":..,"status":"ok","result":{ "...子脚本 JSON ..."}}],
 "summary":{"vkquake_timedemo":"ok","stk_opengl":"ok","stk_vulkan":"fail","ppsspp_vulkan":"ok"}}
```

`status`：`ok` 表示拿到了子脚本的 JSON 且退出码为 0；`fail` 表示有 JSON 但退出码非 0 或没有结果；`no_result` 表示进程正常退出但没产出 JSON。

### 2.2 vkQuake timedemo

```bash
/opt/mgs-stage2/scripts/run_vkquake_timedemo.sh --outdir /var/tmp/vkq [--width 1280 --height 720 --demo demo1 --timeout 180]
```

手动等价命令（使用独立 `basedir` + `autoexec.cfg`，避免 `quake.rc` 末尾 `startdemos` 覆盖命令行 `+timedemo`）：

```bash
RUN_BASE=/tmp/vkq_manual && mkdir -p "$RUN_BASE/id1"
ln -sf /opt/mgs-stage2/data/quake/id1/pak0.pak "$RUN_BASE/id1/pak0.pak"
printf 'vid_vsync 0\nhost_maxfps 0\ntimedemo demo1\n' > "$RUN_BASE/id1/autoexec.cfg"
/opt/mgs-stage2/bin/vkquake -basedir "$RUN_BASE" -width 1280 -height 720 -window -nosound -nojoy
```

输出 `vkquake_timedemo.json`：`frames`、`seconds`、`fps`（解析自引擎打印的 `N frames X seconds Y fps`）、`wall_seconds`、`exit_code`。

与任务书的差异：没有加 `+quit`。vkQuake 的 `Host_Quit_f` 在演示播放期间（`key_dest != key_console`）只会弹出退出确认菜单，进程不会退出（已按 1.38.0 源码 `Quake/host/commands.c` 核对）。脚本改为监视控制台输出，拿到 fps 行后自行终止进程。`stdbuf -oL` 保证管道下行缓冲。

### 2.3 SuperTuxKart profile

```bash
/opt/mgs-stage2/scripts/run_stk_profile.sh --outdir /var/tmp/stk --renderer opengl   # 或 vulkan
```

等价命令（不含 `--no-graphics`）：
`supertuxkart --track=volcano_island --profile-time=60 --no-start-screen --race-now --seed=42 --screensize=1280x720 --log=1 --fps-debug`。

必须理解的两点（已读 1.5 源码 `src/modes/profile_world.cpp`、`src/main_loop.cpp`，并用 `--no-graphics --profile-time=5` 在 qemu 下实跑核对）：

1. `--profile-time` 结束时打印的 `Number of frames: N time T, Average FPS: F` 里的 N 是 120 Hz 物理 tick 数，不是渲染帧数。实测无图形模式 5 秒得到 603 tick、"166 FPS"。这个值不能当 FPS，只在 JSON 里以 `stk_reported_*` 保留。
2. 逐帧耗时来自 `--fps-debug`：主循环每个渲染帧打印一行 `fps: time <game_s> [distance <m>] dt <s> fps <x>`（`MainLoop::getLimitedDt`），需要 `--log=1`（verbose）才可见。`parse_stk_profile.py` 对这些行统计 `avg_fps = 帧数 / sum(dt)`、`one_percent_low_fps = 1 / 最慢 1% 帧的平均帧时间`、`p99_frame_ms`、`p50/p95`、`min_fps`、`point1_percent_low_fps`。默认丢弃游戏时间 < 2 s 的帧（shader 与纹理预热），数量记录在 `warmup_skipped_frames`。

渲染器：STK 没有命令行开关，由 `config.xml` 的 `render_driver` 决定。脚本在 `--outdir` 下生成私有配置（`XDG_CONFIG_HOME`），同时把 `swap-interval-vsync` 置 0。
`opengl` 在本 ARM64 构建中是 GLES2 渲染器（走 Panfrost GLES），`vulkan` 是 STK 的 "ge" Vulkan 渲染器（经 shaderc 运行时编译 shader，使用 mesa-env 提供的 Vulkan ICD，即 PanVK）。两种都在总控里各跑一次，修复 XML 属性并关闭 VSync 后的真机实测为：OpenGL ES `128.84 fps`（`7,474` 有效帧，`1% low 80.57 fps`，峰值 RSS `409.9 MiB`，退出清理阶段触发 `exit_code=139`），Vulkan `147.51 fps`（`8,558` 有效帧，`1% low 62.88 fps`，峰值 RSS `276.5 MiB`，`exit_code=0` 正常退出）。

`--profile-time` 的 60 秒是游戏时间，图形模式下基本等于墙钟时间；如果机器跑不到实时，STK 会限制单帧 dt 并拉长墙钟，所以子脚本超时是 `profile_time*3+240` 秒。

### 2.4 PPSSPPHeadless (Vulkan)

```bash
/opt/mgs-stage2/scripts/run_ppsspp_vulkan.sh --outdir /var/tmp/ppsspp [--graphics vulkan|software] [--demo-seconds 15]
```

PPSSPP v2.0.2 的 headless 前端对 Vulkan 是离屏渲染（480x272，无窗口、无 swapchain），所以不需要合成器，也不输出逐帧时间。载荷全部合法开源，不涉及 ROM 和 BIOS：

- pspautotests（hrydgard/pspautotests）的 GPU 测试 `.prx` 与参考输出，分 12 组，每组一次 `timeout 90 PPSSPPHeadless --graphics=vulkan --compare ...`。
- pspautotests 仓库自带的 4 个 PSPSDK 3D 示例 homebrew：`cube.pbp`、`celshading.pbp`、`envmap.pbp`、`blend.pbp`，各跑 `--timeout=15` 后保存截图 `demo_*.png`。

指标是正确性和吞吐：每组 passed/failed/耗时/tests_per_s，demo 是否出图。烟雾测试 `tests/gpu/clipping/guardband.prx` 在软件渲染下通过，Vulkan 下也应通过才算 `status=ok`。个别 GPU 测试在硬件后端与参考输出不一致是预期现象（见 PPSSPP headless README），不要把 `failed` 直接当作 Vulkan 故障，应对比 `--graphics=software` 的同组结果。

### 2.5 Dolphin：未构建

没有交付 `dolphin-emu -b -e`。原因：Dolphin 的 nogui + Vulkan 依赖链（submodule、libevdev/bluez/libusb/hidapi、LLVM 之外的大量第三方库）在 4 GB / 32 GB 的板子上收益很低，而且没有合法的 GameCube/Wii 3D 开源载荷可以测（不允许下载商业镜像或 BIOS）。没有载荷的构建只能验证 Vulkan 初始化，PPSSPP 已覆盖这一项。

## 3. 数据来源与合法性

- Quake 1：只用 id Software 官方 shareware v1.06。取自 idgames 镜像的 `quake106.zip`，用 7z 解 LHA 自解压包 `resource.1` 得到 `ID1/PAK0.PAK`，大小 18 689 235 字节，md5 `5906e5998fc3d896ddaf5e6a62e03abb`（与公认的 shareware pak0 一致；任务书里写的 `5906e5998fc1d8e6a2f7c1e7da5fe5f1` 是记忆值，实测不符）。同包中的 `LICINFO.TXT` 一并放进 `data/quake/`。完整版 `pak1.pak` 没有下载。
- SuperTuxKart：官方 1.5 源码包，已含 stk-assets，素材许可证混合（CC-BY-SA、CC0、GPL），见包内 `data/stk/data/licenses.txt`。
- pspautotests：上游 `LICENSE.txt` 只有占位文字 "TO FILL WITH THE LEAST RESTRICTIVE COMPATIBLE LICENSE"，没有明确许可证。本包只放测试 `.prx`、参考输出和 4 个示例 homebrew，用于内部台架验证；如果需要对外再分发，应先向上游确认授权。

## 4. 构建与复现（x86_64 构建机）

```bash
# 工作目录 <work-dir>/gamestack/stage2/{dl,src,build,stage,logs,host-sdk}
build/make_derived_sysroot.sh                       # 派生 sysroot：共享 sysroot + shaderc/enet/mcpp/squish/SDL3/glu 等 -dev + Vulkan-Headers 1.4.370
SYSROOT_DIR=.../sysroot-gs-games JOBS=5 builder/run_in_builder.sh .../build/build_vkquake.sh
SYSROOT_DIR=.../sysroot-gs-games JOBS=3 builder/run_in_builder.sh .../build/build_stk.sh
SYSROOT_DIR=.../sysroot-gs-games JOBS=2 builder/run_in_builder.sh .../build/build_ppsspp.sh
SYSROOT_DIR=.../sysroot-gs-games builder/run_in_builder.sh .../build/package.sh
```

构建中遇到的问题和处理：

| 问题 | 原因 | 处理 |
| :--- | :--- | :--- |
| vkQuake 1.38.0 meson 报 Vulkan 版本不足 | 要求 Vulkan 开发文件 >= 1.4.341，trixie 是 1.4.309 | 把 Vulkan-Headers 1.4.370 叠加进派生 sysroot 并改 `vulkan.pc` 版本；运行时仍用 trixie 的 `libvulkan1` |
| vkQuake 报 `spirv-opt does not support --canonicalize-ids` | trixie 的 spirv-tools 太旧 | 构建机上使用 LunarG SDK 1.4.370.0 的 x86_64 `glslang`/`spirv-opt`（仅在构建时用，不进包） |
| PPSSPP 用 `-DHEADLESS_CROSS=ON` 编译后无法跑硬件后端 | `Headless.cpp` 在 `HEADLESS_NO_SDL` 下对所有硬件后端直接报 "not supported" | 不用该选项，改用 SDL3 + SDL3_ttf（trixie 有 `libsdl3-dev`、`libsdl3-ttf-dev`）正常构建，只编 `PPSSPPHeadless` 目标 |
| PPSSPP glew 缺 `GL/glu.h` | 共享 sysroot 没有 GLU | 派生 sysroot 加 `libglu1-mesa-dev` |
| 共享 `builder/runtime_deps.sh` 在 usr-merge sysroot 上 `dpkg -S` 返回空 | 包数据库里的路径是 `/lib/...`，脚本查的是 `/usr/lib/...`（gs-bench 同样发现） | 在 `build/runtime_deps.sh` 放一份修正副本，两种路径都试 |

SuperTuxKart CMake 选项：`-DBUILD_RECORDER=OFF -DUSE_WIIUSE=OFF -DUSE_GLES2=ON -DCHECK_ASSETS=OFF -DUSE_SYSTEM_ENET=ON -DUSE_SYSTEM_MCPP=ON -DUSE_SYSTEM_SQUISH=ON -DNO_SHADERC=OFF`。数据没有改用系统包：STK 数据版本必须与二进制一致，所以直接随包带官方 1.5 源码包里的全量 stk-assets（只剔除 `.xcf`、图标、plist 等运行无关文件），体积写在第 0 节。需要瘦身时可以只保留 `tracks/volcano_island`、`karts`、`library`、`textures`、`gui`、`shaders` 等目录，但这条路径没有验证过，不在本次交付范围内。

## 5. 已知限制

1. 真机实测边界：`vkQuake` 命令行 `+timedemo demo1` 会被 `quake.rc` 末尾 `startdemos` 覆盖，脚本已改为在独立 `basedir` 写入 `autoexec.cfg`；`SuperTuxKart 1.5` 修复 XML 属性后仅 OpenGL ES 后端在退出清理阶段记录到 `exit_code=139`（不影响前面 `7,474` 帧统计），Vulkan 后端正常返回 `exit_code=0`（`8,558` 帧）；`PPSSPPHeadless` Vulkan `pspautotests` 去重后 12 组正式 GPU 测试通过 `24/45`（另 `smoke` `1/1`）。
2. STK 逐帧统计依赖 `--fps-debug` 的日志格式，这是 1.5 源码行为；换版本需重新核对。`parse_stk_profile.py` 已在 RK3588 真机 OpenGL ES / Vulkan 图形模式下验证（分别实计 `7,474` 与 `8,558` 有效帧）。
3. STK profile 模式的赛道默认是 1 名玩家加 3 个 AI（日志 `Nb of karts=4`），配合 `--seed=42` 以求复现；跨 STK 版本不保证一致。
4. vkQuake 的 `+quit` 问题见 2.2；如果板端 vkquake 在 demo 结束前崩溃，JSON 的 `status` 为 `fail`，原因在 `vkquake.log`。
5. PPSSPPHeadless 链接了 SDL3、SDL3_ttf、fontconfig、fribidi、libOpenGL、libGLX（`.deps` 已包含对应包），即使只用 Vulkan 也需要装齐。
6. PPSSPP 内置 FFmpeg 随源码一起交叉编译，PPSSPPHeadless 默认使用 JIT CPU 核（`--cpu=` 可切换）。
7. 总控的 OOM 检测依赖 `dmesg`，非 root 需要改用 `journalctl -k`。

## 6. 已验证 / 未验证

已验证（x86_64 构建机，qemu-user，使用同一份 sysroot 运行 aarch64 二进制）：

- vkquake 能启动，识别 shareware 数据，走到 SDL Vulkan 窗口创建（`dummy` 视频驱动下按预期失败）。pak0 md5 校验通过。
- supertuxkart `--version` 正常；`--no-graphics --track=volcano_island --profile-time=5 --log=1` 完整跑完，数据目录布局（`SUPERTUXKART_DATADIR/data/`）正确，输出 `profile: Number of frames: 603 ...`。
- PPSSPPHeadless `--graphics=software --compare` 通过总控脚本 `run_stage2_games.sh --only ppsspp --ppsspp-graphics software` 端到端跑通：12 组 GPU 测试 43/46 通过，4/4 个 3D 示例（`cube`/`celshading`/`envmap`/`blend`）均出图，汇总 `stage2_results.json` 通过 `json.tool` 校验。
- 所有脚本 `bash -n` 通过；`run_vkquake_timedemo.sh` 用桩程序实测通过并输出合法 JSON；`parse_stk_profile.py` 对合成日志输出正确 JSON。

真机实测结果（Orange Pi 5 Plus / Linux 7.0.14 + Mesa 26.3.3）：完整日志与 12MP 屏拍已归档至 [仓库根目录 README](../README.md) 第 3 节。
