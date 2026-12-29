#import "Options.h"
#import "Controls.h"
#import "Session.h"

namespace {
UIColor *accent() { return [UIColor colorWithRed:0.35 green:0.92 blue:0.84 alpha:1]; }
UIColor *caption() {
    return [UIColor colorWithWhite:1 alpha:UIAccessibilityDarkerSystemColorsEnabled() ? 0.96 : 0.8];
}
UIColor *navy() { return [UIColor colorWithRed:0.025 green:0.10 blue:0.16 alpha:1]; }

UILabel *line(NSString *text, UIFontTextStyle style, UIColor *color) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont preferredFontForTextStyle:style];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    label.lineBreakMode = NSLineBreakByWordWrapping;
    [label setContentCompressionResistancePriority:999 forAxis:UILayoutConstraintAxisVertical];
    label.textColor = color;
    return label;
}

UIStackView *toggle(NSString *title, UISwitch *control) {
    UILabel *label = line(title, UIFontTextStyleBody, UIColor.labelColor);
    label.isAccessibilityElement = NO;
    control.accessibilityLabel = title;
    control.onTintColor = [UIColor colorWithRed:0.04 green:0.55 blue:0.51 alpha:1];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[label, control]];
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 12;
    return row;
}

NSString *upscalerHint(FFXUpscaler mode) {
    switch (mode) {
        case FFXUpscalerCrisp: return @"Keeps pixel edges clear with a little blending.";
        case FFXUpscalerNearest: return @"Shows each pixel as a solid block. Smooth edges stays off.";
        case FFXUpscalerBilinear: return @"Blends neighboring pixels for a softer picture.";
        case FFXUpscalerBicubic: return @"Softens jagged edges while keeping fine detail.";
        case FFXUpscalerSharp: return @"Adds contrast to text and outlines. Bright edges can show halos.";
        case FFXUpscalerMetalFX: return @"Apple’s spatial upscaler keeps Smooth edges on. Larger scenes use Bilinear.";
    }
    return @"";
}

UIButton *action(NSString *text, NSString *symbol, NSString *key, id target, SEL selector) {
    UIButtonConfiguration *cfg = FFXButtonStyle(NO);
    cfg.title = text;
    cfg.image = [UIImage systemImageNamed:symbol];
    cfg.imagePadding = 8;
    cfg.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    cfg.titleLineBreakMode = NSLineBreakByWordWrapping;
    cfg.titleAlignment = UIButtonConfigurationTitleAlignmentCenter;
    cfg.contentInsets = NSDirectionalEdgeInsetsMake(14, 14, 14, 14);
    UIButton *button = [UIButton buttonWithConfiguration:cfg primaryAction:nil];
    button.accessibilityIdentifier = key;
    [button addTarget:target action:selector forControlEvents:UIControlEventTouchUpInside];
    return button;
}

void resume(UIViewController *child, FFXSession *session) {
    [child.navigationController dismissViewControllerAnimated:YES completion:^{
        if (session.ready) session.paused = NO;
    }];
}
}

// Use the system material only on controls. UIKit adapts the sheet and its
// navigation bar to the scene, detent and accessibility settings.
UIButtonConfiguration *FFXButtonStyle(BOOL prominent) {
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 260000
    if (@available(iOS 26.0, *)) {
        UIButtonConfiguration *style = prominent ? UIButtonConfiguration.prominentGlassButtonConfiguration
                                                  : UIButtonConfiguration.glassButtonConfiguration;
        if (prominent) style.baseBackgroundColor = accent();
        return style;
    }
#endif
    UIButtonConfiguration *style = prominent ? UIButtonConfiguration.filledButtonConfiguration
                                              : UIButtonConfiguration.tintedButtonConfiguration;
    style.baseForegroundColor = prominent ? navy() : UIColor.whiteColor;
    style.baseBackgroundColor = prominent ? accent() : [UIColor colorWithWhite:0.14 alpha:1];
    return style;
}

