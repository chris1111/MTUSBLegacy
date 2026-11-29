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
> **Important - 5 GHz only.** The vendor driver `RT2870USBWirelessDriver.kext` 5.0.1 only has
> 5 GHz channel tables (`BuildChannelList` builds channels 36-165, there is no 2.4 GHz list).
> The adapter scans and connects on **5 GHz networks only**, and adapters with a 2.4 GHz-only
> chip find no network at all.
>
> **iPhone / iPad Personal Hotspot:** turn **OFF** "Maximize Compatibility" (Settings > Personal
> Hotspot). With it ON the hotspot moves to 2.4 GHz and does not appear in MTUSBWiFiBar.

Works (5 GHz): MT7612U (MT7662), MT7610U (MT7610 / MT7650), RT5572, RT3573, RT3572,
and RT2870 / RT2770 adapters built with the dual-band radio (RT2850 / RT2750).

Does not work (2.4 GHz-only chips): MT7601U, MT7630, RT5372, RT5370, RT3370, RT3072, RT3071,
RT3070, RT8070, RT2070, and RT2870 / RT2770 adapters with the 2.4 GHz radio (RT2820 / RT2720).

236 USB IDs - see [SUPPORTED_DEVICES.md](SUPPORTED_DEVICES.md).

Tested:

| Dongle | USB ID | Chip | macOS / bootloader |
|---|---|---|---|
| TP-Link Archer T2UH | 148f:761a | MT7610U | Tahoe 26.7.3 (OpenCore), Ventura 13 (Clover) |
| Alfa AWUS036ACM | 0e8d:7612 | MT7612U | Tahoe 26.7.3 (OpenCore), Ventura 13 (Clover) |

## Known adapters
Retail products known to use a supported USB ID (from the Linux driver tables and the makers'
documentation). Check the USB ID of your adapter in System Information > USB: some brands
change the chip between hardware revisions. Full list of the 236 IDs:
[SUPPORTED_DEVICES.md](SUPPORTED_DEVICES.md).

<details>
<summary>Show the list (47 adapters)</summary>

