// MTUSBLegacy - legacy IOUSBFamily compatibility shim for RT2870USBWirelessDriver.kext
// See MTUSBLegacy.h for the layout rules.
#include "MTUSBLegacy.h"
#include <libkern/OSByteOrder.h>
#include <string.h>

#define MTLOG(fmt, ...) IOLog("[MTUSBLegacy] " fmt "\n", ##__VA_ARGS__)

#define kMTControlTimeoutMS  5000u     /* IOUSBFamily kUSBDefaultControlNoDataTimeoutMS */
#ifndef kIOUSBSyncRequestOnWLThread
#define kIOUSBSyncRequestOnWLThread ((IOReturn)0xe000404a)
#endif
#ifndef kIOUSBPipeStalled
#define kIOUSBPipeStalled    ((IOReturn)0xe000404f)
#endif

OSDefineMetaClassAndStructors(MTUSBPipe, OSObject)
OSDefineMetaClassAndStructors(MTUSBNub, IOService)
OSDefineMetaClassAndStructors(MTUSBInterface, MTUSBNub)
OSDefineMetaClassAndStructors(MTUSBDevice, MTUSBNub)
OSDefineMetaClassAndStructors(MTUSBLegacyHost, IOService)

/* ======================================================================================
 * descriptor helpers
 * ====================================================================================== */

/* Walk the endpoint descriptors of one interface/alt setting, in descriptor order.
 * Returns the endpoint after `after` (NULL = first), or NULL at the end. */
static const StandardUSB::EndpointDescriptor *
nextEndpoint(const StandardUSB::ConfigurationDescriptor *cfg,
             const StandardUSB::InterfaceDescriptor *itf,
             const StandardUSB::EndpointDescriptor *after)
{
    if (!cfg || !itf) return NULL;
    const uint8_t *p = (const uint8_t *)cfg;
    uint32_t total = (uint32_t)p[2] | (uint32_t)p[3] << 8;
    uint32_t off = 0;
    bool inOurs = false, passed = (after == NULL);
    while (off + 2 <= total && p[off] >= 2) {
        uint8_t len = p[off], type = p[off + 1];
        if (type == 4 && off + 9 <= total) {
            inOurs = (p[off + 2] == itf->bInterfaceNumber && p[off + 3] == itf->bAlternateSetting);
        } else if (type == 5 && inOurs && off + 7 <= total) {
            const StandardUSB::EndpointDescriptor *ep = (const StandardUSB::EndpointDescriptor *)(p + off);
            if (passed) return ep;
            if (ep == after) passed = true;
        }
        off += len;
    }
    return NULL;
}

/* IOUSBFamily refused a synchronous transfer made on the USB workloop thread (from inside a
 * completion) with kIOUSBSyncRequestOnWLThread (IOUSBController_Pipes.cpp, radar 7889995).
 * Keep that behaviour: sleeping on the controller workloop waiting for a transfer that this
 * same workloop has to complete would deadlock the whole USB controller. */
static bool onUSBWorkLoop(IOUSBHostInterface *iface)
{
    IOWorkLoop *wl = iface ? iface->getWorkLoop() : NULL;
    return wl && (wl->onThread() || wl->inGate());
}

static UInt16 deviceAddressOf(IOUSBHostInterface *iface)
{
    IOUSBHostDevice *dev = iface ? iface->getDevice() : NULL;
    if (!dev) return 0;
    OSNumber *n = OSDynamicCast(OSNumber, dev->getProperty("USB Address"));
    return n ? (UInt16)n->unsigned16BitValue() : 0;
}

/* ======================================================================================
 * MTUSBPipe  (IOUSBPipe)
 * ====================================================================================== */

struct MTIOContext {
    MTUSBCompletion      legacy;
    IOUSBHostCompletion  host;
    IOMemoryDescriptor  *md;
    MTUSBPipe           *pipe;
    uint32_t             requested;
};

MTUSBPipe *MTUSBPipe::withHostPipe(IOUSBHostPipe *pipe, IOUSBHostInterface *iface,
                                   const StandardUSB::EndpointDescriptor *ep, UInt16 address)
{
    if (!pipe || !iface || !ep) return NULL;
    MTUSBPipe *me = OSTypeAlloc(MTUSBPipe);
    if (!me || !me->init()) { if (me) me->release(); return NULL; }
    pipe->retain();
    iface->retain();
    me->pipe_ = pipe;
    me->iface_ = iface;
    me->epDesc_ = *ep;
    me->epAddress_ = ep->bEndpointAddress;
    me->epType_ = ep->bmAttributes & 3;
    me->maxPacket_ = OSSwapLittleToHostInt16(ep->wMaxPacketSize) & 0x7ff;
    me->interval_ = ep->bInterval;
    me->devAddress_ = address;
    me->stalled_ = false;
    me->detached_ = false;
    return me;
}

