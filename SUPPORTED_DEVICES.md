# Supported USB IDs - RT2870USBWirelessDriver 5.0.1 + MTUSBLegacy

Generated from the IOKitPersonalities of RT2870USBWirelessDriver.kext 5.0.1 (the MTUSBLegacy shim
matches the same 236 USB IDs). The chipset column comes from the personality names of the vendor
kext; the driver itself identifies the chip at runtime, so a name can be wrong.
Known products come from the Linux driver tables and the makers' documentation; an empty
cell means no confirmed retail name - reports are welcome.

Bundled driver: the dual-band 5.0.1.28 build (2.4 + 5 GHz). The 5.0.1.35 build (TP-Link) has
no 2.4 GHz channel list and only sees 5 GHz networks.

Chip families handled by the driver: RT2070/RT2770/RT2870, RT3070/RT3071/RT3072/RT3370, RT3572/RT3573,
RT5370/RT5372/RT5572, RT8070, MT7601U, MT7610U (MT7610/MT7630/MT7650 "6x9x" firmware), MT7612U (MT7662).

## Tested

| Dongle | USB ID | Chip | macOS | Result |
|---|---|---|---|---|
| TP-Link Archer T2UH | 148f:761a | MT7610U | Tahoe 26.7.3 (OpenCore), Ventura 13 (Clover) | Works (scan, WPA2, green LED; 2.4 + 5 GHz with 5.0.1.28) |
| Alfa AWUS036ACM | 0e8d:7612 | MT7612U | Tahoe 26.7.3 (OpenCore), Ventura 13 (Clover) | Works (scan, WPA2, blue LED; 2.4 + 5 GHz with 5.0.1.28) |
| TP-Link Archer T2UH (user report, HP EliteBook 840 G7) | 148f:761a | MT7610U | Tahoe 26.7.4 (OpenCore 1.0.9) | Works (scan 2.4 + 5 GHz, WPA2, auto-rejoin; release 1.0.4) |

## MT7612U (9) - 2.4 + 5 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 056e:400a | ELECOM - MT7612 - 1 |  |
| 0846:9053 | MT7612-NetGear | Netgear A6210 |
| 0b05:17eb | MT7612-ASUS | ASUS USB-AC55 |
| 0b05:180b | MT7612-Asus-180B-0B05 | ASUS USB-N53 (rev B1) |
| 0b05:1833 | MT7612-ASUS-1 | ASUS USB-AC54 |
| 0e8d:7612 | MT7612-GLP | Alfa AWUS036ACM, Aukey USB-AC1200 |
| 0e8d:761b | MT7612-1 |  |
| 7392:a722 | MT7612-Edimax |  |
| 7392:b720 | MT7612-GLP-7722ULC |  |

## MT7612U (MT7662) (1) - 2.4 + 5 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 0e8d:7662 | MTK - MT7662 -1 |  |

## MT7610U (18) - 2.4 + 5 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 0586:3425 | MT7610-ZyXEL | ZyXEL NWD6505 |
| 07b8:7610 | MT7610-Abocom | AboCom AU7212 |
| 07d1:3d02 | D-Link - MT7610 - DWA171 | D-Link DWA-171 |
| 0b05:17d1 | ASUSMT7610 | ASUS USB-AC51 |
| 0b05:17db | MTK - MT7610 -3 | ASUS USB-AC50 |
| 0e8d:7610 | MTK - MT7610 -2 | Alfa AWUS036ACHM, Aukey WF-R3 / WF-R5, Sabrent NTWLAC |
| 0e8d:761a | MT7610-Winstar |  |
| 13b1:003e | Cisco - MT7610 -3 | Linksys AE6000 |
| 148f:7610 | MTK - MT7610 -1 | Generic MT7610U (reference) |
| 148f:761a | TP-LINK-MT7610-1 | TP-Link Archer T2UH, TP-Link TL-WDN5200 |
| 2019:ab31 | MT7610-Planex, PCI - 7610 | Planex GW-450D |
| 20f4:806b | MT7610-TRENDnet | TRENDnet TEW-806UBH |
| 2357:0105 | TP-LINK-MT7610 | TP-Link Archer T1U |
| 2357:010b | TP-LINK-MT7610-2 | TP-Link Archer T2UHP |
| 2357:0123 | TP-LINK-MT7610-3 | TP-Link Archer T2UHP (US) |
| 5702:293c | MT7610-Comcast-293C-5702 |  |
| 7392:a711 | MT7610-Asus-A711-7392 | Edimax EW-7711MAC |
| 7392:b711 | MT7610-Asus-B711-7392 |  |

