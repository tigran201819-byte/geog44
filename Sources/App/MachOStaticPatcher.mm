#import "MachOStaticPatcher.h"
#include <cstring>
#include <cstdint>
#include <mach-o/loader.h>
#include <tulip/TulipHook.hpp>
#include <vector>

static const uint64_t kCaveMaxSize = 0x10000;
static const char *kOpenGLESFramework = "/System/Library/Frameworks/OpenGLES.framework/OpenGLES";
static const char *kANGLEFramework = "@executable_path/Frameworks/ANGLEGLKit.framework/ANGLEGLKit";
static const char *kGeodeBootDylib = "@executable_path/Frameworks/GeodeBoot.dylib";

static NSError *makePatchError(NSInteger code, NSString *msg) {
    return [NSError errorWithDomain:@"GeodeZeroJIT.Patcher"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey : msg ?: @"Mach-O patch error"}];
}

static uint64_t alignUp(uint64_t size, uint64_t alignment) {
    uint64_t rem = size % alignment;
    return rem ? (size + (alignment - rem)) : size;
}

static uint32_t rnd32(uint32_t v, uint32_t r) {
    r--;
    return (v + r) & ~r;
}

static BOOL appendCustomSegment(NSMutableData *data,
                                const char *segName,
                                const char *sectName,
                                uint64_t sectSize,
                                vm_prot_t prot,
                                uint32_t sectFlags,
                                NSError **error) {
    NSUInteger origSize = data.length;
    uint8_t *buf = (uint8_t *)data.mutableBytes;
    if (origSize < sizeof(struct mach_header_64)) {
        if (error) *error = makePatchError(1, @"Бинарный файл слишком мал.");
        return NO;
    }

    struct mach_header_64 *header = (struct mach_header_64 *)buf;
    if (header->magic != MH_MAGIC_64) {
        if (error) *error = makePatchError(2, @"Ожидался 64-битный Mach-O arm64 бинарник.");
        return NO;
    }

    uint8_t *lcPtr = buf + sizeof(struct mach_header_64);
    uint32_t ncmds = header->ncmds;
    struct segment_command_64 *linkSeg = NULL;
    uint32_t linkIndex = 0;
    uint64_t linkFileOff = 0;
    uint64_t minSectOff = UINT64_MAX;

    uint8_t *searchPtr = lcPtr;
    for (uint32_t i = 0; i < ncmds; i++) {
        struct load_command *lc = (struct load_command *)searchPtr;
        if (lc->cmd == LC_SEGMENT_64) {
            struct segment_command_64 *sc = (struct segment_command_64 *)searchPtr;
            if (strncmp(sc->segname, "__LINKEDIT", 16) == 0) {
                linkSeg = sc;
                linkIndex = i;
                linkFileOff = sc->fileoff;
            }
            struct section_64 *sects = (struct section_64 *)(sc + 1);
            for (uint32_t s = 0; s < sc->nsects; s++) {
                if (sects[s].offset > 0 && sects[s].offset < minSectOff) {
                    minSectOff = sects[s].offset;
                }
            }
        }
        searchPtr += lc->cmdsize;
    }

    if (!linkSeg) {
        if (error) *error = makePatchError(3, @"Не найден сегмент __LINKEDIT.");
        return NO;
    }

    uint32_t newCmdSize = sizeof(struct segment_command_64) + sizeof(struct section_64);
    if (sizeof(struct mach_header_64) + header->sizeofcmds + newCmdSize > minSectOff) {
        if (error) *error = makePatchError(4, @"Недостаточно места в Mach-O заголовке для нового сегмента.");
        return NO;
    }

    uint64_t alignedSize = alignUp(MAX(sectSize, 0x4000ULL), 0x1000ULL);
    struct segment_command_64 newSeg;
    struct section_64 newSect;
    memset(&newSeg, 0, sizeof(newSeg));
    memset(&newSect, 0, sizeof(newSect));

    newSeg.cmd = LC_SEGMENT_64;
    newSeg.cmdsize = newCmdSize;
    strncpy(newSeg.segname, segName, 16);
    newSeg.vmaddr = linkSeg->vmaddr;
    newSeg.vmsize = alignedSize;
    newSeg.fileoff = linkFileOff;
    newSeg.filesize = alignedSize;
    newSeg.maxprot = prot;
    newSeg.initprot = prot;
    newSeg.nsects = 1;

    strncpy(newSect.sectname, sectName, 16);
    strncpy(newSect.segname, segName, 16);
    newSect.addr = newSeg.vmaddr;
    newSect.size = sectSize;
    newSect.offset = (uint32_t)newSeg.fileoff;
    newSect.align = 4;
    newSect.flags = sectFlags;

    linkSeg->vmaddr += alignedSize;
    linkSeg->fileoff += alignedSize;

    searchPtr = lcPtr;
    for (uint32_t i = 0; i < ncmds; i++) {
        struct load_command *lc = (struct load_command *)searchPtr;
        if (lc->cmd == LC_DYLD_INFO_ONLY || lc->cmd == LC_DYLD_INFO) {
            struct dyld_info_command *dc = (struct dyld_info_command *)searchPtr;
            if (dc->rebase_off >= linkFileOff) dc->rebase_off += (uint32_t)alignedSize;
            if (dc->bind_off >= linkFileOff) dc->bind_off += (uint32_t)alignedSize;
            if (dc->weak_bind_off >= linkFileOff) dc->weak_bind_off += (uint32_t)alignedSize;
            if (dc->lazy_bind_off >= linkFileOff) dc->lazy_bind_off += (uint32_t)alignedSize;
            if (dc->export_off >= linkFileOff) dc->export_off += (uint32_t)alignedSize;
        } else if (lc->cmd == LC_SYMTAB) {
            struct symtab_command *sc = (struct symtab_command *)searchPtr;
            if (sc->symoff >= linkFileOff) sc->symoff += (uint32_t)alignedSize;
            if (sc->stroff >= linkFileOff) sc->stroff += (uint32_t)alignedSize;
        } else if (lc->cmd == LC_DYSYMTAB) {
            struct dysymtab_command *dc = (struct dysymtab_command *)searchPtr;
            if (dc->tocoff >= linkFileOff) dc->tocoff += (uint32_t)alignedSize;
            if (dc->modtaboff >= linkFileOff) dc->modtaboff += (uint32_t)alignedSize;
            if (dc->extrefsymoff >= linkFileOff) dc->extrefsymoff += (uint32_t)alignedSize;
            if (dc->indirectsymoff >= linkFileOff) dc->indirectsymoff += (uint32_t)alignedSize;
            if (dc->extreloff >= linkFileOff) dc->extreloff += (uint32_t)alignedSize;
            if (dc->locreloff >= linkFileOff) dc->locreloff += (uint32_t)alignedSize;
        } else if (lc->cmd == LC_CODE_SIGNATURE ||
                   lc->cmd == LC_SEGMENT_SPLIT_INFO ||
                   lc->cmd == LC_FUNCTION_STARTS ||
                   lc->cmd == LC_DATA_IN_CODE ||
                   lc->cmd == LC_DYLIB_CODE_SIGN_DRS
#ifdef LC_DYLD_EXPORTS_TRIE
                   || lc->cmd == LC_DYLD_EXPORTS_TRIE
#endif
#ifdef LC_DYLD_CHAINED_FIXUPS
                   || lc->cmd == LC_DYLD_CHAINED_FIXUPS
#endif
                   ) {
            struct linkedit_data_command *ld = (struct linkedit_data_command *)searchPtr;
            if (ld->dataoff >= linkFileOff) ld->dataoff += (uint32_t)alignedSize;
        }
        searchPtr += lc->cmdsize;
    }

    header->ncmds += 1;
    header->sizeofcmds += newCmdSize;

    NSMutableData *out = [NSMutableData dataWithCapacity:origSize + alignedSize];
    [out appendBytes:buf length:sizeof(struct mach_header_64)];
    lcPtr = buf + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < ncmds; i++) {
        struct load_command *lc = (struct load_command *)lcPtr;
        if (i == linkIndex) {
            [out appendBytes:&newSeg length:sizeof(newSeg)];
            [out appendBytes:&newSect length:sizeof(newSect)];
        }
        [out appendBytes:lcPtr length:lc->cmdsize];
        lcPtr += lc->cmdsize;
    }

    NSUInteger headerLen = out.length;
    if (headerLen < linkFileOff) {
        [out appendBytes:buf + headerLen length:(NSUInteger)(linkFileOff - headerLen)];
    }

    [out increaseLengthBy:(NSUInteger)alignedSize];
    [out appendBytes:buf + linkFileOff length:origSize - (NSUInteger)linkFileOff];
    [data setData:out];
    return YES;
}

