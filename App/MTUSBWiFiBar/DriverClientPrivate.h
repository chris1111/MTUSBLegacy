/*
 * DriverClientPrivate.h - writable plumbing shared by MTUSBWiFiBar units.
 * App-private. SPDX-License-Identifier: MIT
 */
#import "DriverClient.h"

NS_ASSUME_NONNULL_BEGIN

@interface MWBDriverStatus ()
@property (nonatomic, assign, readwrite) BOOL driverReachable;
@property (nonatomic, assign, readwrite) BOOL linked;
@property (nonatomic, copy, readwrite, nullable) NSString *ssid;
@property (nonatomic, assign, readwrite) uint32_t channel;
@property (nonatomic, assign, readwrite) int32_t rssiPercent;
@property (nonatomic, copy, readwrite, nullable) NSString *driverVersion;
@property (nonatomic, copy, readwrite) NSString *lastError;
@end

NS_ASSUME_NONNULL_END
