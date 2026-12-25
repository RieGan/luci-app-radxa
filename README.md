# luci-app-radxa

LuCI app for OpenWrt that shows what a Radxa board is doing (ports, USB, PCIe,
temperatures, storage, power rails), keeps history graphs, writes alerts to the
system log, and controls the fan, the CPU governor and the LEDs.

## Features

Everything is under **Status → Radxa**:

- **Overview**: temperature, fan, CPU and memory tiles, a board diagram whose ports
  are coloured by state, all temperature sensors, CPU frequencies, power rails, LEDs.
- **Ports**: network ports with speed, counters and errors (and a hint when the other
  end is what limits the speed), PCIe link per slot, USB ports and the USB device tree.
- **Storage**: NVMe health (wear, spare, media errors, temperature), SD/eMMC, disk
  usage and activity.
- **History**: temperatures, CPU, memory, fan level and traffic, one point per minute.
- **Controls**: fan curve or fixed level, CPU governor and maximum frequency, LEDs,
  alert limits, and buttons to restart or shut down the board. After a shutdown the
  board only starts again when its power is unplugged and plugged back in.

## Tested hardware

| Board | OpenWrt | Result |
|---|---|---|
| Radxa ROCK 5B+ | 25.12.0, kernel 6.12.71 | Works, with named ports and the board diagram |

Other boards show the same data grouped by controller, without port names or the
diagram. Fan control needs a `pwm-fan` that the kernel drives from a thermal zone.

Port names on the ROCK 5B+ come from schematic v1.21 and from the running board:

| Port | Controller |
|---|---|
| USB 3.0 Type-A, port A | `fc400000.usb:1` |
| USB 3.0 Type-A, port B | `fcd00000.usb:1`, `fc880000.usb:1`, `fc8c0000.usb:1` |
| USB 2.0 Type-A 1 / 2 (by wiring) | `fc800000.usb:1.1` / `fc800000.usb:1.2` |
| Onboard Wi‑Fi/Bluetooth | `fc800000.usb:1.3` |
| M.2 B-key (modem slot) | `fc800000.usb:1.4` |
| M.2 M-key 1 / 2 | PCI domain `0000` / `0001` |
| Onboard Wi‑Fi / 2.5G Ethernet | PCI domain `0002` / `0004` |

"By wiring" means the name was worked out from the hub's wiring, not confirmed by
plugging something in. The two may be swapped.

## Install

OpenWrt 25.12 or newer (apk). Download `luci-app-radxa-*.apk` from the
[releases page](https://github.com/RieGan/luci-app-radxa/releases), copy it to the
board and install it:

```sh
scp -O luci-app-radxa-*.apk root@192.168.1.1:/tmp/
ssh root@192.168.1.1 'apk update && apk add --allow-untrusted /tmp/luci-app-radxa-*.apk'
```

`--allow-untrusted` is needed because the package is not signed by OpenWrt. The
package works on every architecture and also installs `nvme-cli`.

## Configuration

Use the Controls page, or edit `/etc/config/radxa` and run `/etc/init.d/radxa reload`.

| Section | Option | Default | Description |
|---|---|---|---|
| `main` | `enabled` | `1` | Run the service |
| `main` | `interval` | `5` | Seconds between readings, 2–60 |
| `main` | `history_hours` | `24` | Hours of history, 1–72 |
| `alerts` | `cpu_temp` | `80` | °C, `0` switches it off |
| `alerts` | `nvme_temp` | `70` | °C, `0` switches it off |
| `alerts` | `disk_used` | `90` | %, `0` switches it off |
| `alerts` | `link` | `1` | Ethernet link and speed changes |
| `fan` | `mode` | `auto` | `auto`, `curve` or `manual` |
| `fan` | `point` (list) | `45:1 55:2 62:3 68:4 73:5 78:6` | Curve points, `°C:level` |
| `fan` | `level` | – | Level for `manual`, 1–6 |
| `cpu` | `policyN_governor` | – | One of the governors the kernel offers |
| `cpu` | `policyN_max_freq` | – | kHz |
| `led` | `name`, `trigger`, `brightness` | – | One section per LED |

A CPU option or LED section that you remove goes back to the value it had before.
LEDs that are set up in System → LED Configuration are left alone. Brightness only
applies to the trigger `none`.

Stopping the service gives the fan back to the kernel but leaves CPU and LED settings
as they are until you change them or reboot.

An invalid value is never applied: the default is used, and the reason is shown in the
app and in the system log.

### Fan modes

- `auto`: the kernel's own control. Nothing is changed.
- `curve`: 2 to 6 points with rising temperatures (30–80 °C) and levels that do not
  fall. The last point must be level 6. The level changes in steps, and goes down only
  when the temperature is 3 °C below a point.
- `manual`: a fixed level. At 80 °C the fan goes to full speed and back to the kernel,
  until the temperature is below 75 °C.

In `curve` and `manual` the kernel's two fan trip temperatures are raised to 80 °C and
85 °C, so the kernel takes the fan back if the service dies. They are restored when the
service stops, when it starts again and when you return to `auto`. The critical
shutdown temperature and the CPU throttling temperatures are never touched.

The board has no fan speed sensor, so the app shows a speed level and the PWM duty,
not RPM.

## System log

`logread -e radxad`. Nothing is logged for the state found at start; a temperature
that stays above its limit is.

| Priority | Message |
|---|---|
| warning / notice | `CPU temperature high: …` after 3 readings / `… back to normal` 5 °C below the limit |
| warning / notice | `/mnt/data is … % full` / `… usage back to normal` 2 % below the limit |
| warning / notice | `eth0 link down` / `eth0 link up (1000 Mb/s)`, `eth0 speed changed …` |
| err | `nvme0 reports critical warning 0x…`, `nvme0 media errors rose from … to …` |
| warning / notice | `M.2 B-key (modem slot): USB device disappeared` / `… is back` |
| err | `Fan: …`, `Config: …` for settings that were not accepted |

## Limits

- History is kept in RAM and is lost on reboot. It is saved to `/var/run` every 10
  minutes and when the service stops, so a crash can lose up to 10 minutes.
- Not available in the OpenWrt kernel for this board, so not shown: USB-C state, GPU and
  NPU load, input voltage and USB Power Delivery.
- An unplugged USB device that returns within one reading interval is not noticed.

## Development

```sh
scripts/check.sh                       # unit tests, ucode/JS syntax, JSON, shellcheck, privacy
scripts/build.sh                       # build dist/luci-app-radxa-<ver>.apk
scripts/deploy.sh [root@192.168.50.1]  # build, copy and install
```

`check.sh` and `build.sh` use podman or docker. Without them, set `UCODE` to a ucode
command that sees the repo as `/w`, and `SDK_DIR` to an unpacked OpenWrt SDK.
`deploy.sh` passes `SSH_OPTS` to ssh and scp. `check.sh` also needs `node`, `jq` and
`shellcheck`.

The daemon `/usr/sbin/radxad` is written in ucode and publishes the ubus object
`radxa` with the methods `status`, `history` and `apply`. To name the ports of another
board, add it to `root/usr/share/ucode/radxa/boards.uc`.

### Release

1. Bump `PKG_VERSION` (and reset `PKG_RELEASE`) in `luci-app-radxa/Makefile`.
2. Commit, then tag and push: `git tag vX.Y.Z && git push origin main vX.Y.Z`.
3. CI builds the package with the OpenWrt SDK and attaches the `.apk` to the GitHub release.

## License

Apache-2.0, see [LICENSE](LICENSE).