## MT7610U (MT7650) (1) - 2.4 + 5 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 0e8d:7652 | MTK - MT7650 -1 |  |

## MT7601U (3) - 2.4 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 148f:7601 | MTK - MT7601 - 1 | Generic MT7601U 150 Mbps dongles |
| 148f:760b | MTK - MT7601 - 2 | Generic MT7601U 150 Mbps dongles |
| 7392:7710 | Edimax - MT7601 |  |

## RT5572 (4) - 2.4 + 5 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 0df6:0069 | Sitecom19 - RT5572 |  |
| 0df6:006f | Sitecom22 - RT5572 |  |
| 148f:5572 | Ralink5572 | Generic RT5572 dongles |
| 1740:0602 | EnGenius-RT5572 |  |

## RT5372 (1) - 2.4 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 148f:5372 | Ralink5372 | Generic RT5372 dongles |

## RT5370 (2) - 2.4 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 148f:5370 | Ralink5370 | Generic RT5370 dongles |
| f201:5370 | TP-LINK - RT5370 |  |

## RT3573 (7) - 2.4 + 5 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 0846:9012 | Netgear - RT3573 |  |
| 0df6:0067 | Sitecom20 - RT3573 - 2 |  |
| 0df6:006a | Sitecom20 - RT3573 - 1 |  |
| 0df6:006e | Sitecom23 - RT3573 - 3 |  |
| 13b1:003b | WNC - RT3573 |  |
| 148f:3573 | Ralink3573 | Generic RT3573 dongles |
| 2001:3c1f | ALPHA10 - RT3573 |  |

## RT3572 (9) - 2.4 + 5 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 04bb:0944 | IO-DATA - RT3572 |  |
| 0df6:0041 | Sitecom11 - RT3572 |  |
| 0df6:0068 | Sitecom18 - RT3572 |  |
| 148f:3572 | Ralink3572 | Generic RT3572 dongles |
| 1690:0740 | ASKEY - RT3572 - 1 |  |
| 1690:0744 | ASKEY - RT3572 - 2 |  |
| 1740:0600 | EnGenius-RT3572 |  |
| 1740:9801 | EnGenius-3572 |  |
| 5a57:0284 | Zinwell - RT3572 |  |

## RT3370 (2) - 2.4 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 0df6:0050 | Sitecom16 - RT3370 |  |
| 148f:3370 | Ralink3370 | Generic RT3370 dongles |

## RT3072 (12) - 2.4 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 04bb:0945 | IO-DATA - RT3072 |  |
| 0789:0169 | Logitec - RT3072 |  |
| 07d1:3c0a | D-Link 3072 - 1 |  |
| 07d1:3c15 | D-Link 3072 - 2 |  |
| 0df6:0042 | Sitecom10 - RT3072 |  |
| 0df6:004a | Sitecom15 - RT3072 |  |
| 0df6:004d | Sitecom12 - RT3072 |  |
| 0df6:0051 | Sitecom17 - RT3072 |  |
| 148f:3072 | Ralink3072 | Generic RT3072 dongles |
| 1740:9706 | EnGenius-3072 |  |
| 2019:ab29 | PCI - 3072 |  |
| 5a57:0283 | Zinwell - RT3072 |  |

## RT3071 (6) - 2.4 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 0789:0166 | Logitec - RT3071 |  |
| 083a:a512 | Arcadyan5 - RT3071 |  |
| 0df6:0040 | Sitecom8 - RT3071 |  |
| 0df6:0047 | Sitecom14 - RT3071 |  |
| 148f:3071 | Ralink3071 | Generic RT3071 dongles |
| 1740:9705 | EnGenius-3071 |  |