MTUSBPipe *MTUSBPipe::controlPipe(IOUSBHostInterface *iface, UInt8 maxPacket0, UInt16 address)
{
    if (!iface) return NULL;
    MTUSBPipe *me = OSTypeAlloc(MTUSBPipe);
    if (!me || !me->init()) { if (me) me->release(); return NULL; }
    iface->retain();
    me->pipe_ = NULL;
    me->iface_ = iface;
    bzero(&me->epDesc_, sizeof(me->epDesc_));
    me->epDesc_.bLength = 7;
    me->epDesc_.bDescriptorType = 5;
    me->epDesc_.wMaxPacketSize = OSSwapHostToLittleInt16(maxPacket0);
    me->epAddress_ = 0;
    me->epType_ = kMTUSBControl;
    me->maxPacket_ = maxPacket0;
    me->interval_ = 0;
    me->devAddress_ = address;
    me->stalled_ = false;
    me->detached_ = false;
    return me;
}

/* The dongle is going away: refuse new transfers and fail the pending ones. The host
 * objects themselves are released in free(), never under a caller's feet. */
void MTUSBPipe::detachHost(void)
{
    if (detached_) return;
    detached_ = true;
    if (pipe_) pipe_->abort(IOUSBHostIOSource::kAbortAsynchronous, kIOReturnAborted, NULL);
}

void MTUSBPipe::free()
{
    if (pipe_) { pipe_->release(); pipe_ = NULL; }
    if (iface_) { iface_->release(); iface_ = NULL; }
    OSObject::free();
}

void MTUSBPipe::noteStatus(IOReturn r)
{
    if (r == kIOUSBPipeStalled) stalled_ = true;
}

void MTUSBPipe::ioDone(void *owner, void *parameter, IOReturn status, uint32_t bytesTransferred)
{
    MTIOContext *ctx = (MTIOContext *)parameter;
    MTUSBPipe *pipe = ctx->pipe;
    pipe->noteStatus(status);
    UInt32 remaining = ctx->requested > bytesTransferred ? ctx->requested - bytesTransferred : 0;
    if (ctx->legacy.action)
        ctx->legacy.action(ctx->legacy.target, ctx->legacy.parameter, status, remaining);
    ctx->md->release();
    IODelete(ctx, MTIOContext, 1);
    pipe->release();
}

IOReturn MTUSBPipe::doIO(IOMemoryDescriptor *buffer, UInt32 completionTimeout, IOByteCount reqCount,
                         MTUSBCompletion *completion, IOByteCount *bytesDone)
{
    if (!pipe_ || detached_) return kIOReturnNotAttached;
    if (!buffer) return kIOReturnBadArgument;
    IOByteCount len = buffer->getLength();
    if (reqCount == 0 || reqCount > len) reqCount = len;
    /* IOUSBHostPipe checks the transfer direction of the descriptor: hand it a sub range with
     * the endpoint's direction, whatever direction the legacy driver created its buffer with. */
    IODirection dir = (epAddress_ & 0x80) ? kIODirectionIn : kIODirectionOut;
    IOMemoryDescriptor *md = IOSubMemoryDescriptor::withSubRange(buffer, 0, reqCount, dir);
    if (!md) return kIOReturnNoMemory;

    if (!completion || !completion->action) {
        if (onUSBWorkLoop(iface_)) {
            md->release();
            if (bytesDone) *bytesDone = 0;
            return kIOUSBSyncRequestOnWLThread;
        }
        uint32_t got = 0;
        IOReturn r = pipe_->io(md, (uint32_t)reqCount, got, completionTimeout);
        md->release();
        noteStatus(r);
        if (bytesDone) *bytesDone = got;
        return r;
    }

    MTIOContext *ctx = IONew(MTIOContext, 1);
    if (!ctx) { md->release(); return kIOReturnNoMemory; }
    ctx->legacy = *completion;
    ctx->md = md;
    ctx->pipe = this;
    ctx->requested = (uint32_t)reqCount;
    ctx->host.owner = this;
    ctx->host.action = &MTUSBPipe::ioDone;
    ctx->host.parameter = ctx;
    retain();
    IOReturn r = pipe_->io(md, (uint32_t)reqCount, &ctx->host, completionTimeout);
    if (r != kIOReturnSuccess) {
        noteStatus(r);
        md->release();
        IODelete(ctx, MTIOContext, 1);
        release();
    }
    return r;
}

IOReturn MTUSBPipe::doControl(MTUSBDevRequest *request, UInt32 completionTimeout,
                              MTUSBCompletion *completion)
{
    if (!iface_ || detached_) return kIOReturnNotAttached;
    if (!request) return kIOReturnBadArgument;
    StandardUSB::DeviceRequest req;
    req.bmRequestType = request->bmRequestType;
    req.bRequest = request->bRequest;
    req.wValue = request->wValue;
    req.wIndex = request->wIndex;
    req.wLength = request->wLength;
    if (onUSBWorkLoop(iface_)) {
        /* legacy: synchronous on the workloop is refused; an asynchronous request from a
         * completion cannot be run synchronously here either, so fail it the same way */
        request->wLenDone = 0;
        return kIOUSBSyncRequestOnWLThread;
    }
    uint32_t done = 0;
    IOReturn r = iface_->deviceRequest(req, request->wLength ? request->pData : NULL, done,
                                       completionTimeout ? completionTimeout : kMTControlTimeoutMS);
    request->wLenDone = done;
    noteStatus(r);
    /* the driver only issues synchronous control requests; an asynchronous caller still gets
     * its completion, called after the transfer */
    if (completion && completion->action)
        completion->action(completion->target, completion->parameter, r,
                           request->wLength > done ? request->wLength - done : 0);
    return r;
}

