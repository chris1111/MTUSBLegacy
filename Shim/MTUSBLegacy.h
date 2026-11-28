// MTUSBLegacy - legacy IOUSBFamily compatibility shim for RT2870USBWirelessDriver.kext
//
// The MediaTek/Ralink macOS driver (RT2870USBWirelessDriver 5.0.1) was built against the old
// IOUSBFamily. It reaches the USB stack only through the vtables of IOUSBDevice, IOUSBInterface
// and IOUSBPipe (plus one imported symbol, IOUSBDevice::metaClass, renamed to MTUSBDevice by
// tools/patch_rt2870.py). The three classes below reproduce the vtable layout of IOUSBFamily
// 630.4.5 (Headers/Backup: IOUSBNub.h, IOUSBDevice.h, IOUSBInterface.h, IOUSBPipe.h) slot by
// slot and forward the calls to IOUSBHostInterface / IOUSBHostPipe.
//
// Every new virtual below sits at the same index as in the original header. Methods the driver
// never calls are kept as slotNN placeholders: only their position matters. Do NOT add, remove
// or reorder virtual functions. MTUSBLegacyHost::vtableLayoutOK() checks the offsets the driver
// uses at run time and refuses to start on any mismatch.
#ifndef MTUSBLEGACY_H
#define MTUSBLEGACY_H

#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <IOKit/IOWorkLoop.h>
#include <IOKit/IOMemoryDescriptor.h>
#include <IOKit/IOSubMemoryDescriptor.h>
#include <IOKit/usb/IOUSBHostInterface.h>
#include <IOKit/usb/IOUSBHostDevice.h>
#include <IOKit/usb/IOUSBHostPipe.h>

#define MTUSB_EXPORT __attribute__((visibility("default")))

/* ---- legacy structures (IOUSBFamily 630.4.5 USB.h / USBSpec.h), same layout ---- */
typedef void (*MTUSBCompletionAction)(void *target, void *parameter, IOReturn status,
                                      UInt32 bufferSizeRemaining);
struct MTUSBCompletion {
    void                 *target;
    MTUSBCompletionAction action;
    void                 *parameter;
};
struct MTUSBDevRequest {
    UInt8  bmRequestType;
    UInt8  bRequest;
    UInt16 wValue;
    UInt16 wIndex;
    UInt16 wLength;
    void  *pData;
    UInt32 wLenDone;
};
struct MTUSBFindInterfaceRequest {
    UInt16 bInterfaceClass;
    UInt16 bInterfaceSubClass;
    UInt16 bInterfaceProtocol;
    UInt16 bAlternateSetting;
};
struct MTUSBFindEndpointRequest {
    UInt8  type;
    UInt8  direction;
    UInt16 maxPacketSize;
    UInt8  interval;
};
enum {
    kMTUSBFindInterfaceDontCare = 0xFFFF,
    kMTUSBAnyType = 0xFF,
    kMTUSBOut = 0,
    kMTUSBIn = 1,
    kMTUSBAnyDirn = 3,
    kMTUSBControl = 0,
    kMTUSBBulk = 2
};

class MTUSBLegacyHost;
class MTUSBDevice;
class MTUSBInterface;

/* ---------------------------------------------------------------------------- IOUSBPipe */
class MTUSB_EXPORT MTUSBPipe : public OSObject {
    OSDeclareDefaultStructors(MTUSBPipe)
public:
    static MTUSBPipe *withHostPipe(IOUSBHostPipe *pipe, IOUSBHostInterface *iface,
                                   const StandardUSB::EndpointDescriptor *ep, UInt16 address);
    static MTUSBPipe *controlPipe(IOUSBHostInterface *iface, UInt8 maxPacket0, UInt16 address);
    void detachHost(void);
    UInt8 endpointAddress(void) const { return epAddress_; }

