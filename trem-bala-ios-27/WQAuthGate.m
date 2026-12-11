#import "WQAuthGate.h"
#import "WQUI.h"
#import <Security/Security.h>
#import <CommonCrypto/CommonDigest.h>
#import <math.h>

static NSString *const kWQAuthRememberKey = @"WQKeyAuthRememberLicense";
static NSString *const kWQAuthLicenseService = @"cz.kolbi.wqfiles.keyauth.license";
static NSString *const kWQAuthLicenseAccount = @"license";
static NSString *const kWQAuthHardwareIDService = @"cz.kolbi.wqfiles.keyauth.hwid";
static NSString *const kWQAuthHardwareIDAccount = @"device-id";
static NSString *const kWQAuthConfirmationService = @"cz.kolbi.wqfiles.keyauth.confirmation";
static NSString *const kWQAuthConfirmationAccount = @"validated-license";
static NSString *const kWQAuthRuntimeSignatureKey = @"WQKeyAuthRuntimeSignature";
static NSString *const kWQAuthValidatedKey = @"WQKeyAuthLicenseValidated";
static NSString *const kWQAuthStatusKey = @"WQKeyAuthLicenseStatus";
static NSString *const kWQAuthMessageKey = @"WQKeyAuthLicenseMessage";
static NSString *const kWQAuthExpiryKey = @"WQKeyAuthLicenseExpiry";
static NSString *const kWQAuthBaseURL = @"https://ph-api-production-afdd7f09.up.railway.app/api/license/validate";
static const NSTimeInterval kWQAuthRecentValidationAge = 24 * 60 * 60;
static const NSTimeInterval kWQAuthRevalidationInterval = 5 * 60;
static NSString *wq_auth_ephemeral_license;

typedef void (^WQAuthCompletion)(BOOL valid, NSString *message, BOOL definitiveFailure);

static NSString *wq_auth_config(NSString *key)
{
    id value = NSBundle.mainBundle.infoDictionary[key];
    if ([value isKindOfClass:NSString.class] && [value length]) return value;
    if ([key isEqualToString:@"WQLicenseAPIBase"]) return kWQAuthBaseURL;
    if ([key isEqualToString:@"WQLicensePackage"]) return @"cz.kolbi.wqfiles";
    if ([key isEqualToString:@"WQLicenseAppVersion"]) return @"0.9.3";
    return @"";
}

static NSDate *wq_auth_expiry(id value);
static NSDictionary *wq_auth_confirmation(void);
static void wq_auth_ensure_runtime_state(void);
static BOOL wq_auth_should_force_logout(void);

static NSString *wq_auth_runtime_signature(void)
{
    NSString *material = [@[kWQAuthBaseURL, wq_auth_config(@"WQLicenseAPIBase"),
                            wq_auth_config(@"WQLicensePackage"), wq_auth_config(@"WQLicenseAppVersion")]
                          componentsJoinedByString:@"|"];
    NSData *data = [material dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (NSUInteger i = 0; i < sizeof(digest); i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

static void wq_auth_delete_confirmation(void)
{
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kWQAuthConfirmationService,
        (__bridge id)kSecAttrAccount: kWQAuthConfirmationAccount,
    };
    SecItemDelete((__bridge CFDictionaryRef)query);
}

static BOOL wq_auth_is_configured(void)
{
    wq_auth_ensure_runtime_state();
    return wq_auth_config(@"WQLicenseAPIBase").length &&
        wq_auth_config(@"WQLicensePackage").length && wq_auth_config(@"WQLicenseAppVersion").length;
}

static NSString *wq_auth_keychain_hardware_id(void)
{
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kWQAuthHardwareIDService,
        (__bridge id)kSecAttrAccount: kWQAuthHardwareIDAccount,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
    };
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) != errSecSuccess || !result) return nil;
    NSData *data = CFBridgingRelease(result);
    NSString *saved = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return [[[NSUUID alloc] initWithUUIDString:saved] UUIDString];
}

static BOOL wq_auth_store_keychain_hardware_id(NSString *identifier)
{
    NSData *data = [identifier dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kWQAuthHardwareIDService,
        (__bridge id)kSecAttrAccount: kWQAuthHardwareIDAccount,
    };
    NSDictionary *attributes = @{
        (__bridge id)kSecValueData: data,
        (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    };
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)attributes);
    if (status == errSecItemNotFound) {
        NSMutableDictionary *item = [query mutableCopy];
        [item addEntriesFromDictionary:attributes];
        status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    }
    return status == errSecSuccess;
}

