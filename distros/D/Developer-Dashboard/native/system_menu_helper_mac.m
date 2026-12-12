#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <unistd.h>

@class DDSystemMenuController;

@interface DDStayMenuItemView : NSView
@property(nonatomic, copy) NSString *itemName;
@property(nonatomic, copy) NSString *displayTitle;
@property(nonatomic, assign) BOOL hasClick;
@property(nonatomic, assign) BOOL clickStay;
@property(nonatomic, weak) DDSystemMenuController *controller;
@property(nonatomic, assign) BOOL highlighted;
@property(nonatomic, strong) NSTrackingArea *trackingArea;
- (instancetype)initWithName:(NSString *)name
                       title:(NSString *)title
                  controller:(DDSystemMenuController *)controller;
- (void)setMenuTitle:(NSString *)title;
@end

// The hint surface: a plain menu item inside the hovered
// entry's submenu - the hint as its title, the detail held on
// the item itself, no custom view anywhere in it. Why no view
// is recorded at the controller's hintItemClicked: and at the
// submenu build: the view was the block, proven on the rig.

@interface DDSystemMenuController : NSObject <NSWindowDelegate>
@property(nonatomic, strong) NSMutableData *inputBuffer;
@property(nonatomic, strong) NSMutableDictionary<NSString *, id> *objectsByName;
@property(nonatomic, strong) NSMutableSet<NSString *> *topLevelNames;
@property(nonatomic, strong) NSWindow *detailWindow;
@property(nonatomic, strong) NSTextView *detailTextView;
@property(nonatomic, assign) BOOL detailModalActive;
- (void)emitClick:(NSString *)name;
- (void)openDetailForName:(NSString *)name detail:(NSString *)detail;
- (void)hintItemClicked:(NSMenuItem *)sender;
@end

static const void *DDSystemMenuNameKey = &DDSystemMenuNameKey;
static DDSystemMenuController *DDSystemMenuControllerInstance = nil;

@implementation DDStayMenuItemView

- (instancetype)initWithName:(NSString *)name
                       title:(NSString *)title
                  controller:(DDSystemMenuController *)controller
{
    NSFont *font = [NSFont menuFontOfSize:0.0];
    NSDictionary *attrs = @{ NSFontAttributeName: font };
    CGFloat textWidth = ceil([title sizeWithAttributes:attrs].width);
    CGFloat width = MAX(120.0, textWidth + 34.0);

    self = [super initWithFrame:NSMakeRect(0.0, 0.0, width, 22.0)];
    if (!self) return nil;

    _itemName = [name copy];
    _displayTitle = [title copy];
    _controller = controller;
    _highlighted = NO;
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)updateTrackingAreas
{
    if (self.trackingArea) [self removeTrackingArea:self.trackingArea];
    self.trackingArea = [[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:(NSTrackingMouseEnteredAndExited |
                      NSTrackingActiveAlways |
                      NSTrackingInVisibleRect)
               owner:self
            userInfo:nil];
    [self addTrackingArea:self.trackingArea];
    [super updateTrackingAreas];
}

- (void)mouseEntered:(NSEvent *)event
{
    (void)event;
    self.highlighted = YES;
    self.needsDisplay = YES;
}

- (void)mouseExited:(NSEvent *)event
{
    (void)event;
    self.highlighted = NO;
    self.needsDisplay = YES;
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (!NSPointInRect(p, self.bounds)) return;
    if (!self.hasClick) return;
    [self.controller emitClick:self.itemName];
    if (!self.clickStay) {
        // A custom view does not close the menu the way choosing a
        // standard item does; reproduce that close here so a
        // non-stay entry behaves exactly as it did before it
        // carried a view for its hover payloads.
        [self.enclosingMenuItem.menu cancelTracking];
    }
}

- (void)setMenuTitle:(NSString *)title
{
    self.displayTitle = title ?: @"";
    NSFont *font = [NSFont menuFontOfSize:0.0];
    NSDictionary *attrs = @{ NSFontAttributeName: font };
    CGFloat textWidth = ceil([self.displayTitle sizeWithAttributes:attrs].width);
    NSRect frame = self.frame;
    frame.size.width = MAX(120.0, textWidth + 34.0);
    self.frame = frame;
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect
{
    [super drawRect:dirtyRect];

    if (self.highlighted) {
        [[NSColor selectedContentBackgroundColor] setFill];
        NSRectFill(self.bounds);
    }

    NSColor *textColor = self.highlighted
        ? [NSColor selectedMenuItemTextColor]
        : [NSColor textColor];

    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont menuFontOfSize:0.0],
        NSForegroundColorAttributeName: textColor,
    };

    NSSize textSize = [self.displayTitle sizeWithAttributes:attrs];
    CGFloat y = floor((NSHeight(self.bounds) - textSize.height) / 2.0);
    [self.displayTitle drawAtPoint:NSMakePoint(22.0, y)
                    withAttributes:attrs];
}

