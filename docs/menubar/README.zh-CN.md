# Lowverhead 菜单栏与弹窗

[中文首页](../../README.zh-CN.md) · [English](README.md) · [使用指南](../guide.zh-CN.md) · [完整弹窗](#完整弹窗)

从左到右依次是内存、CPU、传感器和网络。按住 ⌘ 拖动独立的菜单栏小组件即可调整顺序。

<img src="light.png" width="264" alt="浅色菜单栏上的 RAM 饼图、CPU 双柱、C/G 双行均温和上下行网速">
<img src="dark.png" width="264" alt="深色菜单栏上的同一组小组件">

## 如何设置

在各模块的「小组件」页选择下表中的小组件，打开 **Lowverhead** 开关。选择「全新开始」时，这四个样式默认开启，向导预设决定显示哪些小组件。导入设置或升级时会保留已有选择。

| 模块 | 小组件 | 图中设置 |
| --- | --- | --- |
| [内存](../guide.zh-CN.md#内存弹窗) | 饼图 | 开启「标签」，关闭「黑白」。 |
| [CPU](../guide.zh-CN.md#cpu-弹窗) | 柱状图 | 开启「标签」，颜色选「系统强调色」。在模块设置中开启「按集群分组」，关闭逐核和系统/用户拆分。 |
| [传感器](../guide.zh-CN.md#传感器与历史) | 叠放 | 依次选中 Average CPU 和 Average GPU，选「双行」和「C / G」标签，开启「等宽字体」并居中对齐。 |
| [网络](../guide.zh-CN.md#网络弹窗) | 速度 | 选「双行」，先上传后下载。箭头放在左侧，数值右对齐，显示单位。 |

「均温标签（双行）」默认为「无」。可选 [C / G](sensors-short.png) 节省空间，或选 [CPU / GPU](sensors-full.png) 显示全称。交换两行顺序时，标签会跟随对应的温度读数。[查看低网速时的布局](menu-spacing.png)。

样式开关只影响菜单栏。要恢复某一项的默认颜色，在该项的颜色菜单中选择 **Lowverhead**。

## 完整弹窗

每张图都高亮了打开弹窗的菜单栏小组件。图中使用示例数据，展开和收起状态可在任一外观下切换。

[内存历史展开](memory-light.png) · [内存历史收起](memory-dark.png) · [逐核详情（浅色）](cpu-light.png) · [逐核详情（深色）](cpu-dark.png)

<a href="memory-dark.png"><img src="memory-dark.png" width="336" align="top" alt="RAM 饼图与内存弹窗，显示内存压力、交换用量、内存构成和进程排行"></a>
<a href="cpu-dark.png"><img src="cpu-dark.png" width="336" align="top" alt="CPU 双柱与 CPU 弹窗，显示堆叠历史、平均负载、逐核使用率、分组频率和进程排行"></a>

[芯片温度分布](sensors-light.png) · [数值与单项历史](sensors-dark.png) · [网络接口展开](network-light.png) · [网络接口收起](network-dark.png)

<a href="sensors-light.png"><img src="sensors-light.png" width="336" align="top" alt="C/G 均温与传感器弹窗，显示温度曲线、双风扇、芯片温度分布和功率"></a>
<a href="network-light.png"><img src="network-light.png" width="336" align="top" alt="双行网速与网络弹窗，显示上传和下载趋势、累计流量、进程排行和接口详情"></a>