NSString *wq_auth_hardware_id(void)
{
    static NSObject *lock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ lock = [NSObject new]; });
    @synchronized (lock) {
        static NSString *hardwareID;
        if (hardwareID.length) return hardwareID;

        hardwareID = wq_auth_keychain_hardware_id();
        if (!hardwareID.length) {
            NSString *confirmed = wq_auth_confirmation()[@"hardwareID"];
            hardwareID = [[[NSUUID alloc] initWithUUIDString:confirmed] UUIDString];
        }
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        if (!hardwareID.length) hardwareID = UIDevice.currentDevice.identifierForVendor.UUIDString;
        if (!hardwareID.length) {
            NSString *legacy = [defaults stringForKey:@"WQKeyAuthHardwareID"];
            hardwareID = [[[NSUUID alloc] initWithUUIDString:legacy] UUIDString];
        }
        if (!hardwareID.length) hardwareID = NSUUID.UUID.UUIDString;
        if (!wq_auth_store_keychain_hardware_id(hardwareID))
            [defaults setObject:hardwareID forKey:@"WQKeyAuthHardwareID"];
        else
            [defaults removeObjectForKey:@"WQKeyAuthHardwareID"];
        return hardwareID;
    }
}

NSString *wq_auth_saved_license(void)
{
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kWQAuthLicenseService,
        (__bridge id)kSecAttrAccount: kWQAuthLicenseAccount,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
    };
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status != errSecSuccess || !result) return @"";
    NSData *data = CFBridgingRelease(result);
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
}

static BOOL wq_auth_store_license(NSString *license)
{
    NSData *data = [license dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kWQAuthLicenseService,
        (__bridge id)kSecAttrAccount: kWQAuthLicenseAccount,
    };
    NSDictionary *attributes = @{
        (__bridge id)kSecValueData: data,
        (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    };
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)attributes);
    if (status == errSecItemNotFound) {
        NSMutableDictionary *item = [query mutableCopy];
        [item addEntriesFromDictionary:attributes];
        status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    }
    return status == errSecSuccess;
}

static void wq_auth_delete_license(void)
{
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kWQAuthLicenseService,
        (__bridge id)kSecAttrAccount: kWQAuthLicenseAccount,
    };
    SecItemDelete((__bridge CFDictionaryRef)query);
}

static NSDictionary *wq_auth_confirmation(void)
{
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kWQAuthConfirmationService,
        (__bridge id)kSecAttrAccount: kWQAuthConfirmationAccount,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
    };
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) != errSecSuccess || !result) return nil;
    NSData *data = CFBridgingRelease(result);
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [object isKindOfClass:NSDictionary.class] ? object : nil;
}

static void wq_auth_store_confirmation(NSString *license)
{
    NSDictionary *confirmation = @{
        @"license": license,
        @"runtimeSignature": wq_auth_runtime_signature(),
        @"hardwareID": wq_auth_hardware_id(),
        @"validatedAt": @(NSDate.date.timeIntervalSince1970),
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:confirmation options:0 error:nil];
    if (!data) return;
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kWQAuthConfirmationService,
        (__bridge id)kSecAttrAccount: kWQAuthConfirmationAccount,
    };
    NSDictionary *attributes = @{
        (__bridge id)kSecValueData: data,
        (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    };
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)attributes);
    if (status == errSecItemNotFound) {
        NSMutableDictionary *item = [query mutableCopy];
        [item addEntriesFromDictionary:attributes];
        SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    }
}

static void wq_auth_clear_session(void)
{
    wq_auth_delete_license();
    wq_auth_delete_confirmation();
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setBool:NO forKey:kWQAuthRememberKey];
    [defaults removeObjectForKey:kWQAuthValidatedKey];
    [defaults removeObjectForKey:kWQAuthStatusKey];
    [defaults removeObjectForKey:kWQAuthMessageKey];
    [defaults removeObjectForKey:kWQAuthExpiryKey];
}

static void wq_auth_ensure_runtime_state(void)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *current = wq_auth_runtime_signature();
    NSString *previous = [defaults stringForKey:kWQAuthRuntimeSignatureKey];
    if (!previous) {
        [defaults setObject:current forKey:kWQAuthRuntimeSignatureKey];
    } else if (![previous isEqualToString:current]) {
        [defaults setObject:current forKey:kWQAuthRuntimeSignatureKey];
        wq_auth_clear_session();
    }
}