static uint64_t findMinSectionOffset(struct mach_header_64 *header) {
    uint64_t minOff = UINT64_MAX;
    uint8_t *ptr = (uint8_t *)header + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *lc = (struct load_command *)ptr;
        if (lc->cmd == LC_SEGMENT_64) {
            struct segment_command_64 *seg = (struct segment_command_64 *)ptr;
            struct section_64 *sects = (struct section_64 *)(seg + 1);
            for (uint32_t s = 0; s < seg->nsects; s++) {
                if (sects[s].offset > 0 && sects[s].offset < minOff) {
                    minOff = sects[s].offset;
                }
            }
        }
        ptr += lc->cmdsize;
    }
    return minOff;
}

static BOOL replaceDylibLoadPath(struct mach_header_64 *header, const char *oldPath, const char *newPath) {
    uint8_t *imageHeaderPtr = (uint8_t *)header + sizeof(struct mach_header_64);
    uint8_t *endOfCmds = imageHeaderPtr + header->sizeofcmds;
    uint64_t minSectOff = findMinSectionOffset(header);

    struct load_command *cmd = (struct load_command *)imageHeaderPtr;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        if (cmd->cmd == LC_LOAD_DYLIB) {
            struct dylib_command *dylib = (struct dylib_command *)cmd;
            const char *name = (const char *)dylib + dylib->dylib.name.offset;
            if (strcmp(name, newPath) == 0) {
                return YES;
            }
            if (strcmp(name, oldPath) == 0) {
                uint32_t newNameLen = (uint32_t)strlen(newPath) + 1;
                uint32_t newCmdSize = (uint32_t)sizeof(struct dylib_command) + rnd32(newNameLen, 8);
                int32_t sizeDiff = (int32_t)newCmdSize - (int32_t)dylib->cmdsize;
                if ((uint64_t)sizeof(struct mach_header_64) + header->sizeofcmds + sizeDiff > minSectOff) {
                    return NO;
                }
                if (sizeDiff != 0) {
                    uint8_t *nextCmd = (uint8_t *)dylib + dylib->cmdsize;
                    size_t remaining = (size_t)(endOfCmds - nextCmd);
                    if (remaining > 0) {
                        memmove(nextCmd + sizeDiff, nextCmd, remaining);
                    }
                    header->sizeofcmds = (uint32_t)((int32_t)header->sizeofcmds + sizeDiff);
                }
                memset((uint8_t *)dylib + sizeof(struct dylib_command), 0, newCmdSize - sizeof(struct dylib_command));
                dylib->cmdsize = newCmdSize;
                dylib->dylib.name.offset = (uint32_t)sizeof(struct dylib_command);
                strcpy((char *)dylib + dylib->dylib.name.offset, newPath);
                return YES;
            }
        }
        cmd = (struct load_command *)((uint8_t *)cmd + cmd->cmdsize);
    }
    return NO;
}

