#import "Disc.h"
#include "iop/sio2.hpp"
#import <CommonCrypto/CommonDigest.h>
#include <array>
#include <cerrno>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

@implementation FFXDisc {
    NSDictionary *_manifest;
    NSURL *_game;
}

- (instancetype)init {
    if ((self = [super init])) {
        NSURL *json = [NSBundle.mainBundle URLForResource:@"disc" withExtension:@"json"];
        NSData *data = [NSData dataWithContentsOfURL:json];
        if (data) _manifest = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    }
    return self;
}

- (NSString *)serial { return _manifest[@"serial"]; }
- (BOOL)international { return [self.serial isEqualToString:@"SLPS_250.88"]; }
- (NSString *)edition {
    NSString *idText = [[self.serial stringByReplacingOccurrencesOfString:@"_" withString:@"-"]
                          stringByReplacingOccurrencesOfString:@"." withString:@""];
    return [NSString stringWithFormat:@"%@  ·  %@", self.international ? @"International" : @"Europe", idText];
}
- (NSString *)sizeLabel {
    return [NSByteCountFormatter stringFromByteCount:[_manifest[@"size"] longLongValue] countStyle:NSByteCountFormatterCountStyleFile];
}
- (NSURL *)documents {
    return [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
}
- (NSURL *)saves { return [self.documents URLByAppendingPathComponent:@"Saves" isDirectory:YES]; }
- (NSURL *)game { return _game; }

static NSString *verificationToken(NSString *digest, const struct stat &info) {
    return [NSString stringWithFormat:@"%@-%llu-%lld-%ld-%lld-%ld", digest,
        (unsigned long long)info.st_ino, (long long)info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec,
        (long long)info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec];
}

// An external file is copied to a private staging name while it is checked.
// The old image and the memory card survive an interrupted or incorrect import.
- (NSString *)check:(NSURL *)file importing:(BOOL)copy progress:(void (^)(double))progress {
    const auto size = [_manifest[@"size"] longLongValue];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *target = [self.documents URLByAppendingPathComponent:@"FFX.iso"];
    NSURL *part = [self.documents URLByAppendingPathComponent:@".ffx-import.part"];
    NSString *digest = _manifest[@"sha256"];
    if (size <= 0 || digest.length != 64 || self.serial.length != 11) return @"Missing build information. Rebuild this app on the Mac.";
    int input = open(file.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW);
    if (input < 0) return @"Could not open the disc. Make sure it is downloaded to this device.";
    struct stat before = {};
    if (fstat(input, &before) || !S_ISREG(before.st_mode) || before.st_size != size) {
        close(input);
        return [NSString stringWithFormat:@"This build needs the %@ disc used on the Mac (%@).", self.edition, self.sizeLabel];
    }
    NSString *token = verificationToken(digest, before);
    if (!copy && [token isEqualToString:[NSUserDefaults.standardUserDefaults stringForKey:@"VerifiedDisc"]]) {
        close(input);
        _game = file;
        return nil;
    }
    int output = -1;
    if (copy) {
        [fm removeItemAtURL:part error:nil];
        output = open(part.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL, 0600);
        if (output < 0) { close(input); return @"Could not start the import. Check the available space."; }
        [part setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    }
    std::vector<unsigned char> buffer(2 * 1024 * 1024);
    CC_SHA256_CTX hash;
    CC_SHA256_Init(&hash);
    NSString *problem = nil;
    int last = -1;
    for (off_t total = 0; total < size;) {
        ssize_t n = read(input, buffer.data(), buffer.size());
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { problem = @"The file could not be read completely. Try a local copy."; break; }
        CC_SHA256_Update(&hash, buffer.data(), static_cast<CC_LONG>(n));
        if (copy) {
            for (ssize_t written = 0; written < n;) {
                ssize_t k = write(output, buffer.data() + written, n - written);
                if (k < 0 && errno == EINTR) continue;
                if (k <= 0) { problem = @"Could not finish importing. Check the available space."; break; }
                written += k;
            }
        }
        if (problem) break;
        total += n;
        int percent = static_cast<int>(total * 100 / size);
        if (percent != last) {
            last = percent;
            dispatch_async(dispatch_get_main_queue(), ^{ progress(percent / 100.0); });
        }
    }
    struct stat after = {};
    if (!problem && (fstat(input, &after) || ![token isEqualToString:verificationToken(digest, after)]))
        problem = @"The file changed during verification. Please try again.";
    close(input);
    if (copy && close(output)) problem = @"Could not finish writing the disc image.";
    std::array<unsigned char, CC_SHA256_DIGEST_LENGTH> bytes;
    CC_SHA256_Final(bytes.data(), &hash);
    NSMutableString *actual = [NSMutableString string];
    for (auto b : bytes) [actual appendFormat:@"%02x", b];
    if (!problem && ![digest isEqualToString:actual])
        problem = @"This image differs from the one used to build the app. Choose the same ISO you used on the Mac.";
    if (copy) {
        if (!problem && rename(part.fileSystemRepresentation, target.fileSystemRepresentation) != 0)
            problem = @"Could not finish the import. Your previous file was kept.";
        if (problem) [fm removeItemAtURL:part error:nil];
    }
    if (!problem) {
        _game = copy ? target : file;
        [_game setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
        struct stat current = {};
        if (stat(_game.fileSystemRepresentation, &current) == 0) {
            NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
            [defaults setObject:verificationToken(digest, current) forKey:@"VerifiedDisc"];
            [defaults setObject:_game.lastPathComponent forKey:@"DiscName"];
        }
    }
    return problem;
}

- (void)prepare:(NSURL *)source progress:(void (^)(double))progress completed:(void (^)(NSString *))done {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSFileManager *fm = NSFileManager.defaultManager;
            self->_game = nil;
            __block NSString *problem;
            if (source) {
                BOOL scoped = [source startAccessingSecurityScopedResource];
                NSError *err;
                NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
                [coordinator coordinateReadingItemAtURL:source options:0 error:&err byAccessor:^(NSURL *url) {
                    BOOL here = [url.URLByDeletingLastPathComponent.URLByResolvingSymlinksInPath
                        isEqual:self.documents.URLByResolvingSymlinksInPath];
                    problem = [self check:url importing:!here progress:progress];
                }];
                if (err) problem = err.localizedDescription;
                if (scoped) [source stopAccessingSecurityScopedResource];
            } else {
                [fm removeItemAtURL:[self.documents URLByAppendingPathComponent:@".ffx-import.part"] error:nil];
                NSArray<NSURL *> *files = [fm contentsOfDirectoryAtURL:self.documents includingPropertiesForKeys:nil
                                                               options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
                NSURL *chosen = nil;
                NSString *preferred = [NSUserDefaults.standardUserDefaults stringForKey:@"DiscName"];
                for (NSURL *url in files) {
                    if (![url.pathExtension.lowercaseString isEqualToString:@"iso"]) continue;
                    if (preferred && [url.lastPathComponent isEqualToString:preferred]) { chosen = url; break; }
                    if (!chosen || [url.lastPathComponent isEqualToString:@"FFX.iso"]) chosen = url;
                }
                if (chosen) problem = [self check:chosen importing:NO progress:progress];
            }
            if (!problem && self.game && !getenv("FFX_TEST")) {
                NSError *err;
                [fm createDirectoryAtURL:self.saves withIntermediateDirectories:YES attributes:nil error:&err];
                NSURL *card = [self.saves URLByAppendingPathComponent:@"ffx.ps2"];
                if (!err) {
                    NSURL *blank = [NSBundle.mainBundle URLForResource:@"Blank" withExtension:@"ps2"];
                    if (!ps2::iop::sio2::prepare_card(card.fileSystemRepresentation, blank.fileSystemRepresentation ?: ""))
                        problem = blank ? @"Could not open or restore the memory card. Check the Saves folder in Files and available space."
                                        : @"The memory card template is missing. Rebuild the app.";
                }
                if (err) problem = err.localizedDescription;
            }
            dispatch_async(dispatch_get_main_queue(), ^{ done(problem); });
        }
    });
}
@end
