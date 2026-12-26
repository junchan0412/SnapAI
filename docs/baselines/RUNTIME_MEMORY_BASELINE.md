# SnapAI 运行时内存基线

## 4.3.0 与 4.2.0 对照（2026-12-26）

Apple M4，macOS 27.4，Xcode 27.3。基线为 v4.2.0（69a0b58）。[逐轮数据](../performance/verification-20261226/memory.json)保留物理占用和进程历史峰值。以下结果只反映这台设备的固定负载，未对其他应用进行同条件排名。

### 签名 Release 空闲

分别启动 4.2.0 发布包和 4.3.0 本机构建，沿用 `scripts/run-app-launch-smoke.sh` 的隔离参数，核对进程路径、PID 和就绪令牌，延后发送停止标记。就绪后 5、30、60、300 秒读取 `footprint`，沿用工具的整数 MB。每版一次，无用户历史、热键注册、Services、iCloud 或引导窗口。

| 指标 | 4.2.0 | 4.3.0 |
| --- | ---: | ---: |
| 5 秒 | 51 MB | 17 MB |
| 30、60、300 秒 | 50 MB | 16 MB |
| 启动至 300 秒的峰值 | 56 MB | 17 MB |

### 窗口与附件

用独立入口编译实际控制器、模型和视图，按场景和版本各启三个新进程，顺序为旧新、新旧、旧新。表中为三次中位数，单位 MiB（字节除以 1,048,576）。每次读 Mach TASK_VM_INFO，峰值从进程启动累计到该行，其他行为该时刻占用。夹具与分发包的入口、资源布局不同，两表不横向比较。

| 场景 | 4.2.0 | 4.3.0 |
| --- | ---: | ---: |
| 快捷提问第 5 次打开 | 31.8 | 31.2 |
| 结果窗打开 | 38.3 | 38.0 |
| 200 节 Markdown 输出完成 | 46.1 | 45.0 |
| 截至长回答完成的峰值 | 63.1 | 61.9 |
| 隐藏结果窗约 12.6 秒 | 45.6 | 42.6 |
| 重新打开结果窗 | 45.7 | 45.2 |
| 模拟流式输出到 Markdown 完成的峰值 | 94.9 | 92.0 |
| 模拟流式输出完成，隐藏结果窗约 12.6 秒 | 58.9 | 54.9 |
| 连续导入 5 次 6000 × 4000 PNG，识别前峰值 | 120.0 | 59.1 |
| 第 5 次添加附件后、识别前 | 22.0 | 29.8 |
| 含 OCR 的主进程峰值 | 201.2 | 59.1 |
| OCR 子进程峰值 | 无独立进程 | 110.8 |
| 清除最后一张附件约 1.2 秒后 | 144.1 | 29.8 |

图片导入峰值下降约 51%，识别前的当前占用增加了 7.8 MiB。4.3.0 通过匿名管道把图片交给短时运行的本机进程，识别完毕后该进程退出。若启动失败，仍在主进程内调用 Vision。成功隔离的三次测试中，两进程各自的历史峰值相加为 159.3、170.0、174.6 MiB。这个和只给出两进程同时占用的上界，不等于实测并发峰值，也不包含系统服务。

两版各三轮都识别出 12 行及固定关键词，未测通用识别精度。4.2.0 的识别耗时依次为 293、271、276 ms，4.3.0 为 26,604、244、276 ms。另一次实验中旧版也曾耗时 25.7 秒。首次识别可能明显变慢，尚未确定长延迟的原因。保留准确识别模式、中英文和 45 秒超时。长回答的峰值差异较小，三轮结果存在波动。

### 复测方法与边界