bool     MTUSBPipe::slot00_InitToEndpoint(const void *, UInt8, UInt16, void *) { return false; }
UInt8    MTUSBPipe::GetStatus(void) { return 0; }

IOReturn MTUSBPipe::Abort(void)
{
    if (pipe_ && !detached_) return pipe_->abort(IOUSBHostIOSource::kAbortAsynchronous, kIOReturnAborted, NULL);
    return kIOReturnSuccess;
}

IOReturn MTUSBPipe::Reset(void) { return ClearPipeStall(false); }
IOReturn MTUSBPipe::ClearStall(void) { return ClearPipeStall(false); }

IOReturn MTUSBPipe::Read0(IOMemoryDescriptor *buffer, MTUSBCompletion *completion, IOByteCount *bytesRead)
{ return doIO(buffer, 0, 0, completion, bytesRead); }
IOReturn MTUSBPipe::Write0(IOMemoryDescriptor *buffer, MTUSBCompletion *completion)
{ return doIO(buffer, 0, 0, completion, NULL); }
IOReturn MTUSBPipe::slot07_ReadIsoch(void) { return kIOReturnUnsupported; }
IOReturn MTUSBPipe::slot08_WriteIsoch(void) { return kIOReturnUnsupported; }
IOReturn MTUSBPipe::slot09_ControlRequestDesc(void) { return kIOReturnUnsupported; }

IOReturn MTUSBPipe::ControlRequest(MTUSBDevRequest *request, MTUSBCompletion *completion)
{ return doControl(request, 0, completion); }

const void *MTUSBPipe::slot11_GetEndpoint(void) { return NULL; }
const StandardUSB::EndpointDescriptor *MTUSBPipe::GetEndpointDescriptor(void) { return &epDesc_; }
UInt8    MTUSBPipe::GetDirection(void) { return epType_ == kMTUSBControl ? 2 : ((epAddress_ & 0x80) ? kMTUSBIn : kMTUSBOut); }
UInt8    MTUSBPipe::GetType(void) { return epType_; }
UInt8    MTUSBPipe::GetEndpointNumber(void) { return epAddress_ & 0x0f; }
UInt16   MTUSBPipe::GetAddress(void) { return devAddress_; }
UInt16   MTUSBPipe::GetMaxPacketSize(void) { return maxPacket_; }
UInt8    MTUSBPipe::GetInterval(void) { return interval_; }

IOReturn MTUSBPipe::Read19(IOMemoryDescriptor *buffer, UInt32, UInt32 completionTimeout,
                           MTUSBCompletion *completion, IOByteCount *bytesRead)
{ return doIO(buffer, completionTimeout, 0, completion, bytesRead); }
IOReturn MTUSBPipe::Write20(IOMemoryDescriptor *buffer, UInt32, UInt32 completionTimeout,
                            MTUSBCompletion *completion)
{ return doIO(buffer, completionTimeout, 0, completion, NULL); }
IOReturn MTUSBPipe::slot21_ControlRequestDesc(void) { return kIOReturnUnsupported; }
IOReturn MTUSBPipe::ControlRequest22(MTUSBDevRequest *request, UInt32, UInt32 completionTimeout,
                                     MTUSBCompletion *completion)
{ return doControl(request, completionTimeout, completion); }
IOReturn MTUSBPipe::Read23(IOMemoryDescriptor *buffer, UInt32, UInt32 completionTimeout,
                           IOByteCount reqCount, MTUSBCompletion *completion, IOByteCount *bytesRead)
{ return doIO(buffer, completionTimeout, reqCount, completion, bytesRead); }
IOReturn MTUSBPipe::Write24(IOMemoryDescriptor *buffer, UInt32, UInt32 completionTimeout,
                            IOByteCount reqCount, MTUSBCompletion *completion)
{ return doIO(buffer, completionTimeout, reqCount, completion, NULL); }

IOReturn MTUSBPipe::GetPipeStatus(void) { return stalled_ ? kIOUSBPipeStalled : kIOReturnSuccess; }

IOReturn MTUSBPipe::ClearPipeStall(bool withDeviceRequest)
{
    stalled_ = false;
    if (!pipe_) return kIOReturnSuccess;          /* pipe zero: nothing to clear */
    if (detached_) return kIOReturnNotAttached;
    /* IOUSBHostPipe::clearStall aborts the pending I/O, then clears the halt (and the
     * endpoint on the device with withDeviceRequest), like the legacy ClearPipeStall */
    return pipe_->clearStall(withDeviceRequest);
}

IOReturn MTUSBPipe::SetPipePolicy(UInt16, UInt8) { return kIOReturnSuccess; }
IOReturn MTUSBPipe::slot28_ReadIsoch(void) { return kIOReturnUnsupported; }
IOReturn MTUSBPipe::slot29_WriteIsoch(void) { return kIOReturnUnsupported; }
IOReturn MTUSBPipe::slot30_ReadIsochLL(void) { return kIOReturnUnsupported; }
bool     MTUSBPipe::slot31_InitToEndpoint(void) { return false; }
UInt8    MTUSBPipe::slot32_GetUsageType(void) { return 0; }
UInt8    MTUSBPipe::slot33_GetSyncType(void) { return 0; }
void     MTUSBPipe::slot34_reserved15(void) {}
void     MTUSBPipe::slot35_reserved16(void) {}
void     MTUSBPipe::slot36_reserved17(void) {}
void     MTUSBPipe::slot37_reserved18(void) {}
void     MTUSBPipe::slot38_reserved19(void) {}

