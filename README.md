[![Build Wireless MTUSBLegacy-WIFI](https://github.com/chris1111/MTUSBLegacy/actions/workflows/build.yml/badge.svg)](https://github.com/chris1111/MTUSBLegacy/actions/workflows/build.yml) [![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](https://github.com/chris1111/MTUSBLegacy/blob/main/LICENSE) [![pages-build-deployment](https://github.com/chris1111/MTUSBLegacy/actions/workflows/pages/pages-build-deployment/badge.svg)](https://github.com/chris1111/MTUSBLegacy/actions/workflows/pages/pages-build-deployment)
# Wireless MTUSBLegacy-WIFI

MediaTek / Ralink USB Wi-Fi on macOS Big Sur 11 to Tahoe 26, without root patching.

### Building the Project:

- [x] `Clone and build MTUSBLegacy-WIFI:` Requirement Xcode 26
```bash
git clone https://github.com/chris1111/MTUSBLegacy.git && cd $HOME/MTUSBLegacy && ./Create_Build.tool
```
#### Download Release [MTUSBLegacy-WIFI](https://github.com/chris1111/MTUSBLegacy/releases) Use ➦ `Wireless MTUSBLegacy-WIFI.pkg`

MTUSBLegacy is a legacy IOUSBFamily compatibility kext that lets the original MediaTek/Ralink
driver `RT2870USBWirelessDriver.kext` 5.0.1 load on macOS versions without IOUSBFamily
(Tahoe 26). MTUSBWiFiBar is the menu bar app that scans, joins and remembers networks.

Project page: [chris1111.github.io/MTUSBLegacy](https://chris1111.github.io/MTUSBLegacy/) - Release 1.0.3

## Supported chipsets
MT7612U (MT7662), MT7610U (MT7610 / MT7630 / MT7650), MT7601U, RT5572, RT5372, RT5370,
RT3573, RT3572, RT3370, RT3072, RT3071, RT3070, RT8070, RT2870, RT2770, RT2070.
236 USB IDs - see [SUPPORTED_DEVICES.md](SUPPORTED_DEVICES.md).

Tested:

| Dongle | USB ID | Chip | macOS / bootloader |
|---|---|---|---|
| TP-Link Archer T2UH | 148f:761a | MT7610U | Tahoe 26.7.3 (OpenCore), Ventura 13 (Clover) |
| Alfa AWUS036ACM | 0e8d:7612 | MT7612U | Tahoe 26.7.3 (OpenCore), Ventura 13 (Clover) |

## Tested your adapter? Tell us
The supported list comes from the driver itself, but only real tests tell which adapters
actually work. If you try an adapter - working or not - please
[open a discussion](https://github.com/chris1111/MTUSBLegacy/discussions/new/choose) with:

- the adapter brand and model (and hardware revision if printed on it),
- its USB ID from System Information > USB (for example `148f:5370`),
- your macOS version and bootloader (OpenCore or Clover),
- the result: scan, connection, 5 GHz if the adapter has it, LED, wake from sleep,
- if something fails, `~/Library/Logs/MTUSBWiFiBar.log` (MTUSBWiFiBar > Reveal Log).

Every report is added to the tested list, so the next user knows what to buy.

## Contents
- `Shim/` - MTUSBLegacy.kext source. `MTUSBDevice`, `MTUSBInterface` and `MTUSBPipe` reproduce
  the vtable layout of IOUSBFamily 630.4.5 `IOUSBDevice`, `IOUSBInterface` and `IOUSBPipe`
  and forward to IOUSBHostInterface / IOUSBHostPipe. `MTUSBLegacyHost` matches the dongle's
  IOUSBHostInterface and publishes the `MTUSBDevice` nub the driver matches on.
- `Prebuilt/RT2870USBWirelessDriver.kext` - the 5.0.1 driver patched by `tools/patch_rt2870.py`:
  imported symbol `IOUSBDevice::metaClass` renamed to `MTUSBDevice::metaClass`,
  `IOProviderClass` set to `MTUSBDevice`, dependency `com.apple.iokit.IOUSBFamily` replaced by
  `com.chris1111.MTUSBLegacy`, embedded code signature removed, and the three `message()` calls
  on the `start()` failure paths replaced by NOPs (the vendor cleanup dereferenced a NULL
  device pointer and panicked when `start()` failed).
- `App/MTUSBWiFiBar/` - menu bar app. It talks to the driver's user client with the NDIS /
  Ralink OIDs of the vendor Wifi-Utility (scan, BSSID list, WPA/WPA2-PSK join, disconnect).
- `PKG/` - installer resources (16 languages), Distribution and scripts.
- `tools/gen_shim_plist.py` - regenerates the shim personalities from the driver's VID:PID list.

## Safety
At start the shim checks every vtable offset the driver uses (OSObject, IOService, device,
interface, pipe). On any mismatch it logs `[MTUSBLegacy] vtable mismatch` and publishes
nothing, so the driver never loads.

## Build
`./Create_Build.tool` (add `-v` for the full compiler output) produces in `Build/Release`:
`MTUSBLegacy.kext`, `RT2870USBWirelessDriver.kext`, `MTUSBWiFiBar.app`,
`Wireless MTUSBLegacy-WIFI.pkg`, `index.html` and `Support_Donate.html`.

GitHub Actions (`.github/workflows/build.yml`) runs the same build on every push and pull
request and uploads the package, the kexts and the app as artifacts. Every push to `main`
(and every manual run) also creates or updates the GitHub release `v<version>`, the version
being `CFBundleShortVersionString` of `Shim/Info.plist`.

## Install
Run `Wireless MTUSBLegacy-WIFI.pkg`, choose OpenCore or Clover, then restart.
The package installs the two kexts in the EFI, `MTUSBWiFiBar.app` in `/Applications` and
`/Library/LaunchAgents/MTK.Software.plist`. The Uninstall choice removes all of them.

### OpenCore (Kernel > Add, in this order)
1. `MTUSBLegacy.kext` - ExecutablePath `Contents/MacOS/MTUSBLegacy`
2. `RT2870USBWirelessDriver.kext` - ExecutablePath `Contents/MacOS/RT2870USBWirelessDriver`

### Clover
Both kexts in `EFI/CLOVER/kexts/Other`.

Check that both are loaded: `kextstat | grep -i -E "MTUSB|Ralink"`

## Notes
- x86_64 kexts: Intel Macs and Hackintosh only.
- Do not load the original RT2870 driver (IOUSBFamily or OCLP) or macOS-MTK-WIFI at the same
  time: they match the same dongles.
- WEP, WPA3-SAE and WPA2-Enterprise networks are not supported.
- For any bug choose Reveal Log in MTUSBWiFiBar and attach `~/Library/Logs/MTUSBWiFiBar.log`.

## License
MIT - see [LICENSE](LICENSE). This covers the MTUSBLegacy shim, MTUSBWiFiBar, the tools, the
installer resources and the pages. `Prebuilt/RT2870USBWirelessDriver.kext` (MediaTek / Ralink,
with its embedded firmware) is not covered: it remains the property of its owners.
