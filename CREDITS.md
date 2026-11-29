# Credits

Wireless MTUSBLegacy-WIFI stands on the work of many people. Thank you.

## Driver and firmware
- **MediaTek Inc. / Ralink Technology Corp.** - `RT2870USBWirelessDriver.kext` 5.0.1 (the
  dual-band 5.0.1.28 build from the D-Link Catalina package) and the firmware embedded in it.
  The driver is the vendor's; this project only makes it load on
  macOS versions without IOUSBFamily (see README.md). All rights to it remain with its owners.
- **MediaTek / Ralink Wifi-Utility 2.4.0** - its user client protocol (NDIS / Ralink OIDs, join
  sequence, WPA key handling) was the reference for MTUSBWiFiBar.

## Apple
- **IOUSBFamily 630.4.5** (Apple open source, distributed by Apple under the Apple Public Source
  License) - the reference for the `IOUSBDevice`, `IOUSBInterface` and `IOUSBPipe` layouts that
  MTUSBLegacy reproduces. Thanks to **AnV** for the IOUSBFamily-630.4.5 source package used here.
- **IOUSBHostFamily** - the modern USB stack MTUSBLegacy forwards to.

## Bootloaders
- **OpenCore** - [acidanthera/OpenCorePkg](https://github.com/acidanthera/OpenCorePkg): kext
  injection through `Kernel > Add`.
- **Clover** - [CloverHackyColor/CloverBootloader](https://github.com/CloverHackyColor/CloverBootloader):
  kext injection from `EFI/CLOVER/kexts/Other`.
- **MountESP / partutil** - the EFI partition mount scripts of the Clover installer package,
  used by the installer to reach `EFI/OC` and `EFI/CLOVER`.

## Tools
- **seticon** from osxutils (Sveinbjorn Thordarson) - sets the custom icon of
  `Support_Donate.html` in the release folder.

## Device information
- **Linux kernel** `mt76x0u`, `mt76x2u`, `mt7601u` and `rt2800usb` device tables, the
  **ALFA Network** documentation and **WikiDevi / TechInfoDepot** - retail product names for
  the USB IDs in SUPPORTED_DEVICES.md.
- Every user who reports a tested adapter in
  [Discussions](https://github.com/chris1111/Wireless-MTUSBLegacy-WIFI/discussions).

## Project
- **chris1111** - MTUSBLegacy, MTUSBWiFiBar, the installer and its 16 languages, testing.
