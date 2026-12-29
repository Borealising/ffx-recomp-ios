#import "QuickPreview.h"
#include "ps2/system.hpp"

#include <cstring>
#include <filesystem>
#include <fcntl.h>
#include <limits.h>
#include <sys/stat.h>
#include <unistd.h>

namespace {
struct File {
    int fd;
    ~File() { if (fd >= 0) close(fd); }
};

UIImage *readPreview(int fd) {
    struct stat info{};
    if (fstat(fd, &info) || !S_ISREG(info.st_mode)) return nil;
    struct {
        char magic[8];
        std::uint32_t width, height;
    } header;
    static_assert(sizeof(header) == 16);
    if (pread(fd, &header, sizeof(header), 0) != sizeof(header) ||
        std::memcmp(header.magic, "PS2THMB1", 8)) return nil;
    const size_t w = CFSwapInt32LittleToHost(header.width), h = CFSwapInt32LittleToHost(header.height);
    if (!w || !h || w > 1024 || h > 1024) return nil;
    const size_t length = w * h * 4;
    if (info.st_size != static_cast<off_t>(sizeof(header) + length)) return nil;

    NSMutableData *pixels = [NSMutableData dataWithLength:length];
    if (!pixels || pread(fd, pixels.mutableBytes, length, sizeof(header)) != static_cast<ssize_t>(length)) return nil;
    // PS2THMB1 stores opaque RGBA bytes, with red first in memory.
    CGDataProviderRef data = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    if (!data) return nil;
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    const auto format = kCGBitmapByteOrder32Big | static_cast<CGBitmapInfo>(kCGImageAlphaNoneSkipLast);
    CGImageRef image = rgb ? CGImageCreate(w, h, 8, 32, w * 4, rgb, format, data, nullptr, true, kCGRenderingIntentDefault) : nullptr;
    if (rgb) CGColorSpaceRelease(rgb);
    CGDataProviderRelease(data);
    if (!image) return nil;
    UIImage *preview = [UIImage imageWithCGImage:image];
    CGImageRelease(image);
    return preview;
}
}  // namespace

UIImage *FFXQuickPreview(NSString *name) {
    if (name.length <= 12 || name.length > NAME_MAX || ![name hasPrefix:@"quick_"] || ![name hasSuffix:@".state"]) return nil;
    const char *base = name.UTF8String;
    if (!base || std::strlen(base) != [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding] ||
        std::strpbrk(base, "/\\") || std::strlen(base) + 6 > NAME_MAX) return nil;

    // The sandbox path may start with the system's /var alias. From Documents
    // (Caches in a test session) down, reject symlinks in both Saves and states.
    const std::filesystem::path states = ps2::quick_folder("states");
    const auto saves = states.parent_path();
    if (!states.is_absolute() || states.filename() != "states" || states.lexically_normal() != states ||
        saves.filename().empty()) return nil;
    const int directory = O_RDONLY | O_DIRECTORY | O_CLOEXEC;
    File root{open(saves.parent_path().c_str(), directory | O_NOFOLLOW)};
    if (root.fd < 0) return nil;
    File folder{openat(root.fd, (saves.filename() / "states").c_str(), directory | O_NOFOLLOW_ANY)};
    if (folder.fd < 0) return nil;
    struct stat state{};
    if (fstatat(folder.fd, base, &state, AT_SYMLINK_NOFOLLOW) || !S_ISREG(state.st_mode)) return nil;
    const std::string thumb = std::string(base) + ".thumb";
    File file{openat(folder.fd, thumb.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)};
    return file.fd < 0 ? nil : readPreview(file.fd);
}
