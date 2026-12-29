# Lowverhead

*System monitoring with less overhead.*

A lightweight, open-source system monitor for the macOS menu bar. A performance-focused fork of [Stats](https://github.com/exelban/stats).

[简体中文](README.zh-CN.md) · [Menu bar and popups](docs/menubar/README.md) · [Service permissions](CollectorHelper/README.md)

<picture>
  <source media="(max-width: 700px) and (prefers-color-scheme: dark)" srcset="docs/menubar/panels-en-narrow-dark.png">
  <source media="(max-width: 700px)" srcset="docs/menubar/panels-en-narrow-light.png">
  <source media="(prefers-color-scheme: dark)" srcset="docs/menubar/panels-en-dark.png">
  <img alt="Lowverhead menu bar widgets above their popups, showing memory pressure, CPU usage by core, CPU and GPU temperatures, and upload and download speeds" src="docs/menubar/panels-en-light.png">
</picture>

Click a widget to see its history and details. The previews above show the top of each popup with sample data. [See all four popups](docs/menubar/README.md#完整弹窗) (in Chinese).

Lowverhead is independently maintained. Stats was created by Serhiy Mytrovtsiy. We thank the [upstream contributors and translators](docs/credits.md).

## Performance

Lowverhead aims to use less CPU time and energy at your chosen refresh rate. Most live readings update once a second unless you save or import another interval.

Modules can share a process snapshot from native macOS APIs. **Sensors** keeps history even for readings hidden from the menu bar.

### Local comparison

Compared with Stats, Lowverhead used **37% less CPU time during everyday use** and **81% less with both displays off**. The Mac stayed awake throughout. With the displays on, interrupt wakeups were close, with Lowverhead recording more in one of three runs.

We ran both apps together on an M5 Pro Mac running macOS 27.3.1 on AC power. Each used its own menu bar style, with menus closed and connectivity checks off. CPU, memory, network and sensors refreshed every second, and battery status every five seconds.

Each column shows **Stats 3.1.5 → Lowverhead 0.1.0** for the build indicated. The display-off test used an earlier build. Values are medians of three 180-second runs per scenario. Percentages use unrounded medians.

| Metric | Displays on (`7f6c86b0`) | Displays off (`575b0e98`) |
| --- | ---: | ---: |
| CPU time (s) | 10.84 → 6.81 (−37.2%) | 11.44 → 2.18 (−80.9%) |
| Instructions (millions/s) | 269.0 → 132.2 (−50.9%) | 266.9 → 35.0 (−86.9%) |
| CPU cycles (millions/s) | 134.8 → 80.7 (−40.2%) | 120.2 → 18.0 (−85.0%) |
| Estimated process energy (mJ) | 5,822 → 2,720 (−53.3%) | 5,111 → 466 (−90.9%) |
| Interrupt wakeups | 1,133 → 1,114 (−1.7%) | 1,161 → 181 (−84.4%) |
| Package idle wakeups | 18 → 14 | 0 → 0 |

CPU time and wakeups include reaped child processes. Instructions, cycles and estimated energy cover only the main processes. Helpers and WindowServer are excluded. These estimates cannot predict battery life.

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

## Upstream and license

The current upstream baseline is [Stats v3.1.6 at 15584a02](https://github.com/exelban/stats/tree/15584a028df8278ac7941f8afa215fb946d40d9a). Please report Lowverhead issues in [this repository](https://github.com/detecti1/lowverhead/issues).

The macOS 27 power channel mapping is adapted from [macmon](https://github.com/vladkens/macmon/tree/73d58f51f609cc7c4285440a76e931dfd20f3e11) under its [MIT license](Fork/Energy/macmon-LICENSE.txt).

Distributed under the [MIT License](LICENSE). Original copyright © 2019 Serhiy Mytrovtsiy.