    // slot 0 .. 18 (IOUSBPipe.h public section)
    virtual bool     slot00_InitToEndpoint(const void *, UInt8, UInt16, void *);
    virtual UInt8    GetStatus(void);                                               // 1
    virtual IOReturn Abort(void);                                                   // 2
    virtual IOReturn Reset(void);                                                   // 3  0x130
    virtual IOReturn ClearStall(void);                                              // 4
    virtual IOReturn Read0(IOMemoryDescriptor *buffer, MTUSBCompletion *completion,
                           IOByteCount *bytesRead);                                 // 5
    virtual IOReturn Write0(IOMemoryDescriptor *buffer, MTUSBCompletion *completion); // 6
    virtual IOReturn slot07_ReadIsoch(void);                                        // 7
    virtual IOReturn slot08_WriteIsoch(void);                                       // 8
    virtual IOReturn slot09_ControlRequestDesc(void);                               // 9
    virtual IOReturn ControlRequest(MTUSBDevRequest *request,
                                    MTUSBCompletion *completion);                   // 10 0x168
    virtual const void *slot11_GetEndpoint(void);                                   // 11
    virtual const StandardUSB::EndpointDescriptor *GetEndpointDescriptor(void);     // 12
    virtual UInt8    GetDirection(void);                                            // 13
    virtual UInt8    GetType(void);                                                 // 14
    virtual UInt8    GetEndpointNumber(void);                                       // 15 0x190
    virtual UInt16   GetAddress(void);                                              // 16 0x198
    virtual UInt16   GetMaxPacketSize(void);                                        // 17 0x1a0
    virtual UInt8    GetInterval(void);                                             // 18 0x1a8
    // reserved-used slots 0 .. 14
    virtual IOReturn Read19(IOMemoryDescriptor *buffer, UInt32 noDataTimeout, UInt32 completionTimeout,
                            MTUSBCompletion *completion, IOByteCount *bytesRead);   // 19
    virtual IOReturn Write20(IOMemoryDescriptor *buffer, UInt32 noDataTimeout, UInt32 completionTimeout,
                             MTUSBCompletion *completion);                          // 20
    virtual IOReturn slot21_ControlRequestDesc(void);                               // 21
    virtual IOReturn ControlRequest22(MTUSBDevRequest *request, UInt32 noDataTimeout,
                                      UInt32 completionTimeout, MTUSBCompletion *completion); // 22
    virtual IOReturn Read23(IOMemoryDescriptor *buffer, UInt32 noDataTimeout, UInt32 completionTimeout,
                            IOByteCount reqCount, MTUSBCompletion *completion,
                            IOByteCount *bytesRead);                                // 23 0x1d0
    virtual IOReturn Write24(IOMemoryDescriptor *buffer, UInt32 noDataTimeout, UInt32 completionTimeout,
                             IOByteCount reqCount, MTUSBCompletion *completion);    // 24 0x1d8
    virtual IOReturn GetPipeStatus(void);                                           // 25 0x1e0
    virtual IOReturn ClearPipeStall(bool withDeviceRequest);                        // 26 0x1e8
    virtual IOReturn SetPipePolicy(UInt16 maxPacketSize, UInt8 maxInterval);        // 27
    virtual IOReturn slot28_ReadIsoch(void);
    virtual IOReturn slot29_WriteIsoch(void);
    virtual IOReturn slot30_ReadIsochLL(void);
    virtual bool     slot31_InitToEndpoint(void);
    virtual UInt8    slot32_GetUsageType(void);
    virtual UInt8    slot33_GetSyncType(void);
    virtual void     slot34_reserved15(void);
    virtual void     slot35_reserved16(void);
    virtual void     slot36_reserved17(void);
    virtual void     slot37_reserved18(void);
    virtual void     slot38_reserved19(void);

protected:
    virtual void free() APPLE_KEXT_OVERRIDE;

private:
    IOReturn doIO(IOMemoryDescriptor *buffer, UInt32 completionTimeout, IOByteCount reqCount,
                  MTUSBCompletion *completion, IOByteCount *bytesDone);
    IOReturn doControl(MTUSBDevRequest *request, UInt32 completionTimeout,
                       MTUSBCompletion *completion);
    void noteStatus(IOReturn r);
    static void ioDone(void *owner, void *parameter, IOReturn status, uint32_t bytesTransferred);

