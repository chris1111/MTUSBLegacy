/*
 * DriverClient.mm - MWBDriverClient for the MediaTek/Ralink RT2870USBWirelessDriver 5.0.1
 * running on top of MTUSBLegacy.
 *
 * The vendor kext publishes a legacy IOUserClient (RT2870USBWirelessDriver_UserClient). Every
 * selector is an NDIS / Ralink OID and the only method is IOctl (struct in, struct out):
 *   query: IOConnectCallStructMethod(conn, OID,            buf, len, buf,     &len)
 *   set:   IOConnectCallStructMethod(conn, OID | 0x800000, buf, len, scratch, &64)
 * Read from the vendor Wifi-Utility 2.4.0 (RT2500Access / MiniTask) and the kext's
 * RT2870USBWirelessDriver::IOctl. The join sequence is the utility's -[MiniTask ToConnect:].
 *
 * SPDX-License-Identifier: MIT
 */
#import "DriverClient.h"
#import "DriverClientPrivate.h"
#import "MWBLog.h"
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/IOUSBLib.h>
#import <IOKit/IOCFPlugIn.h>
#import <IOKit/kext/KextManager.h>
#import <CommonCrypto/CommonCryptoError.h>
#import <CommonCrypto/CommonKeyDerivation.h>
#include <string.h>
#include <unistd.h>

NSString * const MWBDriverErrorDomain = @"com.chris1111.MTUSBWiFiBar.driver";

#ifdef kIOMainPortDefault
#  define MWB_MAIN_PORT kIOMainPortDefault
#elif defined(kIOMasterPortDefault)
#  define MWB_MAIN_PORT kIOMasterPortDefault
#else
#  define MWB_MAIN_PORT ((mach_port_t)0)
#endif

#define RT_SERVICE_CLASS   "RT2870USBWirelessDriver"
#define RT_SHIM_CLASS      "MTUSBLegacyHost"
#define RT_DRIVER_ID       "com.Ralink.driver.RT2870USBWirelessDriver"
#define RT_SHIM_ID         "com.chris1111.MTUSBLegacy"

/* OIDs (Wifi-Utility 2.4.0) */
#define OID_SET_FLAG                    0x00800000u
#define OID_GEN_MEDIA_CONNECT_STATUS    0x00010114u   /* 4: 0 = connected */
#define OID_802_11_SSID                 0x0D010102u   /* NDIS_802_11_SSID, 36 */
#define OID_802_11_NETWORK_INFRA        0x0D010108u   /* 4: 1 = infrastructure */
#define OID_802_11_DISASSOCIATE         0x0D010115u   /* 4 */
#define OID_802_11_AUTHENTICATION_MODE  0x0D010118u   /* 4 */
#define OID_802_11_BSSID_LIST_SCAN      0x0D01011Au   /* 4 */
#define OID_802_11_ENCRYPTION_STATUS    0x0D01011Bu   /* 4 */
#define OID_802_11_FRAGMENTATION        0x0D010209u   /* 4 */
#define OID_802_11_RTS_THRESHOLD        0x0D01020Au   /* 4 */
#define OID_802_11_CONFIGURATION        0x0D010211u   /* NDIS_802_11_CONFIGURATION, 32 */
#define OID_802_11_POWER_MODE           0x0D010216u   /* 4: 0 = CAM */
#define OID_802_11_BSSID_LIST           0x0D010217u   /* NDIS_802_11_BSSID_LIST_EX, 4096 */
#define OID_802_11_BSSID_LIST_MORE      0x0D010218u   /* next 4096 bytes of the same list */
#define RT_OID_PREAMBLE                 0x0D710101u   /* 4 */
#define RT_OID_LINK_STATUS              0x0D710102u   /* 20, quality at +4 */
#define RT_OID_TX_POWER_PERCENT         0x0D710118u   /* 4: 100/75/50/25/12 */
#define RT_OID_USE_64BIT                0x0D7101F2u   /* 1: the client is a 64-bit process */
#define RT_OID_ADD_PMK_KEY              0x0D7101F3u   /* NDIS_802_11_KEY, 0x68 (WPA/WPA2-PSK) */

/* NDIS enums */
enum { kAuthOpen = 0, kAuthShared = 1, kAuthWPAPSK = 4, kAuthWPA2PSK = 7 };
enum { kEncWEP = 0, kEncDisabled = 1, kEncTKIP = 4, kEncAES = 6 };

/* NDIS_WLAN_BSSID_EX (4-byte ULONGs, packed as the vendor driver fills it) */
#define BSS_OFF_LENGTH      0
#define BSS_OFF_MAC         4
#define BSS_OFF_SSID_LEN    12
#define BSS_OFF_SSID        16
#define BSS_OFF_PRIVACY     48
#define BSS_OFF_RSSI        52
#define BSS_OFF_DSCONFIG    72
#define BSS_OFF_INFRA_MODE  92
#define BSS_OFF_IE_LENGTH   112
#define BSS_OFF_IES         116
#define BSS_FIXED_IES       12   /* timestamp + beacon interval + capabilities */

