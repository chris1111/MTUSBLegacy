/*
 * AppDelegate.m - MTUSBWiFiBar status bar application.
 *
 * Design notes:
 *  - Every driver call runs on a background serial queue; the main thread
 *    only paints the icon, keeps the menu snapshot and runs dialogs. The
 *    1 Hz poll never blocks the UI and never scans by itself.
 *  - A background NSActivity hint stops App Nap from suspending the poller
 *    after long idle periods. It deliberately does NOT block the Mac's own
 *    idle sleep the way NSActivityIdleSystemSleepDisabled would.
 *  - Scans happen on demand only (launch, wake, manual) plus one bounded
 *    recovery rescan while the station is unlinked and the survey is
 *    stale, so the Networks menu stays clickable. v8.7.13 (the user's
 *    decision): AUTO-JOIN IS GONE. The app never submits a join by
 *    itself - not on launch, not after a wake, not on a timer. The
 *    8.7.12 "driver settle" wait was a timer band-aid over a driver
 *    defect and is reverted with the feature it served. A network is
 *    remembered only after the user picks it and types its password,
 *    and the app starts CLEAN: nothing is saved before the password is
 *    entered, so a restart always asks for the password again.
 *    (Amended in v8.7.17 - see below: the user asked the saved network
 *    back, so profiles persist and ONE startup auto-rejoin is armed.)
 *    (kext 1.0.7 carries the matching join-path repair: a spent WPA
 *    handshake budget no longer freezes the association state machine,
 *    and the boot rescue can no longer re-plug a join that is still
 *    alive.)
 *  - v8.7.14 (field log 2026-11-18 07:03-07:05, build 8.7.13: "join
 *    submit -> ok" and then nothing, ever): TWO defects, both fixed.
 *    1) The join monitor existed but nothing ever CALLED it - dead code,
 *    so a join never confirmed, retried or failed out loud. It is wired
 *    into the poll tick now, follows the association live through the
 *    kext 1.0.8 join-state OID (scanning -> authenticating ->
 *    associating -> linked) and on failure names the furthest state
 *    reached plus any deauth the AP sent.
 *    2) The survey-freshness rescan fired 4 ms and 0.8 s after the join
 *    submit, and every scan trigger restarts the kext's STA sweep,
 *    erasing auth/assoc progress - the join could never converge. No
 *    scan runs while a join is in flight (the kext guards its scan
 *    handler too, driver 1.0.8), and the freshness gate no longer
 *    stacks a second scan behind one already running.
 *    The v8.7.3 deauth helpers are IMPLEMENTED instead of merely
 *    declared (the build warned about both; linkDropReasonNote was
 *    still called on every drop and would have crashed the agent).
 *  - v8.7.15 (field log 2026-11-18 07:42-07:58, build 8.7.14 + driver
 *    1.0.8: "it not reconnect after another reboot even if I try Forget
 *    network and change the USB Port"): the driver went silent at every
 *    teardown, so the AP kept a ghost association and ignored the next
 *    AUTH after a reboot - the join cycled scanning -> authenticating
 *    forever (progress states 1 -> 2 -> 1 -> 2, never 3). Kext 1.0.9
 *    says goodbye to the AP on every teardown (DISASSOC/DEAUTH through
 *    the core newstate INIT with a real reason arg while the chip is
 *    still alive) and re-plugs a latched-dead USB transport by itself
 *    (session rescue: 20 s persistence, 2 per attach) instead of
 *    demanding a manual replug. The app only renames the wedge hint to
 *    match: wait for the self re-plug, then rejoin.
 *  - v8.7.16 (packaging round, no code changes): the installer now puts
 *    MTUSBWiFiBar in /Applications (the old StatusBarApp utility and its
 *    RtWlanHelper are no longer shipped at all), the Wlan.Software
 *    launch agent points at /Applications/MTUSBWiFiBar.app and keeps it
 *    alive, and Create_Build.tool copies the built app next to the .pkg
 *    in Build/Release. The bundle ships a new high-resolution app icon.
 *    Join/connection behavior is exactly v8.7.15's.
 *  - v8.7.17 (the user's final-touch request, field report 2026-11-18:
 *    "everything is working perfectly ... after a reboot, the
 *    application needs to automatically recognize the previously saved
 *    network - currently, I have to manually reselect my network, after
 *    which it reconnects just as it did before the reboot"): the saved
 *    network now SURVIVES a restart and the app reconnects to it by
 *    itself. The v8.7.13 launch wipe is gone: Profiles.plist loads at
 *    launch, the most recently used saved network is pinned again, and
 *    ONE bounded auto-rejoin is armed for it. The rejoin fires only
 *    after the dongle is up and a survey actually sees the network, it
 *    runs through the exact manual join path (submit + join monitor +
 *    45 s window + at most two re-submits + honest failure), it fires
 *    once per launch, and it stands down the moment the user picks or
 *    forgets a network. Mid-session drops still wait for the user
 *    (v8.7.13 rule) - nothing joins on a timer, after a wake, or
 *    without a saved password. Kext untouched at 1.0.9.
 *
 * SPDX-License-Identifier: MIT
 */
#import "AppDelegate.h"
#import "DriverClient.h"
#import "DriverClientPrivate.h"
#import "ProfileStore.h"
#import "MWBLog.h"
#import "SignalIcon.h"
#import <unistd.h>
#import <math.h>

/* Menu item tags keep the snapshot -> action mapping stable. */
static NSInteger const kTagStatusLine = 1;
static NSInteger const kTagScanningLine = 2;
static NSInteger const kTagNetworkBase = 100;      /* +index */
static NSInteger const kTagNetworksMenu = 3;       /* collapsed submenu holder */
static NSInteger const kTagRescan = 10;
static NSInteger const kTagForget = 12;
/* kTagDiagnostics (13) retired in v8.7.7: Copy Diagnostics was removed from
 * the menu - Reveal Log opens the very same log file. */
static NSInteger const kTagAbout = 14;
static NSInteger const kTagQuit = 15;
/* kTagBootSetup (16) retired in v8.7.8: "Enable Driver at Boot" and its
 * osascript setup are removed from the app entirely - loading the driver
 * at boot is the PKG installer's job, never the app's (user request). */

/* Defaults key: last network the user picked in the collapsed menu.
 * v8.7.13: the pin is never written to NSUserDefaults anymore and the
 * key is REMOVED at every launch. v8.7.17: selection memory lives in
 * the profile store now (the most recently used saved network is
 * re-pinned at launch); the key stays declared only so the launch wipe
 * (and Forget) can clear leftovers from older builds. */
static NSString * const kDefaultsActiveSsid = @"MWBActiveSsid";
/* v8.7.19: seconds the dongle must have been reachable before the startup /
 * post-rescue auto-rejoin may submit. Field logs 2026-11-20: a dual-band
 * (802.11ac) dongle joined fine when the user picked the network ~40 s after
 * plugging it, but failed ("the AP never answered the authentication
 * request") when the auto-rejoin submitted ~1.5 s after the driver came up
 * after a reboot or a software re-plug. 802.11n dongles join in 3-4 s right
 * after attach, so they only lose a few seconds. Tune here. */
static const NSTimeInterval kAutoRejoinSettleSeconds = 5.0;

/* v8.7.9 (the reference file's documented rule, Model.hpp): fixed-width
 * driver fields can carry an SSID padded past the real name with NUL or
 * control bytes (the reference field capture carried exactly
 * "Network-Wifi\x01"). Any exact-length string comparison can therefore
 * never match a healthy link. Every SSID comparison in the app now runs
 * on printable prefixes. Padding is control bytes only (NUL, 0x01, ...);
 * UTF-8 bytes >= 0x80 stay intact so international SSIDs keep working. */
static NSUInteger mwbPrintableSsidLength(NSString *s) {
    if (!s) return 0;
    NSUInteger n = s.length;
    for (NSUInteger i = 0; i < n; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < 0x20 || c == 0x7f) return i;
    }
    return n;
}

static BOOL mwbPrintableSsidEqual(NSString *a, NSString *b) {
    NSUInteger la = mwbPrintableSsidLength(a);
    NSUInteger lb = mwbPrintableSsidLength(b);
    if (!la || !lb || la != lb) return NO;
    return [a compare:b options:NSLiteralSearch range:NSMakeRange(0, la)] == NSOrderedSame;
}

/* 8.7.24: "Networks" row with a chevron, like the native Wi-Fi menu. A
 * view-based menu row keeps the menu open when clicked, so the list unfolds
 * in place. */
@interface MWBDisclosureRow : NSView
@property (copy) void (^onClick)(void);
@property (assign, nonatomic) BOOL expanded;
@property (assign) BOOL hovered;
@end

@implementation MWBDisclosureRow
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:NSZeroRect
            options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
              owner:self userInfo:nil];
        [self addTrackingArea:area];
    }
    return self;
}
- (void)setExpanded:(BOOL)expanded { _expanded = expanded; [self setNeedsDisplay:YES]; }
- (void)mouseEntered:(NSEvent *)e { self.hovered = YES; [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent *)e { self.hovered = NO; [self setNeedsDisplay:YES]; }
- (void)mouseUp:(NSEvent *)e { if (self.onClick) self.onClick(); }
- (void)drawRect:(NSRect)dirty {
    if (self.hovered) {
        [[NSColor selectedContentBackgroundColor] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 5, 0) xRadius:4 yRadius:4] fill];
    }
    NSColor *fg = self.hovered ? [NSColor whiteColor] : [NSColor labelColor];
    NSFont *font = [NSFont menuFontOfSize:13];
    NSDictionary *attrs = @{NSFontAttributeName: font, NSForegroundColorAttributeName: fg};
    NSString *title = NSLocalizedString(@"Networks", nil);
    CGFloat h = [title sizeWithAttributes:attrs].height;
    CGFloat y = (NSHeight(self.bounds) - h) / 2.0;
    [title drawAtPoint:NSMakePoint(14, y) withAttributes:attrs];
    NSString *chev = self.expanded ? @"\u2304" : @"\u203A"; /* v or > */
    NSDictionary *cattrs = @{NSFontAttributeName: [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold],
                             NSForegroundColorAttributeName: fg};
    NSSize cs = [chev sizeWithAttributes:cattrs];
    [chev drawAtPoint:NSMakePoint(NSWidth(self.bounds) - cs.width - 14, (NSHeight(self.bounds) - cs.height) / 2.0 + (self.expanded ? 3 : 0))
       withAttributes:cattrs];
}
@end

@interface AppDelegate () <NSMenuDelegate>
@property (strong) MWBDriverClient *driver;
@property (strong) MWBProfileStore *profiles;   /* app-owned plist, no Keychain */
@property (strong) NSStatusItem *statusItem;
@property (strong) NSMenu *menu;
/* Shared state, guarded by stateLock; written on the poll queue. */
@property (strong) NSLock *stateLock;
@property (strong, nullable) MWBDriverStatus *lastStatus;
@property (copy, nullable) NSArray<MWBNetworkEntry *> *lastNetworks;
@property (assign) BOOL scanning;
@property (assign) NSTimeInterval lastScanFinished;
@property (copy, nullable) NSString *savedSsid;
@property (copy) NSArray<NSString *> *knownSsids;   /* ssids with a remembered profile */
@property (strong, nullable) NSMenu *networksSubmenu; /* collapsed Networks submenu */
@property (assign) BOOL networksExpanded;       /* 8.7.24 inline disclosure */
@property (assign) NSInteger networksInlineCount; /* rows inserted under the header */
/* Join outcome tracking (poll queue only). joinAttemptFailures counts
 * dead 45 s association windows of the CURRENT user join; the monitor
 * re-submits the user's own stream twice and then reports the failure
 * and stops. It is not a backoff ladder - nothing is ever submitted
 * automatically. */
@property (assign) NSInteger joinAttemptFailures;
@property (assign) BOOL linkWasUp;              /* link transition tracker (v8.7.2) */
@property (assign) NSTimeInterval lastLinkUpAt;
@property (assign) uint32_t deauthReasonAtLinkUp; /* v8.7.3: deauth-reason value while this link lived */
/* Join in-flight window (written from main + poll queue; the window only
 * gates retries, so the tiny cross-thread race is tolerable). */
@property (assign) NSTimeInterval joinStartedAt;
@property (assign) NSTimeInterval joinInFlightUntil;
@property (copy, nullable) NSString *joinInFlightSsid;
@property (strong, nullable) MWBNetworkEntry *joinWatchEntry; /* exact stream the monitor retries */
@property (copy, nullable) NSString *joinWatchKey;            /* retry key - session memory only */
/* v8.7.14: live join progress. joinLastSeenState mirrors the kext's
 * net80211 station state (0xFF = not polled yet); joinDeauthReasonSeen
 * captures a deauth that arrived during THIS join; lastJoinFailureNote
 * is the honest failure line shown in the menu until the next join or
 * link. All written on the poll queue. */
