#import "VitrineLook.h"
#import "SAPLog.h"
#import <dlfcn.h>

const SAPVitrine *SAPVitrineLook(void) {
    static SAPVitrine look;
    static BOOL complete;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray<NSString *> *missing=[NSMutableArray array];
        NSUInteger names=0;
#define SAP_FUNCTION(result, name, arguments) names++;*(void **)&look.name=dlsym(RTLD_DEFAULT,#name);if(!look.name)[missing addObject:@#name];
#define SAP_NUMBER(name) SAP_FUNCTION(,name,)
        SAP_VITRINE_FUNCTIONS(SAP_FUNCTION)
        SAP_VITRINE_NUMBERS(SAP_NUMBER)
        complete=!missing.count;
        if(missing.count && missing.count<names)SAPLog(@"settings look: Vitrine lacks %@",[missing componentsJoinedByString:@", "]);
    });
    return complete?&look:NULL;
}

UIFont *SAPTitleFont(UIFontTextStyle plain) {
    const SAPVitrine *look=SAPVitrineLook();return look?look->SGTitleFont():[UIFont preferredFontForTextStyle:plain];
}
UIFont *SAPSubtitleFont(UIFontTextStyle plain) {
    const SAPVitrine *look=SAPVitrineLook();return look?look->SGSubtitleFont():[UIFont preferredFontForTextStyle:plain];
}
UIColor *SAPSubtitleColor(void) {const SAPVitrine *look=SAPVitrineLook();return look?look->SGGrey():UIColor.secondaryLabelColor;}
UIColor *SAPAccentColor(void) {const SAPVitrine *look=SAPVitrineLook();return look?look->SGAccentFill():UIColor.systemGreenColor;}
UISwitch *SAPNewSwitch(void) {
    UISwitch *toggle=[UISwitch new];
    if(SAPVitrineLook())toggle.onTintColor=SAPAccentColor();
    return toggle;
}
void SAPPresentAlert(UIViewController *page, UIAlertController *alert) {
    const SAPVitrine *look=SAPVitrineLook();if(look)look->SGPresentDark(alert);
    [page presentViewController:alert animated:YES completion:nil];
}
