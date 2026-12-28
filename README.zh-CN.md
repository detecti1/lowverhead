# Lowverhead

*让系统监控本身更省资源。*

Lowverhead 是一款轻量、开源的 macOS 菜单栏系统监控工具，也是 [Stats](https://github.com/exelban/stats) 的一个专注于性能优化的分支。

[English](README.md) · [菜单栏示例](docs/menubar/README.md) · [服务权限](CollectorHelper/README.md)

我们独立维护 Lowverhead。感谢 Stats 原作者 Serhiy Mytrovtsiy 以及[上游贡献者和译者](docs/credits.md)。

## 性能

Lowverhead 旨在保持你选定的刷新频率，同时减少监控占用的 CPU 时间和消耗的电量。大多数实时指标默认每秒刷新一次，优先使用你已保存或从 Stats 导入的刷新间隔。

Lowverhead 通过 macOS 原生接口获取进程排行。多个模块同时需要进程数据时，可以共用同一份快照。

你可以选择在菜单栏显示哪些读数。即使只显示两项温度，打开「传感器」仍能查看所有监测项的历史曲线。

*性能对比数据待验证后补充。*

## 从 Stats 迁移

Lowverhead 可以和 Stats 同时运行。首次启动时，你可以从 Stats 复制一次偏好设置。两款应用各自保存设置和历史记录，导入时会跳过账户信息和联网授权。

选择「全新开始」时，四款菜单栏小组件默认启用 Lowverhead 样式。导入设置或升级时会保留原有的样式选择。

[Stats 功能介绍](https://github.com/exelban/stats/blob/v3.1.6/README.md#features)列出了各个监控模块。迁移前有几点差异值得留意。

- Lowverhead 显示风扇转速，调速由 macOS 负责。
- 不提供 System Stats、公网 IP 查询和桌面小组件。
- 网络连通性检测和 NTP 时钟同步默认关闭。

## 开始使用

Lowverhead 目前面向搭载 Apple Silicon 的 Mac，尚未公开发布安装包。本地构建版本使用自签名证书，未经 Apple 公证。

首次启动时，需要管理员授权安装[只读系统服务](CollectorHelper/README.md)。服务按需启动，能将当前账户无权直接查看的进程纳入排行。只有安装服务的账户可以使用它。

删除应用前，请打开「设置 → 进程排行」，点击「卸载服务并退出」旁的「卸载」。本地构建和服务恢复步骤见[使用指南](docs/guide.zh-CN.md)。

## 上游与许可

当前基于 [Stats v3.1.6（15584a02）](https://github.com/exelban/stats/tree/15584a028df8278ac7941f8afa215fb946d40d9a)。使用 Lowverhead 时遇到问题，请在[本项目的问题列表](https://github.com/detecti1/lowverhead/issues)反馈。

macOS 27 的功率通道映射改编自 [macmon](https://github.com/vladkens/macmon/tree/73d58f51f609cc7c4285440a76e931dfd20f3e11)，遵循其 [MIT 许可](Fork/Energy/macmon-LICENSE.txt)。

本项目采用 [MIT 许可](LICENSE)。原作版权 © 2019 Serhiy Mytrovtsiy。