static BOOL wq_auth_session_is_valid(NSString *license)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSDictionary *confirmation = wq_auth_confirmation();
    NSString *saved = wq_auth_saved_license();
    double validatedAt = [confirmation[@"validatedAt"] doubleValue];
    double now = NSDate.date.timeIntervalSince1970;
    BOOL ephemeral = [wq_auth_ephemeral_license isEqualToString:license];
    if (![defaults boolForKey:kWQAuthValidatedKey] || (!ephemeral && ![saved isEqualToString:license]) ||
        ![confirmation[@"license"] isEqualToString:license] ||
        ![confirmation[@"runtimeSignature"] isEqualToString:wq_auth_runtime_signature()] ||
        ![confirmation[@"hardwareID"] isEqualToString:wq_auth_hardware_id()] ||
        validatedAt <= 0 || now < validatedAt || now - validatedAt > kWQAuthRecentValidationAge ||
        wq_auth_should_force_logout()) return NO;
    NSDate *expiry = wq_auth_expiry([defaults stringForKey:kWQAuthExpiryKey]);
    return !expiry || expiry.timeIntervalSinceNow > 0;
}

BOOL wq_auth_has_valid_session(void)
{
    NSString *license = wq_auth_saved_license();
    if (!license.length) license = wq_auth_ephemeral_license;
    return license.length > 0 && wq_auth_session_is_valid(license);
}

NSString *wq_auth_client_package(void)
{
    return wq_auth_config(@"WQLicensePackage");
}

NSString *wq_auth_client_version(void)
{
    return wq_auth_config(@"WQLicenseAppVersion");
}
NSDate *wq_auth_expiry_date(void)
{
    return wq_auth_expiry([NSUserDefaults.standardUserDefaults stringForKey:kWQAuthExpiryKey]);
}
NSString *wq_auth_status(void)
{
    return [NSUserDefaults.standardUserDefaults stringForKey:kWQAuthStatusKey] ?: @"";
}

static BOOL wq_auth_should_force_logout(void)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![[defaults stringForKey:kWQAuthRuntimeSignatureKey] isEqualToString:wq_auth_runtime_signature()]) return YES;
    NSString *status = [defaults stringForKey:kWQAuthStatusKey].lowercaseString ?: @"";
    for (NSString *invalid in @[@"expired", @"expiration", @"invalid", @"revoked", @"banned", @"used", @"hwid"]) {
        if ([status containsString:invalid]) return YES;
    }
    NSDate *expiry = wq_auth_expiry([defaults stringForKey:kWQAuthExpiryKey]);
    return expiry && expiry.timeIntervalSinceNow <= 0;
}

static NSString *wq_auth_expiry_text(NSDate *date)
{
    if (!date) return @"";
    NSISO8601DateFormatter *formatter = [NSISO8601DateFormatter new];
    formatter.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
    return [formatter stringFromDate:date];
}

static void wq_auth_persist_result(NSString *license, BOOL valid, NSString *status, NSDate *expiry)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    wq_auth_store_license(license);
    [defaults setBool:valid forKey:kWQAuthValidatedKey];
    [defaults setObject:status ?: @"unknown" forKey:kWQAuthStatusKey];
    [defaults setObject:wq_auth_expiry_text(expiry) forKey:kWQAuthExpiryKey];
    if (valid) {
        wq_auth_store_confirmation(license);
        if ([defaults boolForKey:kWQAuthRememberKey]) {
            wq_auth_ephemeral_license = nil;
        } else {
            wq_auth_ephemeral_license = [license copy];
            wq_auth_delete_license();
        }
    } else {
        wq_auth_delete_confirmation();
        if (![defaults boolForKey:kWQAuthRememberKey]) wq_auth_delete_license();
    }
}


static BOOL wq_auth_url_is_trusted(NSURL *url)
{
    NSNumber *port = url.port;
    return [url.scheme.lowercaseString isEqualToString:@"https"] &&
        [url.host.lowercaseString isEqualToString:@"ph-api-production-afdd7f09.up.railway.app"] && (!port || port.integerValue == 443);
}

@interface WQAuthRedirectDelegate : NSObject <NSURLSessionTaskDelegate>
@end

@implementation WQAuthRedirectDelegate

- (void)URLSession:(__unused NSURLSession *)session
              task:(__unused NSURLSessionTask *)task
willPerformHTTPRedirection:(__unused NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest *_Nullable))completionHandler
{
    completionHandler(wq_auth_url_is_trusted(request.URL) ? request : nil);
}

@end

static NSURLSession *wq_auth_network_session(void)
{
    static NSURLSession *session;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        configuration.URLCache = nil;
        configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        static WQAuthRedirectDelegate *redirectDelegate;
        redirectDelegate = [WQAuthRedirectDelegate new];
        session = [NSURLSession sessionWithConfiguration:configuration delegate:redirectDelegate delegateQueue:nil];
    });
    return session;
}


