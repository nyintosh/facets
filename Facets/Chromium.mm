#import "Chromium.h"

#include <crt_externs.h>
#include <objc/runtime.h>

#include <algorithm>
#include <vector>

#include "include/cef_app.h"
#include "include/cef_application_mac.h"
#include "include/cef_browser.h"
#include "include/cef_client.h"
#include "include/cef_cookie.h"
#include "include/cef_request_context.h"
#include "include/cef_devtools_message_observer.h"
#include "include/cef_version.h"
#include "include/wrapper/cef_library_loader.h"

/// Chromium needs to know when AppKit is sending an event. SwiftUI makes the app's NSApplication itself, ignoring
/// Info.plist's NSPrincipalClass, so the protocol goes on NSApplication and `+[Chromium start]` wraps the app's
/// `sendEvent:` with `chromium_sendEvent:`.
@interface NSApplication (Chromium) <CefAppProtocol>
@end

@implementation NSApplication (Chromium)

static BOOL handlingSendEvent = NO;

- (BOOL)isHandlingSendEvent {
    return handlingSendEvent;
}

- (void)setHandlingSendEvent:(BOOL)handling {
    handlingSendEvent = handling;
}

// After the swap, this name holds the app's own sendEvent:.
- (void)chromium_sendEvent:(NSEvent *)event {
    CefScopedSendingEvent sendingEvent;
    [self chromium_sendEvent:event];
}

@end

@interface ChromiumView ()
- (void)browserCreated:(CefRefPtr<CefBrowser>)browser;
- (void)browserClosed;
- (void)pageLoaded;
- (void)loadingStateChanged:(BOOL)loading;
- (void)historyChangedCanGoBack:(BOOL)canGoBack canGoForward:(BOOL)canGoForward;
- (void)loadingProgressChanged:(double)progress;
- (void)userNavigatedTo:(const CefString &)url;
- (void)mainFrameLoadStarted;
- (void)addressChangedTo:(const CefString &)url;
- (void)locationRequestedBy:(const CefString &)origin reply:(void (^)(BOOL allowed))reply;
- (void)mainFrameLoadFailed:(int)errorCode text:(const CefString &)text url:(const CefString &)url;
- (void)devToolsReplied:(int)messageID success:(BOOL)success result:(NSString *)result;
- (void)devToolsEvent:(const CefString &)method params:(NSString *)params;
- (void)showDevToolsAt:(CefPoint)point;
@end

namespace {

CefScopedLibraryLoader libraryLoader;
bool running = false;

// Every browser that exists, pane and DevTools, and those asked for but not created yet: Chromium shuts down only
// after all of them closed.
std::vector<CefRefPtr<CefBrowser>> browsers;
int browsersBeingCreated = 0;
void (^allBrowsersClosed)(void) = nil;

void BrowserGone() {
    if (allBrowsersClosed && browsers.empty() && browsersBeingCreated == 0) {
        auto completion = allBrowsersClosed;
        allBrowsersClosed = nil;
        completion();
    }
}

// SwiftUI owns the run loop, so Chromium's work runs from a timer when Chromium asks for it (CEF's external message
// pump), and at least this often in case it doesn't, like CEF's own sample apps.
constexpr int64_t kMaxPumpDelay = 1000 / 30;
NSTimer *pumpTimer = nil;
bool pumping = false;
bool pumpReentered = false;

void SchedulePump(int64_t delay);

void Pump() {
    // A one-shot timer is still valid while its own block runs.
    [pumpTimer invalidate];
    pumpTimer = nil;
    // A nested run loop inside Chromium's work (a context menu, a dialog) can fire the timer again.
    if (pumping) {
        pumpReentered = true;
        return;
    }
    pumpReentered = false;
    pumping = true;
    CefDoMessageLoopWork();
    pumping = false;
    if (pumpReentered) {
        SchedulePump(0);
    } else if (!pumpTimer) {
        SchedulePump(kMaxPumpDelay);
    }
}

void SchedulePump(int64_t delay) {
    [pumpTimer invalidate];
    // Common modes keep pages drawing while a menu is open or the window is being resized.
    pumpTimer = [NSTimer timerWithTimeInterval:std::clamp<int64_t>(delay, 0, kMaxPumpDelay) / 1000.0
                                       repeats:NO
                                         block:^(NSTimer *) { Pump(); }];
    [NSRunLoop.mainRunLoop addTimer:pumpTimer forMode:NSRunLoopCommonModes];
}

class App : public CefApp, public CefBrowserProcessHandler {
  public:
    CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override { return this; }