static NSString *textName(NSInteger index) {
    return index == 2 ? @"HD Slim" : index ? @"HD" : @"Original";
}

@implementation FFXPictureView {
    FFXSession *_session;
    UISegmentedControl *_scale;
    UISwitch *_smooth;
    UIButton *_upscaler, *_text;
    UIStackView *_upscalerRow, *_textRow;
    UILabel *_hint, *_current, *_upscalerHint, *_upscalerStatus, *_textHint;
}

- (instancetype)initWithSession:(FFXSession *)session {
    if ((self = [super initWithFrame:CGRectZero])) {
        _session = session;
        self.axis = UILayoutConstraintAxisVertical;
        self.spacing = 10;
        self.layoutMarginsRelativeArrangement = YES;
        self.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(16, 18, 16, 18);
        self.backgroundColor = UIColor.tertiarySystemFillColor;
        self.layer.cornerRadius = 18;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        UIColor *soft = caption();
        UILabel *title = line(@"Internal resolution", UIFontTextStyleHeadline, UIColor.labelColor);
        title.accessibilityTraits = UIAccessibilityTraitHeader;
        _current = line(@"", UIFontTextStyleFootnote, accent());
        _current.accessibilityIdentifier = @"currentResolution";
        NSMutableArray *options = [NSMutableArray array];
        for (NSNumber *scale in session.renderScales)
            [options addObject:scale.integerValue ? [NSString stringWithFormat:@"%@×", scale] : @"Auto"];
        _scale = [[UISegmentedControl alloc] initWithItems:options];
        _scale.accessibilityIdentifier = @"renderScale";
        _scale.accessibilityLabel = @"Internal resolution";
        _scale.accessibilityHint = @"Changes the detail in 3D scenes. Higher settings use more power.";
        NSLayoutConstraint *height = [_scale.heightAnchor constraintGreaterThanOrEqualToConstant:42];
        height.priority = 999;
        height.active = YES;
        [_scale addTarget:self action:@selector(selectScale) forControlEvents:UIControlEventValueChanged];
        _hint = line(@"", UIFontTextStyleFootnote, soft);
        _hint.accessibilityIdentifier = @"resolutionHint";

        UILabel *label = line(@"Upscaler", UIFontTextStyleBody, UIColor.labelColor);
        label.isAccessibilityElement = NO;
        UIButtonConfiguration *style = FFXButtonStyle(NO);
        style.titleLineBreakMode = NSLineBreakByWordWrapping;
        style.titleAlignment = UIButtonConfigurationTitleAlignmentCenter;
        style.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        style.contentInsets = NSDirectionalEdgeInsetsMake(10, 16, 10, 16);
        _upscaler = [UIButton buttonWithConfiguration:style primaryAction:nil];
        _upscaler.showsMenuAsPrimaryAction = YES;
        _upscaler.changesSelectionAsPrimaryAction = YES;
        _upscaler.accessibilityIdentifier = @"upscaler";
        _upscaler.accessibilityLabel = label.text;
        _upscaler.accessibilityHint = @"Choose how to scale the picture to the display.";
        [_upscaler setContentHuggingPriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
        NSLayoutConstraint *tapHeight = [_upscaler.heightAnchor constraintGreaterThanOrEqualToConstant:44];
        tapHeight.priority = 999;
        tapHeight.active = YES;
        _upscalerRow = [[UIStackView alloc] initWithArrangedSubviews:@[label, _upscaler]];
        _upscalerRow.alignment = UIStackViewAlignmentCenter;
        _upscalerRow.spacing = 10;
        _upscalerHint = line(@"", UIFontTextStyleFootnote, soft);
        _upscalerHint.accessibilityIdentifier = @"upscalerHint";
        _upscalerStatus = line(@"", UIFontTextStyleFootnote, soft);
        _upscalerStatus.accessibilityIdentifier = @"upscalerStatus";
        _smooth = [UISwitch new];
        _smooth.accessibilityIdentifier = @"smoothEdges";
        [_smooth addTarget:self action:@selector(selectSmoothing) forControlEvents:UIControlEventValueChanged];
        [self addArrangedSubview:title];
        [self addArrangedSubview:_current];
        [self addArrangedSubview:_scale];
        [self addArrangedSubview:_hint];
        [self addArrangedSubview:_upscalerRow];
        [self setCustomSpacing:4 afterView:_upscalerRow];
        [self addArrangedSubview:_upscalerHint];
        [self addArrangedSubview:_upscalerStatus];
        [self addArrangedSubview:toggle(@"Smooth edges", _smooth)];
        UILabel *textLabel = line(@"Text style", UIFontTextStyleBody, UIColor.labelColor);
        textLabel.isAccessibilityElement = NO;
        _text = [UIButton buttonWithConfiguration:style primaryAction:nil];
        _text.showsMenuAsPrimaryAction = YES;
        _text.changesSelectionAsPrimaryAction = YES;
        _text.accessibilityIdentifier = @"textStyle";
        _text.accessibilityLabel = textLabel.text;
        [_text setContentHuggingPriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
        NSLayoutConstraint *textHeight = [_text.heightAnchor constraintGreaterThanOrEqualToConstant:44];
        textHeight.priority = 999;
        textHeight.active = YES;
        _textRow = [[UIStackView alloc] initWithArrangedSubviews:@[textLabel, _text]];
        _textRow.alignment = UIStackViewAlignmentCenter;
        _textRow.spacing = 10;
        [self addArrangedSubview:_textRow];
        [self setCustomSpacing:4 afterView:_textRow];
        _textHint = line(@"", UIFontTextStyleFootnote, soft);
        [self addArrangedSubview:_textHint];
        [self refresh];
    }
    return self;
}

- (void)layoutSubviews {
    BOOL stacked = self.bounds.size.width < 356 ||
        UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory);
    UILayoutConstraintAxis axis = stacked ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    if (_upscalerRow.axis != axis) {
        _upscalerRow.axis = axis;
        _upscalerRow.alignment = stacked ? UIStackViewAlignmentFill : UIStackViewAlignmentCenter;
        _textRow.axis = axis;
        _textRow.alignment = _upscalerRow.alignment;
    }
    [super layoutSubviews];
}

- (void)refreshUpscaler {
    const FFXUpscaler selected = _session.upscaler;
    const FFXUpscaler modes[] = {FFXUpscalerCrisp, FFXUpscalerNearest, FFXUpscalerBilinear,
                                 FFXUpscalerBicubic, FFXUpscalerSharp, FFXUpscalerMetalFX};
    const BOOL metalFX = _session.metalFXAvailable;
    NSMutableArray<UIAction *> *items = [NSMutableArray array];
    __weak FFXPictureView *owner = self;
    for (FFXUpscaler mode : modes) {
        UIAction *item = [UIAction actionWithTitle:FFXUpscalerName(mode) image:nil identifier:nil handler:^(UIAction *) {
            FFXPictureView *view = owner;
            if (!view) return;
            view->_session.upscaler = mode;
            [view refresh];
        }];
        item.state = mode == selected ? UIMenuElementStateOn : UIMenuElementStateOff;
        if (mode == FFXUpscalerMetalFX && !metalFX) item.attributes = UIMenuElementAttributesDisabled;
        [items addObject:item];
    }
    _upscaler.menu = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsSingleSelection children:items];
    _upscaler.accessibilityValue = _session.upscalerName;
    _upscalerHint.text = upscalerHint(selected);
    NSString *fallback = _session.upscalerStatus;
    _upscalerStatus.text = fallback ?: (metalFX ? nil : @"This device doesn’t support MetalFX Spatial.");
    _upscalerStatus.textColor = fallback.length ? UIColor.systemYellowColor : caption();
    _upscalerStatus.hidden = !_upscalerStatus.text.length;
    _smooth.enabled = selected != FFXUpscalerNearest && selected != FFXUpscalerMetalFX;
    _smooth.on = _session.smoothEdges;
    _smooth.accessibilityHint = _smooth.enabled ? @"Anti-aliasing softens stair steps on diagonal edges." : _upscalerHint.text;
}