/* Ralink utility ConvertRssiToSignalQuality (dBm -> %) */
static int32_t RTPercentFromDbm(int32_t dbm) {
    if (dbm >= -50) return 100;
    if (dbm >= -80) { int32_t p = (int32_t)((dbm + 80) * 2.6 + 24.0); return p > 100 ? 100 : p; }
    if (dbm >= -90) return (int32_t)((dbm + 90) * 2.6);
    return 0;
}

static uint32_t RTChannelFromKHz(uint32_t khz) {
    uint32_t mhz = khz >= 100000 ? khz / 1000 : khz;   /* the field is kHz; accept MHz too */
    if (mhz == 2484) return 14;
    if (mhz >= 2412 && mhz < 2484) return (mhz - 2407) / 5;
    if (mhz >= 4900 && mhz < 5900) return (mhz - 5000) / 5;
    return 0;
}

static uint32_t rd32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }

#pragma mark - MWBNetworkEntry

@interface MWBNetworkEntry ()
@property (nonatomic, copy, readwrite) NSString *ssid;
@property (nonatomic, assign, readwrite) uint32_t channel;
@property (nonatomic, assign, readwrite) int32_t rssiPercent;
@property (nonatomic, assign, readwrite) int32_t rssiDbm;
@property (nonatomic, assign, readwrite) uint8_t authMode;
@property (nonatomic, assign, readwrite) BOOL joinable;
@property (nonatomic, assign, readwrite) BOOL needsPassphrase;
@property (nonatomic, copy, readwrite) NSString *securityLabel;
@property (nonatomic, assign) uint32_t rtAuth;     /* NDIS auth mode for the join */
@property (nonatomic, assign) uint32_t rtEnc;      /* NDIS encryption status for the join */
@end

@implementation MWBNetworkEntry {
    uint8_t _bssid[6];
}

/* Generic initializer kept from the shared header: secured = WPA2-PSK/AES. */
- (instancetype)initWithSsid:(NSString *)ssid bssid:(const uint8_t *)bssid
                     channel:(uint32_t)channel rssiDbm:(int32_t)rssiDbm
                     secured:(BOOL)secured
                    rsnFlags:(uint8_t)rsnFlags {
    (void)rsnFlags;
    self = [super init];
    if (!self) return nil;
    _ssid = [ssid copy];
    if (bssid) memcpy(_bssid, bssid, 6); else memset(_bssid, 0, 6);
    _channel = channel;
    _rssiDbm = rssiDbm;
    _rssiPercent = RTPercentFromDbm(rssiDbm);
    _authMode = secured ? MWBCOMPAT_AUTH_WPA2PSK : MWBCOMPAT_AUTH_OPEN;
    _needsPassphrase = secured;
    _joinable = YES;
    _securityLabel = secured ? @"WPA2-PSK" : @"Open";
    _rtAuth = secured ? kAuthWPA2PSK : kAuthOpen;
    _rtEnc = secured ? kEncAES : kEncDisabled;
    return self;
}

- (instancetype)initWithSsid:(NSString *)ssid authMode:(uint8_t)authMode
              needsPassphrase:(BOOL)needsPassphrase {
    self = [super init];
    if (!self) return nil;
    _ssid = [ssid copy];
    memset(_bssid, 0, 6);
    _authMode = authMode;
    _needsPassphrase = needsPassphrase;
    _joinable = YES;
    _securityLabel = needsPassphrase ? @"WPA2-PSK" : @"Open";
    _rtAuth = needsPassphrase ? kAuthWPA2PSK : kAuthOpen;
    _rtEnc = needsPassphrase ? kEncAES : kEncDisabled;
    return self;
}

- (void)getBSSID:(uint8_t *)out6 { memcpy(out6, _bssid, 6); }
@end

#pragma mark - IE parsing

typedef struct {
    BOOL rsn, wpa;            /* RSN (WPA2) / WPA1 element present */
    BOOL rsnPSK, wpaPSK;      /* PSK AKM offered */
    BOOL rsnSAEOnly;          /* only SAE (WPA3) offered */
    BOOL rsnCCMP, wpaCCMP;    /* CCMP pairwise offered */
    BOOL rsnTKIP, wpaTKIP;
    BOOL mfpRequired;
} RTSecurity;

/* RSN / WPA body: version(2) group(4) pcount(2) pairwise[4n] acount(2) akm[4n] caps(2) */
static void RTParseSuites(const uint8_t *p, size_t len, const uint8_t oui[3], BOOL isRSN, RTSecurity *s) {
    if (len < 2) return;
    size_t o = 2;                      /* version */
    if (o + 4 > len) { /* defaults: CCMP / PSK not assumed */ return; }
    o += 4;                            /* group cipher */
    if (o + 2 > len) return;
    uint16_t pc = (uint16_t)(p[o] | p[o + 1] << 8); o += 2;
    for (uint16_t i = 0; i < pc && o + 4 <= len; i++, o += 4) {
        if (memcmp(p + o, oui, 3)) continue;
        if (p[o + 3] == 4) { if (isRSN) s->rsnCCMP = YES; else s->wpaCCMP = YES; }
        if (p[o + 3] == 2) { if (isRSN) s->rsnTKIP = YES; else s->wpaTKIP = YES; }
    }
    if (o + 2 > len) return;
    uint16_t ac = (uint16_t)(p[o] | p[o + 1] << 8); o += 2;
    BOOL psk = NO, sae = NO, other = NO;
    for (uint16_t i = 0; i < ac && o + 4 <= len; i++, o += 4) {
        if (memcmp(p + o, oui, 3)) { other = YES; continue; }
        uint8_t t = p[o + 3];
        if (t == 2 || t == 6) psk = YES;          /* PSK, PSK-SHA256 */
        else if (t == 8) sae = YES;
        else other = YES;
    }
    if (isRSN) {
        s->rsnPSK = psk;
        s->rsnSAEOnly = sae && !psk;
        if (o + 2 <= len) {
            uint16_t caps = (uint16_t)(p[o] | p[o + 1] << 8);
            if (caps & 0x0040) s->mfpRequired = YES;
        }
    } else {
        s->wpaPSK = psk;
    }
    (void)other;
}