    // Pages keep running at full speed behind other windows and with Facets in the background, as on a device
    // someone is looking at: Facets shows pages side by side, and agents drive them while it isn't in front.
    void OnBeforeCommandLineProcessing(const CefString &process_type, CefRefPtr<CefCommandLine> command_line) override {
        if (!process_type.empty()) {
            return;
        }
        command_line->AppendSwitch("disable-renderer-backgrounding");
        command_line->AppendSwitch("disable-background-timer-throttling");
        command_line->AppendSwitch("disable-backgrounding-occluded-windows");
        std::string disabled = command_line->GetSwitchValue("disable-features").ToString();
        // FileChooserMinWindowSize: Chromium opens no file panel for a browser smaller than 400 × 300, which a phone's
        // pane mostly is, and takes a click on an upload control as cancelled.
        command_line->AppendSwitchWithValue("disable-features", (disabled.empty() ? "" : disabled + ",") + "MacWebContentsOcclusion,CalculateNativeWinOcclusion,FileChooserMinWindowSize");
    }

    // Called on any thread.
    void OnScheduleMessagePumpWork(int64_t delay) override {
        dispatch_async(dispatch_get_main_queue(), ^{ SchedulePump(delay); });
    }

  private:
    IMPLEMENT_REFCOUNTING(App);
};

/// Calls `done` on the main thread once both the cookies and the cache are cleared.
class Cleared : public CefCompletionCallback, public CefDeleteCookiesCallback {
  public:
    explicit Cleared(void (^done)(void)) : done_(done) {}

    void OnComplete() override { Finish(); }
    void OnComplete(int num_deleted) override { Finish(); }

  private:
    void Finish() {
        // Chromium may let go of this callback as soon as it returns, so the main-thread step holds it.
        CefRefPtr<Cleared> cleared(this);
        dispatch_async(dispatch_get_main_queue(), ^{
            cleared->remaining_ -= 1;
            if (cleared->remaining_ == 0) {
                cleared->done_();
            }
        });
    }

    void (^done_)(void);
    int remaining_ = 2;

    IMPLEMENT_REFCOUNTING(Cleared);
};

constexpr int kInspectElement = MENU_ID_USER_FIRST;
constexpr NSSize kDevToolsSize = {1100, 720};

/// A pane's browser, or with no view, the DevTools window of one.
class Client : public CefClient,
               public CefLifeSpanHandler,
               public CefLoadHandler,
               public CefRequestHandler,
               public CefDisplayHandler,
               public CefContextMenuHandler,
               public CefPermissionHandler,
               public CefDevToolsMessageObserver {
  public:
    explicit Client(ChromiumView *view) : view_(view), devTools_(false) {}
    /// A DevTools window's client: the window gets `title` and `frame` once it exists, since CEF's own DevTools window
    /// keeps a default size and no title.
    Client(NSString *title, NSRect frame) : view_(nil), devTools_(true), devToolsTitle_(title), devToolsFrame_(frame) {}

    CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
    CefRefPtr<CefLoadHandler> GetLoadHandler() override { return devTools_ ? nullptr : this; }
    CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return devTools_ ? nullptr : this; }
    CefRefPtr<CefRequestHandler> GetRequestHandler() override { return devTools_ ? nullptr : this; }
    CefRefPtr<CefContextMenuHandler> GetContextMenuHandler() override { return devTools_ ? nullptr : this; }
    CefRefPtr<CefPermissionHandler> GetPermissionHandler() override { return devTools_ ? nullptr : this; }