static BOOL ensureLoadDylib(struct mach_header_64 *header, const char *dylibPath) {
    uint8_t *imageHeaderPtr = (uint8_t *)header + sizeof(struct mach_header_64);
    uint8_t *ptr = imageHeaderPtr;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *lc = (struct load_command *)ptr;
        if (lc->cmd == LC_LOAD_DYLIB) {
            struct dylib_command *dc = (struct dylib_command *)ptr;
            const char *name = (const char *)dc + dc->dylib.name.offset;
            if (strcmp(name, dylibPath) == 0) {
                return YES;
            }
        }
        ptr += lc->cmdsize;
    }

    uint32_t newCmdSize = (uint32_t)sizeof(struct dylib_command) + rnd32((uint32_t)strlen(dylibPath) + 1, 8);
    uint64_t minSectOff = findMinSectionOffset(header);
    if (sizeof(struct mach_header_64) + header->sizeofcmds + newCmdSize > minSectOff) {
        return NO;
    }

    struct dylib_command *dc = (struct dylib_command *)(imageHeaderPtr + header->sizeofcmds);
    memset(dc, 0, newCmdSize);
    dc->cmd = LC_LOAD_DYLIB;
    dc->cmdsize = newCmdSize;
    dc->dylib.name.offset = (uint32_t)sizeof(struct dylib_command);
    dc->dylib.timestamp = 2;
    dc->dylib.current_version = 0x10000;
    dc->dylib.compatibility_version = 0x10000;
    strcpy((char *)dc + dc->dylib.name.offset, dylibPath);

    header->ncmds += 1;
    header->sizeofcmds += newCmdSize;
    return YES;
}

