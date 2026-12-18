#import "ZipArchiveTool.h"
#import <mach-o/fat.h>
#import <mach-o/loader.h>
#import <sys/stat.h>
#import <unistd.h>
#import <zlib.h>

static NSError *makeZipError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"GeodeZeroJIT.Zip"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey : message ?: @"ZIP error"}];
}

static inline uint16_t readU16(const uint8_t *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static inline uint32_t readU32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static inline void writeU16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v & 0xFF);
    p[1] = (uint8_t)((v >> 8) & 0xFF);
}

static inline void writeU32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xFF);
    p[1] = (uint8_t)((v >> 8) & 0xFF);
    p[2] = (uint8_t)((v >> 16) & 0xFF);
    p[3] = (uint8_t)((v >> 24) & 0xFF);
}

static BOOL isMachOFileAtPath(NSString *path) {
    if ([[path.pathExtension lowercaseString] isEqualToString:@"dylib"]) {
        return YES;
    }
    FILE *fp = fopen(path.UTF8String, "rb");
    if (!fp) {
        return NO;
    }
    uint8_t head[4] = {0};
    size_t n = fread(head, 1, 4, fp);
    fclose(fp);
    if (n < 4) {
        return NO;
    }
    if (head[0] == '#' && head[1] == '!') {
        return YES;
    }
    uint32_t magic = readU32(head);
    return (magic == MH_MAGIC_64 || magic == MH_MAGIC || magic == FAT_MAGIC || magic == FAT_CIGAM);
}

static BOOL isSafeRelativePath(NSString *relPath) {
    if (relPath.length == 0 || [relPath hasPrefix:@"/"]) {
        return NO;
    }
    NSArray<NSString *> *parts = [relPath componentsSeparatedByString:@"/"];
    for (NSString *part in parts) {
        if ([part isEqualToString:@".."]) {
            return NO;
        }
    }
    return YES;
}

@implementation ZipArchiveTool