static NSDate *wq_auth_expiry(id value)
{
    if ([value isKindOfClass:NSNumber.class]) {
        double number = [value doubleValue];
        if (number > 1000000000000.0) return [NSDate dateWithTimeIntervalSince1970:number / 1000.0];
        if (number > 1500000000.0) return [NSDate dateWithTimeIntervalSince1970:number];
        return [NSDate dateWithTimeIntervalSinceNow:number > 0 && number <= 31 ? number * 86400.0 : number];
    }
    if (![value isKindOfClass:NSString.class] || ![value length]) return nil;
    NSString *text = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSScanner *scanner = [NSScanner scannerWithString:text];
    double number = 0;
    if ([scanner scanDouble:&number] && scanner.isAtEnd) return wq_auth_expiry(@(number));
    NSISO8601DateFormatter *iso = [NSISO8601DateFormatter new];
    iso.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
    NSDate *date = [iso dateFromString:text];
    if (!date) {
        iso.formatOptions = NSISO8601DateFormatWithInternetDateTime;
        date = [iso dateFromString:text];
    }
    if (date) return date;
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    for (NSString *format in @[@"yyyy-MM-dd HH:mm:ss", @"yyyy-MM-dd", @"dd/MM/yyyy", @"dd-MM-yyyy"]) {
        formatter.dateFormat = format;
        date = [formatter dateFromString:text];
        if (date) return date;
    }
    return nil;
}


static NSDictionary *wq_auth_json(NSData *data)
{
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [object isKindOfClass:NSDictionary.class] ? object : nil;
}



