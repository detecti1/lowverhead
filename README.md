# Lowverhead

*System monitoring with less overhead.*

A lightweight, open-source system monitor for the macOS menu bar. A performance-focused fork of [Stats](https://github.com/exelban/stats).

[中文说明](docs/guide.zh-CN.md) · [Menu bar examples](docs/menubar/README.md) · [Service permissions](CollectorHelper/README.md)

Lowverhead is independently maintained. Stats was created by Serhiy Mytrovtsiy. We thank the [upstream contributors and translators](docs/credits.md).

## Build a local copy

This is an Apple Silicon development build. It has no public release or notarization. With full Xcode selected, run the following from the repository root as a regular user.

```sh
Fork/Signing/create.sh  # Once per Mac and login account, before the first build
Fork/build.sh
build/Lowverhead.app/Contents/MacOS/Lowverhead --collector-preflight
```

The one-time setup creates a local signing identity in your login keychain. Its private key is non-exportable. This does not add a trusted root or require a paid developer account. Only sign code you trust. Anyone who can use the key with the app identifier can build a client the service accepts for your account.

For subsequent builds, run only `Fork/build.sh`. It uses the pinned identity and stops if it is missing. It builds the committed revision in a temporary directory, signs the app and service locally, and writes `build/Lowverhead.app`. Use `Fork/build.sh --worktree` to include local edits. The preflight verifies the bundle and embedded files without installing anything. Use **Lowverhead.app** for daily testing. The Xcode project and validation builds retain the upstream target names and identifiers.

Open the app to set it up. First launch requires administrator approval for a [read-only system service](CollectorHelper/README.md). Only the installing account can use the service. It starts on demand and returns limited process rankings and aggregate counters for process-based network monitoring. Existing installations using ad hoc signatures need one repair to migrate. Compatible builds signed with the same identity reuse the service. Keep these builds local. They are self-signed and have no verified publisher identity.

Start fresh or copy preferences once from Stats if available. Stats keeps its own defaults, database and helper. Network consent, accounts, fan controls and service state are excluded from the copy.

Each source build uses your own signing identity. If you switch to a build signed with a different certificate, repair the service to authorize the new identity.

## What changed

- CPU, memory, disk, battery and network rankings use native snapshots while visible. CPU shows the interval average per core. Disk rates use the actual elapsed time. Grouped memory totals can differ from Stats. Battery POWER is a relative score. Network rankings and process totals depend on the private NetworkStatistics framework. Interface totals are independent of the service.
- Live metrics default to one second. Battery status defaults to five seconds, disk capacity to ten, CPU load averages to fifteen and SMART to thirty. Saved and imported intervals take precedence.
- Four resident readers align their timers. Sensors and GPU share overlapping energy reads while keeping separate histories. On macOS 27, supported AppleCLPC drivers supply CPU, GPU, ANE and memory power. Unsupported channels are omitted. Missing samples leave gaps in history.
- Temperature and fan speed are read-only. System Stats, public IP queries, upstream update checks and the WidgetKit extension are disabled. Connectivity probes and NTP are opt-in.

If the service disconnects, independent metrics continue. Reopen the rankings to retry or choose **Settings → Process rankings → Repair**. Upgrading from a service without battery or network support requires one repair. To remove the service, choose **Remove service and quit** before deleting the app. See the [Chinese guide](docs/guide.zh-CN.md) for command-line recovery.

## Verify a build

```sh
swift test --package-path Collector
Fork/Validation/build.sh HEAD test
Fork/Validation/Installer/run.sh
CollectorHelper/check-client.sh
```

These checks run without an administrator password. The installer simulation requires a local build. The XPC test registers and removes a temporary user job. End-to-end battery savings have not been established.

## Upstream and license

The current upstream baseline is [Stats v3.1.6 at 15584a02](https://github.com/exelban/stats/tree/15584a02). Please report Lowverhead issues in [this repository](https://github.com/detecti1/lowverhead/issues).

The macOS 27 power channel mapping is adapted from [macmon](https://github.com/vladkens/macmon/tree/73d58f51f609cc7c4285440a76e931dfd20f3e11) under its [MIT license](Fork/Energy/macmon-LICENSE.txt).

Distributed under the [MIT License](LICENSE). Original copyright © 2019 Serhiy Mytrovtsiy.
