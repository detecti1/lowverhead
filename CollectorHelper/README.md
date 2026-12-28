# Lowverhead process service

Lowverhead uses a read-only system service to include processes that a normal account cannot inspect. First launch requires administrator approval to install and verify the service. Building the app and running `--collector-preflight` do not install it.

## Access and data

The service starts on demand. It accepts requests from the installing account and checks the client's application identifier and signing certificate. The app checks the service identity in return. Another compatible build with the same identifier and certificate can access the service, including an older build. Only sign source you trust.

Each ranking returns up to 15 process IDs and the requested values. Network totals include a process count and aggregate byte counts. For transfer rates, the app also requests the system uptime at which the service sampled those counters. The service does not return command lines, paths, process names or network addresses. It has no fan control or remote control operations.

The [installer](manage.sh) manages two system files.

- `/Library/PrivilegedHelperTools/local.lowverhead.collector`
- `/Library/LaunchDaemons/local.lowverhead.collector.plist`

## Recovery and removal

If the service is unavailable, dependent rankings are hidden and independent readings continue. Use **Settings → Process rankings → Repair** if the signing identity changed or the service needs replacing.

Choose **Remove service and quit** before deleting the app. Moving the app to the Trash alone leaves the service installed. If the UI is unavailable, quit the app and run the following as the original installing user. Adjust the path if the app is elsewhere. macOS will request administrator approval.

```sh
/Applications/Lowverhead.app/Contents/MacOS/Lowverhead --collector-uninstall
```

[中文安装与恢复说明](../docs/guide.zh-CN.md)