## RT3070 (34) - 2.4 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 0411:015d | Buffalo-3070 |  |
| 0586:341a | Zyxel - 3070 |  |
| 0789:0164 | Logitec - RT3070 |  |
| 07d1:3c08 | D-Link 3070 |  |
| 07d1:3c0b | D-Link 3070 - 4 |  |
| 07d1:3c0d | D-Link 3070 - 1 |  |
| 07d1:3c0e | D-Link 3070 - 2 |  |
| 07d1:3c0f | D-Link 3070 - 3 |  |
| 07d1:3c16 | D-Link 3070 - 5 |  |
| 07d1:3c17 | D-Link 3070 - 6 |  |
| 083a:7511 | Arcadyan4 - RT3070 |  |
| 083a:a703 | IO-MAGIC - RT3070 |  |
| 083a:f511 | 2wire - RT3070 |  |
| 0db0:3870 | MSI - RT3070 - 3 |  |
| 0db0:6899 | MSI - RT3070 - 1 |  |
| 0db0:870a | MSI - RT3070 - 4 |  |
| 0db0:899a | MSI - RT3070 - 2 |  |
| 0df6:003e | Sitecom7 - RT3070 |  |
| 0df6:0048 | Sitecom13 - RT3070 |  |
| 0e66:0013 | Hawking-RT3070-1 |  |
| 0e66:0017 | Hawking-RT3070-2 |  |
| 0e66:0018 | Hawking-RT3070-3 |  |
| 1044:800d | Gigabyte - RT3070 |  |
| 13d3:3305 | AzureWave - RT3070 |  |
| 148f:3070 | Ralink3070-1, Ralink3070-2 | Alfa AWUS036NH, Alfa AWUS036NEH, generic RT3070 dongles |
| 1737:0078 | Linksys - RT3070 | Linksys WUSB100 (v2) |
| 1d4d:000c | Pegatron3 - RT3070 |  |
| 1d4d:000e | Pegatron4 - RT3070 |  |
| 203d:1480 | Encore - RT3070 - 1 |  |
| 203d:149a | Encore - RT3070 - 2 |  |
| 203d:14a1 | Encore - RT3070 - 3 |  |
| 203d:14a9 | Encore - RT3070 - 4 |  |
| 20b8:8888 | PARA INDUSTRIAL - RT3070 |  |
| 5a57:5257 | Zinwell - RT3070 |  |

## RT8070 (2) - 2.4 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 0789:0168 | Logitec - RT8070 |  |
| 148f:8070 | Ralink8070 | Generic RT8070 dongles |

## RT2770 (11) - 2.4 GHz, 5 GHz with the RT2750 radio

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 083a:7512 | Arcadyan3 - RT2770 |  |
| 0df6:0039 | Sitecom5 - RT2770 |  |
| 0df6:003c | Sitecom6 - RT2770 |  |
| 100d:9031 | Motorola - RT2770 - 1 |  |
| 100d:9032 | Motorola - RT2770 - 2 |  |
| 1044:800c | Gigabyte - RT2770 |  |
| 148f:2770 | Ralink2770 | Alfa AWUS050NH (v1) |
| 14b2:3c11 | Linktek - 2770 |  |
| 1d4d:0001 | Pegatron1 - 2770 |  |
| 1d4d:0002 | Pegatron2 - 2770 |  |
| 2019:ab24 | AboCom1, Planex - 2770 |  |

## RT2870 (16) - 2.4 GHz, 5 GHz with the RT2850 radio

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 0411:00e8 | Buffalo-2870-1 |  |
| 0411:0148 | Buffalo-2870-2 |  |
| 0411:0150 | Buffalo-2870-3 |  |
| 07aa:0041 | Gemtek - RT2870 - 2 |  |
| 07aa:0042 | Gemtek - RT2870 - 3 |  |
| 07d1:3317 | D-Link - RT2870 - DWA137 | D-Link DWA-137 |
| 07d1:3c09 | D-Link - RT2870 - DWA140 | D-Link DWA-140 |
| 07d1:3c11 | D-Link - RT2870 - DWA160 | D-Link DWA-160 |
| 07d1:3c13 | ALPHA2, D-Link - RT2870 - DWA130 |  |
| 083a:d522 | DT - 2870 |  |
| 1044:800b | Gigabyte - RT2870 |  |
| 14b2:3c08 | ALPHA3, Linktek - 2870 |  |
| 15a9:0010 | Gemtek - RT2870 - 1 |  |
| 1737:0070 | Linksys - RT2870 - 1 | Linksys WUSB100 (v1) |
| 1737:0071 | Linksys - RT2870 - 2 | Linksys WUSB600N (v1) |
| 2019:ed06 | Edimax-1, Planex - 2870 |  |

## RT2070 (1) - 2.4 GHz

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 148f:2070 | Ralink2070 | Generic RT2070 dongles |

## RT2870 family (chip detected at runtime) (97) - 2.4 GHz, 5 GHz if the adapter is dual band