static BOOL ensureRPath(struct mach_header_64 *header, const char *rpathValue) {
    uint8_t *imageHeaderPtr = (uint8_t *)header + sizeof(struct mach_header_64);
    uint8_t *ptr = imageHeaderPtr;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *lc = (struct load_command *)ptr;
        if (lc->cmd == LC_RPATH) {
            struct rpath_command *rc = (struct rpath_command *)ptr;
            const char *val = (const char *)rc + rc->path.offset;
            if (strcmp(val, rpathValue) == 0) {
                return YES;
            }
        }
        ptr += lc->cmdsize;
    }

    uint32_t newCmdSize = (uint32_t)sizeof(struct rpath_command) + rnd32((uint32_t)strlen(rpathValue) + 1, 8);
    uint64_t minSectOff = findMinSectionOffset(header);
    if (sizeof(struct mach_header_64) + header->sizeofcmds + newCmdSize > minSectOff) {
        return NO;
    }

    struct rpath_command *rc = (struct rpath_command *)(imageHeaderPtr + header->sizeofcmds);
    memset(rc, 0, newCmdSize);
    rc->cmd = LC_RPATH;
    rc->cmdsize = newCmdSize;
    rc->path.offset = (uint32_t)sizeof(struct rpath_command);
    strcpy((char *)rc + rc->path.offset, rpathValue);

    header->ncmds += 1;
    header->sizeofcmds += newCmdSize;
    return YES;
}

static void stripCodeSignatureCommand(struct mach_header_64 *header) {
    uint8_t *ptr = (uint8_t *)header + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *lc = (struct load_command *)ptr;
        if (lc->cmd == LC_CODE_SIGNATURE) {
            struct linkedit_data_command *sig = (struct linkedit_data_command *)ptr;
            sig->dataoff = 0;
            sig->datasize = 0;
            break;
        }
        ptr += lc->cmdsize;
    }
}

static NSArray<NSString *> *extractHookOffsets(NSString *dataString) {
    NSMutableArray<NSString *> *offsets = [NSMutableArray array];
    NSRegularExpression *re1 = [NSRegularExpression regularExpressionWithPattern:@"\\[GEODE_MODIFY_ADDRESS\\]\\s*base::get\\(\\) \\+ (0x[0-9a-fA-F]+) \\[GEODE_MODIFY_END\\]"
                                                                         options:0
                                                                           error:nil];
    for (NSTextCheckingResult *m in [re1 matchesInString:dataString options:0 range:NSMakeRange(0, dataString.length)]) {
        [offsets addObject:[dataString substringWithRange:[m rangeAtIndex:1]]];
    }

    NSRegularExpression *re2 = [NSRegularExpression regularExpressionWithPattern:@"\\[GEODE_MODIFY_NAME\\](.+?)\\[GEODE_MODIFY_OFFSET\\]([0-9a-fA-F]+)\\[GEODE_MODIFY_END\\]"
                                                                         options:0
                                                                           error:nil];
    for (NSTextCheckingResult *m in [re2 matchesInString:dataString options:0 range:NSMakeRange(0, dataString.length)]) {
        NSString *hex = [dataString substringWithRange:[m rangeAtIndex:2]];
        if (![hex hasPrefix:@"0x"]) {
            hex = [@"0x" stringByAppendingString:hex];
        }
        [offsets addObject:hex];
    }
    return offsets;
}