- (void)selectScale {
    NSInteger index = _scale.selectedSegmentIndex;
    if (index == UISegmentedControlNoSegment) return;
    _session.renderScale = _session.renderScales[index].integerValue;
    [self refresh];
}
- (void)selectSmoothing { _session.smoothEdges = _smooth.on; }
- (void)refreshText {
    // Stock sessions allocate no glyph cache. Enable it before Play, then
    // switch between the loaded designs in Pause without a restart.
    _textRow.hidden = _session.ready && !_session.hdTextLoaded;
    _textHint.hidden = !_session.textStyle;
    if (_session.targetScale < 2)
        _textHint.text = @"HD text appears at 2× or higher.";
    else if (_textRow.hidden)
        _textHint.text = @"Original text is active until the HD sheets are ready.";
    else
        _textHint.text = @"Redraws supported letters and numbers at 2× or higher. Uses more memory.";
    if (_textRow.hidden) return;
    NSMutableArray<UIAction *> *items = [NSMutableArray array];
    __weak FFXPictureView *owner = self;
    for (NSInteger i = 0; i <= 2; ++i) {
        UIAction *item = [UIAction actionWithTitle:textName(i) image:nil identifier:nil handler:^(UIAction *) {
            FFXPictureView *view = owner;
            if (!view) return;
            view->_session.textStyle = i;
            [view refreshText];
        }];
        item.state = i == _session.textStyle ? UIMenuElementStateOn : UIMenuElementStateOff;
        [items addObject:item];
    }
    _text.menu = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsSingleSelection children:items];
    _text.accessibilityValue = textName(_session.textStyle);
}
- (void)refresh {
    _scale.selectedSegmentIndex = [_session.renderScales indexOfObject:@(_session.renderScale)];
    [self refreshUpscaler];
    [self refreshText];
    _current.hidden = !_session.ready;
    _current.text = _session.ready ? [NSString stringWithFormat:@"Scene  %@   ·   Display  %@", _session.pictureDescription, _session.outputDescription] : @"";
    if (_session.recovered && !_session.ready && _session.renderScale == 1)
        _hint.text = @"The last start didn’t finish. Restored 1× for this launch.";
    else if (_session.renderScale == 0)
        _hint.text = [NSString stringWithFormat:@"Up to %ld×. Adjusts for speed and temperature.", (long)_session.automaticLimit];
    else if (_session.renderScale == 5)
        _hint.text = @"Maximum detail. Uses 400 MiB for drawing alone. Expect slowdowns in busy scenes.";
    else if (_session.renderScale == 4)
        _hint.text = @"High detail. Try 2× if the game slows down or the device gets warm.";
    else if (_session.renderScale == 3)
        _hint.text = @"Sharper 3D detail. Uses more graphics memory and power than 2×.";
    else if (_session.renderScale == 2)
        _hint.text = @"Balanced. Twice the original width and height for clearer 3D scenes.";
    else
        _hint.text = @"Original resolution. Uses the least graphics memory.";
}
@end