@property (assign) uint32_t joinLastSeenState;
@property (assign) uint32_t joinDeauthReasonSeen;
@property (copy, nullable) NSString *lastJoinFailureNote;
@property (assign) NSInteger consecutivePollFailures;
@property (strong, nullable) NSSecureTextField *pendingPassField;
@property (strong, nullable) NSTextField *pendingPlainField; /* Show password twin */
@property (strong, nullable) dispatch_source_t pollTimer;
@property (strong, nullable) dispatch_queue_t pollQueue;
@property (strong, nullable) dispatch_queue_t workQueue;
@property (strong, nullable) id activityToken;
@property (strong, nullable) NSString *pendingJoinSsid; /* join awaiting passphrase */
/* v8.7.7: pending profile save. Armed ONLY by a join the user started from
 * the Networks menu, committed when the link is actually up - nothing is
 * ever written before the connection exists (the user's rule). */
@property (copy, nullable) NSString *pendingSaveSsid;
@property (copy, nullable) NSString *pendingSavePass;
@property (assign) uint8_t pendingSaveAuth;
@property (assign) uint32_t pendingSaveChannel;
/* v8.7.17: the startup auto-rejoin. Armed ONCE at launch when a saved
 * profile exists; consumed by the first survey that sees the network;
 * stands down the moment the user picks or forgets a network; gives up
 * after five surveys never saw it. Written at launch (main thread) and
 * read on the poll/work queues - the tiny cross-thread window only
 * affects the one-shot arming, same tolerance as the join window. */
@property (copy, nullable) NSString *autoRejoinArmedSsid;
@property (assign) NSInteger autoRejoinScansWaited;
/* v8.7.18: post-rescue rejoin. When the kext's boot rescue re-enumerates the
 * dongle (USB reset) the user client dies and reopens - but the startup
 * auto-rejoin has long been consumed and the join watch failed out, so
 * nothing ever retried (field 2026-11-19 23:05: the kext rescue fired at
 * 23:05:02, the dongle came back cured, the NIC stayed red). On the
 * driver's RETURN after a lost-client episode one bounded auto-rejoin is
 * re-armed for the most recently used profile - max 2 per session. */
@property (assign) BOOL awaitingDriverReturn;
/* 0.3.0: software replugs tried for the current wedge, the user's Disconnect (suppresses every
 * automatic rejoin until Connect), and the last seen USB presence of the dongle (0 unknown). */
@property (assign) NSInteger softReplugCount;
@property (assign) BOOL userDisconnected;
@property (assign) NSInteger donglePresence;
@property (assign) NSInteger rescueRejoinsUsed;
/* v8.8.4: mid-session drop rejoin budget - at most 6 per rolling hour. */
@property (assign) NSInteger dropRejoinsUsed;
@property (assign) NSTimeInterval dropRejoinWindowStart;
/* v8.7.19: when the user client last became reachable (0 = not reachable).
 * Reset every time the client is lost, so a rescue re-plug restarts the
 * settle clock. */
@property (assign) NSTimeInterval driverReachableSince;
@property (assign) BOOL autoRejoinSettleLogged;
/* v8.7.8: the v8.7.4 boot-loader offer state (driverMissingSince,
 * bootSetupPrompted, bootSetupRunning) is gone together with the
 * "Enable Driver at Boot" flow - the app never runs osascript. */
/* v8.7.6: scan-refusal self-heal (kIOReturnNotAttached after boot attach). */
@property (assign) NSInteger scanTriggerFailures;     /* consecutive rejected scan triggers */
@property (assign) NSInteger scanHealCount;           /* client restarts done for scan refusal */
@property (assign) NSTimeInterval lastScanClientRestart; /* 0 = never restarted */
@property (assign) BOOL wedgedNoticeShown;            /* v8.7.11: boot-wedge notice active */
/* Private plumbing - ARC needs every selector visible before its first use. */
- (void)buildStatusItem;
- (void)startPollTimer;
- (void)stopPollTimer;
- (void)pollTick;
- (void)pollTickBody;
- (void)updateIcon:(nullable MWBDriverStatus *)status;
- (void)updateIconBody:(nullable MWBDriverStatus *)status;
- (void)repaintIconNow;
- (NSString *)statusTooltip:(nullable MWBDriverStatus *)status;
- (void)performScan;
- (void)armAutoRejoinAfterDrop:(NSTimeInterval)now;  /* v8.8.4 */
- (void)directRejoinAfterDrop:(NSString *)ssid;    /* v8.8.4 */
- (NSString *)linkDropReasonNote;           /* v8.7.3: deauth-reason log note */
- (NSString *)decodeDeauthReason:(uint32_t)reason;
- (NSString *)nameForJoinState:(uint32_t)state; /* v8.7.14 progress names */
- (NSString *)joinFailureDiagnosis;             /* v8.7.14 honest failure */
- (NSString *)statusLine:(nullable MWBDriverStatus *)status;
- (NSString *)statusDetailLine:(nullable MWBDriverStatus *)status;
- (NSString *)titleForEntry:(MWBNetworkEntry *)entry;
- (void)submitJoin:(MWBNetworkEntry *)entry passphrase:(nullable NSString *)pass;
- (void)noteJoinSubmittedForEntry:(MWBNetworkEntry *)entry passphrase:(nullable NSString *)pass;
- (BOOL)monitorJoinFlight:(nullable MWBDriverStatus *)status;
- (void)clearJoinFlightWatch;
/* v8.7.17: startup auto-rejoin plumbing. */
- (void)maybeFireStartupAutoRejoinWithRecords:(NSArray<MWBNetworkEntry *> *)records;
- (void)submitAutoRejoin:(MWBNetworkEntry *)entry passphrase:(nullable NSString *)pass;
- (void)standDownStartupAutoRejoin:(NSString *)reason;
- (void)revealLog:(nullable NSMenuItem *)sender;
- (void)toggleShowPassword:(NSButton *)sender;
- (nullable NSString *)promptPassphrase:(NSString *)ssid;
- (void)alert:(NSString *)title text:(NSString *)text;
/* v8.7.7: save-on-established-connection plumbing. */
- (void)armPendingNetworkSaveForEntry:(MWBNetworkEntry *)entry
                            passphrase:(nullable NSString *)pass;
- (void)commitPendingNetworkSave;
- (void)clearPendingNetworkSave;
/* Collapsed Networks menu plumbing. */
- (void)rebuildMainMenu;
- (void)rebuildNetworksSubmenu:(NSMenu *)subnet;
- (void)appendNetworksToMenu:(NSMenu *)subnet;
- (NSArray<NSString *> *)titlesForSubmenuRows:(NSArray<MWBNetworkEntry *> *)entries
                                    excluding:(NSString *)activeSsid
                                fallbackTitle:(NSString *)fallback;
- (CGFloat)submenuRowWidthForTitles:(NSArray<NSString *> *)titles;
- (nullable NSView *)activeNetworkRowForSsid:(NSString *)ssid
                                      status:(nullable MWBDriverStatus *)status
                                      locked:(BOOL)locked
                                      width:(CGFloat)width;
- (NSString *)activeRowTitleForSsid:(NSString *)ssid
                             status:(nullable MWBDriverStatus *)status;
- (BOOL)isKnownSsid:(NSString *)ssid;
- (void)markKnownSsid:(NSString *)ssid;
- (void)markActiveSsid:(NSString *)ssid;
@end

/* 0.3.3: copy the kernel log lines of the driver (bring-up failures, USB terminations, retries) into
 * MTUSBWiFiBar.log, so one normal log carries everything - no extra command to run. Best effort. */
static void MWBLogKernelTail(void) {
    @try {
        NSTask *t = [[NSTask alloc] init];
        t.launchPath = @"/usr/bin/log";
        t.arguments = @[@"show", @"--last", @"10m", @"--style", @"compact", @"--predicate",
                        @"process == \"kernel\" AND (eventMessage CONTAINS \"MT=>\" OR eventMessage CONTAINS \"[MTUSBLegacy]\")"];
        NSPipe *pipe = [NSPipe pipe];
        t.standardOutput = pipe;
        t.standardError = [NSPipe pipe];
        [t launch];
        NSMutableData *all = [NSMutableData data];
        NSDate *end = [NSDate dateWithTimeIntervalSinceNow:12.0];
        while (t.isRunning && [end timeIntervalSinceNow] > 0) {
            NSData *d = [pipe.fileHandleForReading availableData];
            if (d.length) [all appendData:d]; else break;
        }
        if (t.isRunning) [t terminate];
        NSString *txt = [[NSString alloc] initWithData:all encoding:NSUTF8StringEncoding] ?: @"";
        NSArray<NSString *> *lines = [txt componentsSeparatedByString:@"\n"];
        NSInteger from = (NSInteger)lines.count > 150 ? (NSInteger)lines.count - 150 : 0;
        MWBLog(@"kernel log (driver lines, last 10 min): %ld lines", (long)lines.count);
        for (NSInteger i = from; i < (NSInteger)lines.count; i++)
            if (lines[i].length) MWBLog(@"  klog: %@", lines[i]);
    } @catch (NSException *e) {
        MWBLog(@"kernel log not readable: %@", e.reason);
    }
}


/* 1.0.4: signal meter row of the menu - "Signal: 78 %" with a row of small squares under it
 * that fill up with the link quality (10 squares, one per 10 %). */
@interface MWBSignalMeterView : NSView
@property (nonatomic, assign) int32_t percent;
@end

@implementation MWBSignalMeterView
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    int32_t p = self.percent < 0 ? 0 : (self.percent > 100 ? 100 : self.percent);
    NSString *label = [NSString stringWithFormat:@"%@: %d %%", NSLocalizedString(@"Signal", nil), p];
    NSDictionary *attrs = @{ NSFontAttributeName: [NSFont menuFontOfSize:0],
                             NSForegroundColorAttributeName: [NSColor secondaryLabelColor] };
    [label drawAtPoint:NSMakePoint(20, 3) withAttributes:attrs];

    NSColor *on = p >= 60 ? [NSColor systemGreenColor]
                : (p >= 30 ? [NSColor systemOrangeColor] : [NSColor systemRedColor]);
    NSColor *off = [[NSColor tertiaryLabelColor] colorWithAlphaComponent:0.35];
    NSInteger lit = (NSInteger)lround(p / 10.0);
    if (p > 0 && lit == 0) lit = 1;                 /* a live link always shows one square */
    const CGFloat side = 9, gap = 3, y = 23;
    for (NSInteger i = 0; i < 10; i++) {
        NSRect r = NSMakeRect(20 + i * (side + gap), y, side, side);
        [(i < lit ? on : off) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:r xRadius:2 yRadius:2] fill];
    }
}
@end

@implementation AppDelegate

#pragma mark Lifecycle

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    (void)note;
    NSDictionary *info = [NSBundle mainBundle].infoDictionary;
    MWBLog(@"MTUSBWiFiBar %@ (build %@) starting (pid %d)",
           info[@"CFBundleShortVersionString"] ?: @"?",
           info[@"CFBundleVersion"] ?: @"?", (int)getpid());

    /* App Nap hint for the 1 Hz poller (background, not sleep-blocking). */
    self.activityToken = [[NSProcessInfo processInfo] beginActivityWithOptions:
                              NSActivityBackground reason:@"MTUSBWiFiBar driver poll"];

    self.pollQueue = dispatch_queue_create("com.chris1111.MTUSBWiFiBar.poll", DISPATCH_QUEUE_SERIAL);
    self.workQueue = dispatch_queue_create("com.chris1111.MTUSBWiFiBar.work", DISPATCH_QUEUE_SERIAL);

    /* Startup containment: a login-time AppKit or driver hiccup must not
     * kill the agent (Monterey boots were dying right here). Log it and
     * keep going; the poller below retries the status item via updateIcon
     * until it exists. */
    @try {
        self.driver = [[MWBDriverClient alloc] init];
        self.profiles = [[MWBProfileStore alloc] init];
        /* v8.7.17 (the user's final touch, field report 2026-11-18: "after
         * a reboot, the application needs to automatically recognize the
         * previously saved network - currently, I have to manually
         * reselect my network"): the v8.7.13 launch wipe is GONE. The
         * saved profiles load from Profiles.plist, the most recently used
         * one is pinned as the active network again, and ONE bounded
         * auto-rejoin is armed for it - it fires when a survey actually
         * sees the network, runs through the same manual join path with
         * its monitor, and stands down the moment the user picks or
         * forgets a network instead. The stale selection pin from older
         * builds is still removed from NSUserDefaults. */
        self.knownSsids = [self.profiles savedSsids] ?: @[];
        self.savedSsid = [self.profiles mostRecentlyUsedSsid];
        self.autoRejoinArmedSsid = self.savedSsid;
        self.autoRejoinScansWaited = 0;
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        [defaults removeObjectForKey:kDefaultsActiveSsid];
        self.stateLock = [[NSLock alloc] init];
        if (self.savedSsid.length) {
            MWBLog(@"startup: saved network \"%@\" loaded - auto-rejoin armed, it fires when a scan sees the network",
                   self.savedSsid);
        } else {
            MWBLog(@"startup: no saved network - pick yours in Networks and enter the password; it reconnects by itself after the next restart");
        }

        [self buildStatusItem];

        /* Sleep/wake triggers exactly one rescan. */
        [NSNotificationCenter.defaultCenter addObserverForName:NSWorkspaceDidWakeNotification
                                                        object:nil
                                                         queue:nil
                                                    usingBlock:^(__unused NSNotification *n) {
            MWBLog(@"system woke - rescan");
            dispatch_async(self.workQueue, ^{ [self performScan]; });
        }];
    } @catch (NSException *exception) {
        MWBLog(@"startup exception contained: %@ (%@)", exception.name, exception.reason);
    }

    [self startPollTimer];
    /* One site survey at launch so the first menu open has content. */
    dispatch_async(self.workQueue, ^{ [self performScan]; });
}

