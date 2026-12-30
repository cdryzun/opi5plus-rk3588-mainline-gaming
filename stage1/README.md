# Stage 1 同口径 GPU 基准工具链

适用对象：香橙派 5 Plus（RK3588，Mali-G610），板端 Debian trixie arm64，Mesa 主线构建安装在 `/opt/mesa-main`。
目的：用同一批工具、同一分辨率、同一时长，对比 Panfrost 原生 GL、Zink over PanVK、PanVK 原生 Vulkan，并比较 AFBC 开关与提交延迟。

状态说明：以下脚本与工具已在 Orange Pi 5 Plus（RK3588，Linux `7.0.14-opi5p+` + Mesa `26.3.3` Panfrost/PanVK 1.4.363）完成真机压测验收（`vkmark` AFBC `7037` vs `noafbc` `5479`、`glmark2-es2` Panfrost `3096` vs Zink `1864`、`vk_submit_latency` 空提交 `p50 126.0 us`），完整数据见 [仓库根目录 README](../README.md)。

## 0. 目录

| 文件 | 作用 |
| :--- | :--- |
| `vk_submit_latency.c` / `latency.comp` / `latency_spv.h` | Vulkan 提交延迟微基准（仅依赖 libvulkan，SPIR-V 以 uint32 数组内嵌） |
| `run_stage1_gpu_bench.sh` | 板端总控脚本，产出 `results.json`、`sensors.csv` 与原始日志 |
| `build_stage1_tools.sh` | x86_64 构建机 上的交叉构建与打包脚本 |
| `Dockerfile.sysroot-gs-bench` / `build_sysroot_gs_bench.sh` | 在共享 arm64 sysroot 上追加 `libassimp-dev` 等的派生 sysroot |

## 1. 板端安装

```sh
# 安装运行时依赖（包名见 stage1-tools-arm64.deps）
sudo apt-get install -y $(cat stage1-tools-arm64.deps)
sudo tar -C / --zstd -xf stage1-tools-arm64.tar.zst      # 解压到 /opt/mgs-stage1
```

工具位于 `/opt/mgs-stage1/bin`：`glmark2-es2-wayland`、`glmark2-wayland`、`glmark2-(es2-)drm`、`vkmark`、`vulkaninfo`、`vkcube`、`vkcubepp`、`eglinfo`、`glxinfo`、`es2gears_wayland`、`es2_info`、`vk_submit_latency`、`run_stage1_gpu_bench.sh`。
体积约 10 MB（压缩后），无额外自带 `.so`；vkmark 的 winsys 插件在 `/opt/mgs-stage1/lib/vkmark`。

## 2. 运行

调用方先准备好 Wayland 合成器（weston 或 cage），并导出 `WAYLAND_DISPLAY`、`XDG_RUNTIME_DIR`：

```sh
# Stage 0 底座镜像默认由 weston-panel.service 在 orangepi 用户下监听 wayland-0；外部合成器请按实际覆盖
export XDG_RUNTIME_DIR=/run/user/$(id -u orangepi) WAYLAND_DISPLAY=wayland-0
/opt/mgs-stage1/bin/run_stage1_gpu_bench.sh --outdir /root/bench/stage1-$(date +%Y%m%d-%H%M) --duration 10
```

| 参数 | 默认 | 含义 |
| :--- | :--- | :--- |
| `--outdir DIR` | 必填 | 输出目录 |
| `--duration SEC` | 10 | glmark2 / vkmark 每个场景的秒数 |
| `--size WxH` | 1280x720 | 渲染窗口大小 |
| `--items LIST` | `info,latency,vkmark,glmark2` | 只跑其中若干组 |
| `--cooldown SEC` | 5 | 各项之间的间隔 |
| `--max-temp C` | 95 | 任一 thermal zone 超过该温度时，下一项最多等待 180 s 降温 |
| `--iterations N` | 2000 | `vk_submit_latency` 采样次数 |
| `--mesa-env FILE` | `/opt/mesa-main/mesa-env.sh` | 以 `source FILE on` 方式加载 |
| `--skip-df-check` | 关 | 跳过根分区 5 GiB 可用空间断言 |

测试矩阵（`run_item` 逐项执行，每项独立 `timeout`，失败不中断，记录 exit code）：

| 组 | 项 | 环境变量 |
| :--- | :--- | :--- |
| info | `vulkaninfo --summary`、`eglinfo -B`（原生与 Zink） | 同下 |
| latency | `vk_submit_latency --icd-name`、完整采样 | `VK_ICD_FILENAMES`=PanVK ICD |
| vkmark | `vkmark --winsys wayland`，AFBC 开 / 关 | 关闭 AFBC 用 `PANVK_DEBUG=noafbc` |
| glmark2 | `glmark2-es2-wayland` 与 `glmark2-wayland` 各 4 组：Panfrost / Zink × AFBC 开 / 关 | Panfrost 关闭 AFBC 用 `PAN_MESA_DEBUG=noafbc`；Zink 用 `MESA_LOADER_DRIVER_OVERRIDE=zink` 与 `VK_ICD_FILENAMES` |

