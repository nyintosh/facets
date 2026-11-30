#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Chromium, through the Chromium Embedded Framework: started once at launch and shut down once every browser closed.
NS_SWIFT_UI_ACTOR
@interface Chromium : NSObject

@property (class, readonly) NSInteger majorVersion;
@property (class, readonly) BOOL isRunning;

+ (void)start;
/// Closes every browser, then calls `completion` on the main thread.
+ (void)closeAllBrowsers:(void (^)(void))completion;
+ (void)stop;
/// Deletes every cookie and empties the HTTP cache, then calls `completion` on the main thread.
+ (void)removeCookiesAndCaches:(void (^)(void))completion;

@end

/// One Chromium browser, shown at this view's size. Its page context menu has Inspect Element, which opens Chrome
/// DevTools in their own window.
NS_SWIFT_UI_ACTOR
@interface ChromiumView : NSView

/// Called on the main thread as the page loads: how far along it is, from 0 to 1, and whether it's still loading.
@property (nonatomic, copy, nullable) void (^loadingChanged)(double progress, BOOL loading);
/// Called on the main thread when the browser's history changes: whether it can go back, and forward.
@property (nonatomic, copy, nullable) void (^historyChanged)(BOOL canGoBack, BOOL canGoForward);
/// Called on the main thread when the person opens a page in this browser: a link, a form, or a link that would open
/// a new window. Redirects and pages the app loads don't count.
@property (nonatomic, copy, nullable) void (^userNavigated)(NSURL *url);
/// Called on the main thread when the main frame's address changes: a new page, or the page's own move (a fragment,
/// `pushState`, Back within a single-page app).
@property (nonatomic, copy, nullable) void (^addressChanged)(NSURL *url);
/// Called on the main thread when a page asks for the device's location, with the page's origin; `reply` takes whether
/// it may have it.
@property (nonatomic, copy, nullable) void (^locationRequested)(NSString *origin, void (^reply)(BOOL allowed));
/// Called on the main thread when a page starts loading in the main frame.
@property (nonatomic, copy, nullable) void (^loadStarted)(void);
/// Called on the main thread when the main frame's page fails to load, with Chromium's network error code.
@property (nonatomic, copy, nullable) void (^loadFailed)(NSInteger errorCode, NSString *errorText, NSString *url);
/// Called on the main thread for each DevTools protocol event, such as `Runtime.bindingCalled`, with its params as
/// JSON text. Events come only for domains and bindings the app turned on.
@property (nonatomic, copy, nullable) void (^devToolsEvent)(NSString *method, NSString *params);

- (void)loadURL:(NSURL *)url;
/// Sends a DevTools protocol command, such as `Emulation.setDeviceMetricsOverride`. Commands sent before the
/// browser exists wait for it, in order.
- (void)sendDevToolsMethod:(NSString *)method params:(NSDictionary<NSString *, id> *)params;
/// The same, then calls `reply` on the main thread with whether the command worked and its result as JSON text.
- (void)sendDevToolsMethod:(NSString *)method
                    params:(NSDictionary<NSString *, id> *)params
                     reply:(nullable void (^)(BOOL success, NSString *result))reply;
/// Opens Chrome DevTools for this browser in a window of its own, titled `devToolsTitle`.
- (void)showDevTools;
@property (nonatomic, copy, nullable) NSString *devToolsTitle;
/// The size Chromium last drew the page at: its screen at the zoom it was last sent. When the view's size differs, as
/// while it animates to a new one, that drawing is scaled uniformly to fit, from the top left, until Chromium redraws.
@property (nonatomic) NSSize drawnSize;
- (void)goBack;
- (void)goForward;
- (void)reload;
/// Reloads from the server, skipping the cache.
- (void)reloadFromOrigin;
- (void)stopLoading;
- (void)close;

@end

NS_ASSUME_NONNULL_END
