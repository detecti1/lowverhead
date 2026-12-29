# Lowverhead menu bar and popups

[Home](../../README.md) · [简体中文](README.zh-CN.md) · [Full popups](#full-popups)

From left to right, the menu bar shows RAM, CPU, Sensors and Network. Hold ⌘ and drag individual widgets to reorder them.

<img src="light.png" width="264" alt="Light menu bar with a RAM pie chart, two CPU bars, C/G temperatures and upload and download speeds">
<img src="dark.png" width="264" alt="The same widgets on a dark menu bar">

## Recreate this layout

In each module’s **Widgets** tab, choose the widget below and turn on **Lowverhead**. If you choose **Start fresh**, all four styles are on by default. Your setup preset determines which widgets appear. Imports and upgrades preserve your existing choices.

| Module | Widget | Settings shown |
| --- | --- | --- |
| RAM | Pie chart | Turn on **Label** and turn off **Monochrome accent**. |
| CPU | Bar chart | Turn on **Label** and choose **System accent**. In the module settings, enable **Cluster grouping** and disable per-core usage and the system/user split. |
| Sensors | Stack | Select **Average CPU** followed by **Average GPU**. Choose **Two rows** and **C / G** labels. Enable **Monospaced font** and center the readings. |
| Network | Speed | Choose **Two rows** with upload first. Put the arrows on the left, align the numbers to the right and show units. |

**Mean temperature labels (two rows)** defaults to **None**. Choose [C / G](sensors-short.png) to save space or [CPU / GPU](sensors-full.png) for full labels. Labels follow their readings when you swap the rows. [See the layout at low network speeds](menu-spacing.png).

The style switch affects only the menu bar. To reset an individual color, choose **Lowverhead** in its color menu.

## Full popups

Each preview highlights the widget that opens the popup. The readings are examples. You can expand or collapse details in either appearance.

[RAM history expanded](memory-en-light.png) · [RAM history collapsed](memory-en-dark.png) · [CPU cores in light mode](cpu-en-light.png) · [CPU cores in dark mode](cpu-en-dark.png)

<a href="memory-en-dark.png"><img src="memory-en-dark.png" width="336" align="top" alt="RAM pie chart and popup with memory pressure, swap usage, memory breakdown and top processes"></a>
<a href="cpu-en-dark.png"><img src="cpu-en-dark.png" width="336" align="top" alt="CPU bars and popup with stacked usage history, load averages, per-core usage, cluster frequencies and top processes"></a>

[Chip temperature map](sensors-en-light.png) · [Values and sensor history](sensors-en-dark.png) · [Network interface expanded](network-en-light.png) · [Network interface collapsed](network-en-dark.png)

<a href="sensors-en-light.png"><img src="sensors-en-light.png" width="336" align="top" alt="C/G temperatures and Sensors popup with CPU and GPU history, fan speeds, chip temperatures and power readings"></a>
<a href="network-en-light.png"><img src="network-en-light.png" width="336" align="top" alt="Network speeds and popup with upload and download history, totals, top processes and interface details"></a>
