#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

BOOL wq_auth_has_valid_session(void);
// Session material used by authenticated first-party API features.
FOUNDATION_EXPORT NSString *wq_auth_saved_license(void);
FOUNDATION_EXPORT NSString *wq_auth_hardware_id(void);
FOUNDATION_EXPORT NSString *wq_auth_client_package(void);
FOUNDATION_EXPORT NSString *wq_auth_client_version(void);
FOUNDATION_EXPORT NSDate *_Nullable wq_auth_expiry_date(void);
FOUNDATION_EXPORT NSString *wq_auth_status(void);

@interface WQAuthGateViewController : UIViewController
@property (nonatomic, copy, nullable) void (^onAuthenticated)(NSURL *_Nullable pendingURL);
@property (nonatomic, copy, nullable) void (^onAuthenticationExpired)(void);
@property (nonatomic, copy, nullable) NSURL *pendingURL;
- (void)beginSessionMonitoring;
- (void)showSessionExpired;
@end

NS_ASSUME_NONNULL_END
