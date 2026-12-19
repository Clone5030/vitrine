#pragma once
#import <UIKit/UIKit.h>

@interface SAPPlaylistPickerController : UITableViewController <UISearchResultsUpdating>
@property(nonatomic,copy) void (^onChoose)(NSDictionary *,UIViewController *);
// How many releases the choice adds; the footer says so.
@property(nonatomic) NSUInteger releaseCount;
@end