/* ======================================================================================
 * MTUSBNub  (IOUSBNub)
 * ====================================================================================== */

bool MTUSBNub::USBCompareProperty(OSDictionary *matching, const OSSymbol *key)
{
    return compareProperty(matching, key);
}

/* ======================================================================================
 * MTUSBInterface  (IOUSBInterface)
 * ====================================================================================== */

MTUSBInterface *MTUSBInterface::withHost(MTUSBLegacyHost *host, IOUSBHostInterface *iface, UInt16 address)
{
    MTUSBInterface *me = OSTypeAlloc(MTUSBInterface);
    if (!me || !me->init()) { if (me) me->release(); return NULL; }
    iface->retain();
    me->host_ = host;
    me->iface_ = iface;
    me->device_ = NULL;
    me->devAddress_ = address;
    me->pipeCount_ = 0;
    me->detached_ = false;
    bzero(me->pipes_, sizeof(me->pipes_));
    const StandardUSB::InterfaceDescriptor *d = iface->getInterfaceDescriptor();
    if (d) {
        me->setProperty("bInterfaceNumber", (unsigned long long)d->bInterfaceNumber, 8);
        me->setProperty("bInterfaceClass", (unsigned long long)d->bInterfaceClass, 8);
        me->setProperty("bNumEndpoints", (unsigned long long)d->bNumEndpoints, 8);
    }
    return me;
}

void MTUSBInterface::detachHost(void)
{
    detached_ = true;
    for (UInt32 i = 0; i < pipeCount_; i++)
        if (pipes_[i]) pipes_[i]->detachHost();
}

void MTUSBInterface::free()
{
    for (UInt32 i = 0; i < pipeCount_; i++)
        if (pipes_[i]) { pipes_[i]->release(); pipes_[i] = NULL; }
    pipeCount_ = 0;
    if (iface_) { iface_->release(); iface_ = NULL; }
    MTUSBNub::free();
}

MTUSBPipe *MTUSBInterface::pipeFor(const StandardUSB::EndpointDescriptor *ep)
{
    for (UInt32 i = 0; i < pipeCount_; i++)
        if (pipes_[i] && pipes_[i]->endpointAddress() == ep->bEndpointAddress) return pipes_[i];
    if (!iface_ || detached_ || pipeCount_ >= sizeof(pipes_) / sizeof(pipes_[0])) return NULL;
    IOUSBHostPipe *hp = iface_->copyPipe(ep->bEndpointAddress);       /* retained */
    if (!hp) {
        MTLOG("copyPipe(0x%02x) failed", ep->bEndpointAddress);
        return NULL;
    }
    MTUSBPipe *p = MTUSBPipe::withHostPipe(hp, iface_, ep, devAddress_);
    hp->release();
    if (p) pipes_[pipeCount_++] = p;
    return p;
}

void     MTUSBInterface::slot00_ClosePipes(void) {}
IOReturn MTUSBInterface::slot01_CreatePipes(void) { return kIOReturnSuccess; }
void     MTUSBInterface::slot02_SetProperties(void) {}
bool     MTUSBInterface::slot03_init(const void *, const void *, void *, void *) { return false; }
const void *MTUSBInterface::slot04_FindNextAltInterface(const void *, void *) { return NULL; }

/* IOUSBInterface::FindNextPipe: next endpoint (descriptor order) after `current` matching
 * type/direction; the request is updated with the endpoint found. Not retained. */
MTUSBPipe *MTUSBInterface::FindNextPipe(MTUSBPipe *current, MTUSBFindEndpointRequest *request)
{
    if (!iface_ || detached_ || !request) return NULL;
    const StandardUSB::ConfigurationDescriptor *cfg = iface_->getConfigurationDescriptor();
    const StandardUSB::InterfaceDescriptor *itf = iface_->getInterfaceDescriptor();
    const StandardUSB::EndpointDescriptor *after = NULL;
    if (current) {
        for (const StandardUSB::EndpointDescriptor *e = nextEndpoint(cfg, itf, NULL); e;
             e = nextEndpoint(cfg, itf, e))
            if (e->bEndpointAddress == current->endpointAddress()) { after = e; break; }
        if (!after) return NULL;
    }
    for (const StandardUSB::EndpointDescriptor *e = nextEndpoint(cfg, itf, after); e;
         e = nextEndpoint(cfg, itf, e)) {
        UInt8 type = e->bmAttributes & 3;
        UInt8 dirn = (e->bEndpointAddress & 0x80) ? kMTUSBIn : kMTUSBOut;
        if (request->type != kMTUSBAnyType && request->type != type) continue;
        if (request->direction != kMTUSBAnyDirn && request->direction != dirn) continue;
        MTUSBPipe *p = pipeFor(e);
        if (!p) return NULL;
        request->type = type;
        request->direction = dirn;
        request->maxPacketSize = p->GetMaxPacketSize();
        request->interval = p->GetInterval();
        return p;
    }
    return NULL;
}