@end


@implementation DDSystemMenuController

- (instancetype)init
{
    self = [super init];
    if (!self) return nil;
    _inputBuffer = [NSMutableData data];
    _objectsByName = [NSMutableDictionary dictionary];
    _topLevelNames = [NSMutableSet set];
    return self;
}

- (void)emitClick:(NSString *)name
{
    if (!name.length) return;

    NSDictionary *event = @{ @"event": @"click", @"name": name };
    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:event options:0 error:&error];
    if (error || !data) return;

    (void)write(STDOUT_FILENO, data.bytes, data.length);
    (void)write(STDOUT_FILENO, "\n", 1);
}

// Why the hint lives in a submenu, as a plain item with no
// view: three rig findings shape this, each one closing a road.
// First (at 841e1661): a separate panel window beside the menu
// is outside the menu window's frame, so a click aimed at it
// is taken by the tracking menu as an outside dismissal, and a
// local event monitor does not see the click either - five
// attempts, the menu closed every time. A submenu window IS a
// menu window, and its display side is proven. Second
// (diagnostic builds 2bc5b789 to bf1369e8): with a custom view
// inside the hint item, the view was hit-tested on hover but
// never sent the press, and with the item's action wired -
// target the live controller, selector correct, responding,
// read at build, at open and at highlight - the dispatch still
// died between selection and delivery: the handler was never
// entered and the chain simply closed. The plain entry item,
// carrying no view, performs its action on this rig every
// time. Third (test shape at 4351a600): the hint item with no
// view at all - hint as title, detail on the item - fired the
// handler on a human-speed click, and the window was created,
// centred, stood in the window list and held its modal run.
// So the hint item is a standard item: title, representedObject,
// target, action. Choosing it closes the menu chain as any
// selection does; the modal session runs as the chain closes,
// and its Close button ends the session.
- (void)hintItemClicked:(NSMenuItem *)sender
{
    NSDictionary *held = [sender.representedObject isKindOfClass:[NSDictionary class]]
        ? sender.representedObject : nil;
    NSString *name = [held[@"name"] isKindOfClass:[NSString class]] ? held[@"name"] : @"";
    NSString *detail = [held[@"detail"] isKindOfClass:[NSString class]] ? held[@"detail"] : @"";
    [self openDetailForName:name detail:detail];
}

- (void)openDetailForName:(NSString *)name detail:(NSString *)detail
{
    if (!detail.length) return;
    [self presentDetailForName:(name ?: @"") text:detail];
}

// The detail window: the entry's full captured text in a
// scrollable, read-only text view, with a Close button. It runs
// as an application-modal session; closing it stops the session
// - the helper's items are never rebuilt or removed for it.
- (NSWindow *)detailWindowOrCreate
{
    if (self.detailWindow) return self.detailWindow;

    NSWindow *window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0.0, 0.0, 440.0, 320.0)
                  styleMask:(NSWindowStyleMaskTitled |
                             NSWindowStyleMaskClosable |
                             NSWindowStyleMaskResizable)
                    backing:NSBackingStoreBuffered
                      defer:NO];

    NSScrollView *scroll = [[NSScrollView alloc]
        initWithFrame:NSMakeRect(0.0, 40.0, 440.0, 280.0)];
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = NO;
    scroll.borderType = NSBezelBorder;

    NSTextView *textView = [[NSTextView alloc]
        initWithFrame:NSMakeRect(0.0, 0.0, 440.0, 280.0)];
    textView.editable = NO;
    textView.selectable = YES;
    textView.font = [NSFont fontWithName:@"Menlo" size:12.0]
        ?: [NSFont userFontOfSize:12.0];
    textView.minSize = NSMakeSize(0.0, 280.0);
    textView.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    textView.verticallyResizable = YES;
    textView.autoresizingMask = NSViewWidthSizable;
    textView.textContainer.widthTracksTextView = YES;
    textView.textContainer.heightTracksTextView = NO;
    scroll.documentView = textView;
    [window.contentView addSubview:scroll];

    NSButton *close = [NSButton buttonWithTitle:@"Close"
                                         target:self
                                         action:@selector(closeDetail:)];
    close.frame = NSMakeRect(352.0, 8.0, 80.0, 24.0);
    close.autoresizingMask = NSViewMinXMargin;
    close.keyEquivalent = @"\r";
    [window.contentView addSubview:close];

    window.delegate = self;
    // The window is created once and reused for every opening,
    // held by the controller's strong property - so it must not
    // release itself on close. A window created in code defaults
    // to releasedWhenClosed YES: the first close then deallocates
    // it under the property, nothing touches it until the next
    // opening takes the reuse path and messages a dead window,
    // and the helper dies with no window shown (Peter's
    // spot-drive at 966f4b1d: first opening clean, the second
    // opening in the session killed the helper, twice). NO keeps
    // the window alive across closes, hidden and reused.
    window.releasedWhenClosed = NO;
    self.detailWindow = window;
    self.detailTextView = textView;
    return window;
}

