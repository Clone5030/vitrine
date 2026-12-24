#pragma once
#import <UIKit/UIKit.h>

// The look of Vitrine's own settings pages, for Pixie's. Vitrine draws it (tweak/Sources/Settings/SGPageStyle.h and
// SGPage.h say what each function does) and Pixie finds the functions by name, so a change there shows here too. Every
// name is in one of these two lists, and scripts/check-pixie.py stops a --pixie build when Vitrine no longer has one.
// harness/pixie-settings compares the types with Vitrine's headers.
#define SAP_VITRINE_FUNCTIONS(X) \
    X(void, SGPageLoads, (UITableViewController *page)) \
    X(void, SGPageAppears, (UITableViewController *page)) \
    X(void, SGPageGoes, (UITableViewController *page)) \
    X(void, SGFitPageColumn, (UITableViewController *page)) \
    X(void, SGInsetForBars, (UITableView *table)) \
    X(void, SGDressTable, (UITableView *table)) \
    X(UIFont *, SGTitleFont, (void)) \
    X(UIFont *, SGSubtitleFont, (void)) \
    X(BOOL, SGAccessibilityTextSize, (void)) \
    X(UIColor *, SGGrey, (void)) \
    X(UIColor *, SGRed, (void)) \
    X(UIColor *, SGAccentMark, (void)) \
    X(UIColor *, SGAccentFill, (void)) \
    X(UIColor *, SGCardBackground, (void)) \
    X(UITableViewCell *, SGDequeueCell, (UITableView *table, NSString *identifier)) \
    X(void, SGFillCell, (UITableViewCell *cell, NSString *title, NSString *subtitle, UIColor *color, NSString *symbol)) \
    X(void, SGSeparatorFrom, (UITableViewCell *cell, CGFloat start)) \
    X(UIImage *, SGTileImageTinted, (NSString *symbol, UIColor *color)) \
    X(UIImageView *, SGChevronView, (void)) \
    X(UIImageView *, SGOutsideArrow, (void)) \
    X(UILabel *, SGValueLabel, (NSString *value)) \
    X(CGFloat, SGSectionHeaderHeight, (void)) \
    X(UIView *, SGSectionHeaderAsIs, (UITableView *table, NSString *title)) \
    X(CGFloat, SGSectionFooterHeight, (UITableView *table, NSString *text)) \
    X(UIView *, SGSectionFooter, (UITableView *table, NSString *text)) \
    X(void, SGAskToErase, (NSString *title, NSString *message, NSString *button, void (^then)(void))) \
    X(void, SGPresentDark, (UIViewController *controller))
#define SAP_VITRINE_NUMBERS(N) \
    N(SGTileRowInset) \
    N(SGSectionGap) \
    N(SGCardRadius)

typedef struct {
#define SAP_FUNCTION(result, name, arguments) result (*name) arguments;
#define SAP_NUMBER(name) const CGFloat *name;
    SAP_VITRINE_FUNCTIONS(SAP_FUNCTION)
    SAP_VITRINE_NUMBERS(SAP_NUMBER)
#undef SAP_FUNCTION
#undef SAP_NUMBER
} SAPVitrine;

// All of it, or NULL without Vitrine: Pixie's pages then keep the plain system look they had. Main thread.
const SAPVitrine *SAPVitrineLook(void);

// Vitrine's, or the plain look's beside it.
UIFont *SAPTitleFont(UIFontTextStyle plain);
UIFont *SAPSubtitleFont(UIFontTextStyle plain);
UIColor *SAPSubtitleColor(void);
UIColor *SAPAccentColor(void);
// A switch in the accent color.
UISwitch *SAPNewSwitch(void);
// Presents an alert, dark over Vitrine's pages whatever the phone is set to.
void SAPPresentAlert(UIViewController *page, UIAlertController *alert);