const void *MTUSBInterface::slot06_FindNextAssociatedDescriptor(const void *, UInt8) { return NULL; }
IOReturn MTUSBInterface::SetAlternateInterface(IOService *, UInt16 alt)
{ return alt == GetAlternateSetting() ? kIOReturnSuccess : kIOReturnUnsupported; }

MTUSBPipe *MTUSBInterface::GetPipeObj(UInt8 index)
{
    if (!iface_ || index == 0) return NULL;
    const StandardUSB::ConfigurationDescriptor *cfg = iface_->getConfigurationDescriptor();
    const StandardUSB::InterfaceDescriptor *itf = iface_->getInterfaceDescriptor();
    UInt8 n = 0;
    for (const StandardUSB::EndpointDescriptor *e = nextEndpoint(cfg, itf, NULL); e;
         e = nextEndpoint(cfg, itf, e))
        if (++n == index) return pipeFor(e);
    return NULL;
}

UInt8 MTUSBInterface::GetConfigValue(void)
{
    const StandardUSB::ConfigurationDescriptor *cfg = iface_ ? iface_->getConfigurationDescriptor() : NULL;
    return cfg ? cfg->bConfigurationValue : 0;
}

MTUSBDevice *MTUSBInterface::GetDevice(void) { return device_; }

#define ITF_FIELD(f) \
    const StandardUSB::InterfaceDescriptor *d = iface_ ? iface_->getInterfaceDescriptor() : NULL; \
    return d ? d->f : 0;
UInt8 MTUSBInterface::GetInterfaceNumber(void)      { ITF_FIELD(bInterfaceNumber) }
UInt8 MTUSBInterface::GetAlternateSetting(void)     { ITF_FIELD(bAlternateSetting) }
UInt8 MTUSBInterface::GetNumEndpoints(void)         { ITF_FIELD(bNumEndpoints) }
UInt8 MTUSBInterface::GetInterfaceClass(void)       { ITF_FIELD(bInterfaceClass) }
UInt8 MTUSBInterface::GetInterfaceSubClass(void)    { ITF_FIELD(bInterfaceSubClass) }
UInt8 MTUSBInterface::GetInterfaceProtocol(void)    { ITF_FIELD(bInterfaceProtocol) }
UInt8 MTUSBInterface::GetInterfaceStringIndex(void) { ITF_FIELD(iInterface) }
#undef ITF_FIELD

IOReturn MTUSBInterface::DeviceRequest(MTUSBDevRequest *request, MTUSBCompletion *completion)
{
    MTUSBPipe *p0 = device_ ? device_->GetPipeZero() : NULL;
    return p0 ? p0->ControlRequest(request, completion) : kIOReturnNotAttached;
}
IOReturn MTUSBInterface::slot19_DeviceRequestDesc(void) { return kIOReturnUnsupported; }

/* ======================================================================================
 * MTUSBDevice  (IOUSBDevice)
 * ====================================================================================== */

MTUSBDevice *MTUSBDevice::withHost(MTUSBLegacyHost *host, IOUSBHostInterface *iface)
{
    MTUSBDevice *me = OSTypeAlloc(MTUSBDevice);
    if (!me || !me->init()) { if (me) me->release(); return NULL; }
    iface->retain();
    me->host_ = host;
    me->iface_ = iface;
    me->interface_ = NULL;
    me->pipeZero_ = NULL;
    me->detached_ = false;
    me->address_ = deviceAddressOf(iface);
    return me;
}

void MTUSBDevice::detachHost(void)
{
    detached_ = true;
    if (interface_) interface_->detachHost();
    if (pipeZero_) pipeZero_->detachHost();
}

void MTUSBDevice::free()
{
    if (interface_) { interface_->release(); interface_ = NULL; }
    if (pipeZero_) { pipeZero_->release(); pipeZero_ = NULL; }
    if (iface_) { iface_->release(); iface_ = NULL; }
    MTUSBNub::free();
}

static const StandardUSB::DeviceDescriptor *devDesc(IOUSBHostInterface *iface)
{
    IOUSBHostDevice *d = iface ? iface->getDevice() : NULL;
    return d ? d->getDeviceDescriptor() : NULL;
}

void    *MTUSBDevice::slot00_GetInterface(const void *) { return NULL; }
IOReturn MTUSBDevice::slot01_SetFeature(UInt8) { return kIOReturnUnsupported; }
IOReturn MTUSBDevice::slot02_GetConfigDescriptor(UInt8, void *, UInt32) { return kIOReturnUnsupported; }

IOReturn MTUSBDevice::GetDeviceDescriptor(void *desc, UInt32 size)
{
    const StandardUSB::DeviceDescriptor *d = devDesc(iface_);
    if (!d || !desc) return kIOReturnNotAttached;
    if (size > sizeof(*d)) size = sizeof(*d);
    bcopy(d, desc, size);
    return kIOReturnSuccess;
}

bool     MTUSBDevice::slot04_init(UInt16, UInt32, UInt8, UInt8) { return false; }
void     MTUSBDevice::slot05_SetProperties(void) {}
void     MTUSBDevice::slot06_SetPort(void *) {}
IOReturn MTUSBDevice::slot07_FindNextInterfaceDescriptor(const void *, const void *, void *, const void **)
{ return kIOReturnUnsupported; }