- (BOOL)applicationSupportsSecureRestorableState:(NSApplication *)app {
    (void)app;
    return YES;
}

- (void)applicationWillTerminate:(NSNotification *)note {
    (void)note;
    [self stopPollTimer];
    [self.driver closeConnection];
    if (self.activityToken) {
        [[NSProcessInfo processInfo] endActivity:self.activityToken];
        self.activityToken = nil;
    }
}

#pragma mark Status item + menu

- (void)buildStatusItem {
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    self.menu = [[NSMenu alloc] initWithTitle:@"MTUSBWiFiBar"];
    self.menu.autoenablesItems = NO; /* explicit enabled state, no surprises */
    self.menu.delegate = self;
    self.statusItem.menu = self.menu;
    [self updateIcon:nil];
}

- (void)startPollTimer {
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.pollQueue);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW,
                              (uint64_t)NSEC_PER_SEC,           /* 1 Hz poll */
                              (uint64_t)(200 * NSEC_PER_MSEC)); /* leeway */
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        [weakSelf pollTick];
    });
    self.pollTimer = timer;
    dispatch_resume(timer);
}

- (void)stopPollTimer {
    if (self.pollTimer) {
        dispatch_source_cancel(self.pollTimer);
        self.pollTimer = nil;
    }
}

/* 1 Hz driver poll (background queue). Reconnects after a dongle swap,
 * confirms join outcomes and keeps the survey fresh while unlinked. */
- (void)pollTick {
    /* Containment: one bad tick is logged and dropped, never fatal. */
    @try {
        [self pollTickBody];
    } @catch (NSException *exception) {
        MWBLog(@"poll tick exception contained: %@ (%@)", exception.name, exception.reason);
    }
}

- (void)pollTickBody {
    /* 0.3.0: the USB bus is the truth about the dongle. A driver instance can outlive the dongle
     * (stuck threads) and keep answering status calls, which left the icon without its slash after
     * unplugging. No dongle on the bus = icon with the slash, client dropped. */
    {
        BOOL present = [MWBDriverClient mtkUsbDonglePresent];
        NSInteger was = self.donglePresence;
        self.donglePresence = present ? 1 : -1;
        if (!present) {
            if (was != -1) MWBLog(@"dongle unplugged");
            [self.driver closeConnection];
            [self.stateLock lock];
            MWBDriverStatus *gone = [[MWBDriverStatus alloc] init];
            gone.driverReachable = NO;
            gone.linked = NO;
            gone.lastError = NSLocalizedString(@"dongle not plugged in", nil);
            self.lastStatus = gone;
            self.lastNetworks = @[];
            [self.stateLock unlock];
            dispatch_async(dispatch_get_main_queue(), ^{ [self updateIcon:gone]; });
            return;
        }
        if (was == -1) {
            MWBLog(@"dongle plugged in");
            self.awaitingDriverReturn = YES;
            self.softReplugCount = 0;
            self.scanHealCount = 0;
        }
    }
    if ([self.driver isConnected] && ![self.driver boundInstanceIsBest]) {
        MWBLog(@"a better driver instance appeared - rebinding the user client");
        [self.driver closeConnection];
    }
    if (![self.driver isConnected]) {
        NSString *detail = nil;
        BOOL ok = [self.driver openConnection:&detail];
        if (!ok) {
            [self.stateLock lock];
            MWBDriverStatus *st = [[MWBDriverStatus alloc] init];
            st.driverReachable = NO;
            st.linked = NO;
            st.lastError = detail ?: @"";
            self.lastStatus = st;
            self.lastNetworks = @[];
            [self.stateLock unlock];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self updateIcon:st];
            });
            return;
        }
    }

    MWBDriverStatus *status = [self.driver pollStatus];
    if (self.driver.lastPollFailed) {
        self.consecutivePollFailures++;
        /* A dead client (dongle swap, kext reload) fails every OID; a live
         * one answers again within a poll or two. After 3 consecutive
         * failures tear the client down so the next tick reopens from
         * scratch - field log 2026-11-16 21:00: the reopen recovered the
         * link within one backoff window. */
        if (self.consecutivePollFailures >= 3) {
            MWBLog(@"driver unresponsive for %ld polls - reopening user client",
                   (long)self.consecutivePollFailures);
            [self.driver closeConnection];
            self.consecutivePollFailures = 0;
            [self clearJoinFlightWatch];
            self.awaitingDriverReturn = YES; /* v8.7.18: watch for the cured driver's return */
            return;
        }
    } else {
        self.consecutivePollFailures = 0;
    }

    [self.stateLock lock];
    self.lastStatus = status;
    NSTimeInterval lastScanFinished = self.lastScanFinished;
    BOOL scanInFlight = self.scanning;
    [self.stateLock unlock];

    /* v8.7.14: the join monitor owns every tick while a user join is in
     * flight - link-up confirmation, live progress from the kext's
     * net80211 state, the two bounded re-submits and the honest failure
     * report. (v8.7.13 shipped this method but NOTHING ever called it:
     * dead code, which is why the 07:04 join sat at "accepted" forever
     * without a single follow-up line.) The old inline link-up block is
     * folded into the monitor - one owner, one log voice. */
    [self monitorJoinFlight:status];

    /* v8.7.18: the driver came back after a lost-client episode (kext boot
     * rescue re-plug, dongle swap, kext reload). If a saved profile exists
     * and nothing is linked or in flight, re-arm ONE bounded auto-rejoin so
     * the cured dongle actually reconnects instead of sitting red. */
    if (self.awaitingDriverReturn && status && status.driverReachable) {
        self.awaitingDriverReturn = NO;
        if (!status.linked && !self.joinInFlightSsid.length && self.rescueRejoinsUsed < 2 && !self.userDisconnected) {
            NSString *rejoin = [self.profiles mostRecentlyUsedSsid];
            if (rejoin.length && !self.autoRejoinArmedSsid.length) {
                ++self.rescueRejoinsUsed;
                self.autoRejoinArmedSsid = rejoin;
                self.autoRejoinScansWaited = 0;
                MWBLog(@"driver returned after a rescue - auto-rejoin re-armed for \"%@\" (%ld/2 this session)",
                       rejoin, (long)self.rescueRejoinsUsed);
            }
        }
    }

    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];

    /* v8.7.19: settle clock for the auto-rejoin gate. */
    if (status && status.driverReachable) {
        if (self.driverReachableSince <= 0) self.driverReachableSince = now;
    } else {
        self.driverReachableSince = 0;
    }

    /* Link transition tracking (v8.7.2). A link that drops seconds after
     * connecting is a flap (field log 2026-11-17 07:36: connect, drop,
     * reconnect every 3-16 s). The app never reconnects on its own, so
     * this is logging only: the reason note names WHO ended the link and
     * the user decides whether to pick the network again. The one
     * exception is the v8.7.17 startup auto-rejoin, and it never re-arms
     * here - a mid-session drop still waits for the user. */
    if (status && status.driverReachable) {
        if (status.linked && !self.linkWasUp) {
            self.linkWasUp = YES;
            self.lastLinkUpAt = now;
            /* v8.7.3: remember the deauth-reason registry value while this
             * link lived. On drop, a DIFFERENT value means the AP ended
             * the association; an unchanged one means a local reset. */
            self.deauthReasonAtLinkUp = [self.driver lastDeauthReason];
        } else if (!status.linked && self.linkWasUp && self.lastLinkUpAt > 0) {
            self.linkWasUp = NO;
            NSTimeInterval upFor = now - self.lastLinkUpAt;
            self.lastLinkUpAt = 0;
            NSString *why = [self linkDropReasonNote];
            if (upFor < 30.0) {
                MWBLog(@"link flapped: up only %.0f s %@ - pick the network in Networks to connect again",
                       upFor + 0.5, why);
                MWBLog(@"driver diagnostics at flap: %@", [self.driver diagnosticSummary]);
            } else {
                MWBLog(@"link dropped after %.0f s %@", upFor + 0.5, why);
                MWBLog(@"driver diagnostics at drop: %@", [self.driver diagnosticSummary]);
                /* v8.8.4: a link that lived 30 s or more and ended (the AP
                 * deauthenticated us, or a local reset) is rejoined by
                 * itself. Field log 2026-11-22 (Archer T4U on 5 GHz): the AP
                 * dropped the station twice (reason 4, reason 7) and the app
                 * only scanned for 10+ minutes until "Rejoin" was clicked. */
                [self armAutoRejoinAfterDrop:now];
            }
        }
    }

    /* Survey freshness while unlinked: the boot-time survey often sees
     * almost nothing while the radio warms up (field log 2026-11-16
     * 20:56:53 "scan done: 1 networks"), and the user can only click
     * networks the menu actually lists. One bounded rescan on a 20 s
     * cadence while unlinked keeps the list real; it stops the moment
     * the link is up. This is a menu refresh - it NEVER joins. (v8.7.17:
     * the completed survey is also where the armed startup auto-rejoin
     * consumes its match - inside performScan, on the records.) No log
     * line here on purpose: performScan already logs every trigger,
     * failure and refusal, and a 1 Hz gate line would only flood the
     * log the old "auto-join standing by" machinery did.
     * v8.7.14: there is NO scan of any kind while a user join is in
     * flight - every scan trigger restarts the kext's STA sweep and
     * erases auth/assoc progress, which is exactly what kept the
     * 07:04:16 join dead (scans landed 4 ms and 0.8 s after the
     * submit). scanInFlight additionally refuses to stack a second
     * scan behind one still queued or running: in the same capture two
     * ticks passed this gate 6 ms apart, because lastScanFinished only
     * stamps when a scan FINISHES. */
    if (status && status.driverReachable && !status.linked &&
        !scanInFlight && !self.joinInFlightSsid.length &&
        (lastScanFinished <= 0 || now - lastScanFinished >= 20.0)) {
        /* v8.7.6: a never-finished scan counts as due - after the
         * boot-attach death no survey ever completed and the old gate
         * sat on "waiting for the first survey" forever (log
         * 2026-11-17 18:55: two user rescans refused, nothing else
         * ever retried). */
        dispatch_async(self.workQueue, ^{ [self performScan]; });
    }

    dispatch_async(dispatch_get_main_queue(), ^{ [self updateIcon:status]; });
}

- (void)updateIcon:(nullable MWBDriverStatus *)status {
    @try {
        [self updateIconBody:status];
    } @catch (NSException *exception) {
        MWBLog(@"icon exception contained: %@ (%@)", exception.name, exception.reason);
    }
}

- (void)updateIconBody:(nullable MWBDriverStatus *)status {
    if (!self.statusItem) {
        /* Login-time retry: if the first buildStatusItem threw, try again
         * on every poll until the status item exists. */
        [self buildStatusItem];
        if (!self.statusItem) return;
    }
    MWBIconState state = MWBIconStateMissing;
    int32_t rssi = 0;
    if (status.driverReachable) {
        state = status.linked ? MWBIconStateLinked : MWBIconStateIdle;
        rssi = status.rssiPercent;
    }
    /* Disconnect shows the slashed glyph until Connect (or a network pick) is used. */
    if (self.userDisconnected) state = MWBIconStateMissing;
    self.statusItem.button.image = [MWBSignalIcon iconForState:state rssiPercent:rssi];
    self.statusItem.button.toolTip = [self statusTooltip:status];
}

- (NSString *)statusTooltip:(nullable MWBDriverStatus *)status {
    if (!status || !status.driverReachable) {
        return [NSString stringWithFormat:@"MTUSBWiFiBar - %@", status.lastError ?: NSLocalizedString(@"driver unreachable", nil)];
    }
    if (self.userDisconnected) {
        return NSLocalizedString(@"Disconnected - press Connect to rejoin", nil);
    }
    if (status.linked) {
        return [NSString stringWithFormat:NSLocalizedString(@"%@ - channel %u, %d dBm%@", nil),
                status.ssid ?: NSLocalizedString(@"connected", nil),
                (unsigned)status.channel, status.rssiPercent / 2 - 100,
                status.driverVersion ? [NSString stringWithFormat:NSLocalizedString(@" (driver %@)", nil), status.driverVersion] : @""];
    }
    if (self.joinInFlightSsid.length) {
        return [NSString stringWithFormat:NSLocalizedString(@"Joining \"%@\" - not connected yet%@", nil),
                self.joinInFlightSsid,
                status.driverVersion ? [NSString stringWithFormat:NSLocalizedString(@" (driver %@)", nil), status.driverVersion] : @""];
    }
    return [NSString stringWithFormat:NSLocalizedString(@"Dongle ready - not connected%@", nil),
            status.driverVersion ? [NSString stringWithFormat:NSLocalizedString(@" (driver %@)", nil), status.driverVersion] : @""];
}

#pragma mark Scan workflow