static BOOL wq_auth_boolean(id value, BOOL *recognized)
{
    if ([value isKindOfClass:NSNumber.class]) {
        if (recognized) *recognized = YES;
        return [value boolValue];
    }
    if ([value isKindOfClass:NSString.class]) {
        NSString *text = [[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
        if ([text isEqualToString:@"true"] || [text isEqualToString:@"1"] || [text isEqualToString:@"yes"]) {
            if (recognized) *recognized = YES;
            return YES;
        }
        if ([text isEqualToString:@"false"] || [text isEqualToString:@"0"] || [text isEqualToString:@"no"]) {
            if (recognized) *recognized = YES;
            return NO;
        }
    }
    if (recognized) *recognized = NO;
    return NO;
}


static void wq_auth_validate(NSString *license, WQAuthCompletion completion)
{
    wq_auth_ensure_runtime_state();
    NSString *baseURL = wq_auth_config(@"WQLicenseAPIBase");
    NSString *packageName = wq_auth_config(@"WQLicensePackage");
    NSString *appVersion = wq_auth_config(@"WQLicenseAppVersion");
    NSString *cleanLicense = [license stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!baseURL.length || !packageName.length || !appVersion.length) {
        completion(NO, @"A configuração da API de licença não está disponível nesta compilação.", YES);
        return;
    }
    if (!cleanLicense.length) {
        completion(NO, @"Digite sua chave de licença.", YES);
        return;
    }
    NSURL *url = [NSURL URLWithString:baseURL];
    if (!url || !wq_auth_url_is_trusted(url)) {
        completion(NO, @"O endereço da API de licença não é confiável.", YES);
        return;
    }
    NSDictionary *payload = @{
        @"key": cleanLicense,
        @"device_id": wq_auth_hardware_id(),
        @"package": packageName,
        @"app_version": appVersion,
    };
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    if (!body.length) {
        completion(NO, @"Não foi possível preparar a solicitação de licença.", YES);
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.HTTPBody = body;
    request.timeoutInterval = 20;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"TREM-BALA-PH/1.0" forHTTPHeaderField:@"User-Agent"];
    [[wq_auth_network_session() dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
        NSDictionary *json = data ? wq_auth_json(data) : nil;
        if (error) {
            completion(NO, @"Não foi possível conectar à API de licença. Verifique sua conexão e tente novamente.", NO);
            return;
        }
        if (!http || !wq_auth_url_is_trusted(http.URL)) {
            completion(NO, @"A API de licença retornou uma resposta inválida.", NO);
            return;
        }
        if (!json) {
            completion(NO, [NSString stringWithFormat:@"A API retornou HTTP %ld sem JSON válido.", (long)http.statusCode], NO);
            return;
        }
        BOOL recognized = NO;
        BOOL valid = wq_auth_boolean(json[@"valid"], &recognized);
        NSString *message = [json[@"message"] isKindOfClass:NSString.class] ? json[@"message"] : @"";
        NSString *code = [json[@"code"] isKindOfClass:NSString.class] ? json[@"code"] : @"";
        NSString *status = code.length ? code : (valid ? @"valid" : @"invalid");
        NSDate *expiry = wq_auth_expiry(json[@"expiresAt"] ?: json[@"expires_at"] ?: json[@"expiry"]);
        if (http.statusCode < 200 || http.statusCode >= 300) {
            NSString *detail = message.length ? message : [NSString stringWithFormat:@"A API respondeu HTTP %ld.", (long)http.statusCode];
            wq_auth_persist_result(cleanLicense, NO, status, expiry);
            completion(NO, detail, http.statusCode == 401 || http.statusCode == 403);
            return;
        }
        if (!recognized) {
            completion(NO, @"A resposta da API não contém o campo 'valid'.", NO);
            return;
        }
        if (!valid) {
            wq_auth_persist_result(cleanLicense, NO, status, expiry);
            completion(NO, message.length ? message : @"Chave inválida, expirada ou não autorizada.", YES);
            return;
        }
        if (expiry && expiry.timeIntervalSinceNow <= 0) {
            wq_auth_persist_result(cleanLicense, NO, @"expired", expiry);
            completion(NO, @"A licença expirou.", YES);
            return;
        }
        wq_auth_persist_result(cleanLicense, YES, status, expiry);
        completion(YES, message, NO);
    }] resume];
}
@interface WQAuthGateViewController ()
- (void)completeAuthenticationForLicense:(NSString *)license;
- (void)revalidateSession;
- (void)appDidBecomeActive:(NSNotification *)notification;
- (void)expireSessionWithMessage:(NSString *)message;
@end

@implementation WQAuthGateViewController {
    UITextField *_licenseField;
    UISwitch *_rememberSwitch;
    UIButton *_continueButton;
    UIActivityIndicatorView *_spinner;
    UILabel *_statusLabel;
    BOOL _validating;
    BOOL _sessionCheckInFlight;
    NSString *_activeLicense;
    NSTimer *_sessionTimer;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(appDidBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    self.title = @"FFH4X SKINS";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.view.tintColor = wq_accent_color();
    [self buildInterface];
    BOOL configured = wq_auth_is_configured();
    _licenseField.enabled = configured;
    _continueButton.enabled = configured;
    if (!configured) {
        _statusLabel.text = @"A API de licença não está configurada nesta compilação.";
        _statusLabel.textColor = UIColor.systemRedColor;
        return;
    }
    if ([NSUserDefaults.standardUserDefaults objectForKey:kWQAuthRememberKey] == nil)
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:kWQAuthRememberKey];
    BOOL remember = [NSUserDefaults.standardUserDefaults boolForKey:kWQAuthRememberKey];
    _rememberSwitch.on = remember;
    NSString *saved = remember ? wq_auth_saved_license() : @"";
    _licenseField.text = saved;
    if (saved.length && remember) {
        if (wq_auth_session_is_valid(saved)) [self completeAuthenticationForLicense:saved];
        else [self validateLicense:saved automatic:YES];
    }
}

- (void)buildInterface
{
    UIColor *blue = [UIColor colorWithRed:0.25 green:0.48 blue:1.0 alpha:1.0];
    UIColor *panel = [UIColor colorWithWhite:0.075 alpha:1.0];
    UIColor *row = [UIColor colorWithWhite:0.12 alpha:1.0];
    UIColor *muted = [UIColor colorWithWhite:0.62 alpha:1.0];
    self.view.backgroundColor = UIColor.blackColor;

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectZero];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = 10;
    [scroll addSubview:stack];

    UIStackView *brand = [[UIStackView alloc] initWithFrame:CGRectZero];
    brand.translatesAutoresizingMaskIntoConstraints = NO;
    brand.axis = UILayoutConstraintAxisHorizontal;
    brand.alignment = UIStackViewAlignmentCenter;
    brand.spacing = 0;
    UILabel *remote = [UILabel new];
    remote.text = @"REMOTE ";
    remote.textColor = UIColor.whiteColor;
    remote.font = [UIFont systemFontOfSize:21 weight:UIFontWeightBold];
    UILabel *ios = [UILabel new];
    ios.text = @"IOS";
    ios.textColor = blue;
    ios.font = [UIFont systemFontOfSize:21 weight:UIFontWeightBold];
    [brand addArrangedSubview:remote]; [brand addArrangedSubview:ios];
    UIView *brandContainer = [UIView new];
    brandContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [brandContainer addSubview:brand];
    [NSLayoutConstraint activateConstraints:@[
        [brand.centerXAnchor constraintEqualToAnchor:brandContainer.centerXAnchor],
        [brand.centerYAnchor constraintEqualToAnchor:brandContainer.centerYAnchor],
        [brandContainer.heightAnchor constraintEqualToConstant:28]
    ]];
    [stack addArrangedSubview:brandContainer];

    UILabel *message = [UILabel new];
    message.text = @"Informe sua key para continuar.";
    message.textColor = muted;
    message.font = [UIFont systemFontOfSize:11 weight:UIFontWeightRegular];
    message.textAlignment = NSTextAlignmentCenter;
    [stack addArrangedSubview:message];

    UIView *card = [UIView new];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = panel;
    card.layer.cornerRadius = 18;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    [stack addArrangedSubview:card];
    UIStackView *form = [[UIStackView alloc] initWithFrame:CGRectZero];
    form.translatesAutoresizingMaskIntoConstraints = NO;
    form.axis = UILayoutConstraintAxisVertical;
    form.spacing = 7;
    [card addSubview:form];

    UIView *fieldBox = [UIView new];
    fieldBox.backgroundColor = row;
    fieldBox.layer.cornerRadius = 18;
    fieldBox.layer.cornerCurve = kCACornerCurveContinuous;
    _licenseField = [UITextField new];
    _licenseField.translatesAutoresizingMaskIntoConstraints = NO;
    _licenseField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"Key de acesso" attributes:@{NSForegroundColorAttributeName: [UIColor colorWithWhite:0.48 alpha:1.0]}];
    _licenseField.textColor = UIColor.whiteColor;
    _licenseField.tintColor = blue;
    _licenseField.font = [UIFont systemFontOfSize:22 weight:UIFontWeightRegular];
    _licenseField.secureTextEntry = YES;
    _licenseField.enabled = YES;
    _licenseField.userInteractionEnabled = YES;
    _licenseField.autocorrectionType = UITextAutocorrectionTypeNo;
    _licenseField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _licenseField.returnKeyType = UIReturnKeyGo;
    [_licenseField addTarget:self action:@selector(submit) forControlEvents:UIControlEventEditingDidEndOnExit];
    UIImageView *keyIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"key.fill"]];
    keyIcon.translatesAutoresizingMaskIntoConstraints = NO;
    keyIcon.tintColor = UIColor.systemGray2Color;
    UIButton *eye = [UIButton buttonWithType:UIButtonTypeSystem];
    eye.translatesAutoresizingMaskIntoConstraints = NO;
    [eye setImage:[UIImage systemImageNamed:@"eye.fill"] forState:UIControlStateNormal];
    eye.tintColor = UIColor.systemGray2Color;
    [eye addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
        self->_licenseField.secureTextEntry = !self->_licenseField.secureTextEntry;
        [eye setImage:[UIImage systemImageNamed:self->_licenseField.secureTextEntry ? @"eye.fill" : @"eye.slash.fill"] forState:UIControlStateNormal];
    }] forControlEvents:UIControlEventTouchUpInside];
    [fieldBox addSubview:keyIcon]; [fieldBox addSubview:_licenseField]; [fieldBox addSubview:eye];
    [NSLayoutConstraint activateConstraints:@[
        [fieldBox.heightAnchor constraintEqualToConstant:42],
        [keyIcon.leadingAnchor constraintEqualToAnchor:fieldBox.leadingAnchor constant:22], [keyIcon.centerYAnchor constraintEqualToAnchor:fieldBox.centerYAnchor], [keyIcon.widthAnchor constraintEqualToConstant:25],
        [_licenseField.leadingAnchor constraintEqualToAnchor:keyIcon.trailingAnchor constant:10], [_licenseField.centerYAnchor constraintEqualToAnchor:fieldBox.centerYAnchor],
        [eye.trailingAnchor constraintEqualToAnchor:fieldBox.trailingAnchor constant:-12], [eye.centerYAnchor constraintEqualToAnchor:fieldBox.centerYAnchor], [eye.widthAnchor constraintEqualToConstant:28],
        [_licenseField.trailingAnchor constraintEqualToAnchor:eye.leadingAnchor constant:-10]
    ]];
    [form addArrangedSubview:fieldBox];

    UIButtonConfiguration *enterConfig = [UIButtonConfiguration filledButtonConfiguration];
    enterConfig.title = @"ENTRAR  →";
    enterConfig.baseBackgroundColor = UIColor.systemGray3Color;
    enterConfig.baseForegroundColor = UIColor.darkGrayColor;
    enterConfig.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    enterConfig.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *attributes) {
        NSMutableDictionary *small = [attributes mutableCopy];
        small[NSFontAttributeName] = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        return small;
    };
    _continueButton = [UIButton buttonWithConfiguration:enterConfig primaryAction:[UIAction actionWithHandler:^(__unused UIAction *action) { [self submit]; }]];
    _continueButton.enabled = YES;
    [_continueButton.heightAnchor constraintEqualToConstant:42].active = YES;
    [form addArrangedSubview:_continueButton];

    UIButton *(^makeRow)(NSString *, NSString *, UIColor *) = ^UIButton *(NSString *title, NSString *symbol, UIColor *color) {
        UIButtonConfiguration *cfg = [UIButtonConfiguration plainButtonConfiguration];
        cfg.title = title;
        cfg.image = [UIImage systemImageNamed:symbol];
        cfg.imagePlacement = NSDirectionalRectEdgeLeading;
        cfg.imagePadding = 14;
        cfg.baseForegroundColor = color;
        cfg.contentInsets = NSDirectionalEdgeInsetsMake(0, 12, 0, 10);
        cfg.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *attributes) {
            NSMutableDictionary *small = [attributes mutableCopy];
            small[NSFontAttributeName] = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
            return small;
        };
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.configuration = cfg;
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
        b.backgroundColor = row;
        b.layer.cornerRadius = 18;
        b.layer.cornerCurve = kCACornerCurveContinuous;
        [b.heightAnchor constraintEqualToConstant:42].active = YES;
        return b;
    };
    UIButton *paste = makeRow(@"COLAR KEY", @"doc.on.clipboard", UIColor.whiteColor);
    [paste addAction:[UIAction actionWithHandler:^(__unused UIAction *action) { NSString *clip = UIPasteboard.generalPasteboard.string; if (clip.length) self->_licenseField.text = clip; }] forControlEvents:UIControlEventTouchUpInside];
    [form addArrangedSubview:paste];

    _rememberSwitch = [UISwitch new];
    _rememberSwitch.on = YES;
    UIButton *save = makeRow(@"KEY SERÁ SALVA                 ✓", @"checkmark.circle.fill", UIColor.whiteColor);
    save.backgroundColor = [UIColor colorWithRed:0.12 green:0.22 blue:0.40 alpha:1.0];
    save.layer.borderWidth = 1.5; save.layer.borderColor = blue.CGColor;
    [save addAction:[UIAction actionWithHandler:^(__unused UIAction *action) { self->_rememberSwitch.on = YES; }] forControlEvents:UIControlEventTouchUpInside];
    [form addArrangedSubview:save];
    UIButton *dontSave = makeRow(@"NÃO SALVAR KEY", @"xmark.circle.fill", UIColor.whiteColor);
    [dontSave addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
        self->_rememberSwitch.on = NO;
        wq_auth_ephemeral_license = nil;
        wq_auth_delete_license();
    }] forControlEvents:UIControlEventTouchUpInside];
    [form addArrangedSubview:dontSave];
    UIButton *reset = makeRow(@"REFAZER IDENTIFICAÇÃO", @"arrow.clockwise.circle.fill", UIColor.whiteColor);
    [reset addAction:[UIAction actionWithHandler:^(__unused UIAction *action) { self->_licenseField.text = @""; self->_statusLabel.text = @""; }] forControlEvents:UIControlEventTouchUpInside];
    [form addArrangedSubview:reset];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spinner.color = UIColor.whiteColor;
    _statusLabel = [UILabel new];
    _statusLabel.textColor = muted;
    _statusLabel.font = [UIFont systemFontOfSize:14];
    _statusLabel.textAlignment = NSTextAlignmentCenter;
    _statusLabel.numberOfLines = 0;
    UIStackView *progress = [[UIStackView alloc] initWithArrangedSubviews:@[_spinner, _statusLabel]];
    progress.axis = UILayoutConstraintAxisVertical; progress.alignment = UIStackViewAlignmentCenter; progress.spacing = 8;
    [form addArrangedSubview:progress];
    UILabel *uid = [UILabel new];
    uid.text = @"UID vinculado automaticamente a este dispositivo.";
    uid.textColor = muted; uid.font = [UIFont systemFontOfSize:8]; uid.textAlignment = NSTextAlignmentCenter;
    [stack addArrangedSubview:uid];

    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor], [scroll.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor], [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:170], [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-40], [stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:36], [stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-36], [stack.widthAnchor constraintLessThanOrEqualToConstant:650], [stack.centerXAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.centerXAnchor],
        [form.topAnchor constraintEqualToAnchor:card.topAnchor constant:12], [form.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12], [form.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12], [form.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12]
    ]];
}

