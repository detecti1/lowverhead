# Lowverhead

*System monitoring with less overhead.*

A lightweight, open-source system monitor for the macOS menu bar. A performance-focused fork of [Stats](https://github.com/exelban/stats).

[简体中文](README.zh-CN.md) · [Menu bar and popups](docs/menubar/README.md) · [Service permissions](CollectorHelper/README.md)

<picture>
  <source media="(max-width: 700px)" srcset="docs/menubar/panels-en-narrow-light.png">
  <img alt="Light and dark menu bars with four full popups. Memory and Sensors in light mode, CPU and Network in dark mode" src="docs/menubar/panels-en-light.png">
</picture>

<details>
<summary>Show the same popups with light and dark modes reversed</summary>

<picture>
  <source media="(max-width: 700px)" srcset="docs/menubar/panels-en-narrow-dark.png">
  <img alt="Light and dark menu bars with four full popups. Memory and Sensors in dark mode, CPU and Network in light mode" src="docs/menubar/panels-en-dark.png">
</picture>

</details>

Click a menu bar widget to see history, top processes, or chip temperatures. The screenshots use sample data. [Configure the widgets](docs/menubar/README.md).

Lowverhead is independently maintained. Stats was created by Serhiy Mytrovtsiy. We thank the [upstream contributors and translators](docs/credits.md).

## Performance

Lowverhead aims to use less CPU time and energy at your chosen refresh rate. Most live readings update once a second unless you save or import another interval.

Modules can share a process snapshot from native macOS APIs. **Sensors** keeps history even for readings hidden from the menu bar.

### Local comparison

During light web browsing, Lowverhead used **38% less CPU time** and executed 50% fewer instructions than Stats. Estimated process energy was 54% lower. The median interrupt wakeup count was 1.3% higher, a difference of 13 wakeups over 180 seconds.

Stats 3.1.5 keeps refreshing the menu bar when displays sleep. In an earlier test with both displays asleep and the Mac awake, Stats used about as much CPU time as it did with the displays on.

Both displays stayed on for the comparison below. We simulated display sleep by triggering Lowverhead’s built-in pause in menu bar drawing. Data collection, history and alerts continued. Stats kept refreshing normally.

**Stats 3.1.5 → Lowverhead 0.1.3** · Measured at `cf6a3af5`. Median of three 180-second runs per scenario.

| Metric | Normal use | Simulated display sleep |
| --- | ---: | ---: |
| CPU time (s) | 10.84 → 6.75 (−37.8%) | 11.07 → 2.19 (−80.2%) |
| Instructions (millions/s) | 268.9 → 134.4 (−50.0%) | 268.0 → 41.7 (−84.4%) |
| CPU cycles (millions/s) | 128.9 → 77.3 (−40.0%) | 129.6 → 21.7 (−83.2%) |
| Estimated process energy (mJ) | 6,011 → 2,793 (−53.5%) | 5,874 → 659 (−88.8%) |
| Interrupt wakeups | 1,034 → 1,047 (+1.3%) | 1,042 → 225 (−78.4%) |
| Package idle wakeups | 23 → 16 | 26 → 3 |

<details>
<summary>Test setup and measurement limits</summary>

We ran both apps together on an M5 Pro Mac running macOS 27.3.1 on AC power. Each used its own menu bar style, with menus closed and connectivity checks off. CPU, memory, network and sensors refreshed every second, and battery status every five seconds.

Percentages use unrounded medians. CPU time and wakeups include reaped child processes. Instructions, cycles and estimated energy cover only the main processes. Helpers and WindowServer are excluded. Process energy estimates cannot predict battery life.

</details>

## Coming from Stats

Lowverhead and Stats can run side by side with separate settings and history. A one-time import copies preferences, excluding accounts and network permissions.

**Start fresh** enables Lowverhead styles for four menu bar widgets and turns on **Combined processes** in the RAM settings. The memory ranking groups related processes by app. Importing or upgrading preserves your existing choices.

The [Stats feature overview](https://github.com/exelban/stats/blob/v3.1.6/README.md#features) covers shared modules. Three differences matter when switching.

- Lowverhead shows fan speeds and leaves fan control to macOS.
- System Stats, public IP lookups and desktop widgets are unavailable.
- Connectivity checks and NTP clock synchronization are off by default.

## Getting started

Lowverhead targets Apple Silicon Macs. Check [GitHub Releases](https://github.com/detecti1/lowverhead/releases) for available builds. Verify the ZIP against the accompanying `SHA256SUMS` before opening it. Builds are self-signed and have not been notarized by Apple.

First launch requires administrator approval to install a [read-only system service](CollectorHelper/README.md). It starts on demand so process rankings can include processes your account cannot inspect directly. Only the installing account can use it.

Before deleting the app, open **Settings → Process rankings** and click **Uninstall** beside **Remove service and quit**. For local builds and recovery, see the [Chinese guide](docs/guide.zh-CN.md).

## Credits and License

The current upstream baseline is [Stats v3.1.6 at 15584a02](https://github.com/exelban/stats/tree/15584a028df8278ac7941f8afa215fb946d40d9a).

The macOS 27 power channel mapping is adapted from [macmon](https://github.com/vladkens/macmon/tree/73d58f51f609cc7c4285440a76e931dfd20f3e11) under its [MIT license](Fork/Energy/macmon-LICENSE.txt).

Distributed under the [MIT License](LICENSE). Original copyright © 2019 Serhiy Mytrovtsiy.

---

[Issues](https://github.com/detecti1/lowverhead/issues) · [Contributors](docs/credits.md) · [LINUX DO](https://linux.do)
