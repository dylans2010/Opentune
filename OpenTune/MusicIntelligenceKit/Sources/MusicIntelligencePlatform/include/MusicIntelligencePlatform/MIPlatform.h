//
//  MIPlatform.h
//  MusicIntelligencePlatform
//
//  Objective-C++ glue for the things Foundation does best: data-protection
//  classes, backup exclusion and a device-only Keychain key. No network, ever.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Applies complete-until-first-unlock data protection and excludes the item
/// from iCloud/iTunes backup. Returns YES when the file ends up protected.
FOUNDATION_EXPORT BOOL MIFileProtect(NSURL *url);

/// Creates the directory (if needed) with backup exclusion. Returns YES on success.
FOUNDATION_EXPORT BOOL MIPreparePrivateDirectory(NSURL *url);

/// True when the URL is currently excluded from backup.
FOUNDATION_EXPORT BOOL MIIsExcludedFromBackup(NSURL *url);

/// Fills `buffer` with `length` cryptographically secure random bytes.
FOUNDATION_EXPORT BOOL MISecureRandom(void *buffer, size_t length);

/// Loads or creates a 256-bit device-only Keychain key. The item is
/// non-synchronisable and available after first unlock; it never leaves the device.
FOUNDATION_EXPORT NSData * _Nullable MIKeychainKey(NSString *service, NSString *account);

/// Deletes the Keychain key. Learned data encrypted with it becomes unreadable.
FOUNDATION_EXPORT BOOL MIDeleteKeychainKey(NSString *service, NSString *account);

NS_ASSUME_NONNULL_END