static RTSecurity RTParseIEs(const uint8_t *ies, size_t len) {
    RTSecurity s; memset(&s, 0, sizeof(s));
    static const uint8_t ouiRSN[3] = {0x00, 0x0F, 0xAC}, ouiWPA[3] = {0x00, 0x50, 0xF2};
    size_t o = 0;
    while (o + 2 <= len) {
        uint8_t id = ies[o], l = ies[o + 1];
        if (o + 2 + l > len) break;
        const uint8_t *b = ies + o + 2;
        if (id == 0x30) { s.rsn = YES; RTParseSuites(b, l, ouiRSN, YES, &s); }
        else if (id == 0xDD && l >= 4 && !memcmp(b, ouiWPA, 3) && b[3] == 1) {
            s.wpa = YES; RTParseSuites(b + 4, l - 4, ouiWPA, NO, &s);
        }
        o += 2 + l;
    }
    return s;
}

#pragma mark - MWBDriverStatus

@implementation MWBDriverStatus
@end

#pragma mark - registry helpers

static io_service_t RTCopyService(const char *cls) {
    CFMutableDictionaryRef m = IOServiceMatching(cls);
    return m ? IOServiceGetMatchingService(MWB_MAIN_PORT, m) : IO_OBJECT_NULL;   /* consumes m */
}

static BOOL RTServiceExists(const char *cls) {
    io_service_t s = RTCopyService(cls);
    if (!s) return NO;
    IOObjectRelease(s);
    return YES;
}