@implementation MachOStaticPatcher

+ (BOOL)isBinaryDecryptedAtPath:(NSString *)execPath error:(NSError **)error {
    NSData *data = [NSData dataWithContentsOfFile:execPath options:NSDataReadingMappedIfSafe error:error];
    if (!data || data.length < sizeof(struct mach_header_64)) {
        if (error && !*error) *error = makePatchError(10, @"Не удалось прочитать исполняемый файл.");
        return NO;
    }
    const struct mach_header_64 *header = (const struct mach_header_64 *)data.bytes;
    if (header->magic != MH_MAGIC_64) {
        if (error) *error = makePatchError(11, @"Поддерживаются только 64-битные arm64 бинарники.");
        return NO;
    }
    const uint8_t *ptr = (const uint8_t *)data.bytes + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        const struct load_command *lc = (const struct load_command *)ptr;
        if (lc->cmd == LC_ENCRYPTION_INFO_64) {
            const struct encryption_info_command_64 *enc = (const struct encryption_info_command_64 *)ptr;
            if (enc->cryptid != 0) {
                if (error) {
                    *error = makePatchError(12, @"IPA зашифрован FairPlay DRM (cryptid != 0). Для JIT-Less нужен расшифрованный IPA Geometry Dash 2.2091.");
                }
                return NO;
            }
        } else if (lc->cmd == LC_ENCRYPTION_INFO) {
            const struct encryption_info_command *enc = (const struct encryption_info_command *)ptr;
            if (enc->cryptid != 0) {
                if (error) {
                    *error = makePatchError(12, @"IPA зашифрован FairPlay DRM (cryptid != 0).");
                }
                return NO;
            }
        }
        ptr += lc->cmdsize;
    }
    return YES;
}

