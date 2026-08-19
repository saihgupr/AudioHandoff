#import <UIKit/UIKit.h>

@interface PSListController : UIViewController <UITableViewDelegate, UITableViewDataSource>
- (UITableView *)table;
- (void)reload;
@end

@interface AHPRootListController : PSListController
@end
