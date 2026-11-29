#!/usr/bin/env python3
"""Patch RT2870USBWirelessDriver.kext (MediaTek/Ralink 5.0.1) to load on top of MTUSBLegacy.kext.

Known builds (CFBundleShortVersionString):
  5.0.1.35  TP-Link build - 5 GHz only (BuildChannelList has no 2.4 GHz section,
            default PhyMode 12 on MT76x2).
  5.0.1.28  D-Link Catalina build - dual band (2.4 + 5 GHz, default PhyMode 11 on MT76x0/x2,
            5 on the other chips). Same 236 USB IDs and the same OID interface.

1. Renames the only imported legacy USB symbol __ZN11IOUSBDevice9metaClassE to
   __ZN11MTUSBDevice9metaClassE (same length, the file layout does not move).
2. Removes the now invalid embedded code signature (LC_CODE_SIGNATURE, last load command).
3. RT2870USBWirelessDriver::start(): when super::start(), initDriver() or usbConfigInit()
   fails, start() calls its own message(kIOMessageServiceIsTerminated) to clean up, and that
   code dereferences the USB device pointer, still NULL at that point: kernel panic
   (page fault in message+0x1e5). The three calls are replaced by a 6-byte NOP; start()
   then just returns false, like any driver whose start fails.
4. Info.plist: IOProviderClass IOUSBDevice -> MTUSBDevice, dependency
   com.apple.iokit.IOUSBFamily -> com.chris1111.MTUSBLegacy.
Usage: patch_rt2870.py <in.kext> <out.kext>
"""
import os, plistlib, shutil, struct, sys

OLD = b"__ZN11IOUSBDevice9metaClassE"
NEW = b"__ZN11MTUSBDevice9metaClassE"
SHIM_ID = "com.chris1111.MTUSBLegacy"
SHIM_VER = "1.0.0"
CALL_MESSAGE = bytes.fromhex("ff9030070000")      # callq *0x730(%rax) = this->message()
NOP6 = bytes.fromhex("660f1f440000")
# start(): L0, L1, L2 failure paths (__TEXT fileoff 0), per build
START_FAIL_CALLS = {
    "5.0.1.35": (0x9df36, 0x9df68, 0x9df9a),
    "5.0.1.28": (0x9e0c2, 0x9e0f4, 0x9e126),
}

def patch_binary(path, version):
    if version not in START_FAIL_CALLS:
        sys.exit("unknown RT2870USBWirelessDriver build %s" % version)
    b = bytearray(open(path, "rb").read())
    n = b.count(OLD)
    if n != 1:
        sys.exit("expected exactly one %s, found %d" % (OLD.decode(), n))
    i = b.find(OLD)
    b[i:i + len(OLD)] = NEW
    for o in START_FAIL_CALLS[version]:
        if b[o:o + 6] != CALL_MESSAGE:
            sys.exit("unexpected code at 0x%x - not RT2870USBWirelessDriver %s?" % (o, version))
        b[o:o + 6] = NOP6
    magic, cpu, sub, ft, ncmds, sizeofcmds = struct.unpack_from("<IiiIII", b, 0)
    if magic != 0xFEEDFACF:
        sys.exit("not a 64-bit Mach-O")
    off, cmds = 32, []
    for _ in range(ncmds):
        cmd, cs = struct.unpack_from("<II", b, off)
        cmds.append((cmd, cs, off))
        off += cs
    last = cmds[-1]
    if last[0] == 0x1D:  # LC_CODE_SIGNATURE
        dataoff, datasize = struct.unpack_from("<II", b, last[2] + 8)
        if dataoff + datasize != len(b):
            sys.exit("code signature is not at the end of the file")
        for cmd, cs, o in cmds:
            if cmd == 0x19 and b[o + 8:o + 24].rstrip(b"\0") == b"__LINKEDIT":
                fileoff, filesize = struct.unpack_from("<QQ", b, o + 40)
                if fileoff + filesize != len(b):
                    sys.exit("__LINKEDIT does not end at the end of the file")
                struct.pack_into("<Q", b, o + 48, filesize - datasize)
        b[last[2]:last[2] + last[1]] = bytes(last[1])
        struct.pack_into("<II", b, 16, ncmds - 1, sizeofcmds - last[1])
        del b[dataoff:]
    open(path, "wb").write(b)

def patch_plist(path):
    p = plistlib.load(open(path, "rb"))
    libs = p["OSBundleLibraries"]
    if "com.apple.iokit.IOUSBFamily" not in libs:
        sys.exit("no IOUSBFamily dependency - already patched?")
    del libs["com.apple.iokit.IOUSBFamily"]
    libs[SHIM_ID] = SHIM_VER
    for d in p["IOKitPersonalities"].values():
        if d.get("IOProviderClass") == "IOUSBDevice":
            d["IOProviderClass"] = "MTUSBDevice"
    plistlib.dump(p, open(path, "wb"))

def main():
    src, dst = sys.argv[1], sys.argv[2]
    if os.path.exists(dst):
        shutil.rmtree(dst)
    shutil.copytree(src, dst, symlinks=True)
    shutil.rmtree(os.path.join(dst, "Contents", "_CodeSignature"), ignore_errors=True)
    version = plistlib.load(open(os.path.join(dst, "Contents", "Info.plist"), "rb"))["CFBundleShortVersionString"]
    patch_binary(os.path.join(dst, "Contents", "MacOS", "RT2870USBWirelessDriver"), version)
    patch_plist(os.path.join(dst, "Contents", "Info.plist"))
    print("patched:", dst)

if __name__ == "__main__":
    main()