+ (BOOL)patchGeometryDashBinaryAtPath:(NSString *)execPath
                       geodeDylibPath:(NSString *)geodeDylibPath
                        modDylibPaths:(NSArray<NSString *> *)modDylibPaths
                       handlerAddress:(uint64_t)handlerAddress
                          enable120Hz:(BOOL)enable120Hz
                             logBlock:(void (^)(NSString *))logBlock
                                error:(NSError **)error {
    void (^logMsg)(NSString *) = ^(NSString *msg) {
        if (logBlock) logBlock(msg);
    };

    if (![self isBinaryDecryptedAtPath:execPath error:error]) {
        return NO;
    }

    NSMutableData *data = [NSMutableData dataWithContentsOfFile:execPath options:0 error:error];
    if (!data) {
        return NO;
    }

    logMsg(@"Добавление сегментов __CUSTOM (r-x) и __STORAGE (rw-)...");
    if (!appendCustomSegment(data, "__CUSTOM", "__custom", kCaveMaxSize,
                             VM_PROT_READ | VM_PROT_EXECUTE,
                             0x80000400, error)) {
        return NO;
    }
    if (!appendCustomSegment(data, "__STORAGE", "__storage", sizeof(uintptr_t) * 4,
                             VM_PROT_READ | VM_PROT_WRITE,
                             0x0, error)) {
        return NO;
    }

    struct mach_header_64 *header = (struct mach_header_64 *)data.mutableBytes;
    struct segment_command_64 *textSeg = NULL;
    struct section_64 *textSect = NULL;
    struct section_64 *customSect = NULL;

    uint8_t *ptr = (uint8_t *)header + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *lc = (struct load_command *)ptr;
        if (lc->cmd == LC_SEGMENT_64) {
            struct segment_command_64 *seg = (struct segment_command_64 *)ptr;
            struct section_64 *sects = (struct section_64 *)(seg + 1);
            if (strncmp(seg->segname, "__TEXT", 16) == 0) {
                textSeg = seg;
                for (uint32_t s = 0; s < seg->nsects; s++) {
                    if (strncmp(sects[s].sectname, "__text", 16) == 0) {
                        textSect = &sects[s];
                    }
                }
            } else if (strncmp(seg->segname, "__CUSTOM", 16) == 0) {
                for (uint32_t s = 0; s < seg->nsects; s++) {
                    if (strncmp(sects[s].sectname, "__custom", 16) == 0) {
                        customSect = &sects[s];
                    }
                }
            }
        }
        ptr += lc->cmdsize;
    }

    if (!textSeg || !textSect || !customSect) {
        if (error) *error = makePatchError(20, @"Не найдены секции __text или __custom.");
        return NO;
    }

    ptrdiff_t spaceOffset = (ptrdiff_t)(handlerAddress - (customSect->addr - textSeg->vmaddr));
    std::vector<uint8_t> handlerBytes = tulip::hook::getCommonHandlerBytes((int64_t)customSect->addr, spaceOffset);
    if (handlerBytes.empty() || handlerBytes.size() > kCaveMaxSize) {
        if (error) *error = makePatchError(21, @"TulipHook не смог сгенерировать common handler.");
        return NO;
    }
    [data replaceBytesInRange:NSMakeRange(customSect->offset, handlerBytes.size()) withBytes:handlerBytes.data()];
    size_t caveOffset = handlerBytes.size();
    logMsg([NSString stringWithFormat:@"Common handler записан (%zu байт, offset=0x%llx).", handlerBytes.size(), handlerAddress]);

    NSMutableArray<NSString *> *allDylibs = [NSMutableArray array];
    if (geodeDylibPath.length > 0) {
        [allDylibs addObject:geodeDylibPath];
    }
    if (modDylibPaths.count > 0) {
        [allDylibs addObjectsFromArray:modDylibPaths];
    }

    NSMutableSet<NSNumber *> *patchedAddrs = [NSMutableSet set];
    NSRegularExpression *patchRe = [NSRegularExpression regularExpressionWithPattern:@"\\[GEODE_PATCH_SIZE\\]([0-9]+)\\[GEODE_PATCH_BYTES\\](.+?)\\[GEODE_PATCH_OFFSET\\]([0-9a-fA-F]+)\\[GEODE_PATCH_END\\]"
                                                                           options:0
                                                                             error:nil];

    NSUInteger hookCount = 0;
    NSUInteger staticPatchCount = 0;

    for (NSString *dylibPath in allDylibs) {
        NSData *ddata = [NSData dataWithContentsOfFile:dylibPath options:NSDataReadingMappedIfSafe error:nil];
        if (!ddata) continue;
        NSString *asciiView = [[NSString alloc] initWithData:ddata encoding:NSISOLatin1StringEncoding];
        if (!asciiView) continue;

        NSArray<NSString *> *offsets = extractHookOffsets(asciiView);
        for (NSString *offsetStr in offsets) {
            uint64_t addr = strtoull(offsetStr.UTF8String, NULL, 0);
            if (addr == 0 || addr + 16 > data.length) continue;
            NSNumber *key = @(addr);
            if ([patchedAddrs containsObject:key]) continue;

            if (caveOffset + 256 >= kCaveMaxSize) {
                logMsg(@"Предупреждение: заполнен __custom code cave, часть хуков пропущена.");
                break;
            }

            [patchedAddrs addObject:key];
            NSUInteger funcIndex = patchedAddrs.count;
            NSData *origSlice = [data subdataWithRange:NSMakeRange((NSUInteger)addr, 16)];
            const uint8_t *origPtr = (const uint8_t *)origSlice.bytes;
            std::vector<uint8_t> origVec(origPtr, origPtr + 16);

            int64_t origVM = (int64_t)(textSect->addr + addr);
            int64_t relocVM = (int64_t)(customSect->addr + caveOffset + textSect->offset);
            tulip::hook::RelocaledBytesReturn gen = tulip::hook::getRelocatedBytes(origVM, relocVM, origVec);
            if (!gen.error.empty() || gen.bytes.empty()) {
                continue;
            }
            if (caveOffset + gen.bytes.size() > kCaveMaxSize) {
                break;
            }

            [data replaceBytesInRange:NSMakeRange(customSect->offset + caveOffset, gen.bytes.size())
                            withBytes:gen.bytes.data()];

            std::vector<uint8_t> intervener = tulip::hook::getCommonIntervenerBytes(
                origVM,
                (int64_t)(customSect->addr + textSect->offset),
                funcIndex,
                (ptrdiff_t)caveOffset
            );
            if (!intervener.empty() && addr + intervener.size() <= data.length) {
                [data replaceBytesInRange:NSMakeRange((NSUInteger)addr, intervener.size())
                                withBytes:intervener.data()];
                hookCount++;
            }
            caveOffset += gen.bytes.size();
        }

        for (NSTextCheckingResult *m in [patchRe matchesInString:asciiView options:0 range:NSMakeRange(0, asciiView.length)]) {
            NSString *sizeStr = [asciiView substringWithRange:[m rangeAtIndex:1]];
            NSUInteger patchSize = strtoul(sizeStr.UTF8String, NULL, 16);
            NSData *patchBytes = [[asciiView substringWithRange:[m rangeAtIndex:2]] dataUsingEncoding:NSISOLatin1StringEncoding];
            NSString *addrHex = [@"0x" stringByAppendingString:[asciiView substringWithRange:[m rangeAtIndex:3]]];
            uint64_t addr = strtoull(addrHex.UTF8String, NULL, 0);
            if (patchBytes.length >= patchSize && addr + patchSize <= data.length) {
                [data replaceBytesInRange:NSMakeRange((NSUInteger)addr, patchSize) withBytes:patchBytes.bytes];
                staticPatchCount++;
            }
        }
    }

    logMsg([NSString stringWithFormat:@"Статически пропатчено хуков: %lu, байт-патчей: %lu.",
            (unsigned long)hookCount, (unsigned long)staticPatchCount]);

    header = (struct mach_header_64 *)data.mutableBytes;
    stripCodeSignatureCommand(header);

    if (!ensureRPath(header, "@loader_path/Frameworks") || !ensureRPath(header, "@executable_path/Frameworks")) {
        if (error) *error = makePatchError(22, @"Не удалось добавить LC_RPATH в GeometryJump.");
        return NO;
    }

    if (!ensureLoadDylib(header, kGeodeBootDylib)) {
        if (error) *error = makePatchError(23, @"Не удалось внедрить GeodeBoot.dylib в GeometryJump.");
        return NO;
    }

    if (enable120Hz) {
        if (replaceDylibLoadPath(header, kOpenGLESFramework, kANGLEFramework)) {
            logMsg(@"GeometryJump переключён на ANGLEGLKit (Metal 120 Гц).");
        } else {
            logMsg(@"Предупреждение: OpenGLES load command не найден или не заменён.");
        }
    }

    return [data writeToFile:execPath options:NSDataWritingAtomic error:error];
}

+ (BOOL)patchDylibOpenGLESToANGLEAtPath:(NSString *)dylibPath error:(NSError **)error {
    NSMutableData *data = [NSMutableData dataWithContentsOfFile:dylibPath options:0 error:error];
    if (!data || data.length < sizeof(struct mach_header_64)) {
        return NO;
    }
    struct mach_header_64 *header = (struct mach_header_64 *)data.mutableBytes;
    if (header->magic != MH_MAGIC_64) {
        return NO;
    }
    stripCodeSignatureCommand(header);
    replaceDylibLoadPath(header, kOpenGLESFramework, kANGLEFramework);
    return [data writeToFile:dylibPath options:NSDataWritingAtomic error:error];
}

@end