| Adapter | USB ID | Chip | Works (5 GHz) |
|---|---|---|---|
| ASUS USB-AC54 | 0b05:1833 | MT7612U | Yes |
| ASUS USB-AC55 | 0b05:17eb | MT7612U | Yes |
| ASUS USB-N53 (rev B1) | 0b05:180b | MT7612U | Yes |
| Alfa AWUS036ACM, Aukey USB-AC1200 | 0e8d:7612 | MT7612U | Yes |
| Netgear A6210 | 0846:9053 | MT7612U | Yes |
| ASUS USB-AC50 | 0b05:17db | MT7610U | Yes |
| ASUS USB-AC51 | 0b05:17d1 | MT7610U | Yes |
| AboCom AU7212 | 07b8:7610 | MT7610U | Yes |
| Alfa AWUS036ACHM, Aukey WF-R3 / WF-R5, Sabrent NTWLAC | 0e8d:7610 | MT7610U | Yes |
| D-Link DWA-171 | 07d1:3d02 | MT7610U | Yes |
| Edimax EW-7711MAC | 7392:a711 | MT7610U | Yes |
| Generic MT7610U (reference) | 148f:7610 | MT7610U | Yes |
| Linksys AE6000 | 13b1:003e | MT7610U | Yes |
| Planex GW-450D | 2019:ab31 | MT7610U | Yes |
| TP-Link Archer T1U | 2357:0105 | MT7610U | Yes |
| TP-Link Archer T2UH, TP-Link TL-WDN5200 | 148f:761a | MT7610U | Yes |
| TP-Link Archer T2UHP | 2357:010b | MT7610U | Yes |
| TP-Link Archer T2UHP (US) | 2357:0123 | MT7610U | Yes |
| TRENDnet TEW-806UBH | 20f4:806b | MT7610U | Yes |
| ZyXEL NWD6505 | 0586:3425 | MT7610U | Yes |
| Generic MT7601U 150 Mbps dongles | 148f:7601 | MT7601U | No (2.4 GHz only) |
| Generic MT7601U 150 Mbps dongles | 148f:760b | MT7601U | No (2.4 GHz only) |
| Generic RT5572 dongles | 148f:5572 | RT5572 | Yes |
| Generic RT5372 dongles | 148f:5372 | RT5372 | No (2.4 GHz only) |
| Generic RT5370 dongles | 148f:5370 | RT5370 | No (2.4 GHz only) |
| Generic RT3573 dongles | 148f:3573 | RT3573 | Yes |
| Generic RT3572 dongles | 148f:3572 | RT3572 | Yes |
| Generic RT3370 dongles | 148f:3370 | RT3370 | No (2.4 GHz only) |
| Generic RT3072 dongles | 148f:3072 | RT3072 | No (2.4 GHz only) |
| Generic RT3071 dongles | 148f:3071 | RT3071 | No (2.4 GHz only) |
| Alfa AWUS036NH, Alfa AWUS036NEH, generic RT3070 dongles | 148f:3070 | RT3070 | No (2.4 GHz only) |
| Linksys WUSB100 (v2) | 1737:0078 | RT3070 | No (2.4 GHz only) |
| Generic RT8070 dongles | 148f:8070 | RT8070 | No (2.4 GHz only) |
| Alfa AWUS050NH (v1) | 148f:2770 | RT2770 | Yes |
| D-Link DWA-137 | 07d1:3317 | RT2870 | No (2.4 GHz only) |
| D-Link DWA-140 | 07d1:3c09 | RT2870 | No (2.4 GHz only) |
| D-Link DWA-160 | 07d1:3c11 | RT2870 | Yes |
| Linksys WUSB100 (v1) | 1737:0070 | RT2870 | No (2.4 GHz only) |
| Linksys WUSB600N (v1) | 1737:0071 | RT2870 | Yes |
| Generic RT2070 dongles | 148f:2070 | RT2070 | No (2.4 GHz only) |
| Belkin F5D8053 | 050d:8053 | RT28xx / RT30xx | No (2.4 GHz only) |
| Edimax EW-7717Un | 7392:7717 | RT28xx / RT30xx | No (2.4 GHz only) |
| Edimax EW-7718Un | 7392:7718 | RT28xx / RT30xx | No (2.4 GHz only) |
| Edimax EW-7722UTn | 7392:7722 | RT28xx / RT30xx | No (2.4 GHz only) |
| Edimax EW-7733UnD | 7392:7733 | RT28xx / RT30xx | Yes |
| Generic RT2870 dongles | 148f:2870 | RT28xx / RT30xx | Only if dual-band |
| devolo WiFi ac Stick | 7392:c711 | RT28xx / RT30xx | Yes |

</details>

## Tested your adapter? Tell us
The supported list comes from the driver itself, but only real tests tell which adapters
actually work. If you try an adapter - working or not - please
[open a discussion](https://github.com/chris1111/MTUSBLegacy/discussions/new/choose) with:

- the adapter brand and model (and hardware revision if printed on it),
- its USB ID from System Information > USB (for example `148f:5370`),
- your macOS version and bootloader (OpenCore or Clover),
- the result: scan, connection (5 GHz networks), LED, wake from sleep,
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
- 5 GHz networks only (see Supported chipsets): 2.4 GHz networks never appear in the list.
- **iPhone / iPad Personal Hotspot: turn OFF "Maximize Compatibility"** (Settings > Personal
  Hotspot). With it ON the hotspot moves to 2.4 GHz and the adapter cannot see it. Keep the
  Personal Hotspot screen open while you scan.
- WEP, WPA3-SAE and WPA2-Enterprise networks are not supported.
- For any bug choose Reveal Log in MTUSBWiFiBar and attach `~/Library/Logs/MTUSBWiFiBar.log`.

## Credits
MediaTek / Ralink, Apple IOUSBFamily, OpenCore, Clover and everyone who reports an adapter -
see [CREDITS.md](CREDITS.md).

## License
MIT - see [LICENSE](LICENSE). This covers the MTUSBLegacy shim, MTUSBWiFiBar, the tools, the
installer resources and the pages. `Prebuilt/RT2870USBWirelessDriver.kext` (MediaTek / Ralink,
with its embedded firmware) is not covered: it remains the property of its owners.