    void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
        browsers.push_back(browser);
        if (!devTools_) {
            browsersBeingCreated -= 1;
            [view_ browserCreated:browser];
        } else {
            NSWindow *window = CAST_CEF_WINDOW_HANDLE_TO_NSVIEW(browser->GetHost()->GetWindowHandle()).window;
            window.title = devToolsTitle_ ?: @"";
            [window setFrame:devToolsFrame_ display:YES];
        }
        // Quitting while this browser was being made.
        if (allBrowsersClosed) {
            browser->GetHost()->CloseBrowser(true);
        }
    }

    bool DoClose(CefRefPtr<CefBrowser> browser) override {
        if (devTools_) {
            // CEF closes the DevTools window it made.
            return false;
        }
        // Returning false would close the window the pane is in. Taking the browser's view out of it closes the browser
        // once the view is freed, which the pool makes immediate: while quitting, AppKit's own pool isn't drained.
        @autoreleasepool {
            [(__bridge NSView *)browser->GetHost()->GetWindowHandle() removeFromSuperview];
        }
        return true;
    }

    void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
        std::erase_if(browsers, [&](const CefRefPtr<CefBrowser> &open) { return open->IsSame(browser); });
        if (!devTools_) {
            [view_ browserClosed];
        }
        BrowserGone();
    }

    // A link that opens a new window opens in the pane instead, so every pane stays one device.
    bool OnBeforePopup(CefRefPtr<CefBrowser> browser,
                       CefRefPtr<CefFrame> frame,
                       int popup_id,
                       const CefString &target_url,
                       const CefString &target_frame_name,
                       WindowOpenDisposition target_disposition,
                       bool user_gesture,
                       const CefPopupFeatures &popupFeatures,
                       CefWindowInfo &windowInfo,
                       CefRefPtr<CefClient> &client,
                       CefBrowserSettings &settings,
                       CefRefPtr<CefDictionaryValue> &extra_info,
                       bool *no_javascript_access) override {
        if (devTools_) {
            return false;
        }
        browser->GetMainFrame()->LoadURL(target_url);
        if (user_gesture) {
            [view_ userNavigatedTo:target_url];
        }
        return true;
    }

    // Only what the person does spreads to the other panes; a redirect (a mobile site, say) stays in its pane.
    bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefFrame> frame,
                        CefRefPtr<CefRequest> request,
                        bool user_gesture,
                        bool is_redirect) override {
        if (frame->IsMain() && user_gesture && !is_redirect) {
            [view_ userNavigatedTo:request->GetURL()];
        }
        return false;
    }

    // A page asking for the location is answered by the app; other prompts keep Alloy's default, which ignores them.
    bool OnShowPermissionPrompt(CefRefPtr<CefBrowser> browser, uint64_t prompt_id, const CefString &requesting_origin,
                                uint32_t requested_permissions, CefRefPtr<CefPermissionPromptCallback> callback) override {
        if (requested_permissions != CEF_PERMISSION_TYPE_GEOLOCATION) {
            return false;
        }
        [view_ locationRequestedBy:requesting_origin reply:^(BOOL allowed) {
            callback->Continue(allowed ? CEF_PERMISSION_RESULT_ACCEPT : CEF_PERMISSION_RESULT_DENY);
        }];
        return true;
    }

    void OnAddressChange(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, const CefString &url) override {
        if (frame->IsMain()) {
            [view_ addressChangedTo:url];
        }
    }

    void OnLoadStart(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, TransitionType transition_type) override {
        // Chromium's own error page loads after a failure; it isn't a new page.
        if (frame->IsMain() && frame->GetURL().ToString().rfind("chrome-error:", 0) != 0) {
            [view_ mainFrameLoadStarted];
        }
    }

    void OnLoadError(CefRefPtr<CefBrowser> browser,
                     CefRefPtr<CefFrame> frame,
                     ErrorCode errorCode,
                     const CefString &errorText,
                     const CefString &failedUrl) override {
        if (frame->IsMain()) {
            [view_ mainFrameLoadFailed:errorCode text:errorText url:failedUrl];
        }
    }

    void OnLoadingStateChange(CefRefPtr<CefBrowser> browser, bool isLoading, bool canGoBack, bool canGoForward) override {
        [view_ loadingStateChanged:isLoading];
        [view_ historyChangedCanGoBack:canGoBack canGoForward:canGoForward];
    }

    void OnLoadingProgressChange(CefRefPtr<CefBrowser> browser, double progress) override {
        [view_ loadingProgressChanged:progress];
    }

    void OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int httpStatusCode) override {
        if (frame->IsMain()) {
            [view_ pageLoaded];
        }
    }

    void OnDevToolsMethodResult(CefRefPtr<CefBrowser> browser,
                                int message_id,
                                bool success,
                                const void *result,
                                size_t result_size) override {
        NSString *json = [[NSString alloc] initWithBytes:result length:result_size encoding:NSUTF8StringEncoding] ?: @"{}";
        if (!success) {
            NSLog(@"A DevTools command failed: %@", json);
        }
        [view_ devToolsReplied:message_id success:success result:json];
    }

    void OnDevToolsEvent(CefRefPtr<CefBrowser> browser, const CefString &method, const void *params, size_t params_size) override {
        NSString *json = [[NSString alloc] initWithBytes:params length:params_size encoding:NSUTF8StringEncoding];
        [view_ devToolsEvent:method params:json ?: @"{}"];
    }

    void OnBeforeContextMenu(CefRefPtr<CefBrowser> browser,
                             CefRefPtr<CefFrame> frame,
                             CefRefPtr<CefContextMenuParams> params,
                             CefRefPtr<CefMenuModel> model) override {
        if (model->GetCount() > 0) {
            model->AddSeparator();
        }
        model->AddItem(kInspectElement, "Inspect Element");
    }

    bool OnContextMenuCommand(CefRefPtr<CefBrowser> browser,
                              CefRefPtr<CefFrame> frame,
                              CefRefPtr<CefContextMenuParams> params,
                              int command_id,
                              EventFlags event_flags) override {
        if (command_id != kInspectElement) {
            return false;
        }
        [view_ showDevToolsAt:CefPoint(params->GetXCoord(), params->GetYCoord())];
        return true;
    }

  private:
    __weak ChromiumView *view_;
    NSString *devToolsTitle_;
    NSRect devToolsFrame_;
    const bool devTools_;

    IMPLEMENT_REFCOUNTING(Client);
};

}  // namespace