- (void)performScan {
    /* v8.7.14: a join owns the radio. Every scan trigger while a join is
     * working makes the kext restart its STA sweep (ieee80211_begin_scan
     * in the MWB_CONTROL_SCAN handler), erasing auth/assoc progress - the
     * field capture 2026-11-18 07:04 shows the freshness gate scanning
     * 4 ms and 0.8 s after the submit and the join never converging.
     * The kext guards its scan handler too (driver 1.0.8); this is the
     * app side of the same rule. */
    if (self.joinInFlightSsid.length) {
        MWBLog(@"scan skipped - the join to %@ is still working; the list refreshes when it ends",
               self.joinInFlightSsid);
        return;
    }
    if ([self.stateLock tryLock]) {
        if (self.scanning) {
            [self.stateLock unlock];
            return;
        }
        self.scanning = YES;
        [self.stateLock unlock];
    } else {
        return;
    }
    @try {
        NSString *detail = nil;
        if (![self.driver isConnected]) {
            if (![self.driver openConnection:&detail]) {
                MWBLog(@"scan aborted: %@", detail);
                return;
            }
        }
        if (![self.driver triggerScan:&detail]) {
            self.scanTriggerFailures++;
            MWBLog(@"scan trigger failed (%ld in a row): %@",
                   (long)self.scanTriggerFailures, detail);
            /* v8.7.15: name the wedge. 0xe00002d8 on every scan trigger
             * while MAC/version queries still answer = the chip is latched
             * dead at the USB transport (field log 2026-11-18 07:42-07:48:
             * six minutes of identical failures, client restarts useless,
             * cured only by a physical replug). Kext 1.0.9 carries the
             * session rescue: after 20 s of a persistently dead transport
             * the driver re-enumerates the dongle by itself (max 2 per
             * attach) - watch for it to come back, no replug needed. */
            /* 0xe00002d8 here is kIOReturnNotReady: the radio is not on (yet). While an instance is
             * still bringing the radio up (3 attempts, several seconds each) or a ready one exists,
             * the right move is to wait / rebind - NOT to re-enumerate the dongle, which kills the
             * bring-up in progress (the 11:22 log: eight replugs in a row, each interrupting the
             * previous attach). Only a bring-up that has really FAILED justifies a software replug. */
            NSString *bstate = [MWBDriverClient bringupState];
            if (self.scanTriggerFailures >= 3 && [bstate isEqualToString:@"ready"] &&
                ![self.driver boundInstanceIsBest]) {
                MWBLog(@"a driver instance with the radio up exists - rebinding to it");
                [self.driver closeConnection];
                self.scanTriggerFailures = 0;
                return;
            }
            if (!self.wedgedNoticeShown && self.scanTriggerFailures >= 3 &&
                [bstate isEqualToString:@"failed"] &&
                ([detail containsString:@"0xe00002d8"] || [detail containsString:@"0xe00002d5"])) {
                self.wedgedNoticeShown = YES;
                MWBLog(@"driver diagnostics at wedge: %@", [self.driver diagnosticSummary]);
                MWBLogKernelTail();
                /* 0.3.1: the software replug is OFF. In every field log (0.3.0, 0.3.1) it never revived
                 * a dongle left hung by a restart: the new attach failed the same way and the dongle
                 * only came back after a physical replug (USB power cut). It only wasted minutes. */
                if (NO && self.softReplugCount < 2) {
                    /* 0.3.0: do the replug ourselves. The boot-time attach can die at the firmware
                     * upload and leave a dead driver instance; re-enumerating the USB device makes
                     * the chip power-cycle and a fresh instance attach, exactly like unplugging. */
                    self.softReplugCount++;
                    MWBLog(@"this driver instance is dead - software replug of the dongle (%ld/2)",
                           (long)self.softReplugCount);
                    [self.driver closeConnection];
                    NSString *rd = nil;
                    BOOL back = [MWBDriverClient reenumerateDongle:&rd];
                    MWBLog(@"software replug: %@ - dongle %@", rd ?: @"?", back ? @"is back on the bus" : @"did NOT come back");
                    self.scanTriggerFailures = 0;
                    self.scanHealCount = 0;
                    self.awaitingDriverReturn = YES;
                    self.lastScanFinished = 0;
                    /* let the fresh instance finish its bring-up before judging it again */
                    for (int i = 0; i < 60 && ![[MWBDriverClient bringupState] isEqualToString:@"ready"]; i++) {
                        if ([[MWBDriverClient bringupState] isEqualToString:@"failed"]) break;
                        [NSThread sleepForTimeInterval:1.0];
                    }
                    self.wedgedNoticeShown = NO;
                    return;
                }
                MWBLog(@"the dongle stopped answering after the restart - unplug it and plug it back once, then rescan (a software reset does not revive it)");
            }
            /* v8.7.6: 0xe00002d8 is kIOReturnNotAttached - the driver
             * instance this client was opened on has been terminated.
             * Boot-time USB re-enumeration kills the first attach while the
             * client lives on (log 2026-11-17 18:55: every scan of the
             * session refused, polls still answered, so the dead-client
             * heal after 3 poll failures never fired). Closing the client
             * makes the 1 Hz poll open a FRESH service - the closest a
             * user-space app gets to the re-plug that always fixed this.
             * Spacing: 30 s for the first 5 attempts, then 120 s. */
            NSTimeInterval nowTs = [NSDate timeIntervalSinceReferenceDate];
            if (self.scanTriggerFailures >= 2 &&
                nowTs - self.lastScanClientRestart >=
                    (self.scanHealCount >= 5 ? 120.0 : 30.0)) {
                self.scanHealCount++;
                self.lastScanClientRestart = nowTs;
                self.scanTriggerFailures = 0;
                MWBLog(@"scan refused by a dead driver instance - reopening the user client (attempt %ld)",
                       (long)self.scanHealCount);
                [self.driver closeConnection];
                /* v8.8.3: the dongle may be unplugged and plugged back after
                 * this restart (field 2026-11-22 T4U: replug, the driver
                 * returned, but nothing re-armed the saved network because
                 * only the poll-failure path set this flag). */
                self.awaitingDriverReturn = YES;
                if (self.scanHealCount == 5) {
                    MWBLog(@"scans still refused after 5 client restarts - if the link never comes up, "
                           "unplug the dongle and plug it back once (a boot-time USB port reset killed the first attach)");
                }
            }
            return;
        }
        self.scanTriggerFailures = 0;
        self.wedgedNoticeShown = NO;
        self.softReplugCount = 0;
        MWBLog(@"scan triggered");
        /* The kext releases busy on the first node or after 5 s; poll a bit
         * longer so a silent radio still ends with the deadline answer. */
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:16.0];
        while (1) {
            BOOL busy = [self.driver scanBusy:&detail];
            if (!busy) break;
            if ([deadline timeIntervalSinceNow] < 0.0) {
                MWBLog(@"scan poll deadline reached");
                break;
            }
            [NSThread sleepForTimeInterval:0.35];
        }
        NSArray<MWBNetworkEntry *> *records = [self.driver surveyRecords:&detail];
        if (detail) MWBLog(@"survey fetch issue: %@", detail);
        MWBLog(@"scan done: %lu networks", (unsigned long)records.count);

        [self.stateLock lock];
        self.lastNetworks = records;
        self.scanning = NO;
        self.lastScanFinished = [NSDate timeIntervalSinceReferenceDate];
        [self.stateLock unlock];

        /* v8.7.17: the armed startup auto-rejoin consumes the first
         * survey that actually sees the saved network - right here,
         * where the records landed and no join is in flight. */
        [self maybeFireStartupAutoRejoinWithRecords:records];
    } @catch (NSException *exception) {
        MWBLog(@"scan exception contained: %@ (%@)", exception.name, exception.reason);
    } @finally {
        [self.stateLock lock];
        self.scanning = NO;
        [self.stateLock unlock];
    }
}

#pragma mark Join outcome monitor

/* v8.7.13: the auto-join engine is GONE (the user's decision - "we have
 * decide to not included Join auto"). What remains here is the honest
 * bookkeeping for joins the USER started:
 *  - noteJoinSubmittedForEntry arms a 45 s association window and the
 *    in-memory retry key for that one user join.
 *  - monitorJoinFlight confirms the link, feeds the live "Joining..."
 *    status, re-submits the SAME user stream at most twice, and then
 *    reports the failure and stops. Nothing is ever submitted on a
 *    timer or after a wake - a dead join stays dead until the user
 *    picks the network again. (The single exception is the v8.7.17
 *    startup auto-rejoin: ONE bounded join of the saved network per
 *    launch, built on this exact machinery - see the section below.)
 *    The kext restarts its station
 *    cleanly on every join request (driver 1.0.7), so no settle timer
 *    is needed here; the 8.7.12 wait-for-the-driver timer is reverted.
 * The retry key lives in memory for this session only - nothing is
 * written to disk until the user confirms a password, and only a
 * user-initiated join arms that save at all (v8.7.7 rule). */
- (void)noteJoinSubmittedForEntry:(MWBNetworkEntry *)entry
                       passphrase:(nullable NSString *)pass {
    self.joinStartedAt = [NSDate timeIntervalSinceReferenceDate];
    self.joinInFlightUntil = self.joinStartedAt + 45.0;
    self.joinInFlightSsid = entry.ssid;
    self.joinWatchEntry = entry;
    self.joinWatchKey = pass;
    /* v8.7.14: fresh progress window for this join - previous attempts
     * must not leak their state or deauth into this one's report. */
    self.joinLastSeenState = 0xFF;
    self.joinDeauthReasonSeen = 0;
    self.lastJoinFailureNote = nil;
}

/* Drops the join watch - and with it the in-memory retry key. */
- (void)clearJoinFlightWatch {
    self.joinInFlightSsid = nil;
    self.joinWatchEntry = nil;
    self.joinWatchKey = nil;
    self.joinInFlightUntil = 0;
    self.joinStartedAt = 0;
}

/* Universal join monitor. Runs once per poll tick while a user join is
 * watched; returns YES when it owned the tick. Duties:
 *  1. Link-up confirmation - clears the watch, stamps the pending save.
 *  2. Live feedback - tooltip + menu line read Joining "<ssid>".
 *  3. Bounded retry - after the 45 s association window, re-submit the
 *     SAME user stream (same entry, same key) at most twice; then log
 *     the failure honestly and stop. The user decides what happens next.
 * A manual join without a remembered profile retries from the in-memory
 * key until the link comes up, the budget is spent, the app quits, or
 * another join replaces the watch. */
- (BOOL)monitorJoinFlight:(nullable MWBDriverStatus *)status {
    if (!self.joinInFlightSsid.length || !self.joinWatchEntry) return NO;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];

    if (status && status.driverReachable && status.linked) {
        if (!status.ssid.length || mwbPrintableSsidEqual(status.ssid, self.joinInFlightSsid)) {
            MWBLog(@"join monitor: link is up on %@ %ld s after submit%@",
                   self.joinInFlightSsid, (long)((now - self.joinStartedAt) + 0.5),
                   self.joinLastSeenState != 0xFF
                       ? [NSString stringWithFormat:@" (driver state %u: %@)",
                           (unsigned)self.joinLastSeenState,
                           [self nameForJoinState:self.joinLastSeenState]]
                       : @"");
            [self commitPendingNetworkSave]; /* v8.7.7: link exists - save now */
            [self clearJoinFlightWatch];
            self.joinAttemptFailures = 0;
        } else {
            MWBLog(@"join monitor: linked to %@ instead - dropping the watch for %@",
                   status.ssid, self.joinInFlightSsid);
            [self clearPendingNetworkSave];
            [self clearJoinFlightWatch];
        }
        return YES;
    }
    if (!status || !status.driverReachable) return YES; /* reopen path owns recovery */

    /* v8.7.14: live progress from the kext (net80211 state + beacon age,
     * driver 1.0.8 join-state OID). Every transition is logged, so the
     * app log shows exactly how far the association got: scanning ->
     * authenticating -> associating -> linked. A driver without the OID
     * keeps the time-window behaviour; the silent query never records
     * an error, so an older kext cannot flood this log. */
    uint32_t joinState = 0, beaconAge = 0;
    if ([self.driver queryJoinState:&joinState beaconAgeMs:&beaconAge]) {
        if (self.joinLastSeenState == 0xFF || joinState != self.joinLastSeenState) {
            self.joinLastSeenState = joinState;
            MWBLog(@"join progress for %@: %@ (state %u)%@",
                   self.joinInFlightSsid, [self nameForJoinState:joinState],
                   (unsigned)joinState,
                   beaconAge ? [NSString stringWithFormat:@" - beacons %u ms old",
                                (unsigned)beaconAge] : @"");
        }
    }
    /* A deauth that arrives during THIS join is kept for the failure
     * report (wrong password is the classic case: the AP kills the
     * 4-way handshake with reason 15/16). */
    uint32_t reason = [self.driver lastDeauthReason];
    if (reason) self.joinDeauthReasonSeen = reason;

    /* Inside the 45 s association window: hands off, keep waiting. */
    if (now < self.joinInFlightUntil) return YES;

    self.joinAttemptFailures++;
    if (self.joinAttemptFailures > 2) {
        /* Budget spent: the driver accepted the join but the association
         * never completed. Report exactly WHERE it died and stop - no
         * silent loop, no automatic anything. */
        NSString *why = [self joinFailureDiagnosis];
        MWBLog(@"join to %@ DID NOT COMPLETE %ld s after submit: %@",
               self.joinInFlightSsid, (long)((now - self.joinStartedAt) + 0.5), why);
        MWBLog(@"driver diagnostics at join failure: %@", [self.driver diagnosticSummary]);
        self.lastJoinFailureNote = [NSString stringWithFormat:
            @"Join to \"%@\" failed - %@", self.joinInFlightSsid, why];
        [self clearPendingNetworkSave];
        [self clearJoinFlightWatch];
        return YES;
    }

    MWBLog(@"join to %@ still not up %ld s after submit - re-submitting the same stream (attempt %ld)",
           self.joinInFlightSsid, (long)((now - self.joinStartedAt) + 0.5),
           (long)(self.joinAttemptFailures + 1));
    MWBLog(@"driver diagnostics at join stall: %@", [self.driver diagnosticSummary]);
    NSString *pass = self.joinWatchKey; /* session memory only */
    [self noteJoinSubmittedForEntry:self.joinWatchEntry passphrase:pass];
    NSString *detail = nil;
    if ([self.driver joinNetwork:self.joinWatchEntry passphrase:pass error:&detail]) {
        MWBLog(@"join re-submit for %@ -> ok", self.joinWatchEntry.ssid);
    } else {
        MWBLog(@"join re-submit for %@ -> failed (%@)", self.joinWatchEntry.ssid,
               detail ?: @"?");
    }
    return YES;
}