- [采样入口](../performance/verification-20261226/RuntimeMemoryProbe.swift)按窗口延迟脚本的方式用 Swift 编译器 -O 构建，排除 main.swift 和 AppPreview.swift，替换窗口延迟入口。4.3.0 增加 -D AFTER，4.2.0 不加。使用独立测试应用和 SNAPAI_LOGIC_TESTS=1，参数依次为独立可写目录和 image、window 或 stream。把图片脚本生成的 PNG 放在该目录的上一级并命名为 input.png。每次使用新进程和独立默认设置。新版 image 场景为每轮设置独立的 SNAPAI_PROBE_WORKER_LOG 绝对路径，以记录子进程退出前的读数。
- window 在完成态追加固定段落，每 10 段刷新一次。stream 在追加期间开启流式显示，输出结束后切回 Markdown。两者都检查重开后最后一段仍在，不发出网络请求。image 通过文件导入和快捷提问模型添加、清除附件，仅第 5 次手动调用对应版本的 OCR 入口，不包括上传、弹出文件选择器和截图授权。
- 另跑 `scripts/benchmark-image-memory.sh`，两个版本各 30 轮直接识别原始 24 MP 图片，均 30 次命中关键词。含强制光栅探针的进程峰值为 335.9 / 300.1 MiB，最后释放 5 秒后为 85.6 / 76.5 MiB。该脚本跳过应用的附件缩放，不能代表快捷提问的实际峰值。
- `scripts/benchmark-window-latency.sh` 在本轮窗口改动后验证了快捷输入和结果窗各 5 次新建、5 次复用。20 次均达到可交互条件，首次创建的中位耗时分别为 177 / 179 ms，复用为 161 / 167 ms。计时从控制器 show 开始，包含淡入，排除启动和网络。

## 测量入口

正式应用以 Release 配置构建。Debug 预览与 Release 应用分别记录,不能混作同一基线:

```bash
SNAPAI_RELEASE=1 ./build.sh --release
```

按场景采样:

```bash
scripts/profile-runtime-memory.sh <pid> release-settings-open  # 指定 Release 应用 pid
```

隔离预览面使用独立 UserDefaults,由 `run-ui-preview.sh` 明确构建 Debug。
`AppPreview` 仅编译进 Debug,当前没有 Release preview 入口:

```bash
scripts/run-ui-preview.sh <surface> light|dark [--compact]   # surface 见 scripts/run-ui-preview.sh / AppPreview
scripts/profile-runtime-memory.sh <pid> debug-preview-<surface>
scripts/profile-settings-sections.sh                       # Debug,6 个设置 section 逐个起隔离进程采样
```

冷启动耗时不是内存,但同属性能基线,见 `STARTUP_BASELINE.md`
(`scripts/measure-startup.sh`)。

快照脚本从运行进程的 bundle 读取 `SnapAIBuildConfiguration`,输出构建配置、可执行文件路径、RSS、CPU、physical footprint、peak footprint,以及 `CoreAnimation`、`Image IO`、`Malloc Large`、`Malloc Small` 等重点 VM region。旧 bundle 缺少配置字段时标为 `unknown`,不根据文件名推断 Release。

下列历史预览数值按记录的脚本入口标为 Debug,本次只更正口径、没有重测这些数值。原始样本未独立记录构建字段,不得用它们证明 Release 内存变化。

## 1.6.55 基线

测量环境:Apple Silicon、macOS 27 开发版、本地 release 签名构建。

| 场景 | Physical footprint | Peak | 观察 |
| --- | ---: | ---: | --- |
| 设置窗口初次显示 | 48–50 MB | 56–58 MB | 默认 malloc 实际驻留约 8–10 MB |
| 关闭设置窗口后的旧实现 | 约 81 MB | 约 81 MB | coordinator 与 window 继续保留完整 SwiftUI 设置树 |

绝对数值会受系统 framework cache、窗口内容和调试工具影响,主要用于同一设备、同一构建方式下的前后对比。

## 1.6.56 生命周期策略