/* Only the interface the shim was matched on exists. Not retained (IOUSBDevice semantics). */
MTUSBInterface *MTUSBDevice::FindNextInterface(MTUSBInterface *current, MTUSBFindInterfaceRequest *request)
{
    if (current || !iface_ || detached_) return NULL;
    const StandardUSB::InterfaceDescriptor *d = iface_->getInterfaceDescriptor();
    if (!d) return NULL;
    if (request) {
        if (request->bInterfaceClass != kMTUSBFindInterfaceDontCare &&
            request->bInterfaceClass != d->bInterfaceClass) return NULL;
        if (request->bInterfaceSubClass != kMTUSBFindInterfaceDontCare &&
            request->bInterfaceSubClass != d->bInterfaceSubClass) return NULL;
        if (request->bInterfaceProtocol != kMTUSBFindInterfaceDontCare &&
            request->bInterfaceProtocol != d->bInterfaceProtocol) return NULL;
        if (request->bAlternateSetting != kMTUSBFindInterfaceDontCare &&
            request->bAlternateSetting != d->bAlternateSetting) return NULL;
    }
    if (!interface_) {
        interface_ = MTUSBInterface::withHost(host_, iface_, address_);
        if (!interface_) return NULL;
        interface_->setDevice(this);
        if (!interface_->attach(this)) {
            interface_->release();
            interface_ = NULL;
            return NULL;
        }
    }
    return interface_;
}

OSIterator *MTUSBDevice::slot09_CreateInterfaceIterator(void *) { return NULL; }

/* The device is already configured by the system (the shim matched one of its interfaces):
 * only the current configuration is available. */
const StandardUSB::ConfigurationDescriptor *MTUSBDevice::GetFullConfigurationDescriptor(UInt8 configIndex)
{
    if (!iface_ || configIndex != 0) return NULL;
    return iface_->getConfigurationDescriptor();
}

IOReturn MTUSBDevice::GetConfigurationDescriptor(UInt8 configValue, void *data, UInt32 len)
{
    const StandardUSB::ConfigurationDescriptor *cfg = GetFullConfigurationDescriptor(0);
    if (!cfg || !data) return kIOReturnNotAttached;
    if (cfg->bConfigurationValue != configValue) return kIOReturnNotFound;
    UInt32 total = OSSwapLittleToHostInt16(cfg->wTotalLength);
    bcopy(cfg, data, len < total ? len : total);
    return kIOReturnSuccess;
}

IOReturn MTUSBDevice::ResetDevice(void) { return kIOReturnUnsupported; }

IOReturn MTUSBDevice::SetConfiguration(IOService *, UInt8 configValue, bool)
{
    const StandardUSB::ConfigurationDescriptor *cfg = GetFullConfigurationDescriptor(0);
    if (!cfg) return kIOReturnNotAttached;
    if (cfg->bConfigurationValue == configValue) return kIOReturnSuccess;
    MTLOG("SetConfiguration(%u) refused, the device runs configuration %u",
          configValue, cfg->bConfigurationValue);
    return kIOReturnUnsupported;
}

UInt16 MTUSBDevice::GetAddress(void) { return address_; }
UInt8  MTUSBDevice::GetSpeed(void)
{
    IOUSBHostDevice *d = iface_ ? iface_->getDevice() : NULL;
    OSNumber *n = d ? OSDynamicCast(OSNumber, d->getProperty("Device Speed")) : NULL;
    return n ? n->unsigned8BitValue() : 2;          /* kUSBDeviceSpeedHigh */
}
void    *MTUSBDevice::slot16_GetBus(void) { return NULL; }
UInt32   MTUSBDevice::GetBusPowerAvailable(void) { return 250; }

#define DEV_FIELD(expr, dflt) \
    const StandardUSB::DeviceDescriptor *d = devDesc(iface_); \
    return d ? (expr) : (dflt);
UInt8  MTUSBDevice::GetMaxPacketSize(void)           { DEV_FIELD(d->bMaxPacketSize0, 64) }
UInt16 MTUSBDevice::GetVendorID(void)                { DEV_FIELD(OSSwapLittleToHostInt16(d->idVendor), 0) }
UInt16 MTUSBDevice::GetProductID(void)               { DEV_FIELD(OSSwapLittleToHostInt16(d->idProduct), 0) }
UInt16 MTUSBDevice::GetDeviceRelease(void)           { DEV_FIELD(OSSwapLittleToHostInt16(d->bcdDevice), 0) }
UInt8  MTUSBDevice::GetNumConfigurations(void)       { DEV_FIELD(d->bNumConfigurations, 0) }
UInt8  MTUSBDevice::GetManufacturerStringIndex(void) { DEV_FIELD(d->iManufacturer, 0) }
UInt8  MTUSBDevice::GetProductStringIndex(void)      { DEV_FIELD(d->iProduct, 0) }
UInt8  MTUSBDevice::GetSerialNumberStringIndex(void) { DEV_FIELD(d->iSerialNumber, 0) }
#undef DEV_FIELD

MTUSBPipe *MTUSBDevice::GetPipeZero(void)
{
    if (!pipeZero_ && iface_ && !detached_)
        pipeZero_ = MTUSBPipe::controlPipe(iface_, GetMaxPacketSize(), address_);
    return pipeZero_;
}