#pragma mark Startup auto-rejoin (v8.7.17)

/* The one bounded piece of automatic joining this app ever does, and only
 * because the user asked for it back (2026-11-18: "after a reboot, the
 * application needs to automatically recognize the previously saved
 * network"). Rules:
 *  - armed exactly once, at launch, only when a saved profile exists;
 *  - fires only when a survey actually sees the SSID (never a blind
 *    submit against a dead target), the driver is reachable, the link
 *    is down and no other join is in flight;
 *  - the join itself is the manual path: submit + monitor + 45 s window
 *    + at most two re-submits + honest failure - no new machinery;
 *  - stands down the moment the user picks or forgets a network;
 *  - gives up after five surveys never saw it (~100 s of the 20 s
 *    freshness cadence) and says so out loud;
 *  - v8.8.4: a mid-session drop of a link that lived 30 s or more re-arms
 *    it (armAutoRejoinAfterDrop:, max 6 per rolling hour); flaps stay manual. */
- (void)maybeFireStartupAutoRejoinWithRecords:(NSArray<MWBNetworkEntry *> *)records {
    NSString *ssid = self.autoRejoinArmedSsid;
    if (!ssid.length) return;
    if (self.userDisconnected) return;      /* the user pressed Disconnect: stay disconnected */
    if (![self.profiles hasProfileForSsid:ssid]) {
        /* Forgot (or the store vanished) between launch and now. */
        [self standDownStartupAutoRejoin:@"the saved profile is gone"];
        return;
    }
    [self.stateLock lock];
    MWBDriverStatus *status = self.lastStatus;
    [self.stateLock unlock];
    if (status && status.linked) {
        /* Something linked already - a manual join won the race. */
        [self standDownStartupAutoRejoin:@"a link is already up"];
        return;
    }
    if (self.joinInFlightSsid.length) {
        /* The user's own join is working - never fight it for the radio. */
        [self standDownStartupAutoRejoin:@"your manual join is already in flight"];
        return;
    }
    if (!status || !status.driverReachable) return; /* dongle not up yet - keep waiting */
    /* v8.7.19: let the radio settle before the first join of this driver
     * instance. Deferring does NOT count toward the five-survey give-up. */
    {
        NSTimeInterval since = self.driverReachableSince;
        NSTimeInterval age = since > 0 ? [NSDate timeIntervalSinceReferenceDate] - since : 0;
        if (since <= 0 || age < kAutoRejoinSettleSeconds) {
            if (!self.autoRejoinSettleLogged) {
                self.autoRejoinSettleLogged = YES;
                MWBLog(@"startup auto-rejoin: waiting %.0f s for the dongle to settle before joining \"%@\"",
                       kAutoRejoinSettleSeconds, ssid);
                /* 8.7.21: do not wait for the 20 s survey tick - survey again
                 * as soon as the settle time is over so the join fires then. */
                __weak typeof(self) weakSelf = self;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                (int64_t)((kAutoRejoinSettleSeconds + 0.5) * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    typeof(self) strongSelf = weakSelf;
                    if (strongSelf && strongSelf.autoRejoinArmedSsid.length) [strongSelf rescanNow:nil];
                });
            }
            return;
        }
    }
    self.autoRejoinSettleLogged = NO;
    MWBNetworkEntry *found = nil;
    for (MWBNetworkEntry *entry in records) {
        if (entry.joinable && mwbPrintableSsidEqual(entry.ssid, ssid)) {
            found = entry;
            break;
        }
    }
    if (!found) {
        self.autoRejoinScansWaited++;
        if (self.autoRejoinScansWaited >= 5) {
            NSString *why = [NSString stringWithFormat:
                @"the network never appeared in %ld scans after the restart",
                (long)self.autoRejoinScansWaited];
            MWBLog(@"startup auto-rejoin gave up on %@ - %@; pick it in Networks to connect",
                   ssid, why);
            self.lastJoinFailureNote = [NSString stringWithFormat:
                @"Auto-rejoin to \"%@\" stopped - %@ - pick it in Networks",
                ssid, why];
            self.autoRejoinArmedSsid = nil;
            self.autoRejoinScansWaited = 0;
        }
        return; /* not seen yet - the 20 s freshness rescan keeps looking */
    }
    /* Found: consume the arm BEFORE submitting so this fires once. */
    self.autoRejoinArmedSsid = nil;
    self.autoRejoinScansWaited = 0;
    NSString *pass = [self.profiles passphraseForSsid:ssid];
    MWBLog(@"startup auto-rejoin: \"%@\" is in the survey - joining with the saved password%@",
           ssid, pass.length ? @"" : @" (open network, no key)");
    /* The same selection side effects a menu click has: pinned on top,
     * saved row with the lock, and the link-up commit re-stamps the
     * profile with the live auth/channel from this survey. */
    [self markActiveSsid:ssid];
    [self markKnownSsid:ssid];
    [self armPendingNetworkSaveForEntry:found passphrase:pass];
    [self submitAutoRejoin:found passphrase:pass];
}

/* The auto-rejoin's own submit: identical to submitJoin minus the modal
 * failure alert - at login time nobody may be there to click it, and a
 * failed submit is already logged and shown on the menu line. */
- (void)submitAutoRejoin:(MWBNetworkEntry *)entry passphrase:(nullable NSString *)pass {
    /* Arm the join watch BEFORE the driver call (same rule as
     * submitJoin) so the monitor owns the outcome: link-up confirmation,
     * live progress, the two bounded re-submits, the honest failure. */
    [self noteJoinSubmittedForEntry:entry passphrase:pass];
    NSString *detail = nil;
    BOOL ok = [self.driver joinNetwork:entry passphrase:pass error:&detail];
    MWBLog(@"auto-rejoin submit for %@ -> %@%@", entry.ssid, ok ? @"ok" : @"failed",
           detail ? [NSString stringWithFormat:@" (%@)", detail] : @"");
    if (ok) {
        self.joinAttemptFailures = 0;
    } else {
        /* A rejected submit is a REAL failure - log it, show it, stop.
         * No ladder of our own: the monitor only handles an accepted but
         * unconverged join, and this one never started. */
        [self clearPendingNetworkSave];
        [self clearJoinFlightWatch];
        self.lastJoinFailureNote = [NSString stringWithFormat:
            @"Auto-rejoin to \"%@\" failed - %@ - pick it in Networks to connect",
            entry.ssid, detail ?: @"the driver rejected the association stream"];
    }
}

- (void)standDownStartupAutoRejoin:(NSString *)reason {
    NSString *ssid = self.autoRejoinArmedSsid;
    if (!ssid.length) return;
    self.autoRejoinArmedSsid = nil;
    self.autoRejoinScansWaited = 0;
    MWBLog(@"startup auto-rejoin stood down for %@ - %@", ssid, reason);
}

#pragma mark Join + link diagnostics

/* v8.7.14: human names for the net80211 station states the kext's
 * join-state OID reports (driver 1.0.8). */
- (NSString *)nameForJoinState:(uint32_t)state {
    switch (state) {
        case 0:  return @"idle";
        case 1:  return @"scanning for the network";
        case 2:  return @"authenticating";
        case 3:  return @"associating / WPA handshake";
        case 4:  return @"linked";
        default: return [NSString stringWithFormat:@"unknown state %u", (unsigned)state];
    }
}

/* v8.7.14: the honest end-of-join report. Names the furthest state the
 * association reached and any deauth the AP sent during the attempt -
 * the two facts that separate "the driver never found the network"
 * from "the AP refused the handshake". */
- (NSString *)joinFailureDiagnosis {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    switch (self.joinLastSeenState) {
        case 0xFF:
            [parts addObject:@"the driver never reported any association progress"];
            break;
        case 4:
            [parts addObject:@"the station reached RUN but the link never arrived here"];
            break;
        case 3:
            [parts addObject:@"the AP accepted the association but the WPA 4-way handshake never completed"];
            if (self.joinDeauthReasonSeen) {
                [parts addObject:@"if the password has a typo the AP ends the handshake exactly like this - retype it carefully"];
            }
            break;
        case 2:
            [parts addObject:@"the AP never answered the authentication request"];
            break;
        case 1:
            [parts addObject:@"the driver never found or locked onto the network (still scanning - check the AP is up and the dongle is in range)"];
            break;
        default:
            [parts addObject:[NSString stringWithFormat:
                @"progress stopped in driver state %u (%@)",
                (unsigned)self.joinLastSeenState,
                [self nameForJoinState:self.joinLastSeenState]]];
            break;
    }
    if (self.joinDeauthReasonSeen) {
        [parts addObject:[NSString stringWithFormat:
            @"during the attempt the AP sent deauth reason %u (%@)",
            (unsigned)self.joinDeauthReasonSeen,
            [self decodeDeauthReason:self.joinDeauthReasonSeen]]];
    }
    [parts addObject:@"pick the network in Networks to try again"];
    return [parts componentsJoinedByString:@"; "];
}

/* v8.7.3 (declared since that build, IMPLEMENTED in v8.7.14: the
 * compiler warned about the missing definition and the call below ran
 * on every drop - an unrecognized-selector crash waiting for a drop).
 * v8.7.3 rule: the registry value is sampled at link-up; a DIFFERENT
 * value at drop time means a deauth/disassoc arrived while the link
 * lived - the AP ended it. An unchanged value means no deauth was
 * recorded - the station was reset locally (USB hiccup, quiesce,
 * sleep). */
/* v8.8.4: re-arm the same bounded auto-rejoin the startup uses (it fires when
 * a survey sees the saved network, runs the manual join path with its
 * monitor, and stands down when the user picks or forgets a network).
 * Bounded: at most 6 per rolling hour so an AP that keeps dropping us never
 * turns this into a join loop. Flaps (link up under 30 s) stay manual. */
- (void)armAutoRejoinAfterDrop:(NSTimeInterval)now {
    if (self.autoRejoinArmedSsid.length || self.joinInFlightSsid.length || self.userDisconnected) return;
    NSString *ssid = [self.profiles mostRecentlyUsedSsid];
    if (!ssid.length || ![self.profiles hasProfileForSsid:ssid]) return;
    if (self.dropRejoinWindowStart <= 0 || now - self.dropRejoinWindowStart > 3600.0) {
        self.dropRejoinWindowStart = now;
        self.dropRejoinsUsed = 0;
    }
    if (self.dropRejoinsUsed >= 6) {
        MWBLog(@"link dropped again - auto-rejoin budget used up for this hour; use Rejoin in the menu");
        return;
    }
    ++self.dropRejoinsUsed;
    self.autoRejoinArmedSsid = ssid;
    self.autoRejoinScansWaited = 0;
    MWBLog(@"link dropped mid-session - auto-rejoin armed for \"%@\" (%ld/6 this hour)",
           ssid, (long)self.dropRejoinsUsed);
    /* v8.8.4: field log 2026-11-22 11:06: the survey taken right after a drop
     * sees only 4-6 networks (the radio has just been reset), so waiting for
     * a survey that shows the network cost ~25 s, while the menu's Rejoin
     * connects in 1-3 s. Join directly 3 s after the drop - the same call
     * the Rejoin button makes - and keep the survey path as the fallback if
     * that join does not bring the link up within 60 s. */
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (strongSelf) [strongSelf directRejoinAfterDrop:ssid];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf.stateLock lock];
        MWBDriverStatus *st = strongSelf.lastStatus;
        [strongSelf.stateLock unlock];
        if (st && st.driverReachable && !st.linked && !strongSelf.joinInFlightSsid.length &&
            !strongSelf.autoRejoinArmedSsid.length &&
            [strongSelf.profiles hasProfileForSsid:ssid]) {
            strongSelf.autoRejoinArmedSsid = ssid;
            strongSelf.autoRejoinScansWaited = 0;
            MWBLog(@"direct rejoin did not bring the link up - waiting for a survey that sees \"%@\"", ssid);
        }
    });
}

/* v8.8.4: the direct step of the mid-session rejoin. Only runs while the
 * arm set by armAutoRejoinAfterDrop: is still pending (a survey that already
 * saw the network consumed it and joined), the driver is up, nothing is
 * linked and no join is in flight. */