- (void)presentDetailForName:(NSString *)name text:(NSString *)text
{
    NSWindow *window = [self detailWindowOrCreate];
    window.title = name ?: @"";
    self.detailTextView.string = text ?: @"";
    [window center];
    self.detailModalActive = YES;
    [NSApp runModalForWindow:window];
    self.detailModalActive = NO;
}

- (void)closeDetail:(id)sender
{
    (void)sender;
    // Closing the window ends the modal session in
    // windowWillClose:, whichever control closed it.
    [self.detailWindow close];
}

- (void)windowWillClose:(NSNotification *)notification
{
    if (notification.object == self.detailWindow && self.detailModalActive) {
        [NSApp stopModal];
    }
}

- (void)setVisibleText:(NSString *)text onStatusButton:(NSStatusBarButton *)button
{
    button.image = nil;
    button.font = [NSFont menuBarFontOfSize:0.0];
    button.title = text ?: @"";
}

- (void)statusItemButtonClicked:(NSStatusBarButton *)sender
{
    NSString *name = objc_getAssociatedObject(sender, DDSystemMenuNameKey);
    [self emitClick:name];
}

- (void)menuItemClicked:(NSMenuItem *)sender
{
    NSString *name = [sender.representedObject isKindOfClass:[NSString class]]
        ? sender.representedObject : nil;
    [self emitClick:name];
}

- (void)removeAllStatusItems
{
    for (NSString *name in [self.topLevelNames allObjects]) {
        id object = self.objectsByName[name];
        if ([object isKindOfClass:[NSStatusItem class]]) {
            [[NSStatusBar systemStatusBar] removeStatusItem:(NSStatusItem *)object];
        }
    }
    [self.objectsByName removeAllObjects];
    [self.topLevelNames removeAllObjects];
}

