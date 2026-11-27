// Same-directory replacement for scene/prefab documents. Never delete the destination first.
#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <wchar.h>

#ifdef TALLOW_ATOMIC_FILE_TESTING
// Only the standalone failure/interruption harness defines this symbol.
extern int tn_atomic_file_test_phase(int phase);
#define CHECK_PHASE(n) tn_atomic_file_test_phase(n)
#else
#define CHECK_PHASE(n) 1
#endif

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
static wchar_t* wide_path(const char* path) {
    int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, NULL, 0);
    if (count == 0) return NULL;
    wchar_t* result = (wchar_t*)malloc((size_t)count * sizeof(wchar_t));
    if (result && !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, result, count)) {
        free(result); return NULL;
    }
    return result;
}
#else
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#endif

// UTF-8 path, raw bytes (no BOM/newline rewriting). Returns 1 only after replacement.
// An interrupted process may leave a unique .tallow-save-* file; the original remains intact
// until rename. File data is flushed before rename; directory/power-loss durability is not promised.
int32_t tn_atomic_file_write(const char* path, const void* data, int64_t size) {
    if (!path || !*path || size < 0 || (size && !data) ||
        (uint64_t)size > (uint64_t)SIZE_MAX) return 0;
    int ok = 0;
#ifdef _WIN32
    wchar_t* destination = wide_path(path);
    if (!destination) return 0;
    size_t length = wcslen(destination);
    wchar_t* temporary = (wchar_t*)malloc((length + 80) * sizeof(wchar_t));
    if (!temporary) { free(destination); return 0; }
    HANDLE file = INVALID_HANDLE_VALUE;
    for (unsigned attempt = 0; attempt < 100; ++attempt) {
        swprintf(temporary, length + 80, L"%ls.tallow-save-%lu-%llu-%u", destination,
                 (unsigned long)GetCurrentProcessId(), (unsigned long long)GetTickCount64(), attempt);
        file = CreateFileW(temporary, GENERIC_WRITE, 0, NULL, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, NULL);
        if (file != INVALID_HANDLE_VALUE || GetLastError() != ERROR_FILE_EXISTS) break;
    }
    if (file == INVALID_HANDLE_VALUE) { free(temporary); free(destination); return 0; }
    int64_t offset = 0;
    while (offset < size) {
        DWORD chunk = (DWORD)((size - offset) > 65536 ? 65536 : size - offset), written = 0;
        if (!CHECK_PHASE(1) || !WriteFile(file, (const char*)data + offset, chunk, &written, NULL) || !written) goto close_file;
        offset += written;
    }
    if (!CHECK_PHASE(2) || !FlushFileBuffers(file)) goto close_file;
    ok = 1;
close_file:
    if (!CloseHandle(file)) ok = 0;
    if (ok) ok = CHECK_PHASE(3) && MoveFileExW(temporary, destination, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH);
    if (!ok) DeleteFileW(temporary);
    free(temporary); free(destination);
#else
    size_t length = strlen(path);
    if (length > SIZE_MAX - 32) return 0;
    char* temporary = (char*)malloc(length + 32);
    if (!temporary) return 0;
    snprintf(temporary, length + 32, "%s.tallow-save-XXXXXX", path);
    int file = mkstemp(temporary);
    if (file < 0) { free(temporary); return 0; }
    // Retain ordinary permission bits on an existing document. New documents stay private (0600).
    struct stat original;
    if (stat(path, &original) == 0 && fchmod(file, original.st_mode & 0777) != 0) goto close_file;
    int64_t offset = 0;
    while (offset < size) {
        size_t chunk = (size_t)((size - offset) > 65536 ? 65536 : size - offset);
        if (!CHECK_PHASE(1)) goto close_file;
        ssize_t written = write(file, (const char*)data + offset, chunk);
        if (written < 0 && errno == EINTR) continue;
        if (written <= 0) goto close_file;
        offset += written;
    }
    if (!CHECK_PHASE(2) || fsync(file) != 0) goto close_file;
    ok = 1;
close_file:
    if (close(file) != 0) ok = 0;
    if (ok) ok = CHECK_PHASE(3) && rename(temporary, path) == 0;
    if (!ok) unlink(temporary);
    free(temporary);
#endif
    return ok;
}