- `WindowCoordinator` 复用轻量 `NSWindow` shell。
- 窗口关闭完成后的下一轮主线程把 `contentViewController` 设为 `nil`,释放 SwiftUI hierarchy。
- 重新打开时按当前 section、pin state 和 settings 延迟创建新的 hosting controller。
- 不使用 `isReleasedWhenClosed = true`;实测该模式在 Accessibility 触发关闭时会进入 AppKit/Objective-C 双重 release 崩溃路径。
- macOS smoke 直接验证 reusable window 关闭后 content controller 被清空且进程保持正常。

## 设置窗口按 section 分布(2.0.7)

测量方式:`scripts/profile-settings-sections.sh [等待秒]` —— 每个 section 用
`scripts/run-ui-preview.sh <surface> light` 起一个隔离预览进程(独立 UserDefaults
suite),静置后用 `footprint` 采样 physical footprint / peak / RSS。同一台机器、
该入口使用 Debug 构建,同一构建方式下才可对比。

| section | 改造前 | 改造后 | 观察 |
| --- | ---: | ---: | --- |
| 通用(General) | 63 MB | 46 MB | 一页 7 个子区块,改 `LazyVStack` 后屏外子区块不再构建 |
| 模型(默认页) | 47 MB | 47 MB | 内容一屏内装得下,懒加载无收益 |
| 动作(Actions) | 42 MB | 42 MB | 本来就是 `LazyVStack` |
| 历史设置 | 38 MB | 38 MB | 本来就是 `LazyVStack` |
| 供应商(Provider) | 35 MB | 36 MB | 内容在首屏,懒加载无收益(差异在测量噪声内) |
| 权限(Permission) | 32 MB | 32 MB | 内容在首屏,懒加载无收益 |

三条结论:

1. **detail section 是按需构建的**。`SettingsView.selectedSectionContent` 用
   `switch navigation.selectedSection` 只构建当前选中分支,6 个 section 的
   footprint 落在 32–63 MB 且互不相同 —— 若切换前全量构建,数值应当基本一致。
2. **真正的大头是内容本身**。`GeneralSettingsSection` 一页堆了 7 个子区块,
   屏外内容也被构建;改 `LazyVStack`(与 `ActionSettingsSection`、
   `HistorySettingsSection` 既有写法一致)后 63 MB → 46 MB。
3. **默认页(模型)比供应商页贵约 12 MB,不是懒加载问题**。逐块消融实测:
   去掉 `aiOverviewCard` 后 48 → 40 MB,其中 `routingPolicyRow`(1 个 menu
   `Picker` + 2 个 `switch`)去掉后 48 → 42 MB。差值来自控件与卡片材质本身,
   属于产品形态成本,没有靠删 UI 换内存。

窗口关闭后 `WindowCoordinator` 仍在下一轮主线程清空 `contentViewController`
(1.6.56 策略),因此这些数值只在窗口打开期间存在,不是常驻成本。

## 菜单栏空闲态长期驻留(2.0.7)

用真实 release 二进制的隔离启动路径(`SNAPAI_LAUNCH_SMOKE_DIRECTORY` +
`--release-smoke`,不碰本机设置、不弹引导窗口)启动,静置期间按时间点采样:

| 时点 | Physical footprint | Peak | RSS |
| --- | ---: | ---: | ---: |
| +5s | 48 MB | 55 MB | 126 MB |
| +30s | 48 MB | 55 MB | 126 MB |
| +60s | 48 MB | 55 MB | 76 MB |
| +120s | 48 MB | 55 MB | 76 MB |
| +180s | 48 MB | 55 MB | 76 MB |
| +300s | 48 MB | 55 MB | 77 MB |

结论:**5 分钟空闲 footprint 稳定在 48 MB,没有随时间增长**;RSS 从 126 MB
回落到约 76 MB 是未触及页被系统换出,不是泄漏。峰值 55 MB 出现在启动阶段。
隔离路径不注册全局热键与 Services 提供者,这两项是瞬时装配,不改变稳态占用。