- (NSMenu *)buildMenu:(NSArray *)specs
{
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.autoenablesItems = NO;

    for (id raw in specs) {
        if (![raw isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *spec = (NSDictionary *)raw;

        NSString *name = [spec[@"name"] isKindOfClass:[NSString class]] ? spec[@"name"] : nil;
        NSString *icon = [spec[@"icon"] isKindOfClass:[NSString class]] ? spec[@"icon"] : @"";
        NSString *hint = [spec[@"hint"] isKindOfClass:[NSString class]] ? spec[@"hint"] : nil;
        NSString *detail = [spec[@"detail"] isKindOfClass:[NSString class]] ? spec[@"detail"] : nil;
        BOOL clickStay = [spec[@"click_stay"] boolValue];
        if (!name.length) continue;

        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:icon action:nil keyEquivalent:@""];
        self.objectsByName[name] = item;

        NSArray *children = [spec[@"menu"] isKindOfClass:[NSArray class]] ? spec[@"menu"] : nil;
        if (children) {
            item.submenu = [self buildMenu:children];
            item.enabled = YES;
        }
        else if ([spec[@"click"] isKindOfClass:[NSString class]] || hint.length || detail.length) {
            item.enabled = YES;
            if (clickStay || hint.length || detail.length) {
                // The entry carries a view when it must stay open
                // on a click, or when it carries hover payloads:
                // the view forwards the entry's own click, and the
                // payloads ride the submenu built below. Entries
                // with neither keep the standard item, unchanged.
                DDStayMenuItemView *view = [[DDStayMenuItemView alloc]
                    initWithName:name title:icon controller:self];
                view.clickStay = clickStay;
                view.hasClick = [spec[@"click"] isKindOfClass:[NSString class]];
                item.view = view;
            }
            else {
                item.target = self;
                item.action = @selector(menuItemClicked:);
                item.representedObject = name;
            }
            if (hint.length || detail.length) {
                // The hint surface: a one-item submenu whose
                // item is a plain menu item - the hint as its
                // title, the detail held on the item itself in
                // its representedObject beside the entry name,
                // and the standard target and action the entry's
                // own click travels (see hintItemClicked: and
                // the controller's note there on why the item
                // carries no view). Hovering the entry opens the
                // submenu beside the menu at the entry's height,
                // as a submenu does. An entry that already has a
                // real submenu never reaches this branch.
                NSMenu *submenu = [[NSMenu alloc] initWithTitle:@""];
                submenu.autoenablesItems = NO;
                NSString *hintTitle = hint.length ? hint
                    : [[detail componentsSeparatedByString:@"\n"] firstObject] ?: @"";
                NSMenuItem *hintItem = [[NSMenuItem alloc]
                    initWithTitle:hintTitle action:nil keyEquivalent:@""];
                // The pair coalesces on both sides, as the
                // payload update path already does: an entry
                // carrying a hint but no detail is a legitimate
                // wire shape, and a dictionary literal throws on
                // a nil insertion - the build must not crash on
                // the shape the update path accepts.
                hintItem.representedObject =
                    @{ @"name" : (name ?: @""), @"detail" : (detail ?: @"") };
                hintItem.target = self;
                hintItem.action = @selector(hintItemClicked:);
                hintItem.enabled = YES;
                [submenu addItem:hintItem];
                item.submenu = submenu;
            }
        }
        else {
            item.enabled = NO;
        }

        [menu addItem:item];
    }

    return menu;
}

- (void)installSettings:(NSArray *)specs
{
    [self removeAllStatusItems];

    for (NSInteger i = (NSInteger)specs.count - 1; i >= 0; i--) {
        id raw = specs[(NSUInteger)i];
        if (![raw isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *spec = (NSDictionary *)raw;

        NSString *name = [spec[@"name"] isKindOfClass:[NSString class]] ? spec[@"name"] : nil;
        NSString *icon = [spec[@"icon"] isKindOfClass:[NSString class]] ? spec[@"icon"] : @"";
        if (!name.length) continue;

        NSStatusItem *statusItem = [[NSStatusBar systemStatusBar]
            statusItemWithLength:NSVariableStatusItemLength];
        NSStatusBarButton *button = statusItem.button;
        [self setVisibleText:icon onStatusButton:button];
        objc_setAssociatedObject(button, DDSystemMenuNameKey, name, OBJC_ASSOCIATION_COPY_NONATOMIC);

        self.objectsByName[name] = statusItem;
        [self.topLevelNames addObject:name];

        NSArray *children = [spec[@"menu"] isKindOfClass:[NSArray class]] ? spec[@"menu"] : nil;
        if (children) {
            statusItem.menu = [self buildMenu:children];
        }
        else if ([spec[@"click"] isKindOfClass:[NSString class]]) {
            button.enabled = YES;
            button.target = self;
            button.action = @selector(statusItemButtonClicked:);
            [button sendActionOn:NSEventMaskLeftMouseUp];
        }
    }
}

- (void)setIcon:(NSString *)icon forName:(NSString *)name
{
    id object = self.objectsByName[name];
    if ([object isKindOfClass:[NSStatusItem class]]) {
        [self setVisibleText:(icon ?: @"") onStatusButton:((NSStatusItem *)object).button];
    }
    else if ([object isKindOfClass:[NSMenuItem class]]) {
        NSMenuItem *item = (NSMenuItem *)object;
        if ([item.view isKindOfClass:[DDStayMenuItemView class]]) {
            [(DDStayMenuItemView *)item.view setMenuTitle:(icon ?: @"")];
        }
        else {
            item.title = icon ?: @"";
        }
    }
}

- (void)setPayloadsHint:(NSString *)hint detail:(NSString *)detail forName:(NSString *)name
{
    id object = self.objectsByName[name];
    if (![object isKindOfClass:[NSMenuItem class]]) return;
    NSMenuItem *item = (NSMenuItem *)object;
    // The payloads live on the hint submenu's item itself: the
    // hint as its title, the detail in its representedObject.
    // The dictionary in the representedObject is the hint
    // item's mark - a real submenu's first item never carries
    // one - so only the hint surface is ever updated here. If
    // the submenu is open at the time, the item the user is
    // looking at takes the fresh pair in place, and a click
    // then opens the fresh detail, never the fallback text.
    NSMenuItem *hintItem = item.submenu.itemArray.firstObject;
    if (![hintItem.representedObject isKindOfClass:[NSDictionary class]]) return;
    NSString *title = hint.length ? hint
        : [[(detail ?: @"") componentsSeparatedByString:@"\n"] firstObject] ?: @"";
    hintItem.title = title;
    hintItem.representedObject =
        @{ @"name" : name, @"detail" : (detail ?: @"") };
}

- (void)removeName:(NSString *)name
{
    id object = self.objectsByName[name];
    if (!object) return;

    if ([object isKindOfClass:[NSStatusItem class]]) {
        [[NSStatusBar systemStatusBar] removeStatusItem:(NSStatusItem *)object];
        [self.topLevelNames removeObject:name];
    }
    else if ([object isKindOfClass:[NSMenuItem class]]) {
        NSMenuItem *item = (NSMenuItem *)object;
        if (item.menu) [item.menu removeItem:item];
    }
    [self.objectsByName removeObjectForKey:name];
}

- (void)handleCommand:(NSDictionary *)command
{
    NSString *op = [command[@"op"] isKindOfClass:[NSString class]] ? command[@"op"] : @"";

    if ([op isEqualToString:@"run"]) {
        NSArray *items = [command[@"items"] isKindOfClass:[NSArray class]] ? command[@"items"] : @[];
        [self installSettings:items];
        return;
    }
    if ([op isEqualToString:@"icon"]) {
        NSString *name = [command[@"name"] isKindOfClass:[NSString class]] ? command[@"name"] : nil;
        NSString *icon = [command[@"icon"] isKindOfClass:[NSString class]] ? command[@"icon"] : @"";
        if (name.length) [self setIcon:icon forName:name];
        return;
    }
    if ([op isEqualToString:@"payloads"]) {
        NSString *name = [command[@"name"] isKindOfClass:[NSString class]] ? command[@"name"] : nil;
        NSString *hint = [command[@"hint"] isKindOfClass:[NSString class]] ? command[@"hint"] : @"";
        NSString *detail = [command[@"detail"] isKindOfClass:[NSString class]] ? command[@"detail"] : @"";
        if (name.length) [self setPayloadsHint:hint detail:detail forName:name];
        return;
    }
    if ([op isEqualToString:@"remove"]) {
        NSString *name = [command[@"name"] isKindOfClass:[NSString class]] ? command[@"name"] : nil;
        if (name.length) [self removeName:name];
        return;
    }
    if ([op isEqualToString:@"stop"]) {
        [self removeAllStatusItems];
        [NSApp terminate:nil];
        return;
    }
}

- (void)consumeInputData:(NSData *)data
{
    if (data.length == 0) {
        [NSApp terminate:nil];
        return;
    }

    [self.inputBuffer appendData:data];
    while (YES) {
        const unsigned char *bytes = self.inputBuffer.bytes;
        NSUInteger length = self.inputBuffer.length;
        NSUInteger newline = NSNotFound;
        for (NSUInteger i = 0; i < length; i++) {
            if (bytes[i] == '\n') { newline = i; break; }
        }
        if (newline == NSNotFound) break;

        NSData *lineData = [self.inputBuffer subdataWithRange:NSMakeRange(0, newline)];
        [self.inputBuffer replaceBytesInRange:NSMakeRange(0, newline + 1) withBytes:NULL length:0];

        NSError *error = nil;
        id json = [NSJSONSerialization JSONObjectWithData:lineData options:0 error:&error];
        if (error || ![json isKindOfClass:[NSDictionary class]]) continue;

        dispatch_async(dispatch_get_main_queue(), ^{
            [self handleCommand:(NSDictionary *)json];
        });
    }
}

- (void)start
{
    NSFileHandle *stdinHandle = [NSFileHandle fileHandleWithStandardInput];
    __weak typeof(self) weakSelf = self;
    stdinHandle.readabilityHandler = ^(NSFileHandle *handle) {
        NSData *data = handle.availableData;
        [weakSelf consumeInputData:data];
    };
}

@end

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        (void)argc;
        (void)argv;
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        DDSystemMenuControllerInstance = [[DDSystemMenuController alloc] init];
        [DDSystemMenuControllerInstance start];
        [app run];
        DDSystemMenuControllerInstance = nil;
    }
    return 0;
}
