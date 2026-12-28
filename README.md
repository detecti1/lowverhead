# Lowverhead

*System monitoring with less overhead.*

A lightweight, open-source system monitor for the macOS menu bar. A performance-focused fork of [Stats](https://github.com/exelban/stats).

[简体中文](README.zh-CN.md) · [Menu bar examples](docs/menubar/README.md) · [Service permissions](CollectorHelper/README.md)

Lowverhead is independently maintained. Stats was created by Serhiy Mytrovtsiy. We thank the [upstream contributors and translators](docs/credits.md).

## Performance

Lowverhead aims to use less CPU time and energy at the refresh rate you choose. Most live readings update once a second by default. Saved and imported intervals take precedence.

Lowverhead uses native macOS APIs for process rankings. When several modules need process data at once, they can share a single snapshot.

You choose what appears in the menu bar. Even if you show just two temperatures, you can still open **Sensors** to see the history of every monitored sensor.

*Benchmark results are pending validation.*

## Coming from Stats

You can run Lowverhead alongside Stats and import your Stats preferences once. The apps keep separate settings and history. The import skips accounts and network permissions.

The [Stats feature overview](https://github.com/exelban/stats/blob/v3.1.6/README.md#features) covers the monitoring modules. A few differences matter when switching.

- Lowverhead shows fan speeds and leaves fan control to macOS.
- System Stats, public IP lookups and desktop widgets are unavailable.
- Connectivity checks and NTP clock synchronization are off by default.

## Getting started

Lowverhead currently targets Apple Silicon Macs. There is no public binary release yet. Local builds are self-signed and have not been notarized by Apple.

First launch requires administrator approval to install a [read-only system service](CollectorHelper/README.md). It starts on demand so process rankings can include processes your account cannot inspect directly. Only the installing account can use it.

Before deleting Lowverhead, open **Settings → Process rankings** and click **Uninstall** next to **Remove service and quit**. The [Chinese user guide](docs/guide.zh-CN.md) also covers local builds and service recovery.

## Upstream and license

The current upstream baseline is [Stats v3.1.6 at 15584a02](https://github.com/exelban/stats/tree/15584a028df8278ac7941f8afa215fb946d40d9a). Please report Lowverhead issues in [this repository](https://github.com/detecti1/lowverhead/issues).

The macOS 27 power channel mapping is adapted from [macmon](https://github.com/vladkens/macmon/tree/73d58f51f609cc7c4285440a76e931dfd20f3e11) under its [MIT license](Fork/Energy/macmon-LICENSE.txt).

Distributed under the [MIT License](LICENSE). Original copyright © 2019 Serhiy Mytrovtsiy.