- (void)directRejoinAfterDrop:(NSString *)ssid {
    if (!self.autoRejoinArmedSsid.length ||
        !mwbPrintableSsidEqual(self.autoRejoinArmedSsid, ssid)) return;
    if (self.joinInFlightSsid.length) return;
    if (![self.profiles hasProfileForSsid:ssid]) return;
    [self.stateLock lock];
    MWBDriverStatus *status = self.lastStatus;
    [self.stateLock unlock];
    if (!status || !status.driverReachable || status.linked) return;
    self.autoRejoinArmedSsid = nil;
    self.autoRejoinScansWaited = 0;
    NSString *pass = [self.profiles passphraseForSsid:ssid];
    MWBLog(@"mid-session auto-rejoin: joining \"%@\" directly with the saved password%@",
           ssid, pass.length ? @"" : @" (open network, no key)");
    MWBNetworkEntry *target = [[MWBNetworkEntry alloc] initWithSsid:ssid
                                                            authMode:[self.profiles authModeForSsid:ssid]
                                                      needsPassphrase:(pass.length > 0)];
    [self markActiveSsid:ssid];
    [self markKnownSsid:ssid];
    [self armPendingNetworkSaveForEntry:target passphrase:pass];
    [self submitAutoRejoin:target passphrase:pass];
}

- (NSString *)linkDropReasonNote {
    uint32_t reason = [self.driver lastDeauthReason];
    if (reason && reason != self.deauthReasonAtLinkUp) {
        return [NSString stringWithFormat:@"- the AP ended it (deauth reason %u: %@)",
                (unsigned)reason, [self decodeDeauthReason:reason]];
    }
    return @"- no deauth recorded (local reset)";
}

- (NSString *)decodeDeauthReason:(uint32_t)reason {
    switch (reason) {
        case 1:  return @"unspecified";
        case 2:  return @"previous authentication no longer valid";
        case 3:  return @"station leaving / deauthenticated";
        case 4:  return @"inactivity";
        case 5:  return @"AP cannot handle all associated stations";
        case 6:  return @"class 2 frame from unauthenticated station";
        case 7:  return @"class 3 frame from unassociated station";
        case 8:  return @"station leaving (disassociated)";
        case 15: return @"4-way handshake timeout - wrong password is the most common cause";
        case 16: return @"group key handshake timeout";
        case 23: return @"802.1X authentication failed";
        case 34: return @"AP kicked the station (transition or low-ack policy)";
        default: return [NSString stringWithFormat:@"reason %u", (unsigned)reason];
    }
}

#pragma mark NSMenuDelegate

/* The main menu and the collapsed Networks submenu rebuild independently:
 * opening either refreshes it from the latest snapshot. Nothing here ever
 * opens or expands a menu programmatically, so clicking anywhere outside
 * the status item dismisses the menu and it stays closed until the user
 * clicks the icon again. */
- (void)menuNeedsUpdate:(NSMenu *)menu {
    @try {
        if (menu == self.networksSubmenu) {
            [self rebuildNetworksSubmenu:menu];
        } else {
            [self rebuildMainMenu];
        }
    } @catch (NSException *exception) {
        MWBLog(@"menu exception contained: %@ (%@)", exception.name, exception.reason);
    }
}

- (void)menuDidClose:(NSMenu *)menu {
    if (menu == self.menu) self.networksExpanded = NO; /* always reopens collapsed */
}

- (void)rebuildMainMenu {
    NSMenu *menu = self.menu;
    if (!menu) return;
    while (menu.numberOfItems > 0) [menu removeItemAtIndex:0];

    [self.stateLock lock];
    MWBDriverStatus *status = self.lastStatus;
    BOOL scanning = self.scanning;
    [self.stateLock unlock];

    /* 1. Status lines. */
    NSMenuItem *statusItem = [[NSMenuItem alloc] initWithTitle:[self statusLine:status]
                                                        action:nil keyEquivalent:@""];
    statusItem.tag = kTagStatusLine;
    statusItem.enabled = NO;
    [menu addItem:statusItem];
    if (status && status.driverReachable && status.linked && !self.userDisconnected) {
        NSMenuItem *meterItem = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
        MWBSignalMeterView *meter = [[MWBSignalMeterView alloc] initWithFrame:NSMakeRect(0, 0, 240, 38)];
        meter.percent = status.rssiPercent;
        meterItem.view = meter;
        meterItem.enabled = NO;
        [menu addItem:meterItem];
    }
    if (!status || !status.driverReachable) {
        NSMenuItem *detailItem = [[NSMenuItem alloc] initWithTitle:[self statusDetailLine:status]
                                                            action:nil keyEquivalent:@""];
        detailItem.enabled = NO;
        [menu addItem:detailItem];
    } else if (scanning) {
        NSMenuItem *scanItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Scanning…", nil)
                                                          action:nil keyEquivalent:@""];
        scanItem.tag = kTagScanningLine;
        scanItem.enabled = NO;
        [menu addItem:scanItem];
    }

    /* Connect / Disconnect: ONE item at the top that changes with the state, like RTLWiFiBar
     * ("Disconnect" while linked or joining, "Connect" otherwise). Always enabled: with no saved
     * network, or with the dongle not ready, pressing Connect says what to do instead of being grey. */
    {
        BOOL linkedNow = (status != nil && status.driverReachable && status.linked);
        BOOL joining = (self.joinInFlightSsid.length > 0);
        NSMenuItem *toggle = [[NSMenuItem alloc]
            initWithTitle:((linkedNow || joining) ? NSLocalizedString(@"Disconnect", nil)
                                                  : NSLocalizedString(@"Connect", nil))
                   action:@selector(toggleConnectNow:) keyEquivalent:@""];
        toggle.target = self;
        toggle.enabled = YES;
        [menu addItem:toggle];
    }

    /* 2. Networks: collapsed row with a chevron. Clicking it unfolds the
     *    list inside this same menu (no side window); the menu always
     *    reopens collapsed and closes on any outside click. */
    [menu addItem:[NSMenuItem separatorItem]];
    self.networksSubmenu = nil;
    self.networksInlineCount = 0;
    NSMenuItem *header = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Networks", nil) action:nil keyEquivalent:@""];
    header.tag = kTagNetworksMenu;
    MWBDisclosureRow *row = [[MWBDisclosureRow alloc] initWithFrame:NSMakeRect(0, 0, 260, 22)];
    row.expanded = self.networksExpanded;
    __weak typeof(self) weakSelf = self;
    __weak MWBDisclosureRow *weakRow = row;
    row.onClick = ^{ [weakSelf toggleNetworksInline:weakRow]; };
    header.view = row;
    [menu addItem:header];
    if (self.networksExpanded) [self insertNetworksInlineAfterHeader];

    /* 3. Actions. Rescan stays enabled even while unplugged: it retries
     *    the connection first, so it doubles as a manual "find the dongle". */
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *rescan = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Rescan Now", nil)
                                                    action:@selector(rescanNow:) keyEquivalent:@""];
    rescan.target = self;
    rescan.tag = kTagRescan;
    rescan.enabled = YES;
    [menu addItem:rescan];

    /* v8.7.17: profiles persist across restarts now, so the saved network
     * is pinned again at launch and reconnects by itself (one bounded
     * auto-rejoin, armed at launch). Rejoin stays as the USER's button
     * for every other case - a mid-session drop, an auto-rejoin that
     * gave up: a click, never an automatic action. Forget removes the
     * profile, the pin and the persistence. */
    NSString *forgetTarget = self.savedSsid;
    if (forgetTarget.length) {
        NSMenuItem *forget = [[NSMenuItem alloc] initWithTitle:
            [NSString stringWithFormat:NSLocalizedString(@"Forget \"%@\"", nil), forgetTarget]
            action:@selector(forgetNetwork:) keyEquivalent:@""];
        forget.target = self;
        forget.tag = kTagForget;
        forget.enabled = YES;
        [menu addItem:forget];
    }

    /* 4. Standard items. */
    [menu addItem:[NSMenuItem separatorItem]];
    /* v8.7.8: "Enable Driver at Boot" is gone from the menu entirely, and
     * the app never runs the osascript boot setup (user request). The PKG
     * installer already loads the driver at boot - the app has no job
     * there and never asks for the admin password. */

    /* v8.7.7: "Copy Diagnostics" removed - Reveal Log opens the very same
     * log file, so the duplicate item is gone. */
    NSMenuItem *revealLog = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Reveal Log", nil)
                                                       action:@selector(revealLog:) keyEquivalent:@""];
    revealLog.target = self;
    revealLog.enabled = YES;
    [menu addItem:revealLog];

    NSMenuItem *about = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"About MTUSBWiFiBar", nil)
                                                   action:@selector(showAbout:) keyEquivalent:@""];
    about.target = self;
    about.tag = kTagAbout;
    about.enabled = YES;
    [menu addItem:about];

    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Quit MTUSBWiFiBar", nil)
                                                  action:@selector(quitApp:) keyEquivalent:@""];
    quit.target = self;
    quit.tag = kTagQuit;
    quit.enabled = YES;
    [menu addItem:quit];
}

- (void)insertNetworksInlineAfterHeader {
    NSMenu *menu = self.menu;
    NSInteger idx = [menu indexOfItemWithTag:kTagNetworksMenu];
    if (!menu || idx < 0) return;
    NSMenu *tmp = [[NSMenu alloc] initWithTitle:@"tmp"];
    tmp.autoenablesItems = NO;
    [self appendNetworksToMenu:tmp];
    NSInteger n = 0;
    while (tmp.numberOfItems > 0) {
        NSMenuItem *it = [tmp itemAtIndex:0];
        [tmp removeItemAtIndex:0];
        [menu insertItem:it atIndex:idx + 1 + n];
        n++;
    }
    self.networksInlineCount = n;
}

- (void)toggleNetworksInline:(MWBDisclosureRow *)row {
    @try {
        NSMenu *menu = self.menu;
        NSInteger idx = [menu indexOfItemWithTag:kTagNetworksMenu];
        if (!menu || idx < 0) return;
        self.networksExpanded = !self.networksExpanded;
        row.expanded = self.networksExpanded;
        if (self.networksExpanded) {
            [self insertNetworksInlineAfterHeader];
        } else {
            for (NSInteger i = 0; i < self.networksInlineCount; i++) {
                if (idx + 1 < menu.numberOfItems) [menu removeItemAtIndex:idx + 1];
            }
            self.networksInlineCount = 0;
        }
    } @catch (NSException *exception) {
        MWBLog(@"networks toggle exception contained: %@ (%@)", exception.name, exception.reason);
    }
}

/* Contents of the collapsed Networks submenu: the active network pinned on
 * top (grey Wi-Fi icon left, white lock right - the lock ONLY on the known,
 * activated network), then the remaining scan results without any lock. */
- (void)rebuildNetworksSubmenu:(NSMenu *)subnet {
    if (!subnet) return;
    while (subnet.numberOfItems > 0) [subnet removeItemAtIndex:0];
    [self appendNetworksToMenu:subnet];
}

- (void)appendNetworksToMenu:(NSMenu *)subnet {
    if (!subnet) return;

    [self.stateLock lock];
    MWBDriverStatus *status = self.lastStatus;
    NSArray<MWBNetworkEntry *> *networks = self.lastNetworks;
    BOOL scanning = self.scanning;
    [self.stateLock unlock];

    NSArray<MWBNetworkEntry *> *sorted = [networks sortedArrayUsingComparator:
        ^NSComparisonResult(MWBNetworkEntry *a, MWBNetworkEntry *b) {
            if (a.joinable != b.joinable) return a.joinable ? NSOrderedAscending : NSOrderedDescending;
            return b.rssiPercent - a.rssiPercent;
        }];

    /* The active network: the link target while connected, otherwise the
     * network the user selected in this session (pinned for one click
     * Rejoin / Forget - it never joins by itself). */
    NSString *activeSsid = nil;
    if (status.linked && status.ssid.length) activeSsid = status.ssid;
    else if (self.savedSsid.length) activeSsid = self.savedSsid;

    NSString *activeTitle = nil;
    if (activeSsid) activeTitle = [self activeRowTitleForSsid:activeSsid status:status];

    /* Size the pinned row so its right-edge lock lines up with the rest of
     * the collapsed menu. */
    CGFloat rowWidth = [self submenuRowWidthForTitles:
        [self titlesForSubmenuRows:sorted excluding:activeSsid fallbackTitle:activeTitle]];

    BOOL pinnedKnown = activeSsid && [self isKnownSsid:activeSsid];
    if (activeSsid) {
        NSMenuItem *pinned = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
        pinned.view = [self activeNetworkRowForSsid:activeSsid
                                             status:status
                                             locked:pinnedKnown
                                             width:rowWidth];
        pinned.enabled = NO;
        [subnet addItem:pinned];
    }

    NSInteger shown = 0;
    for (MWBNetworkEntry *entry in sorted) {
        if (activeSsid && mwbPrintableSsidEqual(entry.ssid, activeSsid)) continue;
        /* v8.7.10: 15 hid real APs - the 8.7.9 field scan saw 18 networks
         * and the user could not reach theirs in the list. macOS scrolls a
         * long submenu; 40 keeps every scan result clickable. */
        if (shown >= 40) break;
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[self titleForEntry:entry]
                                                      action:@selector(joinFromMenu:)
                                               keyEquivalent:@""];
        item.target = self;
        item.tag = kTagNetworkBase + shown;
        item.representedObject = entry;
        item.enabled = entry.joinable;
        [subnet addItem:item];
        shown++;
    }

    if (!activeSsid && !shown) {
        NSMenuItem *emptyItem = [[NSMenuItem alloc] initWithTitle:
            scanning ? NSLocalizedString(@"Scanning…", nil) : NSLocalizedString(@"No networks found", nil)
                                                      action:nil keyEquivalent:@""];
        emptyItem.enabled = NO;
        [subnet addItem:emptyItem];
    }
}