@interface FFXSaveList : UITableViewController
@property(nonatomic, copy) void (^start)(FFXSave *save);
@property(nonatomic, strong) FFXSession *session;
@end

@implementation FFXSaveList {
    NSArray<FFXSave *> *_files;
    NSArray<NSString *> *_dates;
    NSMutableDictionary<NSString *, UIImage *> *_previews;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Quick Load";
    if (self.start) {
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
            target:self action:@selector(closeList)];
    }
    if (@available(iOS 26.0, *)) self.tableView.backgroundColor = UIColor.clearColor;
    else self.tableView.backgroundColor = navy();
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 82;
    self.tableView.accessibilityIdentifier = @"quickSaves";
    _files = self.session.quickSaves;
    if (!_files.count) {
        UILabel *empty = line(@"No quick saves yet.\nUse Quick Save in the pause menu.", UIFontTextStyleBody, caption());
        empty.textAlignment = NSTextAlignmentCenter;
        self.tableView.backgroundView = empty;
        return;
    }
    NSDateFormatter *stored = [NSDateFormatter new];
    stored.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    stored.dateFormat = @"yyyy-MM-dd_HH-mm-ss";
    NSMutableArray *labels = [NSMutableArray array];
    for (FFXSave *entry in _files) {
        NSString *name = entry.file;
        NSDate *date = name.length >= 25 && [name hasPrefix:@"quick_"]
            ? [stored dateFromString:[name substringWithRange:NSMakeRange(6, 19)]] : nil;
        [labels addObject:date ? [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterMediumStyle]
                               : [NSString stringWithFormat:@"Quick save %lu", (unsigned long)_files.count - labels.count]];
    }
    _dates = labels;
    _previews = [NSMutableDictionary dictionary];
    // The file identity stays fixed while this list is open. A newly completed
    // save must never change the target of a tap or its preview.
    __weak FFXSaveList *owner = self;
    NSArray *files = _files;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        for (NSUInteger i = 0; i < files.count && owner; ++i) {
            @autoreleasepool {
                FFXSave *entry = files[i];
                UIImage *image = [entry preview];
                if (!image) continue;
                dispatch_async(dispatch_get_main_queue(), ^{
                    FFXSaveList *list = owner;
                    if (!list) return;
                    list->_previews[entry.file] = image;
                    NSIndexPath *index = [NSIndexPath indexPathForRow:i inSection:0];
                    UITableViewCell *cell = [list.tableView cellForRowAtIndexPath:index];
                    if (cell) [list configureCell:cell atPath:index];
                });
            }
        }
    });
}
- (void)closeList { [self.navigationController dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)view numberOfRowsInSection:(NSInteger)section { return _files.count; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return _files.count ? @"Most recent first" : nil;
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return _files.count ? @"The last 20 quick saves for this disc are kept. Memory card saves are separate." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"save"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"save"];
    [self configureCell:cell atPath:path];
    return cell;
}
- (void)configureCell:(UITableViewCell *)cell atPath:(NSIndexPath *)path {
    UIListContentConfiguration *content = cell.defaultContentConfiguration;
    content.text = _dates[path.row];
    content.textProperties.numberOfLines = 0;
    content.secondaryText = path.row == 0 ? @"Latest" : [NSString stringWithFormat:@"%ld saves earlier", (long)path.row];
    if (path.row == 1) content.secondaryText = @"Previous";
    content.secondaryTextProperties.color = path.row ? caption() : accent();
    content.image = _previews[_files[path.row].file] ?: [UIImage systemImageNamed:@"clock.arrow.circlepath"];
    content.imageProperties.maximumSize = CGSizeMake(80, 60);
    content.imageProperties.reservedLayoutSize = CGSizeMake(80, 60);
    content.imageProperties.cornerRadius = 6;
    cell.contentConfiguration = content;
    cell.accessibilityIdentifier = [NSString stringWithFormat:@"save-%ld", (long)path.row];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    FFXSave *entry = _files[index.row];
    if (self.start) {
        void (^start)(FFXSave *) = self.start;
        [self.navigationController dismissViewControllerAnimated:YES completion:^{ start(entry); }];
        return;
    }
    NSString *prompt = [NSString stringWithFormat:@"Load %@?", _dates[index.row]];
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:prompt
        message:@"You’ll lose any unsaved progress. Your memory card will stay unchanged."
        preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Load" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *) {
        [self.session loadQuickSave:entry];
        resume(self, self.session);
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}
@end