@implementation Chromium

+ (NSInteger)majorVersion {
    return CHROME_VERSION_MAJOR;
}

+ (BOOL)isRunning {
    return running;
}

+ (void)start {
    // On the class SwiftUI made, so its own sendEvent: override is the one wrapped.
    Class app = NSApp.class;
    Method original = class_getInstanceMethod(app, @selector(sendEvent:));
    Method wrapper = class_getInstanceMethod(app, @selector(chromium_sendEvent:));
    if (class_addMethod(app, @selector(sendEvent:), method_getImplementation(wrapper), method_getTypeEncoding(wrapper))) {
        class_replaceMethod(app, @selector(chromium_sendEvent:), method_getImplementation(original), method_getTypeEncoding(original));
    } else {
        method_exchangeImplementations(original, wrapper);
    }

    if (!libraryLoader.LoadInMain()) {
        NSLog(@"Chromium Embedded Framework couldn't be loaded.");
        return;
    }
    CefMainArgs args(*_NSGetArgc(), *_NSGetArgv());
    CefSettings settings;
    settings.external_message_pump = true;
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSString *cache = [support URLByAppendingPathComponent:@"Facets/Chromium" isDirectory:YES].path;
    // Cookies and site data persist, like in a real browser.
    CefString(&settings.root_cache_path) = cache.UTF8String;
    CefString(&settings.cache_path) = cache.UTF8String;
    running = CefInitialize(args, settings, new App(), nullptr);

    if (!running) {
        NSLog(@"Chromium couldn't start.");
    }
}

+ (void)closeAllBrowsers:(void (^)(void))completion {
    allBrowsersClosed = completion;
    if (browsers.empty() && browsersBeingCreated == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{ BrowserGone(); });
        return;
    }
    for (const auto &browser : std::vector(browsers)) {
        browser->GetHost()->CloseBrowser(true);
    }
}

