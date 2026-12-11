//
//  MIPlatform.mm
//  MusicIntelligencePlatform
//

#import "include/MusicIntelligencePlatform/MIPlatform.h"
#import <Security/Security.h>
#include <stdlib.h>

BOOL MIFileProtect(NSURL *url) {
    if (url == nil) { return NO; }
    NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
#if TARGET_OS_IPHONE
    attributes[NSFileProtectionKey] = NSFileProtectionCompleteUntilFirstUserAuthentication;
#endif
    attributes[NSURLIsExcludedFromBackupKey] = @YES;
    NSError *error = nil;
    BOOL ok = [[NSFileManager defaultManager] setAttributes:attributes ofItemAtPath:url.path error:&error];
    if (!ok) { return NO; }
    NSNumber *excluded = nil;
    [url getResourceValue:&excluded forKey:NSURLIsExcludedFromBackupKey error:NULL];
    return excluded.boolValue;
}

BOOL MIPreparePrivateDirectory(NSURL *url) {
    if (url == nil) { return NO; }
    NSFileManager *manager = [NSFileManager defaultManager];
    NSError *error = nil;
    if (![manager createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:&error]) {
        BOOL isDirectory = NO;
        if (![manager fileExistsAtPath:url.path isDirectory:&isDirectory] || !isDirectory) { return NO; }
    }
    return MIFileProtect(url);
}

BOOL MIIsExcludedFromBackup(NSURL *url) {
    if (url == nil) { return NO; }
    NSNumber *excluded = nil;
    NSError *error = nil;
    if (![url getResourceValue:&excluded forKey:NSURLIsExcludedFromBackupKey error:&error]) { return NO; }
    return excluded.boolValue;
}

BOOL MISecureRandom(void *buffer, size_t length) {
    if (buffer == NULL || length == 0) { return NO; }
    return SecRandomCopyBytes(kSecRandomDefault, length, buffer) == errSecSuccess;
}

static NSMutableDictionary *MIKeychainQuery(NSString *service, NSString *account) {
    return [@{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: service,
        (__bridge id)kSecAttrAccount: account,
    } mutableCopy];
}

NSData *MIKeychainKey(NSString *service, NSString *account) {
    if (service.length == 0 || account.length == 0) { return nil; }
    NSMutableDictionary *query = MIKeychainQuery(service, account);
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) == errSecSuccess) {
        return (__bridge_transfer NSData *)result;
    }

    unsigned char bytes[32];
    if (SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes) != errSecSuccess) { return nil; }
    NSData *key = [NSData dataWithBytes:bytes length:sizeof(bytes)];
    NSMutableDictionary *insert = MIKeychainQuery(service, account);
    insert[(__bridge id)kSecValueData] = key;
    insert[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    // Explicitly not synchronisable: the key never reaches iCloud Keychain.
    insert[(__bridge id)kSecAttrSynchronizable] = @NO;
    OSStatus status = SecItemAdd((__bridge CFDictionaryRef)insert, NULL);
    if (status == errSecSuccess) { return key; }
    if (status == errSecDuplicateItem) {
        CFTypeRef again = NULL;
        if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &again) == errSecSuccess) {
            return (__bridge_transfer NSData *)again;
        }
    }
    return nil;
}

BOOL MIDeleteKeychainKey(NSString *service, NSString *account) {
    if (service.length == 0 || account.length == 0) { return NO; }
    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)MIKeychainQuery(service, account));
    return status == errSecSuccess || status == errSecItemNotFound;
}