- (NSArray<NSString *> *)titlesForSubmenuRows:(NSArray<MWBNetworkEntry *> *)entries
                                    excluding:(NSString *)activeSsid
                                fallbackTitle:(NSString *)fallback {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    if (fallback.length) [titles addObject:fallback];
    NSInteger shown = 0;
    for (MWBNetworkEntry *entry in entries) {
        if (activeSsid && mwbPrintableSsidEqual(entry.ssid, activeSsid)) continue;
        if (shown >= 40) break; /* v8.7.10: width parity with the list cap */
        [titles addObject:[self titleForEntry:entry]];
        shown++;
    }
    return titles;
}

- (CGFloat)submenuRowWidthForTitles:(NSArray<NSString *> *)titles {
    NSFont *font = [NSFont menuFontOfSize:13];
    CGFloat widest = 0.0;
    for (NSString *title in titles) {
        CGFloat w = [title sizeWithAttributes:@{NSFontAttributeName: font}].width;
        if (w > widest) widest = w;
    }
    /* Item padding + icon gutter headroom; never narrower than a compact
     * default so the pinned row keeps its proportions. */
    return MAX(240.0, ceil(widest) + 44.0);
}

- (NSString *)activeRowTitleForSsid:(NSString *)ssid
                             status:(nullable MWBDriverStatus *)status {
    if (status.linked && mwbPrintableSsidEqual(status.ssid, ssid)) {
        return [NSString stringWithFormat:NSLocalizedString(@"%@ - %d dBm, ch %u", nil),
                ssid, status.rssiPercent / 2 - 100, (unsigned)status.channel];
    }
    /* "saved" only when a remembered profile exists; a merely selected
     * network reads "selected" so it never masquerades as saved. */
    return [NSString stringWithFormat:@"%@ - %@", ssid,
            [self isKnownSsid:ssid] ? NSLocalizedString(@"saved", nil) : NSLocalizedString(@"selected", nil)];
}

- (BOOL)isKnownSsid:(NSString *)ssid {
    /* v8.7.9: printable-prefix membership - a padded survey record must
     * still recognize the remembered network. */
    if (!ssid.length) return NO;
    for (NSString *known in self.knownSsids) {
        if (mwbPrintableSsidEqual(known, ssid)) return YES;
    }
    return NO;
}

/* The active row: grey Wi-Fi icon on the left, network title, and the
 * white lock on the right ONLY when this network is the known, activated
 * one. Display-only (enabled = NO), so it never highlights. */
- (nullable NSView *)activeNetworkRowForSsid:(NSString *)ssid
                                      status:(nullable MWBDriverStatus *)status
                                      locked:(BOOL)locked
                                      width:(CGFloat)width {
    NSView *row = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, 22)];

    NSImageView *wifi = [[NSImageView alloc] initWithFrame:NSMakeRect(6, 3, 16, 16)];
    wifi.image = [MWBSignalIcon menuWifiIcon];
    [row addSubview:wifi];

    /* Hand-built label: the AppKit class factory
     * +[NSTextField labelTextFieldWithString:] is no longer declared by the
     * macOS 26 SDK, so recreate the exact label appearance it produced
     * (editable off, selectable off, no bezel, no background). This compiles
     * against every SDK from 10.7 to current. */
    NSTextField *label = [[NSTextField alloc] initWithFrame:
        NSMakeRect(28, 3, width - 28 - 26, 16)];
    label.editable = NO;
    label.selectable = NO;
    label.bezeled = NO;
    label.bordered = NO;
    label.drawsBackground = NO;
    label.stringValue = [self activeRowTitleForSsid:ssid status:status];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.usesSingleLineMode = YES;
    label.font = [NSFont menuFontOfSize:13];
    [row addSubview:label];

    NSImageView *lock = [[NSImageView alloc] initWithFrame:NSMakeRect(width - 22, 3, 16, 16)];
    if (locked) lock.image = [MWBSignalIcon menuLockIcon];
    [row addSubview:lock];

    return row;
}

- (NSString *)statusLine:(nullable MWBDriverStatus *)status {
    if (!status || !status.driverReachable) {
        /* v8.7.7: the menu says the truth - "Unplugged" was wrong while the
         * dongle sat on USB with the driver never loaded (that state read
         * as "Unplugged" for nine minutes in the 18:06 field log). */
        if ([MWBDriverClient mtkUsbDonglePresent]) return NSLocalizedString(@"Dongle on USB - driver not loaded", nil);
        return NSLocalizedString(@"Dongle: Unplugged", nil);
    }
    if (self.scanning && !status.linked) return NSLocalizedString(@"Scanning…", nil);
    if (status.linked) {
        return [NSString stringWithFormat:NSLocalizedString(@"%@ - %d dBm, channel %u", nil),
                status.ssid ?: NSLocalizedString(@"Connected", nil), status.rssiPercent / 2 - 100,
                (unsigned)status.channel];
    }
    /* Live join feedback (v8.7.1) replaces the removed modal alert: the
     * line is re-read every time the menu opens. */
    if (self.joinInFlightSsid.length) {
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (self.joinAttemptFailures > 0) {
            return [NSString stringWithFormat:NSLocalizedString(@"Joining \"%@\" - no link, retrying (attempt %ld)", nil),
                    self.joinInFlightSsid, (long)(self.joinAttemptFailures + 1)];
        }
        return [NSString stringWithFormat:NSLocalizedString(@"Joining \"%@\" - %ld s", nil),
                self.joinInFlightSsid, (long)((now - self.joinStartedAt) + 0.5)];
    }
    /* v8.7.14: the honest failure report stays on the menu until the
     * next join or the next link replaces it. */
    if (self.lastJoinFailureNote.length) return self.lastJoinFailureNote;
    /* v8.7.11: the boot wedge deserves its own honest line, not a fake
     * "Dongle ready" while every scan is refused with 0xe00002d8. Cleared
     * by the first successful scan trigger (driver recovered, kext 1.0.7
     * boot-rescue re-plug worked, or the user replugged). */
    if (self.wedgedNoticeShown && !status.linked) {
        return NSLocalizedString(@"Adapter chip did not start - re-plug it once (driver retrying)", nil);
    }
    return NSLocalizedString(@"Dongle ready - not connected", nil);
}

- (NSString *)statusDetailLine:(nullable MWBDriverStatus *)status {
    if (!status) return NSLocalizedString(@"Driver not reachable", nil);
    return status.lastError.length ? status.lastError : NSLocalizedString(@"Driver not reachable", nil);
}

- (NSString *)titleForEntry:(MWBNetworkEntry *)entry {
    NSString *name = entry.ssid.length ? entry.ssid : NSLocalizedString(@"(hidden)", nil);
    if (entry.joinable) {
        /* The checkmark marks a REMEMBERED network only - a merely selected
         * one must never read as "saved" (field complaint v8.6). v8.7.17:
         * profiles persist across restarts, so ANY saved profile counts,
         * not just this session's active pick. */
        BOOL remembered = [self isKnownSsid:entry.ssid];
        return [NSString stringWithFormat:@"%@  (%@, ch %u, %d dBm)%@",
                name, entry.securityLabel, (unsigned)entry.channel,
                entry.rssiDbm,
                remembered ? @"  ✓" : @""];
    }
    return [NSString stringWithFormat:@"%@  (%@)", name, entry.securityLabel];
}

#pragma mark Actions

- (void)rescanNow:(nullable NSMenuItem *)sender {
    (void)sender;
    MWBLog(@"rescan requested");
    self.driver.logNextSurvey = YES;
    dispatch_async(self.workQueue, ^{
        if (![self.driver isConnected]) {
            NSString *detail = nil;
            if (![self.driver openConnection:&detail]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self alert:NSLocalizedString(@"Driver not reachable", nil) text:detail ?: NSLocalizedString(@"No RT2870USBWirelessDriver service found. Load MTUSBLegacy and the RT2870 driver, or plug the dongle in.", nil)];
                });
                return;
            }
        }
        [self performScan];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.menu update];
        });
    });
}

- (void)joinFromMenu:(NSMenuItem *)sender {
    MWBNetworkEntry *entry = sender.representedObject;
    if (!entry || !entry.joinable) {
        /* v8.7.10: never swallow a click silently again. The 8.7.9 field
         * session shows a two-minute gap with no join submit and no log
         * line - the user read that as "the app only say selected". A
         * click that cannot join must at least tell the log why. */
        MWBLog(@"menu click ignored - \"%@\" has no joinable scan record",
               entry.ssid ?: @"(no scan record)");
        return;
    }
    if (![self.driver isConnected]) {
        [self alert:NSLocalizedString(@"Driver not reachable", nil) text:NSLocalizedString(@"No user client connection. Rescan and try again.", nil)];
        return;
    }

    /* v8.7.17: the user is joining a network themselves - the armed
     * startup auto-rejoin stands down immediately (same network: the
     * manual join is doing the job; different network: the user chose). */
    if (self.autoRejoinArmedSsid.length) {
        [self standDownStartupAutoRejoin:
            mwbPrintableSsidEqual(entry.ssid, self.autoRejoinArmedSsid)
                ? @"you picked the same network yourself"
                : @"you picked a different network"];
    }

    NSString *pass = nil;
    if (entry.needsPassphrase) {
        /* v8.7.7 (the user's rule): selecting a secured network ALWAYS
         * opens the password prompt - the connection is established here,
         * with the password typed in the open, never from a silently
         * reused profile. */
        pass = [self promptPassphrase:entry.ssid];
        if (!pass) { /* cancelled */
            MWBLog(@"password prompt cancelled for %@", entry.ssid);
            return;
        }
        /* v8.7.10 (the user's demand: "SAVE IS GONE we have in earlier
         * build"): the profile is written the moment the password is
         * confirmed - exactly the earlier-build behaviour - NOT only after
         * the link comes up. The v8.7.7 link-up gate turned every
         * association hiccup into a permanent dead "selected" state: no
         * profile, no Rejoin, only Forget. Saving on confirm makes the
         * network read "saved" immediately and keeps Forget available; a
         * wrong password is overwritten by retyping it or removed with
         * Forget. v8.7.17: the profile now PERSISTS - the launch reset is
         * gone, and the most recently used saved network is re-pinned and
         * auto-rejoined once after the next restart. The link-up commit
         * below stays as the confirmation stamp. */
        [self.profiles rememberNetwork:entry.ssid
                             passphrase:pass
                               authMode:entry.authMode
                                channel:entry.channel];
        [self markKnownSsid:entry.ssid];
    }
    /* Selecting a network makes it the active one: pinned on top of the
     * collapsed menu for this session. Nothing joins automatically -
     * the submit below is the user's own click (v8.7.13). */
    [self armPendingNetworkSaveForEntry:entry passphrase:pass];
    [self markActiveSsid:entry.ssid];
    [self submitJoin:entry passphrase:pass];
}

- (void)markKnownSsid:(NSString *)ssid {
    if (!ssid.length || [self.knownSsids containsObject:ssid]) return;
    self.knownSsids = [self.knownSsids arrayByAddingObject:ssid];
}

- (void)markActiveSsid:(NSString *)ssid {
    if (!ssid.length) return;
    /* v8.7.13: session memory only. The pin is never written to
     * NSUserDefaults anymore - the launch reset removes the key, so no
     * selection can survive a restart. */
    self.savedSsid = ssid;
}

/* v8.7.10: a manual join writes the profile at password-confirm time
 * (joinFromMenu:). The armed pending save stays as the link-up
 * confirmation stamp: when the monitor sees the link it stamps the same
 * values again and logs "connection established". Rejoin never arms it -
 * it consumes what the user established. v8.7.13: everything here lives
 * for the current session only; the launch reset wipes Profiles.plist.
 * The password lands in the app's own profile file, never the Keychain. */
- (void)armPendingNetworkSaveForEntry:(MWBNetworkEntry *)entry
                            passphrase:(nullable NSString *)pass {
    self.pendingSaveSsid = entry.ssid ?: @"";
    self.pendingSavePass = pass ?: @"";
    self.pendingSaveAuth = entry.authMode;
    self.pendingSaveChannel = entry.channel;
}

- (void)commitPendingNetworkSave {
    if (!self.pendingSaveSsid.length) return;
    NSString *ssid = self.pendingSaveSsid;
    [self.profiles rememberNetwork:ssid
                        passphrase:self.pendingSavePass
                          authMode:self.pendingSaveAuth
                           channel:self.pendingSaveChannel];
    [self markKnownSsid:ssid];
    [self markActiveSsid:ssid];
    self.rescueRejoinsUsed = 0; /* v8.8.3: a good link earns a fresh rescue budget */
    MWBLog(@"connection established - network \"%@\" saved (the app reconnects to it by itself after a restart; Forget removes it)", ssid);
    MWBLog(@"driver diagnostics at connect: %@", [self.driver diagnosticSummary]);
    [self clearPendingNetworkSave];
}