+ (BOOL)extractZipAtPath:(NSString *)zipPath
             toDirectory:(NSString *)destDir
                   error:(NSError **)error {
    NSData *data = [NSData dataWithContentsOfFile:zipPath options:NSDataReadingMappedIfSafe error:error];
    if (!data) {
        return NO;
    }

    const uint8_t *bytes = (const uint8_t *)data.bytes;
    NSUInteger len = data.length;
    if (len < 22) {
        if (error) *error = makeZipError(1, @"Файл ZIP повреждён или слишком мал.");
        return NO;
    }

    NSUInteger minSearch = (len > 65557) ? (len - 65557) : 0;
    NSInteger eocdOffset = -1;
    for (NSInteger i = (NSInteger)len - 22; i >= (NSInteger)minSearch; i--) {
        if (bytes[i] == 0x50 && bytes[i + 1] == 0x4B && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06) {
            uint16_t commentLen = readU16(bytes + i + 20);
            if ((NSUInteger)i + 22 + commentLen == len) {
                eocdOffset = i;
                break;
            }
        }
    }
    if (eocdOffset < 0) {
        if (error) *error = makeZipError(2, @"Не найдена структура Central Directory в ZIP.");
        return NO;
    }

    uint16_t totalEntries = readU16(bytes + eocdOffset + 10);
    uint32_t cdSize = readU32(bytes + eocdOffset + 12);
    uint32_t cdOffset = readU32(bytes + eocdOffset + 16);
    if ((uint64_t)cdOffset + (uint64_t)cdSize > len) {
        if (error) *error = makeZipError(3, @"Некорректное смещение Central Directory.");
        return NO;
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm createDirectoryAtPath:destDir withIntermediateDirectories:YES attributes:nil error:error]) {
        return NO;
    }

    const NSUInteger kChunk = 65536;
    uint8_t *outBuf = (uint8_t *)malloc(kChunk);
    if (!outBuf) {
        if (error) *error = makeZipError(4, @"Недостаточно памяти для распаковки.");
        return NO;
    }

    NSUInteger ptr = cdOffset;
    BOOL ok = YES;
    for (uint16_t idx = 0; idx < totalEntries; idx++) {
        if (ptr + 46 > len || readU32(bytes + ptr) != 0x02014B50) {
            if (error) *error = makeZipError(5, @"Повреждённая запись в Central Directory.");
            ok = NO;
            break;
        }

        uint16_t method = readU16(bytes + ptr + 10);
        uint32_t compSize = readU32(bytes + ptr + 20);
        uint32_t uncompSize = readU32(bytes + ptr + 24);
        uint16_t nameLen = readU16(bytes + ptr + 28);
        uint16_t extraLen = readU16(bytes + ptr + 30);
        uint16_t commentLen = readU16(bytes + ptr + 32);
        uint32_t extAttr = readU32(bytes + ptr + 38);
        uint32_t localOffset = readU32(bytes + ptr + 42);

        if (ptr + 46 + nameLen + extraLen + commentLen > len) {
            if (error) *error = makeZipError(6, @"Выход за границы ZIP при чтении имени файла.");
            ok = NO;
            break;
        }

        NSString *entryName = [[NSString alloc] initWithBytes:bytes + ptr + 46
                                                       length:nameLen
                                                     encoding:NSUTF8StringEncoding];
        if (!entryName) {
            entryName = [[NSString alloc] initWithBytes:bytes + ptr + 46
                                                 length:nameLen
                                               encoding:NSISOLatin1StringEncoding];
        }
        ptr += 46 + nameLen + extraLen + commentLen;

        if (!entryName || !isSafeRelativePath(entryName)) {
            continue;
        }

        NSString *fullPath = [destDir stringByAppendingPathComponent:entryName];
        if ([entryName hasSuffix:@"/"]) {
            if (![fm createDirectoryAtPath:fullPath withIntermediateDirectories:YES attributes:nil error:error]) {
                ok = NO;
                break;
            }
            continue;
        }

        NSString *parentDir = [fullPath stringByDeletingLastPathComponent];
        if (![fm createDirectoryAtPath:parentDir withIntermediateDirectories:YES attributes:nil error:error]) {
            ok = NO;
            break;
        }

        if ((uint64_t)localOffset + 30 > len || readU32(bytes + localOffset) != 0x04034B50) {
            if (error) *error = makeZipError(7, [NSString stringWithFormat:@"Неверный локальный заголовок: %@", entryName]);
            ok = NO;
            break;
        }

        uint16_t localNameLen = readU16(bytes + localOffset + 26);
        uint16_t localExtraLen = readU16(bytes + localOffset + 28);
        uint64_t dataOffset = (uint64_t)localOffset + 30 + localNameLen + localExtraLen;
        if (dataOffset + compSize > len) {
            if (error) *error = makeZipError(8, [NSString stringWithFormat:@"Неполные данные в архиве: %@", entryName]);
            ok = NO;
            break;
        }

        uint32_t unixMode = (extAttr >> 16) & 0xFFFF;
        if ((unixMode & S_IFMT) == S_IFLNK && method == 0 && compSize < 4096) {
            NSString *target = [[NSString alloc] initWithBytes:bytes + dataOffset length:compSize encoding:NSUTF8StringEncoding];
            if (target) {
                unlink(fullPath.UTF8String);
                symlink(target.UTF8String, fullPath.UTF8String);
            }
            continue;
        }

        FILE *outFp = fopen(fullPath.UTF8String, "wb");
        if (!outFp) {
            if (error) *error = makeZipError(9, [NSString stringWithFormat:@"Не удалось создать файл: %@", fullPath]);
            ok = NO;
            break;
        }

        if (method == 0) {
            if (compSize > 0 && fwrite(bytes + dataOffset, 1, compSize, outFp) != compSize) {
                fclose(outFp);
                if (error) *error = makeZipError(10, @"Ошибка записи файла при распаковке.");
                ok = NO;
                break;
            }
        } else if (method == 8) {
            z_stream zs;
            memset(&zs, 0, sizeof(zs));
            if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) {
                fclose(outFp);
                if (error) *error = makeZipError(11, @"Ошибка инициализации zlib inflate.");
                ok = NO;
                break;
            }
            zs.next_in = (Bytef *)(bytes + dataOffset);
            zs.avail_in = compSize;

            int zret = Z_OK;
            do {
                zs.next_out = outBuf;
                zs.avail_out = (uInt)kChunk;
                zret = inflate(&zs, Z_NO_FLUSH);
                size_t have = kChunk - zs.avail_out;
                if (have > 0 && fwrite(outBuf, 1, have, outFp) != have) {
                    zret = Z_ERRNO;
                    break;
                }
            } while (zret == Z_OK);

            inflateEnd(&zs);
            if (zret != Z_STREAM_END && !(uncompSize == 0 && compSize == 0)) {
                fclose(outFp);
                if (error) *error = makeZipError(12, [NSString stringWithFormat:@"Ошибка распаковки deflate (%d): %@", zret, entryName]);
                ok = NO;
                break;
            }
        } else {
            fclose(outFp);
            if (error) *error = makeZipError(13, [NSString stringWithFormat:@"Неподдерживаемый метод сжатия %u: %@", method, entryName]);
            ok = NO;
            break;
        }

        fclose(outFp);
        mode_t perm = (mode_t)(unixMode & 0777);
        if (perm == 0) {
            perm = isMachOFileAtPath(fullPath) ? 0755 : 0644;
        }
        chmod(fullPath.UTF8String, perm);
    }

    free(outBuf);
    return ok;
}