- (void)submit
{
    [self validateLicense:_licenseField.text ?: @"" automatic:NO];
}

- (void)validateLicense:(NSString *)license automatic:(BOOL)automatic
{
    if (_validating) return;
    // A key validada é salva automaticamente para a próxima abertura.
    _rememberSwitch.on = YES;
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:kWQAuthRememberKey];
    _validating = YES;
    _continueButton.enabled = NO;
    _licenseField.enabled = NO;
    _rememberSwitch.enabled = NO;
    _statusLabel.text = @"Validando licença…";
    _statusLabel.textColor = UIColor.secondaryLabelColor;
    [_spinner startAnimating];
    __weak typeof(self) weakSelf = self;
    wq_auth_validate(license, ^(BOOL valid, NSString *message, BOOL definitiveFailure) {
        dispatch_async(dispatch_get_main_queue(), ^{
            WQAuthGateViewController *screen = weakSelf;
            if (!screen) return;
            screen->_validating = NO;
            [screen->_spinner stopAnimating];
            screen->_continueButton.enabled = YES;
            screen->_licenseField.enabled = YES;
            screen->_rememberSwitch.enabled = YES;
            if (!valid) {
                NSString *saved = wq_auth_saved_license();
                NSString *cleanLicense = [license stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (definitiveFailure && (automatic || [saved isEqualToString:cleanLicense])) {
                    wq_auth_delete_license();
                    [NSUserDefaults.standardUserDefaults setBool:NO forKey:kWQAuthRememberKey];
                    screen->_rememberSwitch.on = NO;
                }
                screen->_statusLabel.text = message;
                screen->_statusLabel.textColor = UIColor.systemRedColor;
                return;
            }
            BOOL remember = screen->_rememberSwitch.isOn;
            [NSUserDefaults.standardUserDefaults setBool:remember forKey:kWQAuthRememberKey];
            [screen completeAuthenticationForLicense:[license stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
        });
    });
}

- (void)completeAuthenticationForLicense:(NSString *)license
{
    _activeLicense = [license copy];
    [self beginSessionMonitoring];
    void (^authenticated)(NSURL *) = self.onAuthenticated;
    NSURL *pendingURL = self.pendingURL;
    self.pendingURL = nil;
    if (authenticated) authenticated(pendingURL);
}

- (void)beginSessionMonitoring
{
    if (!_activeLicense.length || _sessionTimer.valid) return;
    _sessionTimer = [NSTimer scheduledTimerWithTimeInterval:kWQAuthRevalidationInterval target:self
        selector:@selector(revalidateSession) userInfo:nil repeats:YES];
}

- (void)appDidBecomeActive:(__unused NSNotification *)notification
{
    if (_activeLicense.length) [self revalidateSession];
}

- (void)dealloc
{
    [_sessionTimer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)revalidateSession
{
    if (_sessionCheckInFlight || !_activeLicense.length) return;
    if (wq_auth_should_force_logout()) {
        [self expireSessionWithMessage:@"La licencia venció o fue revocada. Inicia sesión de nuevo."];
        return;
    }
    NSString *license = [_activeLicense copy];
    BOOL recentConfirmation = wq_auth_session_is_valid(license);
    _sessionCheckInFlight = YES;
    __weak typeof(self) weakSelf = self;
    wq_auth_validate(license, ^(BOOL valid, NSString *message, BOOL definitiveFailure) {
        dispatch_async(dispatch_get_main_queue(), ^{
            WQAuthGateViewController *screen = weakSelf;
            if (!screen) return;
            screen->_sessionCheckInFlight = NO;
            if (valid) return;
            if (definitiveFailure || !recentConfirmation) {
                [screen expireSessionWithMessage:message.length ? message : @"A sessão de licença não é mais válida. Digite a chave novamente."];
            }
        });
    });
}

- (void)expireSessionWithMessage:(NSString *)message
{
    [_sessionTimer invalidate];
    _sessionTimer = nil;
    _activeLicense = nil;
    wq_auth_clear_session();
    _rememberSwitch.on = NO;
    _licenseField.text = @"";
    _statusLabel.text = message;
    _statusLabel.textColor = UIColor.systemRedColor;
    void (^expired)(void) = self.onAuthenticationExpired;
    if (expired) expired();
}

- (void)showSessionExpired
{
    [self expireSessionWithMessage:@"A sessão de licença expirou. Digite a chave novamente."];
}

@end