| USB ID | Vendor personality name | Known products |
|---|---|---|
| 0471:200f | Philips |  |
| 050d:8053 | Belkin - F5D 8053 | Belkin F5D8053 |
| 050d:815c | Belkin |  |
| 0586:3416 | Zyxel-1 |  |
| 0586:3418 | Zyxel-3 |  |
| 0586:341e | Zyxel - 4 |  |
| 07aa:002f | Corega1 |  |
| 07aa:003c | Corega3 |  |
| 07aa:003f | Corega4 |  |
| 07b8:2770 | AboCom2 |  |
| 07b8:2870 | AboCom3 |  |
| 07b8:3070 | AboCom5 |  |
| 07b8:3071 | AboCom6 |  |
| 07b8:3072 | AboCom7 |  |
| 07d1:3c1b | ALPHA11 |  |
| 083a:6618 | Accton |  |
| 083a:7522 | Arcadyan1 |  |
| 083a:8522 | Arcadyan2 |  |
| 083a:a618 | SMC-1, SMC2 |  |
| 083a:a701 | SMC-3 |  |
| 083a:a702 | SMC-4 |  |
| 083a:b522 | SMC1 |  |
| 0b05:1731 | ASUS1 |  |
| 0b05:1732 | ASUSGEN |  |
| 0b05:1742 | ASUS2 |  |
| 0b05:1760 | ASUS3 |  |
| 0b05:1761 | ASUS4 |  |
| 0b05:1784 | ASUS6 |  |
| 0b05:179d | ASUS8 |  |
| 0b05:17a7 | ASUS7 |  |
| 0b05:17ad | ASUS10 |  |
| 0b05:17bc | ASUS9 |  |
| 0cde:0022 | ZCOM |  |
| 0df6:0017 | Sitecom1 |  |
| 0df6:002b | Zyxel-2 |  |
| 0df6:002c | Sitecom2 |  |
| 0df6:002d | Sitecom3 |  |
| 0df6:003b | Sitecom4 |  |
| 0df6:0062 | Sitecom21 |  |
| 0e66:0001 | Hawking-1 |  |
| 0e66:0002 | Hawking-2 |  |
| 0e66:0003 | Hawking-3 |  |
| 0e66:0004 | Hawking-4 |  |
| 0e66:0009 | Hawking-HWUN2-1 |  |
| 0e66:000a | Hawking-HWUN2-2 |  |
| 0e66:000b | Hawking-HWDN2-1 |  |
| 0e66:000c | Hawking-HWDN2-2 |  |
| 0e66:0020 | Hawking-HD45U-1 |  |
| 0e66:0021 | Hawking-HD45U-2 |  |
| 13d3:3247 | AzureWave1 |  |
| 13d3:3262 | AzureWave2 |  |
| 148f:2870 | Ralink | Generic RT2870 dongles |
| 14b2:3c06 | Conceptronic |  |
| 14b2:3c07 | ALPHA1 |  |
| 14b2:3c12 | AnyGate |  |
| 14b2:3c23 | Airlink1 |  |
| 14b2:3c25 | Corega2, Draytek |  |
| 14b2:3c27 | Airlink2 |  |
| 157e:300e | SMC-2, StudioFly |  |
| 15a9:0006 | NewerTech, Sparklan |  |
| 1740:0605 | LevelOne-1 |  |
| 1740:0615 | LevelOne-2 |  |
| 1740:9701 | EnGenius-1 |  |
| 1740:9702 | EnGenius-2 |  |
| 1740:9703 | EnGenius-3 |  |
| 1740:9707 | EnGenius-9707 |  |
| 1740:9708 | EnGenius-9708 |  |
| 1740:9709 | EnGenius-9709 |  |
| 1761:0b05 | ASUS5 |  |
| 177f:0302 | Ralink1 |  |
| 18c5:0008 | AMIT |  |
| 18c5:0011 | Corega5 |  |
| 18c5:0012 | Corega6 |  |
| 18e8:6259 | QCom |  |
| 1b75:2770 | Edimax-AirLive-2 |  |
| 1b75:2870 | Edimax-AirLive-1 |  |
| 1b75:3072 | Abocom-AirLive-Ovislink |  |
| 2001:3c15 | ALPHA4 |  |
| 2001:3c19 | ALPHA5 |  |
| 2001:3c1a | ALPHA6 |  |
| 2001:3c1b | ALPHA7 |  |
| 2001:3c1c | ALPHA8 |  |
| 2001:3c1d | ALPHA9 |  |
| 2001:3c20 | ALPHA12 |  |
| 2001:3c21 | ALPHA13 |  |
| 2001:3c22 | ALPHA14 |  |
| 2001:3c24 | ALPHA15 |  |
| 2019:ab25 | AboCom4 |  |
| 2019:ed10 | Edimax-2 |  |
| 2019:ed14 | Edimax-3 |  |
| 2019:ed15 | PCI |  |
| 7392:7711 | Edmax3 |  |
| 7392:7717 | Edmax1 | Edimax EW-7717Un |
| 7392:7718 | Edmax2 | Edimax EW-7718Un |
| 7392:7722 | Edmax4 | Edimax EW-7722UTn |
| 7392:7733 | Edmax5 | Edimax EW-7733UnD |
| 7392:c711 | Edimax-Devolo | devolo WiFi ac Stick |