void    *MTUSBDevice::slot27_MakePipe(const void *) { return NULL; }

IOReturn MTUSBDevice::DeviceRequest(MTUSBDevRequest *request, MTUSBCompletion *completion)
{
    MTUSBPipe *p0 = GetPipeZero();
    return p0 ? p0->ControlRequest(request, completion) : kIOReturnNotAttached;
}

IOReturn MTUSBDevice::slot29_DeviceRequestDesc(void) { return kIOReturnUnsupported; }

IOReturn MTUSBDevice::GetConfiguration(UInt8 *configNumber)
{
    const StandardUSB::ConfigurationDescriptor *cfg = GetFullConfigurationDescriptor(0);
    if (!cfg || !configNumber) return kIOReturnNotAttached;
    *configNumber = cfg->bConfigurationValue;
    return kIOReturnSuccess;
}

IOReturn MTUSBDevice::slot31_GetDeviceStatus(void *) { return kIOReturnUnsupported; }

/* USB string descriptor -> ASCII (what the legacy IOUSBDevice returned) */
IOReturn MTUSBDevice::GetStringDescriptor(UInt8 index, char *buf, int maxLen, UInt16 lang)
{
    if (!buf || maxLen <= 0) return kIOReturnBadArgument;
    buf[0] = 0;
    if (index == 0) return kIOReturnBadArgument;
    MTUSBPipe *p0 = GetPipeZero();
    if (!p0) return kIOReturnNotAttached;
    UInt8 raw[256];
    MTUSBDevRequest req;
    bzero(&req, sizeof(req));
    req.bmRequestType = 0x80;                   /* device to host, standard, device */
    req.bRequest = 6;                           /* GET_DESCRIPTOR */
    req.wValue = (UInt16)((3 << 8) | index);    /* string */
    req.wIndex = lang ? lang : 0x409;
    req.wLength = sizeof(raw);
    req.pData = raw;
    IOReturn r = p0->ControlRequest(&req, NULL);
    if (r != kIOReturnSuccess) return r;
    UInt32 len = req.wLenDone;
    if (len < 2 || raw[1] != 3) return kIOReturnUnderrun;
    if (raw[0] < len) len = raw[0];
    int o = 0;
    for (UInt32 i = 2; i + 1 < len && o < maxLen - 1; i += 2)
        buf[o++] = raw[i + 1] ? '?' : (char)raw[i];
    buf[o] = 0;
    return kIOReturnSuccess;
}

UInt32   MTUSBDevice::slot33_GetChildLocationID(UInt32, int) { return 0; }
const void *MTUSBDevice::slot34_FindNextDescriptor(const void *, UInt8) { return NULL; }
void     MTUSBDevice::slot35_DisplayNotEnoughPowerNotice(void) {}
IOReturn MTUSBDevice::slot36_DeviceRequestTO(void) { return kIOReturnUnsupported; }
IOReturn MTUSBDevice::slot37_DeviceRequestDescTO(void) { return kIOReturnUnsupported; }
IOReturn MTUSBDevice::SuspendDevice(bool) { return kIOReturnUnsupported; }
IOReturn MTUSBDevice::ReEnumerateDevice(UInt32) { return kIOReturnUnsupported; }
void     MTUSBDevice::slot40_DisplayUserNotification(UInt32) {}

/* ======================================================================================
 * MTUSBLegacyHost - matches the IOUSBHostInterface and publishes the MTUSBDevice nub
 * ====================================================================================== */

/* Itanium C++ ABI: a pointer to a virtual member function holds 1 + the vtable offset. */
template <typename T>
static uintptr_t vtableOffset(T mp)
{
    uintptr_t raw[2];
    static_assert(sizeof(T) == sizeof(raw), "unexpected member pointer size");
    memcpy(raw, &mp, sizeof(raw));
    return (raw[0] & 1) ? raw[0] - 1 : (uintptr_t)-1;
}

struct MTSlotCheck { const char *name; uintptr_t got; uintptr_t want; };