+ (void)removeCookiesAndCaches:(void (^)(void))completion {
    if (!running) {
        dispatch_async(dispatch_get_main_queue(), completion);
        return;
    }
    CefRefPtr<Cleared> cleared = new Cleared(completion);
    CefRefPtr<CefRequestContext> context = CefRequestContext::GetGlobalContext();
    CefRefPtr<CefCookieManager> cookies = context->GetCookieManager(nullptr);
    // A delete that can't start never calls back.
    if (!cookies || !cookies->DeleteCookies(CefString(), CefString(), cleared)) {
        cleared->OnComplete(0);
    }
    context->ClearHttpCache(cleared);
}

+ (void)stop {
    if (running) {
        [pumpTimer invalidate];
        CefShutdown();
        running = false;
    }
}

@end

// A browser starts on a blank page. DevTools commands wait for that page, because the renderer doesn't keep the
// screen emulation it was given before its first page; the site loads once Chromium has applied every command.
@implementation ChromiumView {
    CefRefPtr<Client> _client;
    CefRefPtr<CefBrowser> _browser;
    CefRefPtr<CefRegistration> _devToolsObserver;
    // Weak: Chromium closes the browser when this view is freed, which a strong reference here would prevent.
    __weak NSView *_browserView;
    BOOL _ready;
    NSMutableArray<NSData *> *_pendingMessages;
    NSMutableDictionary<NSNumber *, void (^)(BOOL, NSString *)> *_replies;
    int _lastMessageID;
    /// The set-up commands (emulation, the page script, network settings) Chromium hasn't answered yet, by id, and
    /// the last id sent when a site was asked for: the site loads once every set-up command up to then is answered.
    /// Input and scripts don't count: Chromium answers input only once the page has handled it, sometimes never.
    NSMutableIndexSet *_unansweredSetup;
    int _loadAfter;
    NSURL *_pendingURL;
    BOOL _closed;
    BOOL _loading;
    double _progress;
    /// Whether a site has replaced the blank page the browser starts on.
    BOOL _leftStartPage;
    id _occlusionObserver;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _pendingMessages = [NSMutableArray array];
        _unansweredSetup = [NSMutableIndexSet indexSet];
        _replies = [NSMutableDictionary dictionary];
        // Chromium draws a zoomed page's background at the page's full size; the pane shows only its own part.
        self.wantsLayer = YES;
        self.layer.masksToBounds = YES;
    }
    return self;
}

// The browser's view goes in this one, so it's made once this view is in a window.
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self watchWindowVisibility];
    if (!self.window || _client || _closed || !running) {
        return;
    }
    _client = new Client(self);
    CefWindowInfo info;
    info.SetAsChild((__bridge CefWindowHandle)self, CefRect(0, 0, NSWidth(self.bounds), NSHeight(self.bounds)));
    info.runtime_style = CEF_RUNTIME_STYLE_ALLOY;
    browsersBeingCreated += 1;
    CefBrowserHost::CreateBrowser(info, _client, "about:blank", CefBrowserSettings(), nullptr, nullptr);
}

- (void)browserCreated:(CefRefPtr<CefBrowser>)browser {
    if (_closed) {
        browser->GetHost()->CloseBrowser(true);
        return;
    }
    _browser = browser;
    _devToolsObserver = browser->GetHost()->AddDevToolsMessageObserver(_client);
    _browserView = (__bridge NSView *)browser->GetHost()->GetWindowHandle();
    self.needsLayout = YES;
}

- (BOOL)isFlipped {
    return YES;
}

- (void)setDrawnSize:(NSSize)drawnSize {
    _drawnSize = drawnSize;
    self.needsLayout = YES;
}

- (void)layout {
    [super layout];
    NSSize size = self.frame.size;
    if (_drawnSize.width <= 0 || _drawnSize.height <= 0 || size.width <= 0 || size.height <= 0) {
        [self setBoundsSize:size];
        _browserView.frame = self.bounds;
        return;
    }
    CGFloat scale = MIN(size.width / _drawnSize.width, size.height / _drawnSize.height);
    [self setBoundsSize:NSMakeSize(size.width / scale, size.height / scale)];
    _browserView.frame = NSMakeRect(0, 0, _drawnSize.width, _drawnSize.height);
}

