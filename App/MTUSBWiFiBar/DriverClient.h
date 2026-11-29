/*
 * DriverClient.h - MTUSBWiFiBar user-mode client for the macOS-MTK-WIFI kext.
 *
 * Talks to the kext's IOUserClient (class MTKUserClient, selectors in
 * Driver/MTKCommon.h): scan, scan results, join, leave, status. Everything
 * is legal for the logged-in user - no root, no helper.
 *
 * SPDX-License-Identifier: MIT
 */
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/* Auth classes shared with ProfileStore (kept from the utility enum). */
#define MWBCOMPAT_AUTH_OPEN     0u
#define MWBCOMPAT_AUTH_WPA2PSK  6u
#define MWBCOMPAT_MAX_SSID      32u

/* One scan result. */
@interface MWBNetworkEntry : NSObject
@property (nonatomic, copy, readonly) NSString *ssid;
@property (nonatomic, assign, readonly) uint32_t channel;
@property (nonatomic, assign, readonly) int32_t rssiPercent;   /* 0..100 */
@property (nonatomic, assign, readonly) int32_t rssiDbm;
@property (nonatomic, assign, readonly) uint8_t authMode;
@property (nonatomic, assign, readonly) BOOL joinable;
@property (nonatomic, assign, readonly) BOOL needsPassphrase;
@property (nonatomic, copy, readonly) NSString *securityLabel;
- (instancetype)initWithSsid:(NSString *)ssid
                       bssid:(const uint8_t *)bssid
                     channel:(uint32_t)channel
                     rssiDbm:(int32_t)rssiDbm
                     secured:(BOOL)secured
                    rsnFlags:(uint8_t)rsnFlags;
/* synthetic join target (saved network, no survey record) */
- (instancetype)initWithSsid:(NSString *)ssid
                    authMode:(uint8_t)authMode
              needsPassphrase:(BOOL)needsPassphrase;
- (void)getBSSID:(uint8_t *)out6;
@end

/* Live driver snapshot. */
@interface MWBDriverStatus : NSObject
@property (nonatomic, assign, readonly) BOOL driverReachable;
@property (nonatomic, assign, readonly) BOOL linked;
@property (nonatomic, copy, readonly, nullable) NSString *ssid;
@property (nonatomic, assign, readonly) uint32_t channel;
@property (nonatomic, assign, readonly) int32_t rssiPercent;
@property (nonatomic, copy, readonly, nullable) NSString *driverVersion;
@property (nonatomic, copy, readonly) NSString *lastError;
@end

typedef NS_ENUM(NSInteger, MWBDriverError) {
    MWBDriverErrorNone = 0,
    MWBDriverErrorServiceMissing,
    MWBDriverErrorOpenFailed,
    MWBDriverErrorCallFailed,
    MWBDriverErrorNotPrivileged,
};

extern NSString * const MWBDriverErrorDomain;

@interface MWBDriverClient : NSObject
@property (nonatomic, readonly, getter=isConnected) BOOL connected;
@property (nonatomic, readonly) MWBDriverError lastError;
@property (nonatomic, readonly, copy) NSString *lastErrorDetail;
@property (nonatomic, readonly, copy, nullable) NSString *adapterMAC;
@property (nonatomic, readonly) NSTimeInterval openedAt;
@property (nonatomic, readonly) BOOL lastPollFailed;
/* YES: the next survey writes every raw entry (SSID, BSSID, channel, RSSI, security) to the log. */
@property (atomic, assign) BOOL logNextSurvey;

- (BOOL)openConnection:(NSString * _Nullable * _Nullable)errorDetail;
- (void)closeConnection;
- (nullable MWBDriverStatus *)pollStatus;

- (BOOL)triggerScan:(NSString * _Nullable * _Nullable)errorDetail;
- (BOOL)scanBusy:(NSString * _Nullable * _Nullable)errorDetail;
- (nullable NSArray<MWBNetworkEntry *> *)surveyRecords:(NSString * _Nullable * _Nullable)errorDetail;

/* Open networks work today. Secured (WPA2-PSK) networks return NO with a
 * clear message until the driver implements the WPA2 stages. */
- (BOOL)joinNetwork:(MWBNetworkEntry *)entry
         passphrase:(nullable NSString *)passphrase
              error:(NSString * _Nullable * _Nullable)errorDetail;

- (nullable NSString *)copyDriverVersion:(NSString * _Nullable * _Nullable)errorDetail;
- (uint32_t)lastDeauthReason;
- (NSString *)diagnosticSummary;
- (BOOL)queryJoinState:(uint32_t * _Nullable)state
           beaconAgeMs:(uint32_t * _Nullable)beaconAge;

/* NO when another driver instance with a better bring-up state exists than the bound one. */
- (BOOL)boundInstanceIsBest;
/* Bring-up state of the best driver instance: @"none", @"working", @"failed" or @"ready". */
+ (NSString *)bringupState;

- (BOOL)leaveNetwork:(NSString * _Nullable * _Nullable)errorDetail;

/* Software replug of the dongle (USB re-enumeration). YES when it is back on the bus. */
+ (BOOL)reenumerateDongle:(NSString * _Nullable * _Nullable)errorDetail;

/* YES when the MediaTek USB dongle is on the bus (or the driver matched). */
+ (BOOL)mtkUsbDonglePresent;
@end

NS_ASSUME_NONNULL_END