- (void)clearPendingNetworkSave {
    self.pendingSaveSsid = nil;
    self.pendingSavePass = nil;
}

/* Disconnect: leave the network and stay off it - no automatic rejoin until Connect (or a new
 * network pick) is used. */
- (void)disconnectNow:(nullable NSMenuItem *)sender {
    (void)sender;
    self.userDisconnected = YES;
    [self repaintIconNow];
    if (self.autoRejoinArmedSsid.length) [self standDownStartupAutoRejoin:@"you disconnected"];
    dispatch_async(self.workQueue, ^{
        NSString *d = nil;
        BOOL ok = [self.driver leaveNetwork:&d];
        MWBLog(@"disconnect requested -> %@", ok ? @"ok" : (d ?: @"failed"));
    });
}

/* The single Connect/Disconnect menu item. */
- (void)toggleConnectNow:(nullable NSMenuItem *)sender {
    [self.stateLock lock];
    MWBDriverStatus *status = self.lastStatus;
    [self.stateLock unlock];
    BOOL linkedNow = (status != nil && status.driverReachable && status.linked);
    if (linkedNow || self.joinInFlightSsid.length) {
        [self disconnectNow:sender];
        return;
    }
    if (!status || !status.driverReachable) {
        [self alert:NSLocalizedString(@"Dongle not ready", nil)
                 text:NSLocalizedString(@"The driver does not answer yet. Wait for the dongle to finish starting, or unplug and replug it once, then press Connect again.", nil)];
        return;
    }
    [self rejoinSavedNow:sender];
}

/* Repaint the status icon from the last driver snapshot (main thread). */
- (void)repaintIconNow {
    [self.stateLock lock];
    MWBDriverStatus *status = self.lastStatus;
    [self.stateLock unlock];
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateIcon:status]; });
}

- (void)rejoinSavedNow:(nullable NSMenuItem *)sender {
    (void)sender;
    self.userDisconnected = NO;
    [self repaintIconNow];
    if (!self.savedSsid.length) return;
    if (![self.profiles hasProfileForSsid:self.savedSsid]) {
        [self alert:NSLocalizedString(@"Not a remembered network", nil)
                 text:NSLocalizedString(@"Select the network in the Networks list and enter its password. It stays saved and the app reconnects to it by itself after a restart; Forget removes it.", nil)];
        return;
    }
    NSString *pass = [self.profiles passphraseForSsid:self.savedSsid];
    /* Open networks rejoin without a key stream; PSK classes use the
 * stored passphrase and the auth mode saved with the profile. */
    MWBNetworkEntry *target = [[MWBNetworkEntry alloc] initWithSsid:self.savedSsid
                                                            authMode:[self.profiles authModeForSsid:self.savedSsid]
                                                      needsPassphrase:(pass.length > 0)];
    [self submitJoin:target passphrase:pass];
}

- (void)submitJoin:(MWBNetworkEntry *)entry passphrase:(nullable NSString *)pass {
    self.userDisconnected = NO;     /* an explicit join (Connect or a network pick) ends Disconnect */
    [self repaintIconNow];
    /* v8.7.13: the 20 s "driver settle" gate is REVERTED - it was the
     * timer fix the user rejected. The kext now restarts its station and
     * clears a halted RX pipe on every join request (driver 1.0.7), so a
     * join submitted right after the client opens starts the same clean
     * association path as any other. No timer decides anything here. */
    /* Arm the join watch BEFORE the driver call so any poll tick running
     * alongside this submit sees the in-flight window and the monitor
     * owns the tick (no duplicate stream mid-handshake). */
    [self noteJoinSubmittedForEntry:entry passphrase:pass];
    NSString *detail = nil;
    BOOL ok = [self.driver joinNetwork:entry passphrase:pass error:&detail];
    MWBLog(@"join submit for %@ -> %@%@", entry.ssid, ok ? @"ok" : @"failed",
           detail ? [NSString stringWithFormat:@" (%@)", detail] : @"");
    if (ok && pass.length > 0 && pass.length < 8) {
        MWBLog(@"NOTE: join submitted with a %lu-character key - WPA2 keys are 8-63 characters; if the link keeps dropping, re-check the password for a missing character",
               (unsigned long)pass.length);
    }
    if (ok) {
        self.joinAttemptFailures = 0;
    } else {
        [self clearPendingNetworkSave]; /* v8.7.7: failed join never saves */
        [self clearJoinFlightWatch];
        /* v8.7.14: a rejected submit is a REAL failure - show it, keep
         * it on the menu, never let it look like nothing happened. */
        self.lastJoinFailureNote = [NSString stringWithFormat:
            @"Join to \"%@\" failed - %@", entry.ssid,
            detail ?: @"the driver rejected the association stream."];
        [self alert:NSLocalizedString(@"Join failed", nil) text:detail ?: NSLocalizedString(@"The driver rejected the association stream.", nil)];
    }
}

- (void)forgetNetwork:(nullable NSMenuItem *)sender {
    (void)sender;
    /* v8.7.13: the forget target is the active selection of this session.
     * Forgetting always clears the selection, the profile and any pin
     * leftover from older builds in NSUserDefaults. */
    NSString *ssid = self.savedSsid;
    if (!ssid.length) return;
    /* v8.7.17: forgetting the armed network also cancels its startup
     * auto-rejoin - a forgotten network must never be rejoined. */
    if (self.autoRejoinArmedSsid.length &&
        mwbPrintableSsidEqual(self.autoRejoinArmedSsid, ssid)) {
        [self standDownStartupAutoRejoin:@"you forgot this network"];
    }
    if ([self.profiles hasProfileForSsid:ssid]) {
        [self.profiles forgetSsid:ssid];
    }
    /* v8.7.6: plain removal instead of NSPredicate ("SELF != %@") - same
     * parser-crash class as the auto-join filter, same ban. */
    NSMutableArray<NSString *> *remaining = [NSMutableArray arrayWithArray:self.knownSsids];
    [remaining removeObject:ssid];
    self.knownSsids = remaining;
    self.savedSsid = self.knownSsids.firstObject;
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kDefaultsActiveSsid];
    MWBLog(@"forgot network %@ - selection and pin cleared", ssid);
}

- (void)showAbout:(nullable NSMenuItem *)sender {
    (void)sender;
    [NSApp activateIgnoringOtherApps:YES];
    /* About pane wording (requested 2026-11-19): "Version 8.8 (N)" plus the
     * chris1111 copyright line. 1.2.2: derived from Info.plist instead of
     * hardcoded (it stayed on "8.7 (18)"): CFBundleShortVersionString
     * "major.minor.N" shows as "major.minor (N)". */
    NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
    NSString *shortVersion = info[@"CFBundleShortVersionString"] ?: @"?";
    NSString *aboutVersion = shortVersion;
    NSString *aboutBuild = info[@"CFBundleVersion"] ?: @"";
    NSArray<NSString *> *versionParts = [shortVersion componentsSeparatedByString:@"."];
    if (versionParts.count >= 3) {
        aboutVersion = [NSString stringWithFormat:@"%@.%@", versionParts[0], versionParts[1]];
        aboutBuild = versionParts[2];
    }
    [NSApp orderFrontStandardAboutPanelWithOptions:@{
        @"ApplicationName": @"MTUSBWiFiBar",
        @"ApplicationVersion": aboutVersion,
        @"Version": aboutBuild,
        @"Copyright": @"Copyright © 2026 chris1111, All Right Reserved.",
    }];
}

- (void)quitApp:(nullable NSMenuItem *)sender {
    (void)sender;
    [NSApp terminate:nil];
}

#pragma mark Dialogs

- (nullable NSString *)promptPassphrase:(NSString *)ssid {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"Password for \"%@\"", nil), ssid];
    alert.informativeText = NSLocalizedString(@"Enter the router password to establish the connection. The network is remembered in this app's own profile file (~/Library/Application Support/MTUSBWiFiBar/Profiles.plist - never the macOS Keychain) and the app reconnects to it by itself after a restart; use Forget in the menu to remove it.", nil);
    alert.alertStyle = NSAlertStyleInformational;
    [alert addButtonWithTitle:NSLocalizedString(@"Join", nil)];
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", nil)];

    /* AppKit's NSSecureTextField has no runtime "secure" toggle (that is
     * an iOS UITextField property - the v8.7 build broke on '.secure').
     * Show password therefore swaps between a secure field and a plain
     * twin at the same frame; both stay value-synced, so the final value
     * is read from whichever field is visible when the dialog closes.
     * v8.7.8: the accessory is laid out with real autolayout constraints.
     * The old fixed-frame accessory dropped the checkbox on some systems
     * (field report: "Show password missing") because AppKit sizes alert
     * accessories from constraints, not from fixed frames. Same behaviour,
     * solid layout - the box is always there and always works. */
    NSSecureTextField *field = [[NSSecureTextField alloc] init];
    field.placeholderString = NSLocalizedString(@"Passphrase (8..63 characters)", nil);

    NSTextField *plainField = [[NSTextField alloc] init];
    plainField.placeholderString = NSLocalizedString(@"Passphrase (8..63 characters)", nil);
    plainField.hidden = YES;

    NSButton *showPassword = [[NSButton alloc] init];
    showPassword.title = NSLocalizedString(@"Show password", nil);
    showPassword.buttonType = NSButtonTypeSwitch;
    showPassword.state = NSControlStateValueOff;
    showPassword.target = self;
    showPassword.action = @selector(toggleShowPassword:);
    showPassword.toolTip = NSLocalizedString(@"Show the passphrase while typing", nil);

    NSView *accessory = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 54)];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    plainField.translatesAutoresizingMaskIntoConstraints = NO;
    showPassword.translatesAutoresizingMaskIntoConstraints = NO;
    [accessory addSubview:field];
    [accessory addSubview:plainField];
    [accessory addSubview:showPassword];
    [NSLayoutConstraint activateConstraints:@[
        [field.topAnchor constraintEqualToAnchor:accessory.topAnchor],
        [field.leadingAnchor constraintEqualToAnchor:accessory.leadingAnchor],
        [field.trailingAnchor constraintEqualToAnchor:accessory.trailingAnchor],
        [field.heightAnchor constraintEqualToConstant:24],
        [plainField.topAnchor constraintEqualToAnchor:accessory.topAnchor],
        [plainField.leadingAnchor constraintEqualToAnchor:accessory.leadingAnchor],
        [plainField.trailingAnchor constraintEqualToAnchor:accessory.trailingAnchor],
        [plainField.heightAnchor constraintEqualToConstant:24],
        [showPassword.leadingAnchor constraintEqualToAnchor:accessory.leadingAnchor],
        [showPassword.topAnchor constraintEqualToAnchor:field.bottomAnchor constant:6],
        [showPassword.heightAnchor constraintEqualToConstant:22],
        [accessory.bottomAnchor constraintGreaterThanOrEqualToAnchor:showPassword.bottomAnchor],
    ]];
    alert.accessoryView = accessory;
    alert.window.initialFirstResponder = field;
    self.pendingPassField = field;
    self.pendingPlainField = plainField;

    [NSApp activateIgnoringOtherApps:YES];
    NSInteger button = [alert runModal];
    /* Commit any uncommitted edit in the visible field before reading it. */
    [alert.window endEditingFor:nil];
    NSString *value = plainField.hidden ? field.stringValue : plainField.stringValue;
    self.pendingPassField = nil;
    self.pendingPlainField = nil;
    if (button != NSAlertFirstButtonReturn) return nil;
    return value;
}

/* Show password: swap the secure field for its plain twin (and back),
 * syncing the value both ways on every flip. */
- (void)toggleShowPassword:(NSButton *)sender {
    NSSecureTextField *secure = self.pendingPassField;
    NSTextField *plain = self.pendingPlainField;
    if (!secure || !plain) return;
    BOOL show = (sender.state == NSControlStateValueOn);
    if (show) {
        plain.stringValue = secure.stringValue;
        plain.hidden = NO;
        secure.hidden = YES;
        [secure.window makeFirstResponder:plain];
    } else {
        secure.stringValue = plain.stringValue;
        plain.hidden = YES;
        secure.hidden = NO;
        [secure.window makeFirstResponder:secure];
    }
}

- (void)revealLog:(nullable NSMenuItem *)sender {
    (void)sender;
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:
                      @"Library/Logs/MTUSBWiFiBar.log"];
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:path]) {
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:
            @[ [NSURL fileURLWithPath:path] ]];
    } else {
        /* No log yet: open the Logs folder so it is one click away. */
        [[NSWorkspace sharedWorkspace] openURL:
            [NSURL fileURLWithPath:path.stringByDeletingLastPathComponent]];
    }
    MWBLog(@"log revealed in Finder");
}

- (void)alert:(NSString *)title text:(NSString *)text {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = title;
    alert.informativeText = text ?: @"";
    alert.alertStyle = NSAlertStyleInformational;
    [alert runModal];
}

@end