glmark2 场景固定为 `build texture shading bump effect2d desktop jellyfish terrain` 共 8 个，vkmark 为 `vertex texture shading desktop cube clear` 共 6 个，每个场景 `--duration` 秒。默认参数下整套约 15 至 20 分钟。

脚本行为：

- 开头断言 `df -Pk /` 可用空间不少于 5 GiB，不足退出码 3，并写出只含错误信息的 `results.json`。
- 后台每 1 s 采样 `/sys/class/devfreq/*gpu*/cur_freq` 与全部 `/sys/class/thermal/thermal_zone*/temp` 到 `sensors.csv`，`phase` 列标明当前项，便于切片。
- 结尾保存 `dmesg` 前后快照，统计新增的 OOM 与 panthor / panfrost 报错行，并给出 `/proc/vmstat` 中 `pswpin`、`pswpout`、`oom_kill` 的差值（每项另有各自的 swap 页数差值）。`dmesg` 无权限时 `dmesg_readable` 为 false，请用 root 运行。
- 没有 `WAYLAND_DISPLAY` 或套接字不存在时，Wayland 相关项记为 `skipped`，`vk_submit_latency` 仍运行。
- 有 `/usr/bin/time` 时记录每项峰值 RSS（`max_rss_kib`）。

输出目录：

```
results.json       结构化结果（每项 status/exit_code/duration_s/metrics/sensors，加 epilogue）
sensors.csv        1 Hz 采样
run.log            执行时间线
logs/<item>.log    每项原始输出；logs/<item>.time 为 time -v
logs/dmesg_*.txt   dmesg 快照、新增行与关键字命中行
```

`results.json` 的 `items[].metrics` 中：glmark2 为 `score`、`gl_renderer`；vkmark 为 `score`；`vk_submit_latency` 为其原始 JSON。`items[].sensors` 是该项运行期间的 GPU 频率与各 thermal zone 的 min/avg/max（温度单位 m°C）。

## 3. vk_submit_latency

```sh
vk_submit_latency --icd-name                    # 打印 deviceName / driverVersion（JSON）后退出
vk_submit_latency --warmup 200 --iterations 2000 --groups 256 --mode both
```

对首个支持 compute 的队列，测量 `vkQueueSubmit + vkWaitForFences` 整体耗时（命令缓冲预录制，fence reset 不计入）：`empty` 为空命令缓冲，`compute` 为一次 `--groups`×64 invocation 的轻量 compute dispatch。输出单个 JSON 文档，字段为 `avg_us p50_us p95_us p99_us min_us max_us`，另有 `submit_call_avg_us`（仅 `vkQueueSubmit` 调用本身）。无 Vulkan 设备、缺 `libvulkan.so.1` 等错误同样输出 `{"ok":false,"error":{...}}` 并以退出码 1 结束。默认选第一个非 CPU 设备，可用 `--device N` 指定，`--list` 列出全部。

## 4. 构建（x86_64 构建机）

```sh
cd <work-dir>/gamestack/stage1
./build_sysroot_gs_bench.sh            # 一次性：派生 sysroot（libassimp-dev 等）
JOBS=4 ./build_stage1_tools.sh all     # fetch headers tools glmark2 vkmark demos latency package
```

`fetch` 步骤默认将五个上游仓库检出到 `$W/src/<name>` 并固定到以下提交（可通过对应 `*_REF` 环境变量覆盖；打包时 `package` 步骤会依据实际检出提交生成 `VERSIONS.txt`）：

| 目录（`$W/src/`） | 上游仓库 | 默认固定提交 |
| :--- | :--- | :--- |
| `Vulkan-Headers` | `KhronosGroup/Vulkan-Headers` | `b32b336a4e540ca06c830c48deee337b6f5bca20` |
| `Vulkan-Tools` | `KhronosGroup/Vulkan-Tools` | `4eb1dfe850835bfef494592cea78b4c2da700ef9` |
| `glmark2` | `glmark2/glmark2` | `22c527cb0556f3a1ac4445aaa52cc532760928d5` |
| `vkmark` | `vkmark/vkmark` | `83a128d65b1adddfacb4fa2e555a7e90817a7266` |
| `mesa-demos` | `mesa/demos` | `2a3b066864a71a25069c4b7fa972b16c92b872e1` |

`vulkaninfo` 与 `vkcube` 使用 `$W/deps` 下私有安装的 `Vulkan-Headers`，`glmark2`、`vkmark` 使用 sysroot 内 trixie 的 Vulkan 头文件。

## 5. 已知限制

- `PANVK_DEBUG=noafbc` 与 `PAN_MESA_DEBUG=noafbc` 的名称已对照 Mesa 26.3.3 源码与真机实测核对，若板端 Mesa 版本不同需复核。
- glmark2 在 Zink 下的 EGL 平台选择依赖 `mesa-env.sh` 设置的 `__EGL_VENDOR_LIBRARY_FILENAMES`；脚本不会改这个变量。
- `vkcube`/`glxinfo` 带 xcb/xlib 支持，运行时依赖对应 X11 库；纯 Wayland 环境不使用它们。
- 板端内存 4 GB：glmark2 `terrain`、`jellyfish` 在 1080p 以上可能偏重，默认窗口为 1280x720。