typedef struct {
    char *nameUtf8;
    uint16_t nameLen;
    uint32_t crc;
    uint32_t compSize;
    uint32_t uncompSize;
    uint32_t extAttr;
    uint32_t localOffset;
    uint16_t method;
} ZipCDRecord;

+ (BOOL)createZipAtPath:(NSString *)zipPath
          fromDirectory:(NSString *)srcDir
         rootFolderName:(NSString *)rootFolderName
                  error:(NSError **)error {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *parentOut = [zipPath stringByDeletingLastPathComponent];
    [fm createDirectoryAtPath:parentOut withIntermediateDirectories:YES attributes:nil error:nil];

    NSMutableArray<NSString *> *relPaths = [NSMutableArray array];
    NSDirectoryEnumerator<NSString *> *enumerator = [fm enumeratorAtPath:srcDir];
    NSString *rel = nil;
    while ((rel = [enumerator nextObject]) != nil) {
        [relPaths addObject:rel];
    }
    [relPaths sortUsingSelector:@selector(compare:)];

    FILE *outFp = fopen(zipPath.UTF8String, "wb");
    if (!outFp) {
        if (error) *error = makeZipError(20, [NSString stringWithFormat:@"Не удалось создать архив: %@", zipPath]);
        return NO;
    }

    const NSUInteger kChunk = 65536;
    uint8_t *inBuf = (uint8_t *)malloc(kChunk);
    uint8_t *outBuf = (uint8_t *)malloc(kChunk);
    if (!inBuf || !outBuf) {
        free(inBuf);
        free(outBuf);
        fclose(outFp);
        if (error) *error = makeZipError(21, @"Недостаточно памяти для упаковки IPA.");
        return NO;
    }

    NSMutableArray<NSValue *> *cdRecords = [NSMutableArray arrayWithCapacity:relPaths.count];
    BOOL ok = YES;

    for (NSString *relItem in relPaths) {
        NSString *fullPath = [srcDir stringByAppendingPathComponent:relItem];
        struct stat st;
        if (lstat(fullPath.UTF8String, &st) != 0) {
            continue;
        }

        NSString *archiveName = rootFolderName.length > 0 ? [rootFolderName stringByAppendingPathComponent:relItem] : relItem;
        BOOL isDir = S_ISDIR(st.st_mode);
        BOOL isLink = S_ISLNK(st.st_mode);
        if (isDir && ![archiveName hasSuffix:@"/"]) {
            archiveName = [archiveName stringByAppendingString:@"/"];
        }

        const char *nameUtf8 = archiveName.UTF8String;
        uint16_t nameLen = (uint16_t)strlen(nameUtf8);
        uint32_t localOffset = (uint32_t)ftell(outFp);

        uint8_t lfh[30] = {0};
        writeU32(lfh + 0, 0x04034B50);
        writeU16(lfh + 4, 20);

        uint16_t method = (isDir || isLink) ? 0 : Z_DEFLATED;
        uint32_t crc = 0;
        uint32_t compSize = 0;
        uint32_t uncompSize = 0;
        uint32_t extAttr = 0;

        if (isDir) {
            extAttr = (0040755U << 16) | 0x10U;
            writeU16(lfh + 8, method);
            fwrite(lfh, 1, 30, outFp);
            fwrite(nameUtf8, 1, nameLen, outFp);
        } else if (isLink) {
            char linkTarget[4096];
            ssize_t linkLen = readlink(fullPath.UTF8String, linkTarget, sizeof(linkTarget));
            if (linkLen < 0) linkLen = 0;
            uncompSize = (uint32_t)linkLen;
            compSize = uncompSize;
            crc = (uint32_t)crc32(0L, (const Bytef *)linkTarget, (uInt)linkLen);
            extAttr = (0120777U << 16);

            writeU16(lfh + 8, method);
            writeU32(lfh + 14, crc);
            writeU32(lfh + 18, compSize);
            writeU32(lfh + 22, uncompSize);
            writeU16(lfh + 26, nameLen);
            fwrite(lfh, 1, 30, outFp);
            fwrite(nameUtf8, 1, nameLen, outFp);
            if (linkLen > 0) {
                fwrite(linkTarget, 1, (size_t)linkLen, outFp);
            }
        } else {
            uint32_t mode = isMachOFileAtPath(fullPath) ? 0100755U : 0100644U;
            extAttr = (mode << 16);

            // Reserve local file header, write compressed payload, then patch sizes/CRC
            writeU16(lfh + 8, method);
            writeU16(lfh + 26, nameLen);
            fwrite(lfh, 1, 30, outFp);
            fwrite(nameUtf8, 1, nameLen, outFp);

            FILE *inFp = fopen(fullPath.UTF8String, "rb");
            if (!inFp) {
                if (error) *error = makeZipError(22, [NSString stringWithFormat:@"Не удалось прочитать файл: %@", fullPath]);
                ok = NO;
                break;
            }

            z_stream zs;
            memset(&zs, 0, sizeof(zs));
            if (deflateInit2(&zs, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY) != Z_OK) {
                fclose(inFp);
                if (error) *error = makeZipError(23, @"Ошибка инициализации zlib deflate.");
                ok = NO;
                break;
            }

            uLong runningCrc = crc32(0L, Z_NULL, 0);
            int flush = Z_NO_FLUSH;
            do {
                size_t nRead = fread(inBuf, 1, kChunk, inFp);
                uncompSize += (uint32_t)nRead;
                if (nRead > 0) {
                    runningCrc = crc32(runningCrc, inBuf, (uInt)nRead);
                }
                flush = feof(inFp) ? Z_FINISH : Z_NO_FLUSH;
                zs.next_in = inBuf;
                zs.avail_in = (uInt)nRead;
                do {
                    zs.next_out = outBuf;
                    zs.avail_out = (uInt)kChunk;
                    deflate(&zs, flush);
                    size_t have = kChunk - zs.avail_out;
                    if (have > 0) {
                        fwrite(outBuf, 1, have, outFp);
                        compSize += (uint32_t)have;
                    }
                } while (zs.avail_out == 0);
            } while (flush != Z_FINISH);

            deflateEnd(&zs);
            fclose(inFp);
            crc = (uint32_t)runningCrc;

            long endPos = ftell(outFp);
            fseek(outFp, localOffset + 14, SEEK_SET);
            uint8_t sizes[12];
            writeU32(sizes + 0, crc);
            writeU32(sizes + 4, compSize);
            writeU32(sizes + 8, uncompSize);
            fwrite(sizes, 1, 12, outFp);
            fseek(outFp, endPos, SEEK_SET);
        }

        if (isDir) {
            fseek(outFp, localOffset + 26, SEEK_SET);
            uint8_t nl[2];
            writeU16(nl, nameLen);
            fwrite(nl, 1, 2, outFp);
            fseek(outFp, 0, SEEK_END);
        }

        ZipCDRecord rec = {
            .nameUtf8 = strdup(nameUtf8),
            .nameLen = nameLen,
            .crc = crc,
            .compSize = compSize,
            .uncompSize = uncompSize,
            .extAttr = extAttr,
            .localOffset = localOffset,
            .method = method
        };
        [cdRecords addObject:[NSValue valueWithBytes:&rec objCType:@encode(ZipCDRecord)]];
    }

    if (ok) {
        uint32_t cdOffset = (uint32_t)ftell(outFp);
        for (NSValue *val in cdRecords) {
            ZipCDRecord rec;
            [val getValue:&rec];
            uint8_t cdh[46] = {0};
            writeU32(cdh + 0, 0x02014B50);
            writeU16(cdh + 4, (3 << 8) | 20); // Unix
            writeU16(cdh + 6, 20);
            writeU16(cdh + 10, rec.method);
            writeU32(cdh + 16, rec.crc);
            writeU32(cdh + 20, rec.compSize);
            writeU32(cdh + 24, rec.uncompSize);
            writeU16(cdh + 28, rec.nameLen);
            writeU32(cdh + 38, rec.extAttr);
            writeU32(cdh + 42, rec.localOffset);
            fwrite(cdh, 1, 46, outFp);
            fwrite(rec.nameUtf8, 1, rec.nameLen, outFp);
        }
        uint32_t cdEnd = (uint32_t)ftell(outFp);
        uint8_t eocd[22] = {0};
        writeU32(eocd + 0, 0x06054B50);
        writeU16(eocd + 8, (uint16_t)cdRecords.count);
        writeU16(eocd + 10, (uint16_t)cdRecords.count);
        writeU32(eocd + 12, cdEnd - cdOffset);
        writeU32(eocd + 16, cdOffset);
        fwrite(eocd, 1, 22, outFp);
    }

    for (NSValue *val in cdRecords) {
        ZipCDRecord rec;
        [val getValue:&rec];
        free(rec.nameUtf8);
    }
    free(inBuf);
    free(outBuf);
    fclose(outFp);
    return ok;
}

@end