static NSString *RTKextVersion(NSString *bundleID) {
    CFDictionaryRef all = KextManagerCopyLoadedKextInfo((__bridge CFArrayRef)@[bundleID],
                                                        (__bridge CFArrayRef)@[@"CFBundleVersion"]);
    if (!all) return nil;
    NSDictionary *d = CFBridgingRelease(all);
    id v = d[bundleID][@"CFBundleVersion"];
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

#pragma mark - MWBDriverClient

@implementation MWBDriverClient {
    io_connect_t _conn;
    NSTimeInterval _openedAt;
    NSTimeInterval _scanStartedAt;
    MWBDriverError _lastError;
    NSString *_lastErrorDetail;
    NSString *_adapterMAC;
    BOOL _lastPollFailed;
    BOOL _dumpedFirstBss;
    NSDictionary<NSString *, MWBNetworkEntry *> *_lastSurvey;   /* security of the last scan, per SSID */
    NSString *_versionCache;
}

@synthesize lastError = _lastError, lastErrorDetail = _lastErrorDetail,
            adapterMAC = _adapterMAC, openedAt = _openedAt, lastPollFailed = _lastPollFailed;

- (instancetype)init {
    self = [super init];
    if (self) { _lastErrorDetail = @""; }
    return self;
}

- (void)dealloc { [self closeConnection]; }

- (BOOL)isConnected { return _conn != IO_OBJECT_NULL; }

- (void)setError:(MWBDriverError)e detail:(NSString *)d {
    _lastError = e;
    _lastErrorDetail = [d copy];
}

#pragma mark OID plumbing

- (kern_return_t)queryOid:(uint32_t)oid buffer:(void *)buf length:(size_t)len returned:(size_t *)ret {
    if (!_conn) return kIOReturnNotOpen;
    size_t out = len;
    kern_return_t kr = IOConnectCallStructMethod(_conn, oid, buf, len, buf, &out);
    if (ret) *ret = (kr == KERN_SUCCESS) ? out : 0;
    return kr;
}

- (kern_return_t)setOid:(uint32_t)oid buffer:(const void *)buf length:(size_t)len {
    if (!_conn) return kIOReturnNotOpen;
    /* Some set OIDs report an output size larger than the utility's 64-byte scratch (the key
     * OID returned MIG_ARRAY_TOO_LARGE, 0xfffffecd): give the reply the whole inband maximum. */
    static uint8_t scratch[4096];
    size_t out = sizeof(scratch);
    return IOConnectCallStructMethod(_conn, oid | OID_SET_FLAG, buf, len, scratch, &out);
}

- (kern_return_t)setOid:(uint32_t)oid value:(uint32_t)v {
    return [self setOid:oid buffer:&v length:sizeof(v)];
}

#pragma mark connection

- (BOOL)openConnection:(NSString * _Nullable * _Nullable)errorDetail {
    if (_conn) return YES;
    io_service_t svc = RTCopyService(RT_SERVICE_CLASS);
    if (!svc) {
        NSString *d = @"No RT2870USBWirelessDriver service found. Load MTUSBLegacy and the RT2870 driver, or plug the dongle in.";
        [self setError:MWBDriverErrorServiceMissing detail:d];
        if (errorDetail) *errorDetail = d;
        return NO;
    }
    io_connect_t c = IO_OBJECT_NULL;
    kern_return_t kr = IOServiceOpen(svc, mach_task_self(), 0, &c);
    CFTypeRef mac = IORegistryEntryCreateCFProperty(svc, CFSTR("IOMACAddress"), kCFAllocatorDefault, 0);
    IOObjectRelease(svc);
    if (kr != KERN_SUCCESS) {
        if (mac) CFRelease(mac);
        NSString *d = [NSString stringWithFormat:@"IOServiceOpen failed: 0x%x", kr];
        [self setError:(kr == kIOReturnNotPrivileged ? MWBDriverErrorNotPrivileged : MWBDriverErrorOpenFailed)
                detail:d];
        if (errorDetail) *errorDetail = d;
        return NO;
    }
    _conn = c;
    _openedAt = [NSDate timeIntervalSinceReferenceDate];
    _adapterMAC = nil;
    if (mac && CFGetTypeID(mac) == CFDataGetTypeID() && CFDataGetLength((CFDataRef)mac) == 6) {
        const uint8_t *m = CFDataGetBytePtr((CFDataRef)mac);
        _adapterMAC = [NSString stringWithFormat:@"%02x:%02x:%02x:%02x:%02x:%02x",
                       m[0], m[1], m[2], m[3], m[4], m[5]];
    }
    if (mac) CFRelease(mac);
    /* the utility announces itself as a 64-bit client before anything else */
    uint8_t use64 = 1;
    [self setOid:RT_OID_USE_64BIT buffer:&use64 length:1];
    [self setError:MWBDriverErrorNone detail:@""];
    return YES;
}

- (void)closeConnection {
    if (_conn) { IOServiceClose(_conn); _conn = IO_OBJECT_NULL; }
    _openedAt = 0;
    _versionCache = nil;
}

#pragma mark status

- (nullable MWBDriverStatus *)pollStatus {
    MWBDriverStatus *s = [[MWBDriverStatus alloc] init];
    s.lastError = @"";
    if (!_conn) {
        s.driverReachable = NO;
        s.lastError = _lastErrorDetail.length ? _lastErrorDetail : @"driver unreachable";
        _lastPollFailed = YES;
        return s;
    }
    uint32_t media = 1;
    kern_return_t kr = [self queryOid:OID_GEN_MEDIA_CONNECT_STATUS buffer:&media length:4 returned:NULL];
    if (kr != KERN_SUCCESS) {
        _lastPollFailed = YES;
        s.driverReachable = NO;
        s.lastError = [NSString stringWithFormat:@"status call failed: 0x%x", kr];
        [self setError:MWBDriverErrorCallFailed detail:s.lastError];
        return s;
    }
    _lastPollFailed = NO;
    s.driverReachable = YES;
    s.linked = (media == 0);
    if (!_versionCache) _versionCache = [self copyDriverVersion:NULL];
    s.driverVersion = _versionCache;
    if (s.linked) {
        uint8_t ssid[36];
        memset(ssid, 0, sizeof(ssid));
        if ([self queryOid:OID_802_11_SSID buffer:ssid length:sizeof(ssid) returned:NULL] == KERN_SUCCESS) {
            uint32_t n = rd32(ssid);
            if (n > 0 && n <= 32) {
                s.ssid = [[NSString alloc] initWithBytes:ssid + 4 length:n encoding:NSUTF8StringEncoding]
                      ?: [[NSString alloc] initWithBytes:ssid + 4 length:n encoding:NSISOLatin1StringEncoding];
            }
        }
        uint8_t cfg[32];
        memset(cfg, 0, sizeof(cfg));
        if ([self queryOid:OID_802_11_CONFIGURATION buffer:cfg length:sizeof(cfg) returned:NULL] == KERN_SUCCESS)
            s.channel = RTChannelFromKHz(rd32(cfg + 12));
        uint8_t link[20];
        memset(link, 0, sizeof(link));
        if ([self queryOid:RT_OID_LINK_STATUS buffer:link length:sizeof(link) returned:NULL] == KERN_SUCCESS) {
            double q = rd32(link + 4) * 1.2 + 10.0;          /* the utility's scaling */
            s.rssiPercent = q > 100.0 ? 100 : (int32_t)q;
        }
    }
    return s;
}

#pragma mark scan

- (BOOL)triggerScan:(NSString * _Nullable * _Nullable)errorDetail {
    if (!_conn && ![self openConnection:errorDetail]) return NO;
    kern_return_t kr = [self setOid:OID_802_11_BSSID_LIST_SCAN value:0];
    if (kr != KERN_SUCCESS) {
        NSString *d = [NSString stringWithFormat:@"scan start failed: 0x%x", kr];
        [self setError:MWBDriverErrorCallFailed detail:d];
        if (errorDetail) *errorDetail = d;
        return NO;
    }
    _scanStartedAt = [NSDate timeIntervalSinceReferenceDate];
    return YES;
}

/* The vendor utility waits 5 s after the scan request before reading the list. */
- (BOOL)scanBusy:(NSString * _Nullable * _Nullable)errorDetail {
    return _scanStartedAt > 0 && [NSDate timeIntervalSinceReferenceDate] - _scanStartedAt < 5.0;
}

- (nullable NSArray<MWBNetworkEntry *> *)surveyRecords:(NSString * _Nullable * _Nullable)errorDetail {
    if (!_conn) return @[];
    enum { kPage = 4096 };
    uint8_t *page = (uint8_t *)calloc(1, kPage);
    if (!page) return @[];
    /* Utility QueryBssidList: the first query returns NumberOfItems + entries, every
     * OID_802_11_BSSID_LIST_MORE query the next batch in the same format. The entries of all
     * batches are concatenated (each carries its own Length). */
    NSMutableData *all = [NSMutableData data];
    uint32_t items = 0;
    for (int batch = 0; batch < 12; batch++) {
        memset(page, 0, kPage);
        size_t got = 0;
        kern_return_t kr = [self queryOid:(batch == 0 ? OID_802_11_BSSID_LIST : OID_802_11_BSSID_LIST_MORE)
                                   buffer:page length:kPage returned:&got];
        /* the utility retries the first read up to 12 times, 5 ms apart, until the list is filled */
        for (int retry = 0; batch == 0 && kr == KERN_SUCCESS && rd32(page) == 0 && retry < 11; retry++) {
            usleep(5000);
            memset(page, 0, kPage);
            kr = [self queryOid:OID_802_11_BSSID_LIST buffer:page length:kPage returned:&got];
        }
        if (kr != KERN_SUCCESS) {
            if (batch == 0) {
                if (errorDetail) *errorDetail = [NSString stringWithFormat:@"scan results failed: 0x%x", kr];
                free(page);
                return @[];
            }
            break;
        }
        uint32_t n = rd32(page);
        size_t o = 4;
        uint32_t taken = 0;
        while (taken < n && o + BSS_OFF_IES <= kPage) {
            uint32_t len = rd32(page + o);
            if (len < BSS_OFF_IES || o + len > kPage) break;
            [all appendBytes:page + o length:len];
            o += len;
            taken++;
        }
        if (taken != n) MWBLog(@"survey: batch %d announced %u entries, %u valid", batch, n, taken);
        items += taken;
        if (batch > 0 && (got == 0 || n == 0)) break;
    }
    free(page);

    const uint8_t *p = (const uint8_t *)all.bytes;
    size_t total = all.length, o = 0;
    NSMutableDictionary<NSString *, MWBNetworkEntry *> *best = [NSMutableDictionary dictionary];
    BOOL listAll = self.logNextSurvey || !_dumpedFirstBss;
    self.logNextSurvey = NO;
    NSMutableString *listing = listAll ? [NSMutableString string] : nil;
    for (uint32_t i = 0; i < items && i < 256 && o + BSS_OFF_IES <= total; i++) {
        uint32_t len = rd32(p + o + BSS_OFF_LENGTH);
        if (len < BSS_OFF_IES || o + len > total) {
            MWBLog(@"survey: entry %u has a bad length %u - stopping", i, len);
            break;
        }
        const uint8_t *e = p + o;
        if (!_dumpedFirstBss) {
            _dumpedFirstBss = YES;
            NSMutableString *hex = [NSMutableString string];
            for (uint32_t k = 0; k < len && k < 160; k++) [hex appendFormat:@"%02x", e[k]];
            MWBLog(@"survey: %u entries, first entry (%u bytes): %@", items, len, hex);
        }
        uint32_t slen = rd32(e + BSS_OFF_SSID_LEN);
        uint32_t ieLen = rd32(e + BSS_OFF_IE_LENGTH);
        o += len;
        if (listing) {
            const uint8_t *mac = e + BSS_OFF_MAC;
            uint32_t sl = slen > 32 ? 0 : slen;
            NSString *raw = [[NSString alloc] initWithBytes:e + BSS_OFF_SSID length:sl encoding:NSUTF8StringEncoding]
                         ?: [[NSString alloc] initWithBytes:e + BSS_OFF_SSID length:sl encoding:NSISOLatin1StringEncoding];
            RTSecurity ls; memset(&ls, 0, sizeof(ls));
            if (ieLen > BSS_FIXED_IES && BSS_OFF_IES + ieLen <= len)
                ls = RTParseIEs(e + BSS_OFF_IES + BSS_FIXED_IES, ieLen - BSS_FIXED_IES);
            [listing appendFormat:@"\n    #%-2u \"%@\" %02x:%02x:%02x:%02x:%02x:%02x ch %-3u %4d dBm infra %u priv %u rsn %d psk %d sae-only %d wpa %d pmf-req %d%@",
                i, sl ? (raw ?: @"<undecodable>") : @"<hidden>",
                mac[0], mac[1], mac[2], mac[3], mac[4], mac[5],
                RTChannelFromKHz(rd32(e + BSS_OFF_DSCONFIG)), (int32_t)rd32(e + BSS_OFF_RSSI),
                rd32(e + BSS_OFF_INFRA_MODE), rd32(e + BSS_OFF_PRIVACY),
                ls.rsn, ls.rsnPSK, ls.rsnSAEOnly, ls.wpa, ls.mfpRequired,
                (sl == 0 ? @"  -> skipped (hidden)" : (rd32(e + BSS_OFF_INFRA_MODE) != 1 ? @"  -> skipped (ad-hoc)" : @""))];
        }
        if (slen == 0 || slen > 32) continue;                /* hidden or invalid */
        if (rd32(e + BSS_OFF_INFRA_MODE) != 1) continue;      /* ad-hoc */
        NSString *name = [[NSString alloc] initWithBytes:e + BSS_OFF_SSID length:slen encoding:NSUTF8StringEncoding]
                      ?: [[NSString alloc] initWithBytes:e + BSS_OFF_SSID length:slen encoding:NSISOLatin1StringEncoding];
        if (!name.length) continue;
        int32_t rssi = (int32_t)rd32(e + BSS_OFF_RSSI);
        if (rssi > 0 && rssi <= 100) rssi = rssi / 2 - 100;    /* a percentage, not dBm */
        BOOL privacy = rd32(e + BSS_OFF_PRIVACY) != 0;
        RTSecurity sec; memset(&sec, 0, sizeof(sec));
        if (ieLen > BSS_FIXED_IES && BSS_OFF_IES + ieLen <= len)
            sec = RTParseIEs(e + BSS_OFF_IES + BSS_FIXED_IES, ieLen - BSS_FIXED_IES);

        MWBNetworkEntry *n = [[MWBNetworkEntry alloc] initWithSsid:name bssid:e + BSS_OFF_MAC
                                                           channel:RTChannelFromKHz(rd32(e + BSS_OFF_DSCONFIG))
                                                           rssiDbm:rssi secured:privacy rsnFlags:0];
        if (!privacy) {
            n.rtAuth = kAuthOpen; n.rtEnc = kEncDisabled;
        } else if (sec.rsn && sec.rsnPSK) {
            n.rtAuth = kAuthWPA2PSK;
            n.rtEnc = sec.rsnCCMP ? kEncAES : kEncTKIP;
            n.securityLabel = sec.mfpRequired ? @"WPA2/WPA3-PSK (PMF required, unsupported)"
                                              : (sec.rsnCCMP ? @"WPA2-PSK" : @"WPA2-PSK (TKIP)");
            n.joinable = !sec.mfpRequired;
        } else if (sec.wpa && sec.wpaPSK) {
            n.rtAuth = kAuthWPAPSK;
            n.rtEnc = sec.wpaCCMP ? kEncAES : kEncTKIP;
            n.authMode = MWBCOMPAT_AUTH_WPA2PSK;
            n.securityLabel = @"WPA-PSK";
        } else if (sec.rsnSAEOnly) {
            n.securityLabel = @"WPA3-SAE (unsupported)"; n.joinable = NO; n.needsPassphrase = NO;
        } else if (sec.rsn || sec.wpa) {
            n.securityLabel = @"WPA Enterprise (unsupported)"; n.joinable = NO; n.needsPassphrase = NO;
        } else {
            n.securityLabel = @"WEP (unsupported)"; n.joinable = NO; n.needsPassphrase = NO;
        }
        MWBNetworkEntry *old = best[name];
        if (!old || n.rssiDbm > old.rssiDbm) best[name] = n;
    }
    if (listing) MWBLog(@"survey listing (%u raw entries, %lu networks):%@", items, (unsigned long)best.count, listing);
    _lastSurvey = [best copy];
    return [best.allValues sortedArrayUsingComparator:^NSComparisonResult(MWBNetworkEntry *a, MWBNetworkEntry *b) {
        return a.rssiDbm > b.rssiDbm ? NSOrderedAscending : (a.rssiDbm < b.rssiDbm ? NSOrderedDescending : NSOrderedSame);
    }];
}

#pragma mark join / leave

- (BOOL)joinNetwork:(MWBNetworkEntry *)entry passphrase:(nullable NSString *)passphrase
              error:(NSString * _Nullable * _Nullable)errorDetail {
    if (!_conn && ![self openConnection:errorDetail]) return NO;
    NSData *ssidData = [entry.ssid dataUsingEncoding:NSUTF8StringEncoding];
    if (ssidData.length == 0 || ssidData.length > 32) {
        if (errorDetail) *errorDetail = @"invalid SSID";
        return NO;
    }
    uint32_t auth = entry.rtAuth, enc = entry.rtEnc;
    /* a saved-network entry carries no survey data: take the security the last scan saw */
    MWBNetworkEntry *seen = _lastSurvey[entry.ssid];
    uint8_t b[6];
    [entry getBSSID:b];
    static const uint8_t zero[6] = {0};
    if (seen && !memcmp(b, zero, 6) && entry.needsPassphrase == seen.needsPassphrase) {
        auth = seen.rtAuth;
        enc = seen.rtEnc;
    }
    BOOL psk = (auth == kAuthWPAPSK || auth == kAuthWPA2PSK);
    uint8_t key[0x68];
    memset(key, 0, sizeof(key));
    if (psk) {
        NSData *pw = [passphrase dataUsingEncoding:NSUTF8StringEncoding];
        uint8_t pmk[32];
        if (pw.length == 64) {                                /* 64 hex digits = the PSK itself */
            const uint8_t *h = (const uint8_t *)pw.bytes;
            for (int i = 0; i < 64 && pw; i++) {
                uint8_t c = h[i], v;
                if (c >= '0' && c <= '9') v = (uint8_t)(c - '0');
                else if (c >= 'a' && c <= 'f') v = (uint8_t)(c - 'a' + 10);
                else if (c >= 'A' && c <= 'F') v = (uint8_t)(c - 'A' + 10);
                else { pw = nil; break; }
                if (i & 1) pmk[i / 2] |= v; else pmk[i / 2] = (uint8_t)(v << 4);
            }
        } else if (pw.length >= 8 && pw.length <= 63) {
            if (CCKeyDerivationPBKDF(kCCPBKDF2, (const char *)pw.bytes, pw.length,
                                     (const uint8_t *)ssidData.bytes, ssidData.length,
                                     kCCPRFHmacAlgSHA1, 4096, pmk, sizeof(pmk)) != kCCSuccess) pw = nil;
        } else {
            pw = nil;
        }
        if (!pw) {
            NSString *d = @"The passphrase must be 8 to 63 characters (or 64 hex digits).";
            [self setError:MWBDriverErrorCallFailed detail:d];
            if (errorDetail) *errorDetail = d;
            return NO;
        }
        /* NDIS_802_11_KEY as the utility builds it: Length, KeyIndex (bit 31 = transmit key),
         * KeyLength, BSSID (zero), KeyRSC, KeyMaterial at 0x20 */
        uint32_t v = sizeof(key);       memcpy(key + 0, &v, 4);
        v = 0x80000000u;                memcpy(key + 4, &v, 4);
        v = 32;                         memcpy(key + 8, &v, 4);
        memcpy(key + 0x20, pmk, 32);
        memset(pmk, 0, sizeof(pmk));
    }

    /* -[MiniTask ToConnect:] order */
    uint8_t ssid[36];
    memset(ssid, 0, sizeof(ssid));
    uint32_t sl = (uint32_t)ssidData.length;
    memcpy(ssid, &sl, 4);
    memcpy(ssid + 4, ssidData.bytes, sl);
    struct { uint32_t oid; uint32_t val; const char *name; } steps[] = {
        { OID_802_11_DISASSOCIATE,        0,     "disassociate" },
        { OID_802_11_NETWORK_INFRA,       1,     "infrastructure" },
        { RT_OID_PREAMBLE,                0,     "preamble" },
        { OID_802_11_RTS_THRESHOLD,       2347,  "RTS threshold" },
        { OID_802_11_FRAGMENTATION,       2346,  "fragmentation" },
        { OID_802_11_AUTHENTICATION_MODE, auth,  "auth mode" },
        { OID_802_11_ENCRYPTION_STATUS,   enc,   "encryption" },
        { RT_OID_TX_POWER_PERCENT,        100,   "tx power" },
    };
    NSString *fail = nil;
    for (size_t i = 0; i < sizeof(steps) / sizeof(steps[0]) && !fail; i++) {
        kern_return_t kr = [self setOid:steps[i].oid value:steps[i].val];
        if (kr != KERN_SUCCESS && steps[i].oid != OID_802_11_DISASSOCIATE)
            fail = [NSString stringWithFormat:@"join: %s failed: 0x%x", steps[i].name, kr];
    }
    if (!fail && psk) {
        kern_return_t kr = [self setOid:RT_OID_ADD_PMK_KEY buffer:key length:sizeof(key)];
        if (kr != KERN_SUCCESS) fail = [NSString stringWithFormat:@"join: key failed: 0x%x", kr];
    }
    memset(key, 0, sizeof(key));
    if (!fail) {
        kern_return_t kr = [self setOid:OID_802_11_POWER_MODE value:0];
        if (kr != KERN_SUCCESS) MWBLog(@"join: power mode -> 0x%x (ignored)", kr);
        kr = [self setOid:OID_802_11_SSID buffer:ssid length:sizeof(ssid)];
        if (kr != KERN_SUCCESS) fail = [NSString stringWithFormat:@"join: SSID failed: 0x%x", kr];
    }
    if (fail) {
        [self setError:MWBDriverErrorCallFailed detail:fail];
        if (errorDetail) *errorDetail = fail;
        return NO;
    }
    MWBLog(@"join submitted: %@ auth %u enc %u", entry.ssid, auth, enc);
    return YES;
}

- (BOOL)leaveNetwork:(NSString * _Nullable * _Nullable)errorDetail {
    if (!_conn && ![self openConnection:errorDetail]) return NO;
    kern_return_t kr = [self setOid:OID_802_11_DISASSOCIATE value:0];
    if (kr != KERN_SUCCESS) {
        NSString *d = [NSString stringWithFormat:@"leave failed: 0x%x", kr];
        [self setError:MWBDriverErrorCallFailed detail:d];
        if (errorDetail) *errorDetail = d;
        return NO;
    }
    return YES;
}

#pragma mark info

- (nullable NSString *)copyDriverVersion:(NSString * _Nullable * _Nullable)errorDetail {
    NSString *drv = RTKextVersion(@RT_DRIVER_ID), *shim = RTKextVersion(@RT_SHIM_ID);
    if (!drv && !shim) return nil;
    return [NSString stringWithFormat:@"RT2870 %@ / MTUSBLegacy %@", drv ?: @"?", shim ?: @"?"];
}

- (uint32_t)lastDeauthReason { return 0; }

- (NSString *)diagnosticSummary {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    [parts addObject:[NSString stringWithFormat:@"driver=%@", [self copyDriverVersion:NULL] ?: @"?"]];
    [parts addObject:[NSString stringWithFormat:@"shim=%@", RTServiceExists(RT_SHIM_CLASS) ? @"matched" : @"absent"]];
    [parts addObject:[NSString stringWithFormat:@"service=%@", RTServiceExists(RT_SERVICE_CLASS) ? @"present" : @"absent"]];
    if (_conn) {
        uint32_t media = 0xffffffff;
        kern_return_t kr = [self queryOid:OID_GEN_MEDIA_CONNECT_STATUS buffer:&media length:4 returned:NULL];
        [parts addObject:[NSString stringWithFormat:@"media=%u(kr 0x%x)", media, kr]];
    }
    if (_adapterMAC) [parts addObject:[NSString stringWithFormat:@"mac=%@", _adapterMAC]];
    return [parts componentsJoinedByString:@" "];
}

/* The vendor driver has no join-state OID: the app falls back to its time window. */
- (BOOL)queryJoinState:(uint32_t *)state beaconAgeMs:(uint32_t *)beaconAge { return NO; }

- (BOOL)boundInstanceIsBest { return YES; }

+ (NSString *)bringupState {
    if (RTServiceExists(RT_SERVICE_CLASS)) return @"ready";
    if (RTServiceExists(RT_SHIM_CLASS)) return @"working";
    return @"none";
}

/* Software replug: re-enumerate the USB device under the shim. */
+ (BOOL)reenumerateDongle:(NSString * _Nullable * _Nullable)errorDetail {
    io_service_t shim = RTCopyService(RT_SHIM_CLASS);
    if (!shim) { if (errorDetail) *errorDetail = @"dongle not found"; return NO; }
    io_registry_entry_t cur = shim, dev = IO_OBJECT_NULL;
    IOObjectRetain(cur);
    for (int depth = 0; depth < 4 && cur; depth++) {
        if (IOObjectConformsTo(cur, "IOUSBHostDevice")) { dev = cur; break; }
        io_registry_entry_t parent = IO_OBJECT_NULL;
        kern_return_t kr = IORegistryEntryGetParentEntry(cur, kIOServicePlane, &parent);
        IOObjectRelease(cur);
        cur = (kr == KERN_SUCCESS) ? parent : IO_OBJECT_NULL;
    }
    IOObjectRelease(shim);
    if (!dev) { if (cur) IOObjectRelease(cur); if (errorDetail) *errorDetail = @"USB device not found"; return NO; }
    NSString *why = @"?";
    BOOL done = NO;
    IOCFPlugInInterface **plug = NULL;
    SInt32 score = 0;
    IOReturn kr = IOCreatePlugInInterfaceForService(dev, kIOUSBDeviceUserClientTypeID,
                                                    kIOCFPlugInInterfaceID, &plug, &score);
    if (kr != kIOReturnSuccess || !plug) {
        why = [NSString stringWithFormat:@"USB device plug-in failed: 0x%x", kr];
    } else {
        IOUSBDeviceInterface942 **di = NULL;
        (*plug)->QueryInterface(plug, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID942), (LPVOID *)&di);
        IODestroyPlugInInterface(plug);
        if (!di) {
            why = @"USB device interface unavailable";
        } else {
            kr = (*di)->USBDeviceOpenSeize(di);
            if (kr != kIOReturnSuccess) {
                why = [NSString stringWithFormat:@"USB device open failed: 0x%x", kr];
            } else {
                kr = (*di)->USBDeviceReEnumerate(di, 0);
                why = [NSString stringWithFormat:@"USBDeviceReEnumerate -> 0x%x", kr];
                done = (kr == kIOReturnSuccess);
                (*di)->USBDeviceClose(di);
            }
            (*di)->Release(di);
        }
    }
    IOObjectRelease(dev);
    if (errorDetail) *errorDetail = why;
    if (!done) return NO;
    for (int i = 0; i < 25 && [self mtkUsbDonglePresent]; i++) [NSThread sleepForTimeInterval:0.2];
    for (int i = 0; i < 50 && ![self mtkUsbDonglePresent]; i++) [NSThread sleepForTimeInterval:0.2];
    [NSThread sleepForTimeInterval:1.0];
    return [self mtkUsbDonglePresent];
}

/* The shim matches only the dongles the RT2870 driver supports and goes away on unplug. */
+ (BOOL)mtkUsbDonglePresent {
    return RTServiceExists(RT_SHIM_CLASS) || RTServiceExists(RT_SERVICE_CLASS);
}

@end
