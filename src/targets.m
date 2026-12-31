#import "clot.h"

@implementation Settings
@end

volatile sig_atomic_t ClotInterrupted;

void PrepareApp(void) {
    static BOOL launched;
    if (launched) return;
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    [NSApp finishLaunching];
    launched = YES;
}

BOOL ScreenLocked(void) {
    NSDictionary *session = CFBridgingRelease(CGSessionCopyCurrentDictionary());
    return !session || [session[@"CGSSessionScreenIsLocked"] boolValue];
}

// Window titles are untrusted terminal input. Remove control characters and
// truncate on composed characters, so a title cannot rewrite another row.
NSString *OneLine(NSString *s, NSUInteger limit) {
    if (!s.length) return @"";
    NSCharacterSet *controls = NSCharacterSet.controlCharacterSet;
    s = [[s componentsSeparatedByCharactersInSet:controls] componentsJoinedByString:@" "];
    if (s.length <= limit) return s;
    NSRange r = [s rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, limit - 1)];
    return [[s substringWithRange:r] stringByAppendingString:@"…"];
}

SCShareableContent *Discover(BOOL own, NSString **error) {
    if (!own && !CGPreflightScreenCaptureAccess()) {
        *error = @"Allow the host app in System Settings → Privacy & Security → Screen & System Audio "
                 @"Recording, then relaunch it.";
        return nil;
    }
    if (ScreenLocked()) {
        *error = @"Unlock the Mac, then try again.";
        return nil;
    }
    __block SCShareableContent *content = nil;
    __block NSError *issue = nil;
    void (^ready)(SCShareableContent *, NSError *) = ^(SCShareableContent *c, NSError *e) {
        dispatch_async(dispatch_get_main_queue(), ^{
            content = c;
            issue = e;
        });
    };
    if (own)
        [SCShareableContent getCurrentProcessShareableContentWithCompletionHandler:ready];
    else
        [SCShareableContent getShareableContentExcludingDesktopWindows:YES
                                                   onScreenWindowsOnly:YES
                                                     completionHandler:ready];
    WaitFor(5, ^BOOL {
        return content || issue || ClotInterrupted;
    });
    if (ClotInterrupted) {
        *error = @"Window discovery cancelled.";
        return nil;
    }
    if (!content) *error = issue.localizedDescription ?: @"Window discovery timed out.";
    return content;
}

NSArray<SCWindow *> *Windows(SCShareableContent *content) {
    NSMutableArray *list = [NSMutableArray array];
    for (SCWindow *w in content.windows) {
        if (!w.isOnScreen || w.windowLayer || !w.owningApplication || w.frame.size.width < 32 ||
            w.frame.size.height < 32 || w.owningApplication.processID == getpid())
            continue;
        [list addObject:w];
    }
    return list;
}

NSDictionary *Describe(SCWindow *w) {
    return @{
        @"window_id" : @(w.windowID),
        @"app" : OneLine(w.owningApplication.applicationName, 128),
        @"title" : OneLine(w.title, 240),
        @"width" : @(lround(w.frame.size.width)),
        @"height" : @(lround(w.frame.size.height))
    };
}

BOOL MatchApp(SCWindow *w, NSString *query) {
    SCRunningApplication *app = w.owningApplication;
    return query.length && ((app.applicationName.length &&
                             [app.applicationName caseInsensitiveCompare:query] == NSOrderedSame) ||
                            (app.bundleIdentifier.length &&
                             [app.bundleIdentifier caseInsensitiveCompare:query] == NSOrderedSame));
}

SCWindow *Select(NSArray<SCWindow *> *windows, NSString *query, NSString **error) {
    if (!query.length) return Choose(windows, NO, error);
    NSCharacterSet *nonDigits = NSCharacterSet.decimalDigitCharacterSet.invertedSet;
    BOOL numeric = [query rangeOfCharacterFromSet:nonDigits].location == NSNotFound;
    if (numeric) {
        long long wid = query.longLongValue;
        for (SCWindow *w in windows)
            if (w.windowID == wid) return w;
    }
    // A missing ID can be an exact title, but never match it as a substring
    // of an unrelated window. Reject ties at either level of specificity.
    for (int pass = 0; pass < (numeric ? 1 : 2); pass++) {
        SCWindow *hit = nil;
        for (SCWindow *w in windows) {
            BOOL match =
                pass
                    ? ([w.title localizedCaseInsensitiveContainsString:query] ||
                       [w.owningApplication.applicationName localizedCaseInsensitiveContainsString:query])
                    : (MatchApp(w, query) ||
                       (w.title.length && [w.title caseInsensitiveCompare:query] == NSOrderedSame));
            if (!match) continue;
            if (hit) {
                *error = @"Several windows match. Run clot windows and pass one ID.";
                return nil;
            }
            hit = w;
        }
        if (hit) return hit;
    }
    *error = @"No matching on-screen window. Run clot windows to see available IDs.";
    return nil;
}

SCWindow *Choose(NSArray<SCWindow *> *windows, BOOL agent, NSString **error) {
    if (ClotInterrupted) {
        *error = @"Window selection cancelled.";
        return nil;
    }
    if (!windows.count) {
        *error = @"No capturable windows found.";
        return nil;
    }
    PrepareApp();
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Choose a window for clot";
    alert.informativeText =
        agent ? @"Allow one recording of this window within 5 minutes, for up to 10 minutes. An agent may "
                @"include app audio or an authorized microphone. Use Stop clot to finish early."
              : @"Video is limited to this window. App audio may include other windows. Use Stop clot or "
                @"Ctrl-C to finish.";
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 410, 28) pullsDown:NO];
    for (SCWindow *w in windows) {
        NSString *label =
            [NSString stringWithFormat:@"%@  ·  %@  #%u", OneLine(w.owningApplication.applicationName, 30),
                                       OneLine(w.title, 65), w.windowID];
        [popup addItemWithTitle:label];
    }
    alert.accessoryView = popup;
    [alert addButtonWithTitle:@"Choose window"];
    [alert addButtonWithTitle:@"Cancel"];
    [NSApp activate];
    double deadline = Now() + 60;
    NSTimer *timeout = [NSTimer timerWithTimeInterval:.1
                                              repeats:YES
                                                block:^(NSTimer *timer) {
                                                    if (ClotInterrupted || Now() >= deadline)
                                                        [NSApp abortModal];
                                                }];
    [NSRunLoop.mainRunLoop addTimer:timeout forMode:NSModalPanelRunLoopMode];
    NSModalResponse response = [alert runModal];
    [timeout invalidate];
    if (ClotInterrupted || response != NSAlertFirstButtonReturn || popup.indexOfSelectedItem < 0) {
        *error = @"Window selection cancelled.";
        return nil;
    }
    return windows[popup.indexOfSelectedItem];
}

// A window may move between monitors. Query the selected ID only, and stop if
// it closes, minimizes or is recycled by another process.
CGRect Bounds(uint32_t wid, pid_t pid) {
    NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, wid));
    NSDictionary *row = rows.firstObject;
    CGRect rect = CGRectZero;
    if (!row || [row[(id)kCGWindowOwnerPID] intValue] != pid || ![row[(id)kCGWindowIsOnscreen] boolValue])
        return rect;
    CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)row[(id)kCGWindowBounds], &rect);
    return rect;
}