- (void)pageLoaded {
    if (_ready) {
        return;
    }
    _ready = YES;
    for (NSData *message in _pendingMessages) {
        NSDictionary *parsed = [NSJSONSerialization JSONObjectWithData:message options:0 error:nil];
        [self sendDevToolsMessage:message id:[parsed[@"id"] intValue]];
    }
    [_pendingMessages removeAllObjects];
    [self loadPendingURL];
}

- (void)loadingStateChanged:(BOOL)loading {
    _loading = loading;
    if (_loadingChanged) {
        _loadingChanged(_progress, _loading);
    }
}

- (void)historyChangedCanGoBack:(BOOL)canGoBack canGoForward:(BOOL)canGoForward {
    if (_historyChanged) {
        _historyChanged(canGoBack, canGoForward);
    }
}

- (void)loadingProgressChanged:(double)progress {
    _progress = progress;
    if (_loadingChanged) {
        _loadingChanged(_progress, _loading);
    }
}

- (void)userNavigatedTo:(const CefString &)url {
    NSURL *address = [NSURL URLWithString:@(url.ToString().c_str())];
    if (_userNavigated && address) {
        _userNavigated(address);
    }
}

- (void)locationRequestedBy:(const CefString &)origin reply:(void (^)(BOOL allowed))reply {
    if (_locationRequested) {
        _locationRequested(@(origin.ToString().c_str()), reply);
    } else {
        reply(NO);
    }
}

- (void)addressChangedTo:(const CefString &)url {
    NSURL *address = [NSURL URLWithString:@(url.ToString().c_str())];
    if (_addressChanged && address) {
        _addressChanged(address);
    }
}

- (void)mainFrameLoadStarted {
    if (_loadStarted) {
        _loadStarted();
    }
}

- (void)mainFrameLoadFailed:(int)errorCode text:(const CefString &)text url:(const CefString &)url {
    if (_loadFailed) {
        _loadFailed(errorCode, @(text.ToString().c_str()), @(url.ToString().c_str()));
    }
}

- (void)browserClosed {
    _devToolsObserver = nullptr;
    _browser = nullptr;
}

- (void)sendDevToolsMethod:(NSString *)method params:(NSDictionary<NSString *, id> *)params {
    [self sendDevToolsMethod:method params:params reply:nil];
}

- (void)sendDevToolsMethod:(NSString *)method
                    params:(NSDictionary<NSString *, id> *)params
                     reply:(void (^)(BOOL, NSString *))reply {
    _lastMessageID += 1;
    if (reply) {
        _replies[@(_lastMessageID)] = reply;
    }
    NSDictionary *message = @{@"id": @(_lastMessageID), @"method": method, @"params": params};
    NSData *data = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
    for (NSString *setup in @[@"Emulation.", @"Network.", @"Page.", @"Log.", @"Browser.", @"Runtime.enable", @"Runtime.addBinding"]) {
        if ([method hasPrefix:setup]) {
            [_unansweredSetup addIndex:_lastMessageID];
            break;
        }
    }
    if (_ready) {
        [self sendDevToolsMessage:data id:_lastMessageID];
    } else {
        [_pendingMessages addObject:data];
    }
}

- (void)sendDevToolsMessage:(NSData *)message id:(int)messageID {
    if (!_browser || !_browser->GetHost()->SendDevToolsMessage(message.bytes, message.length)) {
        // Never sent, so never answered.
        [_unansweredSetup removeIndex:messageID];
    }
}

- (void)devToolsReplied:(int)messageID success:(BOOL)success result:(NSString *)result {
    [_unansweredSetup removeIndex:messageID];
    void (^reply)(BOOL, NSString *) = _replies[@(messageID)];
    if (reply) {
        [_replies removeObjectForKey:@(messageID)];
        reply(success, result);
    }
    [self loadPendingURL];
}

- (void)devToolsEvent:(const CefString &)method params:(NSString *)params {
    if (_devToolsEvent) {
        _devToolsEvent(@(method.ToString().c_str()), params);
    }
}

