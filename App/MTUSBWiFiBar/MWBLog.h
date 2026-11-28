/*
 * MWBLog.h - tiny shared logging for MTUSBWiFiBar.
 *
 * Everything interesting goes to two places:
 *   1. NSLog -> the unified log (Console.app, filter "MTUSBWiFiBar")
 *   2. ~/Library/Logs/MTUSBWiFiBar.log  (plain text, easy to paste back)
 *
 * MWBAppendLogFile() is safe to call from any thread; it opens, appends and
 * closes per line and rotates the file at 256 KB so it can never grow away.
 *
 * SPDX-License-Identifier: MIT
 */
#import <Foundation/Foundation.h>

#define MWBLog(...) do { \
    NSLog(__VA_ARGS__); \
    NSString *_rtwLine = [[NSString alloc] initWithFormat:__VA_ARGS__]; \
    MWBAppendLogFile(_rtwLine); \
} while (0)

#ifdef __cplusplus
extern "C" {
#endif
void MWBAppendLogFile(NSString *line);
#ifdef __cplusplus
}
#endif