namespace {
UIStackView *page(UIViewController *controller) {
    // UIKit supplies the sheet material, including Reduce Transparency.
    if (@available(iOS 26.0, *)) controller.view.backgroundColor = UIColor.clearColor;
    else controller.view.backgroundColor = navy();
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [controller.view addSubview:scroll];
    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 16;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    UILayoutGuide *safe = controller.view.safeAreaLayoutGuide;
    UILayoutGuide *body = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:body.topAnchor constant:12],
        [stack.bottomAnchor constraintEqualToAnchor:body.bottomAnchor constant:-22],
        [stack.leadingAnchor constraintEqualToAnchor:body.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:body.trailingAnchor constant:-20],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40],
    ]];
    return stack;
}

UIView *groupActions(UIStackView *actions) {
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 260000
    if (@available(iOS 26.0, *)) {
        UIGlassContainerEffect *group = [UIGlassContainerEffect new];
        group.spacing = 8;
        UIVisualEffectView *view = [[UIVisualEffectView alloc] initWithEffect:group];
        UIView *content = view.contentView;
        actions.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:actions];
        [NSLayoutConstraint activateConstraints:@[
            [actions.topAnchor constraintEqualToAnchor:content.topAnchor],
            [actions.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
            [actions.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
            [actions.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        ]];
        return view;
    }
#endif
    return actions;
}
}

@interface FFXControlsPage : UIViewController
@property(nonatomic, strong) FFXSession *session;
@property(nonatomic, strong) FFXControls *controls;
@end

@implementation FFXControlsPage {
    UILabel *_percent;
    UISwitch *_showTouch;
    UIView *_touchRow;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Controls & Display";
    UIStackView *stack = page(self);
    _showTouch = [UISwitch new];
    _showTouch.accessibilityIdentifier = @"touchEnabled";
    [_showTouch addTarget:self action:@selector(touchChanged:) forControlEvents:UIControlEventValueChanged];
    _touchRow = toggle(@"Show touch controls", _showTouch);
    [stack addArrangedSubview:_touchRow];
    __weak FFXControlsPage *owner = self;
    self.controls.devicesChanged = ^{ [owner refreshDevices]; };
    [self refreshDevices];
    UILabel *title = line(@"Touch control opacity", UIFontTextStyleBody, UIColor.labelColor);
    _percent = line(@"", UIFontTextStyleSubheadline, caption());
    [_percent setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[title, _percent]];
    row.spacing = 12;
    row.alignment = UIStackViewAlignmentCenter;
    [stack addArrangedSubview:row];
    [stack setCustomSpacing:4 afterView:row];
    UISlider *opacity = [UISlider new];
    opacity.accessibilityIdentifier = @"opacity";
    opacity.accessibilityLabel = title.text;
    opacity.minimumValue = 0.25;
    opacity.maximumValue = 1;
    opacity.value = self.controls.controlOpacity;
    [opacity addTarget:self action:@selector(opacityChanged:) forControlEvents:UIControlEventValueChanged];
    [self updateOpacityLabel:opacity];
    [stack addArrangedSubview:opacity];
    if (self.controls.hapticsAvailable) {
        UISwitch *haptics = [UISwitch new];
        haptics.on = self.controls.hapticsEnabled;
        [haptics addTarget:self action:@selector(hapticsChanged:) forControlEvents:UIControlEventValueChanged];
        [stack addArrangedSubview:toggle(@"Button haptics", haptics)];
    }
    UISwitch *stats = [UISwitch new];
    stats.accessibilityIdentifier = @"showStats";
    stats.on = self.session.showStats;
    [stats addTarget:self action:@selector(statsChanged:) forControlEvents:UIControlEventValueChanged];
    [stack addArrangedSubview:toggle(@"Show performance", stats)];
    [stack addArrangedSubview:line(@"100% means normal game speed. Hz counts pictures sent to the display. At full speed, 30 Hz is common.",
        UIFontTextStyleFootnote, caption())];
    [stack addArrangedSubview:action(@"Keyboard Shortcuts", @"keyboard", @"keyboardHelp", self, @selector(showKeyboard))];
    [stack addArrangedSubview:action(@"Review Test Details", @"doc.text.magnifyingglass", @"testDetails", self, @selector(showDetails))];
    [stack addArrangedSubview:line(@"Review a short text summary before copying it. Nothing is sent automatically.", UIFontTextStyleFootnote, caption())];
}
- (void)refreshDevices {
    _showTouch.on = self.controls.touchEnabled;
    _touchRow.hidden = !self.controls.controllerConnected && !self.controls.keyboardConnected;
}
- (void)showKeyboard {
    UIAlertController *help = [UIAlertController alertControllerWithTitle:@"Hardware Keyboard"
        message:@"Esc   Pause or resume\nArrows   Directional pad\nWASD   Left stick\nIJKL   Right stick\n\nZ   Cross      X   Circle\nC   Square      V   Triangle\nQ / E   L1 / R1      1 / 3   L2 / R2\nReturn   Start      Delete   Select"
        preferredStyle:UIAlertControllerStyleAlert];
    [help addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:help animated:YES completion:nil];
}
- (void)showDetails {
    // An allowlist, independent of log files, disc names and saved data.
    BOOL pad = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
    NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    NSMutableArray<NSString *> *inputs = [NSMutableArray array];
    if (self.controls.touchEnabled) [inputs addObject:@"Touch"];
    if (self.controls.controllerConnected) [inputs addObject:@"Gamepad"];
    if (self.controls.keyboardConnected) [inputs addObject:@"Keyboard"];
    FFXSession *session = self.session;
    NSString *mode = session.renderScale ? [NSString stringWithFormat:@"%ld×", (long)session.renderScale] : @"Auto";
    NSString *fallback = session.upscalerStatus;
    NSString *filter = fallback.length ? [NSString stringWithFormat:@"%@\n%@", session.upscalerName, fallback] : session.upscalerName;
    NSString *summary = [NSString stringWithFormat:
        @"FFX Recomp %@ · %@ %ld.%ld\nScene %@\nDisplay %@\nLast sample %@\nSelected %@ · Smooth edges %@ · Text %@\nUpscaler %@\n%@",
        version, pad ? @"iPadOS" : @"iOS", (long)os.majorVersion, (long)os.minorVersion,
        session.pictureDescription, session.outputDescription, session.performance ?: @"pending",
        mode, session.smoothEdges ? @"on" : @"off", textName(session.textStyle), filter,
        inputs.count ? [inputs componentsJoinedByString:@" · "] : @"No input connected"];
    UIAlertController *preview = [UIAlertController alertControllerWithTitle:@"Test Details" message:summary preferredStyle:UIAlertControllerStyleAlert];
    [preview addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [preview addAction:[UIAlertAction actionWithTitle:@"Copy" style:UIAlertActionStyleDefault handler:^(UIAlertAction *) {
        [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":summary}]
            options:@{UIPasteboardOptionLocalOnly:@YES, UIPasteboardOptionExpirationDate:[NSDate dateWithTimeIntervalSinceNow:600]}];
    }]];
    [self presentViewController:preview animated:YES completion:nil];
}
- (void)updateOpacityLabel:(UISlider *)slider {
    _percent.text = [NSString stringWithFormat:@"%.0f%%", 100.0 * slider.value];
    slider.accessibilityValue = _percent.text;
}
- (void)opacityChanged:(UISlider *)slider {
    self.controls.controlOpacity = slider.value;
    [self updateOpacityLabel:slider];
}
- (void)touchChanged:(UISwitch *)control { self.controls.touchEnabled = control.on; }
- (void)statsChanged:(UISwitch *)control { self.session.showStats = control.on; }
- (void)hapticsChanged:(UISwitch *)control { self.controls.hapticsEnabled = control.on; }
@end

@interface FFXPauseController : UIViewController
@property(nonatomic, strong) FFXSession *session;
@property(nonatomic, strong) FFXControls *controls;
@end

@implementation FFXPauseController {
    UIStackView *_actions;
    FFXPictureView *_picture;
}
- (BOOL)canBecomeFirstResponder { return YES; }
- (NSArray<UIKeyCommand *> *)keyCommands {
    if (self.navigationController.topViewController != self || self.presentedViewController) return @[];
    UIKeyCommand *key = [UIKeyCommand keyCommandWithInput:UIKeyInputEscape modifierFlags:0 action:@selector(resume)];
    key.discoverabilityTitle = @"Resume";
    return @[key];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self becomeFirstResponder];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Paused";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Resume"
        style:UIBarButtonItemStyleDone target:self action:@selector(resume)];
    self.navigationItem.rightBarButtonItem.accessibilityIdentifier = @"resume";
    UIStackView *stack = page(self);
    _actions = [[UIStackView alloc] initWithArrangedSubviews:@[
        action(@"Quick Save", @"square.and.arrow.down", @"quickSave", self, @selector(save)),
        action(@"Quick Load", @"clock.arrow.circlepath", @"quickLoad", self, @selector(loadList)),
    ]];
    _actions.distribution = UIStackViewDistributionFillEqually;
    _actions.spacing = 12;
    [stack addArrangedSubview:groupActions(_actions)];
    if (self.session.cardWarning) {
        UILabel *warning = line(self.session.cardWarning, UIFontTextStyleCallout, UIColor.systemYellowColor);
        warning.accessibilityIdentifier = @"pausedCardWarning";
        [stack addArrangedSubview:warning];
    }
    _picture = [[FFXPictureView alloc] initWithSession:self.session];
    [stack addArrangedSubview:_picture];
    [stack addArrangedSubview:action(@"Controls & Display", @"gamecontroller", @"controls", self, @selector(inputPage))];
    UILabel *note = line(@"Picture settings apply when you resume.", UIFontTextStyleFootnote, caption());
    note.textAlignment = NSTextAlignmentCenter;
    [stack addArrangedSubview:note];
}
- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    BOOL vertical = self.view.bounds.size.width < 370 ||
        UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory);
    _actions.axis = vertical ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [_picture refresh];
}
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        [self->_picture refresh];
    }];
}
- (void)resume { resume(self, self.session); }
- (void)save { [self.session quickSave]; [self resume]; }
- (void)loadList {
    FFXSaveList *list = [[FFXSaveList alloc] initWithStyle:UITableViewStyleInsetGrouped];
    list.session = self.session;
    [self.navigationController pushViewController:list animated:YES];
}
- (void)inputPage {
    FFXControlsPage *page = [FFXControlsPage new];
    page.session = self.session;
    page.controls = self.controls;
    [self.navigationController pushViewController:page animated:YES];
}
@end

UIViewController *FFXQuickStartMenu(FFXSession *session, void (^start)(FFXSave *)) {
    FFXSaveList *list = [[FFXSaveList alloc] initWithStyle:UITableViewStyleInsetGrouped];
    list.session = session;
    list.start = start;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:list];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    nav.preferredContentSize = CGSizeMake(458, 508);
    nav.view.tintColor = accent();
    return nav;
}

UIViewController *FFXPauseMenu(FFXSession *session, FFXControls *controls) {
    FFXPauseController *root = [FFXPauseController new];
    root.session = session;
    root.controls = controls;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    nav.modalInPresentation = YES;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    nav.preferredContentSize = CGSizeMake(480, 610);
    nav.view.tintColor = accent();
    return nav;
}
