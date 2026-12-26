#import "Core/SGCore.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "Flags.h"

static NSString *flagState(const SGFlagDef *flag, id value) {
    if (value) return flag->type == SGFlagBool ? SGL([value boolValue] ? @"forced on" : @"forced off") : [NSString stringWithFormat:SGL(@"forced %@"), value];
    switch (flag->type) {
        case SGFlagBool: return SGL(flag->value ? @"on by default" : @"off by default");
        case SGFlagInt: return [NSString stringWithFormat:SGL(@"%ld by default, %ld to %ld"), flag->value, flag->lower, flag->upper];
        case SGFlagEnum: return SGL(@"text value");
        default: return SGL(@"type unknown");
    }
}

// A flag: its name, where it is from and what it holds, and Auto, Off and On beside them, or under them at the
// accessibility text sizes. The control is kept with the cell, as the list is long and scrolls fast.
@interface SGFlagCell : UITableViewCell
@property (nonatomic, readonly) UISegmentedControl *control;
- (void)showControl:(BOOL)shows;
@end

static const CGFloat kControlWidth = 144;

@implementation SGFlagCell {
    CGFloat _besideWidth;   // the control's, where it stands beside the name
}

// kControlWidth in three equal parts holds "Auto", "Off" and "On", and cuts "Desactivado" even in the smallest type
// SGFitSegments takes. Where a word does not fit its part, the parts are as wide as their words.
- (CGFloat)fitBeside {
    _control.apportionsSegmentWidthsByContent = NO;
    SGFitSegments(_control, kControlWidth);
    UIFont *font = [_control titleTextAttributesForState:UIControlStateNormal][NSFontAttributeName];
    for (NSUInteger i = 0; i < _control.numberOfSegments; i++) {
        if ([[_control titleForSegmentAtIndex:i] sizeWithAttributes:@{NSFontAttributeName: font}].width <= kControlWidth / 3 - 4) continue;
        _control.apportionsSegmentWidthsByContent = YES;
        return MAX(kControlWidth, ceil(_control.intrinsicContentSize.width));
    }
    return kControlWidth;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if (!(self = [super initWithStyle:style reuseIdentifier:identifier])) return nil;
    _control = [[UISegmentedControl alloc] initWithItems:@[SGL(@"Auto"), SGL(@"Off"), SGL(@"On")]];
    return self;
}

// The text keeps clear of the control through its margins, which the row's height follows.
- (void)showControl:(BOOL)shows {
    _control.hidden = !shows;
    if (!shows) return;
    UIListContentConfiguration *content = (UIListContentConfiguration *)self.contentConfiguration;
    NSDirectionalEdgeInsets margins = content.directionalLayoutMargins;
    if (SGAccessibilityTextSize()) {
        _control.apportionsSegmentWidthsByContent = NO;
        margins.bottom += SGFitSegments(_control, self.contentView.bounds.size.width - 32) + 9;
    } else {
        _besideWidth = [self fitBeside];
        margins.trailing += _besideWidth + 12;
    }
    content.directionalLayoutMargins = margins;
    self.contentConfiguration = content;
    // The first configuration puts a content view of its own in place of the cell's.
    if (_control.superview != self.contentView) [self.contentView addSubview:_control];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (_control.hidden) return;
    CGSize size = self.contentView.bounds.size;
    BOOL below = SGAccessibilityTextSize();
    // The width the font was chosen for, or a wider control would take another font and give up its parts.
    CGFloat height = SGFitSegments(_control, below ? size.width - 32 : kControlWidth), width = below ? size.width - 32 : _besideWidth;
    CGFloat y = below ? size.height - 11 - height : (size.height - height) / 2;
    BOOL mirrored = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    _control.frame = CGRectMake(mirrored ? 16 : size.width - 16 - width, y, width, height);
}

@end

// Every flag in SGFlagTable, filtered by the search words; forced flags first while the search
// is empty. Bool flags get an Auto / Off / On control, the others a text field in an alert.
@interface SGFlagsPage : SGPage <UISearchBarDelegate>
@end

@implementation SGFlagsPage {
    NSArray<NSNumber *> *_shown;
    NSDictionary<NSString *, id> *_overrides;
    UISearchBar *_search;
    UIView *_header;
}

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = SGL(@"All flags");
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _search = [UISearchBar new];
    _search.placeholder = [NSString stringWithFormat:SGL(@"Search %lu flags"), (unsigned long)SGFlagCount];
    SGDressSearchBar(_search);
    _search.delegate = self;
    _header = SGNote(@"Auto keeps Spotify's value. Forcing a flag can break parts of Spotify; set it back to Auto to undo it.");
    [_header addSubview:_search];
    self.tableView.tableHeaderView = _header;
    [self reload];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    // The field keeps 8pt of its own at either side, so it lines up with the card.
    UIEdgeInsets margins = self.tableView.layoutMargins;
    CGFloat height = SGSearchBarHeight();
    _search.searchTextField.font = SGSearchFont();
    _search.frame = CGRectMake(margins.left - 8, 4, self.tableView.bounds.size.width - margins.left - margins.right + 16, height);
    SGFitNote(self.tableView, _header, height + 12, 0);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGInsetForBars(self.tableView);
}