## 流式输出峰值(2.0.7,Debug 预览)

预览面 `--preview result-stream`:按 token 分片把约 3.7k 字的 Markdown 示例
文档推进结果窗口,覆盖约 16 秒,直接更新 `ResultViewModel` 的演示输出状态。
流式期间显示纯文本,结束后才在后台构建 Markdown。它没有运行 provider
网络请求或打字机 Timer,因此不能作为真实网络流式吞吐或打字机性能基线。

| 时点 | Physical footprint |
| --- | ---: |
| t+7s | 38 MB |
| t+11s(推进中) | **49 MB** |
| t+13s 及以后(流结束) | 42–44 MB |
| 进程 `phys_footprint_peak` | **58 MB** |

结论:流式期间最高采到 49 MB、进程峰值 58 MB,流结束后回落到约 44 MB 并稳定 ——
输出缓冲与 Markdown 渲染树在流结束后没有继续累积。

## 旧更新窗口与下载阶段(2.0.7,历史记录)

以下属于迁移 Sparkle 前的旧更新器,预览入口为 Debug。2.0.8 起应用内更新
已改用 Sparkle,不再提供 `update-progress` 预览;这些数字不能代表当前更新窗口。

| 场景 | Physical footprint | Peak |
| --- | ---: | ---: |
| 更新窗口(下载进度态,`--preview update-progress`) | 27 MB | 28 MB |

下载本身不进本进程 footprint:zip 由 `URLSessionDownloadTask`
(`UpdateProgressDownloader`)直接落盘临时文件,按字节回报进度,进程内不持有
整包;manifest 与签名是小 JSON(`URLSession.data`);解压走 `/usr/bin/ditto`
子进程,替换走 `/usr/bin/ditto` 脚本 —— 子进程内存不计入本进程。

## 2.0.7 当时未覆盖的场景

- 快捷提问的图片附件添加/移除峰值(需要带图片的预览夹具);
- 历史窗口大数据量(数千条)滚动峰值(需要可注入的历史夹具);
- Sparkle 更新窗口与实际下载/安装阶段;
- Release 应用的真实长文流式、打字机与 Markdown 完成切换。

已覆盖:设置窗口按 section 分布、菜单栏空闲长期驻留、流式输出峰值、
旧更新窗口预览、快捷提问面板(2.0.6 节)、历史窗口(2.0.6 节)。预览结果均
只覆盖各自的 Debug 演示场景。

## 2.0.6 基线(设置窗口 Liquid Glass 收尾后)

记录环境:Apple Silicon、macOS 27.2、
`scripts/run-ui-preview.sh <surface> light` 启动的隔离预览进程
(`com.snapai.preview` 独立 UserDefaults suite,预览假数据 1 供应商 / 4 条历史),
启动后静置约 10 秒再用 `scripts/profile-runtime-memory.sh <pid> <label>` 采样。
该入口实际构建 Debug 并做 ad-hoc 签名;原文的“release 配置 + 本地签名”
与记录命令不一致,现予更正,数值保留为历史预览样本。
footprint 数值含 SwiftUI 渲染树与窗口材质,不同设备与系统版本下仅可同条件对比。

| 场景 | Physical footprint | Peak | RSS | 观察 |
| --- | ---: | ---: | ---: | --- |
| 设置窗口打开(AI 模型页) | 50 MB | 51 MB | 约 130 MB | 全量设置树 + 侧栏 behind-window 材质 |
| 快捷提问面板 | 27 MB | 27 MB | 约 105 MB | 最轻的输入面板 |
| 历史窗口(4 条预览数据) | 40 MB | 40 MB | 约 128 MB | 双栏 + Markdown 渲染 |

1.6.55 记录为 Release,本节来自 Debug 预览,不能据此断言内存持平或没有新增
常驻分配。关闭窗口释放 hosting controller 的生命周期策略(1.6.56 节)
仍可通过源码与生命周期回归独立验证。