/* Offsets read from RT2870USBWirelessDriver 5.0.1 (every call it makes on its USB objects). */
bool MTUSBLegacyHost::vtableLayoutOK(void)
{
    const MTSlotCheck checks[] = {
        { "OSObject::retain",             vtableOffset(&OSObject::retain), 0x20 },
        { "OSObject::release",            vtableOffset(static_cast<void (OSObject::*)() const>(&OSObject::release)), 0x28 },
        { "IOService::open",              vtableOffset(&IOService::open), 0x5d0 },
        { "IOService::close",             vtableOffset(&IOService::close), 0x5d8 },
        { "IOService::isOpen",            vtableOffset(&IOService::isOpen), 0x5e0 },
        { "Device::FindNextInterface",    vtableOffset(&MTUSBDevice::FindNextInterface), 0x898 },
        { "Device::GetFullConfigurationDescriptor", vtableOffset(&MTUSBDevice::GetFullConfigurationDescriptor), 0x8a8 },
        { "Device::SetConfiguration",     vtableOffset(&MTUSBDevice::SetConfiguration), 0x8c0 },
        { "Device::GetVendorID",          vtableOffset(&MTUSBDevice::GetVendorID), 0x8f0 },
        { "Device::GetProductID",         vtableOffset(&MTUSBDevice::GetProductID), 0x8f8 },
        { "Device::GetNumConfigurations", vtableOffset(&MTUSBDevice::GetNumConfigurations), 0x908 },
        { "Device::GetPipeZero",          vtableOffset(&MTUSBDevice::GetPipeZero), 0x928 },
        { "Interface::FindNextPipe",      vtableOffset(&MTUSBInterface::FindNextPipe), 0x880 },
        { "Interface::GetConfigValue",    vtableOffset(&MTUSBInterface::GetConfigValue), 0x8a0 },
        { "Pipe::Reset",                  vtableOffset(&MTUSBPipe::Reset), 0x130 },
        { "Pipe::ControlRequest",         vtableOffset(&MTUSBPipe::ControlRequest), 0x168 },
        { "Pipe::GetEndpointNumber",      vtableOffset(&MTUSBPipe::GetEndpointNumber), 0x190 },
        { "Pipe::GetAddress",             vtableOffset(&MTUSBPipe::GetAddress), 0x198 },
        { "Pipe::GetMaxPacketSize",       vtableOffset(&MTUSBPipe::GetMaxPacketSize), 0x1a0 },
        { "Pipe::GetInterval",            vtableOffset(&MTUSBPipe::GetInterval), 0x1a8 },
        { "Pipe::Read (reqCount)",        vtableOffset(&MTUSBPipe::Read23), 0x1d0 },
        { "Pipe::Write (reqCount)",       vtableOffset(&MTUSBPipe::Write24), 0x1d8 },
        { "Pipe::GetPipeStatus",          vtableOffset(&MTUSBPipe::GetPipeStatus), 0x1e0 },
        { "Pipe::ClearPipeStall",         vtableOffset(&MTUSBPipe::ClearPipeStall), 0x1e8 },
    };
    bool ok = true;
    for (size_t i = 0; i < sizeof(checks) / sizeof(checks[0]); i++) {
        if (checks[i].got != checks[i].want) {
            MTLOG("vtable mismatch: %s at 0x%lx, the driver expects 0x%lx",
                  checks[i].name, (unsigned long)checks[i].got, (unsigned long)checks[i].want);
            ok = false;
        }
    }
    return ok;
}

static void copyProp(IORegistryEntry *from, IORegistryEntry *to, const char *key)
{
    if (!from) return;
    OSObject *o = from->getProperty(key);
    if (o) to->setProperty(key, o);
}

bool MTUSBLegacyHost::start(IOService *provider)
{
    iface_ = NULL;
    nub_ = NULL;
    opened_ = false;
    if (!IOService::start(provider)) return false;

    if (!vtableLayoutOK()) {
        MTLOG("vtable layout differs from IOUSBFamily: not publishing the device (no driver will load)");
        setProperty("MTUSBLegacyStatus", "vtable-mismatch");
        return false;
    }

    iface_ = OSDynamicCast(IOUSBHostInterface, provider);
    if (!iface_) return false;
    iface_->retain();
    if (!iface_->open(this)) {
        MTLOG("cannot open the USB interface (another driver owns it?)");
        iface_->release();
        iface_ = NULL;
        return false;
    }
    opened_ = true;

    nub_ = MTUSBDevice::withHost(this, iface_);
    if (!nub_) {
        iface_->close(this);
        iface_->release();
        iface_ = NULL;
        opened_ = false;
        return false;
    }

    /* the properties the legacy driver personalities match on, plus the usual identity keys */
    IOUSBHostDevice *dev = iface_->getDevice();
    nub_->setProperty("idVendor", (unsigned long long)nub_->GetVendorID(), 16);
    nub_->setProperty("idProduct", (unsigned long long)nub_->GetProductID(), 16);
    nub_->setProperty("bcdDevice", (unsigned long long)nub_->GetDeviceRelease(), 16);
    nub_->setProperty("bNumConfigurations", (unsigned long long)nub_->GetNumConfigurations(), 8);
    copyProp(dev, nub_, "USB Product Name");
    copyProp(dev, nub_, "USB Vendor Name");
    copyProp(dev, nub_, "USB Serial Number");
    copyProp(dev, nub_, "locationID");
    copyProp(dev, nub_, "USB Address");
    copyProp(dev, nub_, "Device Speed");

    if (!nub_->attach(this)) {
        nub_->release();
        nub_ = NULL;
        iface_->close(this);
        iface_->release();
        iface_ = NULL;
        opened_ = false;
        return false;
    }
    setProperty("MTUSBLegacyStatus", "published");
    MTLOG("published MTUSBDevice %04x:%04x", nub_->GetVendorID(), nub_->GetProductID());
    nub_->registerService();
    registerService();
    return true;
}

bool MTUSBLegacyHost::willTerminate(IOService *provider, IOOptionBits options)
{
    /* the dongle is going away: fail the pending transfers now */
    if (nub_) nub_->detachHost();
    return IOService::willTerminate(provider, options);
}

void MTUSBLegacyHost::stop(IOService *provider)
{
    if (nub_) {
        nub_->detachHost();
        nub_->detach(this);
        nub_->release();
        nub_ = NULL;
    }
    if (iface_) {
        if (opened_) iface_->close(this);
        opened_ = false;
        iface_->release();
        iface_ = NULL;
    }
    IOService::stop(provider);
}