- (void)reload {
    NSMutableDictionary *overrides = [NSMutableDictionary dictionary];
    NSDictionary *defaults = NSUserDefaults.standardUserDefaults.dictionaryRepresentation;
    for (NSString *key in defaults) {
        if (![key hasPrefix:SGFlagOverridePrefix]) continue;
        NSString *flag = [key substringFromIndex:SGFlagOverridePrefix.length];
        overrides[flag] = SGFlagOverride(flag);
    }
    NSArray<NSString *> *words = [_search.text.lowercaseString componentsSeparatedByString:@" "];
    NSMutableArray *forced = [NSMutableArray array], *rest = [NSMutableArray array];
    for (NSUInteger i = 0; i < SGFlagCount; i++) {
        NSString *key = @(SGFlagTable[i].key);
        BOOL match = YES;
        for (NSString *word in words) match = match && (!word.length || [key containsString:word]);
        if (match) [overrides[key] ? forced : rest addObject:@(i)];
    }
    _overrides = overrides;
    _shown = [forced arrayByAddingObjectsFromArray:rest];
    [self.tableView reloadData];
}

- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {
    [self reload];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {
    [bar resignFirstResponder];
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    return SGSectionGap;
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)_shown.count;
}

- (const SGFlagDef *)flagAt:(NSInteger)row {
    return &SGFlagTable[_shown[(NSUInteger)row].unsignedIntegerValue];
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    const SGFlagDef *flag = [self flagAt:path.row];
    SGFlagCell *cell = [table dequeueReusableCellWithIdentifier:@"flag"] ?: [[SGFlagCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"flag"];
    NSString *key = @(flag->key);
    NSUInteger dot = [key rangeOfString:@"."].location;
    id value = _overrides[key];
    SGFillCell(cell, [key substringFromIndex:dot + 1],
             [NSString stringWithFormat:@"%@ · %@", [key substringToIndex:dot], flagState(flag, value)],
             value ? SGAccentMark() : nil, nil);
    BOOL choice = flag->type == SGFlagBool;
    [cell showControl:choice];
    cell.selectionStyle = choice ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
    if (!choice) {
        cell.accessoryView = SGChevronView();
        return cell;
    }
    cell.control.selectedSegmentIndex = value ? ([value boolValue] ? 2 : 1) : 0;
    cell.control.accessibilityLabel = [key substringFromIndex:dot + 1];
    cell.control.tag = path.row;
    [cell.control removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
    [cell.control addTarget:self action:@selector(segmentChanged:) forControlEvents:UIControlEventValueChanged];
    return cell;
}

- (void)segmentChanged:(UISegmentedControl *)control {
    NSString *key = @([self flagAt:control.tag]->key);
    NSInteger index = control.selectedSegmentIndex;
    [self store:index == 0 ? nil : @(index == 2) forKey:key row:control.tag];
}

- (void)store:(id)value forKey:(NSString *)key row:(NSInteger)row {
    SGSetFlagOverride(key, value);
    NSMutableDictionary *overrides = [_overrides mutableCopy];
    overrides[key] = value;
    _overrides = overrides;
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:row inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    const SGFlagDef *flag = [self flagAt:path.row];
    if (flag->type == SGFlagBool) return;
    NSString *key = @(flag->key);
    id value = _overrides[key];
    NSString *hint = flag->type == SGFlagUnknown ? SGL(@"true or false, a number, or a text value") : flagState(flag, value);
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[key substringFromIndex:[key rangeOfString:@"."].location + 1] message:hint preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = value ? [value description] : @"";
        field.keyboardType = flag->type == SGFlagInt ? UIKeyboardTypeNumbersAndPunctuation : UIKeyboardTypeDefault;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Auto") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self store:nil forKey:key row:path.row];
    }]];
    __weak UIAlertController *weakAlert = alert;   // its action would keep it, and this page
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Force") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *text = weakAlert.textFields.firstObject.text;
        if (!text.length) return;
        NSInteger number = 0;
        NSScanner *scanner = [NSScanner scannerWithString:text];
        if (flag->type == SGFlagInt && !([scanner scanInteger:&number] && scanner.atEnd)) return;
        [self store:flag->type == SGFlagInt ? @(number) : text forKey:key row:path.row];
    }]];
    SGPresentDark(alert);
    [self presentViewController:alert animated:YES completion:nil];
}

@end

UIViewController *SGAllFlagsPage(void) {
    return [SGFlagsPage new];
}
