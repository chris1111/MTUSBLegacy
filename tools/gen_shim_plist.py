#!/usr/bin/env python3
"""Generate Shim/Info.plist: one IOUSBHostInterface personality per VID:PID listed in
RT2870USBWirelessDriver.kext. Usage: gen_shim_plist.py <RT2870USBWirelessDriver.kext> <out Info.plist>"""
import plistlib, sys
src = plistlib.load(open(sys.argv[1] + "/Contents/Info.plist", "rb"))
ids = sorted(set((d["idVendor"], d["idProduct"]) for d in src["IOKitPersonalities"].values()
                 if "idVendor" in d and "idProduct" in d))
pers = {}
for v, p in ids:
    pers["%04x-%04x" % (v, p)] = {
        "CFBundleIdentifier": "com.chris1111.MTUSBLegacy",
        "IOClass": "MTUSBLegacyHost",
        "IOProviderClass": "IOUSBHostInterface",
        "IOProbeScore": 3000,
        "bConfigurationValue": 1,
        "bInterfaceNumber": 0,
        "idVendor": v,
        "idProduct": p,
    }
out = {
    "CFBundleDevelopmentRegion": "en",
    "CFBundleExecutable": "$(EXECUTABLE_NAME)",
    "CFBundleIdentifier": "com.chris1111.MTUSBLegacy",
    "CFBundleInfoDictionaryVersion": "6.0",
    "CFBundleName": "MTUSBLegacy",
    "CFBundlePackageType": "KEXT",
    "CFBundleShortVersionString": "1.0.3",
    "CFBundleVersion": "1.0.3",
    "OSBundleCompatibleVersion": "1.0.0",
    "IOKitPersonalities": pers,
    "OSBundleLibraries": {
        "com.apple.iokit.IOUSBHostFamily": "1.2",
        "com.apple.kpi.iokit": "20.0.0",
        "com.apple.kpi.libkern": "20.0.0",
        "com.apple.kpi.mach": "20.0.0",
    },
    "OSBundleRequired": "Root",
}
plistlib.dump(out, open(sys.argv[2], "wb"), sort_keys=True)
print(len(pers), "personalities")