    IOUSBHostPipe      *pipe_;       // NULL for pipe zero
    IOUSBHostInterface *iface_;
    UInt8               epAddress_;
    UInt8               epType_;
    UInt16              maxPacket_;
    UInt8               interval_;
    UInt16              devAddress_;
    StandardUSB::EndpointDescriptor epDesc_;
    volatile bool       stalled_;
    volatile bool       detached_;
};

/* ---------------------------------------------------------------------------- IOUSBNub */
class MTUSB_EXPORT MTUSBNub : public IOService {
    OSDeclareDefaultStructors(MTUSBNub)
public:
    // IOUSBNub adds exactly one new virtual (joinPMtree is an IOService override)
    virtual bool USBCompareProperty(OSDictionary *matching, const OSSymbol *key);
};

/* ---------------------------------------------------------------------------- IOUSBInterface */
class MTUSB_EXPORT MTUSBInterface : public MTUSBNub {
    OSDeclareDefaultStructors(MTUSBInterface)
public:
    static MTUSBInterface *withHost(MTUSBLegacyHost *host, IOUSBHostInterface *iface, UInt16 address);
    void detachHost(void);

    virtual void     slot00_ClosePipes(void);                                      // 0
    virtual IOReturn slot01_CreatePipes(void);                                     // 1
    virtual void     slot02_SetProperties(void);                                   // 2
    virtual bool     slot03_init(const void *, const void *, void *, void *);       // 3
    virtual const void *slot04_FindNextAltInterface(const void *, void *);         // 4
    virtual MTUSBPipe *FindNextPipe(MTUSBPipe *current, MTUSBFindEndpointRequest *request); // 5 0x880
    virtual const void *slot06_FindNextAssociatedDescriptor(const void *, UInt8);  // 6
    virtual IOReturn SetAlternateInterface(IOService *forClient, UInt16 alternateSetting); // 7
    virtual MTUSBPipe *GetPipeObj(UInt8 index);                                    // 8
    virtual UInt8    GetConfigValue(void);                                         // 9 0x8a0
    virtual MTUSBDevice *GetDevice(void);                                          // 10
    virtual UInt8    GetInterfaceNumber(void);                                     // 11
    virtual UInt8    GetAlternateSetting(void);                                    // 12
    virtual UInt8    GetNumEndpoints(void);                                        // 13
    virtual UInt8    GetInterfaceClass(void);                                      // 14
    virtual UInt8    GetInterfaceSubClass(void);                                   // 15
    virtual UInt8    GetInterfaceProtocol(void);                                   // 16
    virtual UInt8    GetInterfaceStringIndex(void);                                // 17
    virtual IOReturn DeviceRequest(MTUSBDevRequest *request, MTUSBCompletion *completion); // 18
    virtual IOReturn slot19_DeviceRequestDesc(void);                               // 19

    void setDevice(MTUSBDevice *dev) { device_ = dev; }

protected:
    virtual void free() APPLE_KEXT_OVERRIDE;

private:
    MTUSBPipe *pipeFor(const StandardUSB::EndpointDescriptor *ep);

    MTUSBLegacyHost    *host_;
    IOUSBHostInterface *iface_;
    MTUSBDevice        *device_;     // not retained (it owns us)
    UInt16              devAddress_;
    MTUSBPipe          *pipes_[32];
    UInt32              pipeCount_;
    volatile bool       detached_;
};

/* ---------------------------------------------------------------------------- IOUSBDevice */
class MTUSB_EXPORT MTUSBDevice : public MTUSBNub {
    OSDeclareDefaultStructors(MTUSBDevice)
public:
    static MTUSBDevice *withHost(MTUSBLegacyHost *host, IOUSBHostInterface *iface);
    void detachHost(void);