- (void)loadURL:(NSURL *)url {
    _pendingURL = url;
    _loadAfter = _lastMessageID;
    [self loadPendingURL];
}

- (void)loadPendingURL {
    BOOL setUp = [_unansweredSetup countOfIndexesInRange:NSMakeRange(0, (NSUInteger)_loadAfter + 1)] == 0;
    if (_browser && _ready && setUp && _pendingURL) {
        if (_leftStartPage) {
            _browser->GetMainFrame()->LoadURL(_pendingURL.absoluteString.UTF8String);
        } else {
            // The first site replaces the blank start page instead of following it, so Back never returns to it.
            NSData *quoted = [NSJSONSerialization dataWithJSONObject:_pendingURL.absoluteString options:NSJSONWritingFragmentsAllowed error:nil];
            NSString *script = [NSString stringWithFormat:@"location.replace(%@)", [[NSString alloc] initWithData:quoted encoding:NSUTF8StringEncoding]];
            _browser->GetMainFrame()->ExecuteJavaScript(script.UTF8String, "", 0);
            _leftStartPage = YES;
        }
        _pendingURL = nil;
    }
}

- (void)goBack {
    if (_browser) {
        _browser->GoBack();
    }
}

- (void)goForward {
    if (_browser) {
        _browser->GoForward();
    }
}

- (void)reload {
    if (_browser) {
        _browser->Reload();
    }
}

- (void)reloadFromOrigin {
    if (_browser) {
        _browser->ReloadIgnoreCache();
    }
}

- (void)stopLoading {
    if (_browser) {
        _browser->StopLoad();
    }
}

- (void)showDevToolsAt:(CefPoint)point {
    if (_browser) {
        CefWindowInfo info;
        info.runtime_style = CEF_RUNTIME_STYLE_ALLOY;
        // Centred over the app's window, kept on its screen.
        NSRect window = self.window.frame;
        NSRect visible = (self.window.screen ?: NSScreen.mainScreen).visibleFrame;
        NSSize size = NSMakeSize(MIN(kDevToolsSize.width, NSWidth(visible)), MIN(kDevToolsSize.height, NSHeight(visible)));
        NSRect frame = NSMakeRect(NSMidX(window) - size.width / 2, NSMidY(window) - size.height / 2, size.width, size.height);
        frame.origin.x = MIN(MAX(NSMinX(frame), NSMinX(visible)), NSMaxX(visible) - size.width);
        frame.origin.y = MIN(MAX(NSMinY(frame), NSMinY(visible)), NSMaxY(visible) - size.height);
        _browser->GetHost()->ShowDevTools(info, new Client(_devToolsTitle, frame), CefBrowserSettings(), point);
    }
}

- (void)showDevTools {
    [self showDevToolsAt:CefPoint()];
}

// A window that becomes a tab (a new tab, or one moved between windows) is hidden for a moment on the way, and
// Chromium keeps the page hidden after it shows again: it draws nothing and holds back input. Hiding and showing its
// view again, once the window is on screen, makes Chromium show the page.
- (void)watchWindowVisibility {
    if (_occlusionObserver) {
        [NSNotificationCenter.defaultCenter removeObserver:_occlusionObserver];
        _occlusionObserver = nil;
    }
    if (!self.window) {
        return;
    }
    __weak ChromiumView *weakSelf = self;
    _occlusionObserver = [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidChangeOcclusionStateNotification object:self.window queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
        [weakSelf windowVisibilityChanged];
    }];
}

- (void)windowVisibilityChanged {
    NSView *browserView = _browserView;
    if (!browserView || !(self.window.occlusionState & NSWindowOcclusionStateVisible)) {
        return;
    }
    browserView.hidden = YES;
    browserView.hidden = NO;
}

- (void)close {
    _closed = YES;
    if (_occlusionObserver) {
        [NSNotificationCenter.defaultCenter removeObserver:_occlusionObserver];
        _occlusionObserver = nil;
    }
    if (_browser) {
        _browser->GetHost()->CloseBrowser(true);
    }
}

@end
