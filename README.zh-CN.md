# Lowverhead

*让系统监控本身更省资源。*

Lowverhead 是一款轻量、开源的 macOS 菜单栏系统监控工具，也是 [Stats](https://github.com/exelban/stats) 的一个专注于性能优化的分支。

[English](README.md) · [菜单栏与弹窗](docs/menubar/README.md) · [服务权限](CollectorHelper/README.md)

<picture>
  <source media="(max-width: 700px) and (prefers-color-scheme: dark)" srcset="docs/menubar/panels-narrow-dark.png">
  <source media="(max-width: 700px)" srcset="docs/menubar/panels-narrow-light.png">
  <source media="(prefers-color-scheme: dark)" srcset="docs/menubar/panels-dark.png">
  <img alt="Lowverhead 菜单栏小组件及对应弹窗，依次显示内存压力、CPU 逐核使用率、CPU 和 GPU 均温、上传和下载速率" src="docs/menubar/panels-light.png">
</picture>

点击菜单栏小组件即可查看历史曲线和详细读数。上图用示例数据展示各弹窗的上半部。[查看四个完整弹窗](docs/menubar/README.md#完整弹窗)。

我们独立维护 Lowverhead。感谢 Stats 原作者 Serhiy Mytrovtsiy 以及[上游贡献者和译者](docs/credits.md)。

## 性能

Lowverhead 的目标是在你选定的刷新频率下，减少监控占用的 CPU 时间和能耗。大多数实时指标默认每秒刷新一次，优先使用已保存或从 Stats 导入的刷新间隔。

多个模块可以共用一份通过 macOS 原生接口获取的进程快照。即使某项读数没有显示在菜单栏，「传感器」也会保留它的历史曲线。

### 本机实测

与 Stats 相比，Lowverhead 在**日常亮屏使用时少用 37% 的 CPU 时间**，在**双屏熄灭时少用 81%**。测试期间主机始终保持清醒。亮屏时两者的中断唤醒次数接近，三轮中有一轮 Lowverhead 更多。

我们在同一台接电的 M5 Pro Mac（macOS 27.3.1）上同时运行两款应用，各用自己的菜单栏样式，菜单均收起，网络连通性检测均关闭。CPU、内存、网络和传感器每秒刷新，电池每 5 秒刷新。

每列按 **Stats 3.1.5 → Lowverhead 0.1.0** 排列。熄屏测试使用较早的构建，表头标明了各自的提交号。每个场景测 3 轮，每轮 180 秒，取中位数。百分比按舍入前的中位数计算。

| 指标 | 双屏亮屏（`7f6c86b0`） | 双屏熄屏（`575b0e98`） |
| --- | ---: | ---: |
| CPU 时间（秒） | 10.84 → 6.81 (−37.2%) | 11.44 → 2.18 (−80.9%) |
| 每秒指令数（百万条） | 269.0 → 132.2 (−50.9%) | 266.9 → 35.0 (−86.9%) |
| 每秒 CPU 周期数（百万次） | 134.8 → 80.7 (−40.2%) | 120.2 → 18.0 (−85.0%) |
| 进程能量估算（mJ） | 5,822 → 2,720 (−53.3%) | 5,111 → 466 (−90.9%) |
| 中断唤醒次数 | 1,133 → 1,114 (−1.7%) | 1,161 → 181 (−84.4%) |
| CPU 包空闲唤醒次数 | 18 → 14 | 0 → 0 |

CPU 时间和唤醒次数包含已回收的子进程。指令数、周期数和能量估算仅统计主进程。表中不含辅助服务和 WindowServer，进程能量估算无法直接换算成电池续航。

## 从 Stats 迁移

Lowverhead 可以和 Stats 同时运行。首次启动时，你可以从 Stats 复制一次偏好设置。两款应用各自保存设置和历史记录，导入时会跳过账户信息和联网授权。

选择「全新开始」时，四款菜单栏小组件默认启用 Lowverhead 样式，内存排行默认开启「合并进程」，按应用汇总相关进程的内存占用。导入设置或升级时会保留原有选择。

[Stats 功能介绍](https://github.com/exelban/stats/blob/v3.1.6/README.md#features)列出了各个监控模块。迁移前有几点差异值得留意。

- Lowverhead 显示风扇转速，调速由 macOS 负责。
- 不提供 System Stats、公网 IP 查询和桌面小组件。
- 网络连通性检测和 NTP 时钟同步默认关闭。

## 开始使用

Lowverhead 面向搭载 Apple Silicon 的 Mac。可在 [GitHub Releases](https://github.com/detecti1/lowverhead/releases) 查看可用版本。打开前请用同一版本的 `SHA256SUMS` 校验 ZIP。应用使用自签名证书，未经 Apple 公证。

首次启动时，需要管理员授权安装[只读系统服务](CollectorHelper/README.md)。服务按需启动，能将当前账户无权直接查看的进程纳入排行。只有安装服务的账户可以使用它。

删除应用前，请打开「设置 → 进程排行」，点击「卸载服务并退出」旁的「卸载」。本地构建和服务恢复步骤见[使用指南](docs/guide.zh-CN.md)。

## 上游与许可

当前基于 [Stats v3.1.6（15584a02）](https://github.com/exelban/stats/tree/15584a028df8278ac7941f8afa215fb946d40d9a)。使用 Lowverhead 时遇到问题，请在[本项目的问题列表](https://github.com/detecti1/lowverhead/issues)反馈。

macOS 27 的功率通道映射改编自 [macmon](https://github.com/vladkens/macmon/tree/73d58f51f609cc7c4285440a76e931dfd20f3e11)，遵循其 [MIT 许可](Fork/Energy/macmon-LICENSE.txt)。

本项目采用 [MIT 许可](LICENSE)。原作版权 © 2019 Serhiy Mytrovtsiy。