    virtual void    *slot00_GetInterface(const void *);                                  // 0
    virtual IOReturn slot01_SetFeature(UInt8);                                           // 1
    virtual IOReturn slot02_GetConfigDescriptor(UInt8, void *, UInt32);                  // 2
    virtual IOReturn GetDeviceDescriptor(void *desc, UInt32 size);                       // 3
    virtual bool     slot04_init(UInt16, UInt32, UInt8, UInt8);                          // 4
    virtual void     slot05_SetProperties(void);                                         // 5
    virtual void     slot06_SetPort(void *);                                             // 6
    virtual IOReturn slot07_FindNextInterfaceDescriptor(const void *, const void *, void *, const void **); // 7
    virtual MTUSBInterface *FindNextInterface(MTUSBInterface *current,
                                              MTUSBFindInterfaceRequest *request);       // 8  0x898
    virtual OSIterator *slot09_CreateInterfaceIterator(void *);                          // 9
    virtual const StandardUSB::ConfigurationDescriptor *GetFullConfigurationDescriptor(UInt8 configIndex); // 10 0x8a8
    virtual IOReturn GetConfigurationDescriptor(UInt8 configValue, void *data, UInt32 len); // 11
    virtual IOReturn ResetDevice(void);                                                  // 12
    virtual IOReturn SetConfiguration(IOService *forClient, UInt8 configValue,
                                      bool startInterfaceMatching);                      // 13 0x8c0
    virtual UInt16   GetAddress(void);                                                   // 14
    virtual UInt8    GetSpeed(void);                                                     // 15
    virtual void    *slot16_GetBus(void);                                                // 16
    virtual UInt32   GetBusPowerAvailable(void);                                         // 17
    virtual UInt8    GetMaxPacketSize(void);                                             // 18
    virtual UInt16   GetVendorID(void);                                                  // 19 0x8f0
    virtual UInt16   GetProductID(void);                                                 // 20 0x8f8
    virtual UInt16   GetDeviceRelease(void);                                             // 21
    virtual UInt8    GetNumConfigurations(void);                                         // 22 0x908
    virtual UInt8    GetManufacturerStringIndex(void);                                   // 23
    virtual UInt8    GetProductStringIndex(void);                                        // 24
    virtual UInt8    GetSerialNumberStringIndex(void);                                   // 25
    virtual MTUSBPipe *GetPipeZero(void);                                                // 26 0x928
    virtual void    *slot27_MakePipe(const void *);                                      // 27
    virtual IOReturn DeviceRequest(MTUSBDevRequest *request, MTUSBCompletion *completion); // 28
    virtual IOReturn slot29_DeviceRequestDesc(void);                                     // 29
    virtual IOReturn GetConfiguration(UInt8 *configNumber);                              // 30
    virtual IOReturn slot31_GetDeviceStatus(void *);                                     // 31
    virtual IOReturn GetStringDescriptor(UInt8 index, char *buf, int maxLen, UInt16 lang); // 32
    virtual UInt32   slot33_GetChildLocationID(UInt32, int);                             // 33
    virtual const void *slot34_FindNextDescriptor(const void *, UInt8);                  // 34
    virtual void     slot35_DisplayNotEnoughPowerNotice(void);                           // 35
    virtual IOReturn slot36_DeviceRequestTO(void);                                       // 36
    virtual IOReturn slot37_DeviceRequestDescTO(void);                                   // 37
    virtual IOReturn SuspendDevice(bool suspend);                                        // 38
    virtual IOReturn ReEnumerateDevice(UInt32 options);                                  // 39
    virtual void     slot40_DisplayUserNotification(UInt32);                             // 40

protected:
    virtual void free() APPLE_KEXT_OVERRIDE;

private:
    MTUSBLegacyHost    *host_;
    IOUSBHostInterface *iface_;
    MTUSBInterface     *interface_;
    MTUSBPipe          *pipeZero_;
    UInt16              address_;
    volatile bool       detached_;
};

/* ---------------------------------------------------------------------------- matcher */
class MTUSBLegacyHost : public IOService {
    OSDeclareDefaultStructors(MTUSBLegacyHost)
public:
    virtual bool start(IOService *provider) APPLE_KEXT_OVERRIDE;
    virtual void stop(IOService *provider) APPLE_KEXT_OVERRIDE;
    virtual bool willTerminate(IOService *provider, IOOptionBits options) APPLE_KEXT_OVERRIDE;
    static bool vtableLayoutOK(void);
private:
    IOUSBHostInterface *iface_;
    MTUSBDevice        *nub_;
    bool                opened_;
};

#endif
