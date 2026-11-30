[![Build Wireless MTUSBLegacy-WIFI](https://github.com/chris1111/Wireless-MTUSBLegacy-WIFI/actions/workflows/build.yml/badge.svg)](https://github.com/chris1111/Wireless-MTUSBLegacy-WIFI/actions/workflows/build.yml) [![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](https://github.com/chris1111/Wireless-MTUSBLegacy-WIFI/blob/main/LICENSE) [![pages-build-deployment](https://github.com/chris1111/Wireless-MTUSBLegacy-WIFI/actions/workflows/pages/pages-build-deployment/badge.svg)](https://github.com/chris1111/Wireless-MTUSBLegacy-WIFI/actions/workflows/pages/pages-build-deployment)
# Wireless MTUSBLegacy-WIFI

MediaTek / Ralink USB Wi-Fi on macOS Big Sur 11 to Tahoe 26, without root patching.

### Building the Project:

- [x] `Clone and build MTUSBLegacy-WIFI:` Requirement Xcode 26
```bash
git clone https://github.com/chris1111/Wireless-MTUSBLegacy-WIFI.git && cd $HOME/Wireless-MTUSBLegacy-WIFI && ./Create_Build.tool
```
#### Download Release [MTUSBLegacy-WIFI](https://github.com/chris1111/Wireless-MTUSBLegacy-WIFI/releases) Use ➦ `Wireless MTUSBLegacy-WIFI.pkg`

MTUSBLegacy is a legacy IOUSBFamily compatibility kext that lets the original MediaTek/Ralink
driver `RT2870USBWirelessDriver.kext` 5.0.1 load on macOS versions without IOUSBFamily
(Tahoe 26). MTUSBWiFiBar is the menu bar app that scans, joins and remembers networks.

Project page: [chris1111.github.io/Wireless-MTUSBLegacy-WIFI](https://chris1111.github.io/Wireless-MTUSBLegacy-WIFI/) - Release 1.0.4

## Supported chipsets
Dual band (2.4 + 5 GHz): MT7612U (MT7662), MT7610U (MT7610 / MT7650), RT5572, RT3573, RT3572,
and RT2870 / RT2770 adapters with the dual-band radio (RT2850 / RT2750).

2.4 GHz: MT7601U, MT7630, RT5372, RT5370, RT3370, RT3072, RT3071, RT3070, RT8070, RT2070,
and RT2870 / RT2770 adapters with the 2.4 GHz radio (RT2820 / RT2720).

The bundled driver is the dual-band 5.0.1.28 build of `RT2870USBWirelessDriver.kext` (D-Link
Catalina package). The 5.0.1.35 build found elsewhere (TP-Link) has no 2.4 GHz channel list
and only sees 5 GHz networks.

236 USB IDs - see [SUPPORTED_DEVICES.md](SUPPORTED_DEVICES.md).

Tested:

| Dongle | USB ID | Chip | macOS / bootloader |
|---|---|---|---|
| TP-Link Archer T2UH | 148f:761a | MT7610U | Tahoe 26.7.3 (OpenCore), Ventura 13 (Clover) - 2.4 + 5 GHz with 5.0.1.28 |
| Alfa AWUS036ACM | 0e8d:7612 | MT7612U | Tahoe 26.7.3 (OpenCore), Ventura 13 (Clover) - 2.4 + 5 GHz with 5.0.1.28 |
| TP-Link Archer T2UH (user report, HP EliteBook 840 G7) | 148f:761a | MT7610U | Tahoe 26.7.4 (OpenCore 1.0.9) - 2.4 + 5 GHz, release 1.0.4 |

## Known adapters
Retail products known to use a supported USB ID (from the Linux driver tables and the makers'
documentation). Check the USB ID of your adapter in System Information > USB: some brands
change the chip between hardware revisions. Full list of the 236 IDs:
[SUPPORTED_DEVICES.md](SUPPORTED_DEVICES.md).

<details>
<summary>Show the list (47 adapters)</summary>

| Adapter | USB ID | Chip |
|---|---|---|
| ASUS USB-AC54 | 0b05:1833 | MT7612U |
| ASUS USB-AC55 | 0b05:17eb | MT7612U |
| ASUS USB-N53 (rev B1) | 0b05:180b | MT7612U |
| Alfa AWUS036ACM, Aukey USB-AC1200 | 0e8d:7612 | MT7612U |
| Netgear A6210 | 0846:9053 | MT7612U |
| ASUS USB-AC50 | 0b05:17db | MT7610U |
| ASUS USB-AC51 | 0b05:17d1 | MT7610U |
| AboCom AU7212 | 07b8:7610 | MT7610U |
| Alfa AWUS036ACHM, Aukey WF-R3 / WF-R5, Sabrent NTWLAC | 0e8d:7610 | MT7610U |
| D-Link DWA-171 | 07d1:3d02 | MT7610U |
| Edimax EW-7711MAC | 7392:a711 | MT7610U |
| Generic MT7610U (reference) | 148f:7610 | MT7610U |
| Linksys AE6000 | 13b1:003e | MT7610U |
| Planex GW-450D | 2019:ab31 | MT7610U |
| TP-Link Archer T1U | 2357:0105 | MT7610U |
| TP-Link Archer T2UH, TP-Link TL-WDN5200 | 148f:761a | MT7610U |
| TP-Link Archer T2UHP | 2357:010b | MT7610U |
| TP-Link Archer T2UHP (US) | 2357:0123 | MT7610U |
| TRENDnet TEW-806UBH | 20f4:806b | MT7610U |
| ZyXEL NWD6505 | 0586:3425 | MT7610U |
| Generic MT7601U 150 Mbps dongles | 148f:7601 | MT7601U |
| Generic MT7601U 150 Mbps dongles | 148f:760b | MT7601U |
| Generic RT5572 dongles | 148f:5572 | RT5572 |
| Generic RT5372 dongles | 148f:5372 | RT5372 |
| Generic RT5370 dongles | 148f:5370 | RT5370 |
| Generic RT3573 dongles | 148f:3573 | RT3573 |
| Generic RT3572 dongles | 148f:3572 | RT3572 |
| Generic RT3370 dongles | 148f:3370 | RT3370 |
| Generic RT3072 dongles | 148f:3072 | RT3072 |
| Generic RT3071 dongles | 148f:3071 | RT3071 |
| Alfa AWUS036NH, Alfa AWUS036NEH, generic RT3070 dongles | 148f:3070 | RT3070 |
| Linksys WUSB100 (v2) | 1737:0078 | RT3070 |
| Generic RT8070 dongles | 148f:8070 | RT8070 |
| Alfa AWUS050NH (v1) | 148f:2770 | RT2770 |
| D-Link DWA-137 | 07d1:3317 | RT2870 |
| D-Link DWA-140 | 07d1:3c09 | RT2870 |
| D-Link DWA-160 | 07d1:3c11 | RT2870 |
| Linksys WUSB100 (v1) | 1737:0070 | RT2870 |
| Linksys WUSB600N (v1) | 1737:0071 | RT2870 |
| Generic RT2070 dongles | 148f:2070 | RT2070 |
| Belkin F5D8053 | 050d:8053 | RT28xx / RT30xx |
| Edimax EW-7717Un | 7392:7717 | RT28xx / RT30xx |
| Edimax EW-7718Un | 7392:7718 | RT28xx / RT30xx |
| Edimax EW-7722UTn | 7392:7722 | RT28xx / RT30xx |
| Edimax EW-7733UnD | 7392:7733 | RT28xx / RT30xx |
| Generic RT2870 dongles | 148f:2870 | RT28xx / RT30xx |
| devolo WiFi ac Stick | 7392:c711 | RT28xx / RT30xx |

</details>

## Tested your adapter? Tell us
The supported list comes from the driver itself, but only real tests tell which adapters
actually work. If you try an adapter - working or not - please
[open a discussion](https://github.com/chris1111/Wireless-MTUSBLegacy-WIFI/discussions/new/choose) with:

- the adapter brand and model (and hardware revision if printed on it),
- its USB ID from System Information > USB (for example `148f:5370`),
- your macOS version and bootloader (OpenCore or Clover),
- the result: scan, connection, 2.4 / 5 GHz, LED, wake from sleep,
- if something fails, `~/Library/Logs/MTUSBWiFiBar.log` (MTUSBWiFiBar > Reveal Log).

Every report is added to the tested list, so the next user knows what to buy.

## Contents
- `Shim/` - MTUSBLegacy.kext source. `MTUSBDevice`, `MTUSBInterface` and `MTUSBPipe` reproduce
  the vtable layout of IOUSBFamily 630.4.5 `IOUSBDevice`, `IOUSBInterface` and `IOUSBPipe`
  and forward to IOUSBHostInterface / IOUSBHostPipe. `MTUSBLegacyHost` matches the dongle's
  IOUSBHostInterface and publishes the `MTUSBDevice` nub the driver matches on.
- `Prebuilt/RT2870USBWirelessDriver.kext` - the 5.0.1.28 (dual band) driver patched by `tools/patch_rt2870.py`:
  imported symbol `IOUSBDevice::metaClass` renamed to `MTUSBDevice::metaClass`,
  `IOProviderClass` set to `MTUSBDevice`, dependency `com.apple.iokit.IOUSBFamily` replaced by
  `com.chris1111.MTUSBLegacy`, embedded code signature removed, and the three `message()` calls
  on the `start()` failure paths replaced by NOPs (the vendor cleanup dereferenced a NULL
  device pointer and panicked when `start()` failed).
- `App/MTUSBWiFiBar/` - menu bar app. It talks to the driver's user client with the NDIS /
  Ralink OIDs of the vendor Wifi-Utility (scan, BSSID list, WPA/WPA2-PSK join, disconnect).
- `PKG/` - installer resources (16 languages), Distribution and scripts.
- `tools/gen_shim_plist.py` - regenerates the shim personalities from the driver's VID:PID list.
- `tools/Install_RealMac.command` - installer for real Intel Macs without OpenCore or Clover (copied to
  `Build/Release` by `Create_Build.tool`, shipped in `Wireless-MTUSBLegacy-WIFI-RealMac.zip`).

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

### Real Mac (Intel, without OpenCore or Clover)
> **Warning:** `Install_RealMac.command` is for **real Intel Macs only**, booted without OpenCore
> or Clover. Booted with OpenCore or Clover: use `Wireless MTUSBLegacy-WIFI.pkg` above.
> Never keep the two kexts in the EFI (OpenCore or Clover) and in `/Library/Extensions` at the
> same time.

What the script does, in this order:
1. Asks for the administrator password.
2. Checks the Mac: Intel only, and the two kexts and `MTUSBWiFiBar.app` must sit next to it.
3. Shows the warning above. If the Mac was booted with OpenCore or Clover it stops there and
   points to the PKG; otherwise it asks you to confirm it is a real Mac (y/N). It recognizes a
   Hackintosh by its SMC emulator (VirtualSMC / FakeSMC), the bootloader marks (NVRAM, logout
   hook) or MTUSBLegacy already injected from the EFI.
4. Warns when SIP kext protection is on (the kexts are not signed by Apple and would not load)
   and asks whether to continue. To turn it off, from Recovery: `csrutil enable --without kext`
   (or `csrutil disable`).
5. Replaces any previous copy and installs the two kexts in `/Library/Extensions`
   (root:wheel, 755), then `MTUSBWiFiBar.app` in `/Applications`.
6. Installs the launch agent `/Library/LaunchAgents/MTK.Software.plist` and starts MTUSBWiFiBar.
7. Touches `/Library/Extensions` so macOS rebuilds its kext cache.

Nothing is changed before step 5: answering no, or a failed check, leaves the Mac untouched.

- **You compiled the project:** after `./Create_Build.tool`, open `Build/Release` and double-click
  `Install_RealMac.command` (copied there from `tools/`, next to the kexts and the app).
- **You did not compile:** download `Wireless-MTUSBLegacy-WIFI-RealMac.zip` from
  [Releases](https://github.com/chris1111/Wireless-MTUSBLegacy-WIFI/releases), unzip it and
  double-click `Install_RealMac.command` (the kexts, the app and the script are side by side).
  If macOS blocks the downloaded script, right-click it > Open.

Then allow the extensions in System Settings > Privacy & Security if asked, and restart.
Uninstall: run `./Install_RealMac.command --uninstall` from the same folder in Terminal. It stops
MTUSBWiFiBar and removes the launch agent, the app, the two kexts from `/Library/Extensions` and
the installer receipts, then touches `/Library/Extensions`. Restart to unload the kexts.

## Notes
- x86_64 kexts: Intel Macs and Hackintosh only.
- Do not load the original RT2870 driver (IOUSBFamily or OCLP) or macOS-MTK-WIFI at the same
  time: they match the same dongles.
- iPhone / iPad Personal Hotspot: keep the Personal Hotspot screen open while you scan (the
  hotspot stops advertising when nothing is connected). With a 2.4 GHz-only adapter, turn ON
  "Maximize Compatibility" so the hotspot uses 2.4 GHz.
- WEP, WPA3-SAE and WPA2-Enterprise networks are not supported.
- For any bug choose Reveal Log in MTUSBWiFiBar and attach `~/Library/Logs/MTUSBWiFiBar.log`.

## Credits
MediaTek / Ralink, Apple IOUSBFamily, OpenCore, Clover and everyone who reports an adapter -
see [CREDITS.md](CREDITS.md).

## License
MIT - see [LICENSE](LICENSE). This covers the MTUSBLegacy shim, MTUSBWiFiBar, the tools, the
installer resources and the pages. `Prebuilt/RT2870USBWirelessDriver.kext` (MediaTek / Ralink,
with its embedded firmware) is not covered: it remains the property of its owners.
