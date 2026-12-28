#include "cwin32shim.h"

#ifdef _WIN32

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <windows.h>
#include <sddl.h>
#include <winhttp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef FILE_ATTRIBUTE_RECALL_ON_OPEN
#define FILE_ATTRIBUTE_RECALL_ON_OPEN 0x00040000UL
#endif
#ifndef FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS
#define FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS 0x00400000UL
#endif
#ifndef IO_REPARSE_TAG_ONEDRIVE
#define IO_REPARSE_TAG_ONEDRIVE 0x80000021UL
#endif
#ifndef IO_REPARSE_TAG_SYMLINK
#define IO_REPARSE_TAG_SYMLINK 0xA000000CUL
#endif
#ifndef IO_REPARSE_TAG_MOUNT_POINT
#define IO_REPARSE_TAG_MOUNT_POINT 0xA0000003UL
#endif

/* Windows Cloud Filter Reparse Tags: 0x9000001A .. 0x9000F01A */
static int tx_is_cloud_reparse_tag(DWORD tag) {
    if (tag == IO_REPARSE_TAG_ONEDRIVE) return 1;
    if ((tag & 0xFFFF0FFFUL) == 0x9000001AUL) return 1;
    return 0;
}

static int tx_is_cloud_attributes(DWORD attrs, DWORD reparse_tag) {
    const DWORD cloud_mask = FILE_ATTRIBUTE_OFFLINE
        | FILE_ATTRIBUTE_RECALL_ON_OPEN
        | FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS;
    if ((attrs & cloud_mask) != 0) return 1;
    if ((attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0 && tx_is_cloud_reparse_tag(reparse_tag)) {
        return 1;
    }
    return 0;
}

static int tx_is_sharing_error(DWORD err) {
    return err == ERROR_SHARING_VIOLATION || err == ERROR_LOCK_VIOLATION;
}

/* Wandelt UTF-8-Pfad in UTF-16 um und versieht lange Pfade (>= 248 Zeichen)
 * oder Pfade mit abschliessendem Punkt/Leerzeichen mit \\?\ bzw. \\?\UNC\. */
static wchar_t *tx_utf8_to_win_path(const char *path, uint32_t *win32_err) {
    if (!path || !path[0]) {
        if (win32_err) *win32_err = ERROR_INVALID_PARAMETER;
        return NULL;
    }
    const char *effective = path;
    if (effective[0] == '/' &&
        ((effective[1] >= 'A' && effective[1] <= 'Z') || (effective[1] >= 'a' && effective[1] <= 'z')) &&
        effective[2] == ':') {
        effective++;
    }

    int needed = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, effective, -1, NULL, 0);
    if (needed <= 1) {
        if (win32_err) *win32_err = GetLastError();
        return NULL;
    }
    wchar_t *raw = (wchar_t *)malloc((size_t)needed * sizeof(wchar_t));
    if (!raw) {
        if (win32_err) *win32_err = ERROR_OUTOFMEMORY;
        return NULL;
    }
    if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, effective, -1, raw, needed) != needed) {
        if (win32_err) *win32_err = GetLastError();
        free(raw);
        return NULL;
    }
    size_t len = (size_t)(needed - 1);
    for (size_t i = 0; i < len; ++i) {
        if (raw[i] == L'/') raw[i] = L'\\';
    }

    /* Bereits Extended-Length oder Geraetepfad: unveraendert uebernehmen. */
    if (len >= 4 && raw[0] == L'\\' && raw[1] == L'\\' && (raw[2] == L'?' || raw[2] == L'.') && raw[3] == L'\\') {
        return raw;
    }

    int needs_extended = (len >= 248);
    if (!needs_extended && len > 0) {
        wchar_t last = raw[len - 1];
        if (last == L'.' || last == L' ') needs_extended = 1;
    }
    if (!needs_extended) {
        return raw;
    }

    /* Fuer \\?\-Praefix muss der Pfad vollstaendig aufgeloest sein. */
    DWORD full_needed = GetFullPathNameW(raw, 0, NULL, NULL);
    wchar_t *full = raw;
    size_t full_len = len;
    if (full_needed > 0) {
        wchar_t *buf = (wchar_t *)malloc((size_t)full_needed * sizeof(wchar_t));
        if (buf) {
            DWORD written = GetFullPathNameW(raw, full_needed, buf, NULL);
            if (written > 0 && written < full_needed) {
                free(raw);
                full = buf;
                full_len = (size_t)written;
            } else {
                free(buf);
            }
        }
    }

    if (full_len >= 2 && full[0] == L'\\' && full[1] == L'\\') {
        /* UNC-Pfad \\server\share -> \\?\UNC\server\share */
        size_t ext_len = 8 + (full_len - 2);
        wchar_t *ext = (wchar_t *)malloc((ext_len + 1) * sizeof(wchar_t));
        if (!ext) {
            if (win32_err) *win32_err = ERROR_OUTOFMEMORY;
            free(full);
            return NULL;
        }
        memcpy(ext, L"\\\\?\\UNC\\", 8 * sizeof(wchar_t));
        memcpy(ext + 8, full + 2, (full_len - 2 + 1) * sizeof(wchar_t));
        free(full);
        return ext;
    }

    if (full_len >= 2 && full[1] == L':') {
        size_t ext_len = 4 + full_len;
        wchar_t *ext = (wchar_t *)malloc((ext_len + 1) * sizeof(wchar_t));
        if (!ext) {
            if (win32_err) *win32_err = ERROR_OUTOFMEMORY;
            free(full);
            return NULL;
        }
        memcpy(ext, L"\\\\?\\", 4 * sizeof(wchar_t));
        memcpy(ext + 4, full, (full_len + 1) * sizeof(wchar_t));
        free(full);
        return ext;
    }

    return full;
}

static int tx_query_handle_tag_and_attrs(HANDLE handle, DWORD *out_attrs, DWORD *out_tag) {
    FILE_ATTRIBUTE_TAG_INFO tag_info;
    memset(&tag_info, 0, sizeof(tag_info));
    if (GetFileInformationByHandleEx(handle, FileAttributeTagInfo, &tag_info, sizeof(tag_info))) {
        if (out_attrs) *out_attrs = tag_info.FileAttributes;
        if (out_tag) *out_tag = tag_info.ReparseTag;
        return 1;
    }
    BY_HANDLE_FILE_INFORMATION bh;
    memset(&bh, 0, sizeof(bh));
    if (GetFileInformationByHandle(handle, &bh)) {
        if (out_attrs) *out_attrs = bh.dwFileAttributes;
        if (out_tag) *out_tag = 0;
        return 1;
    }
    return 0;
}

static int tx_handle_has_stable_file_id(HANDLE handle) {
    wchar_t fs_name[64];
    memset(fs_name, 0, sizeof(fs_name));
    if (!GetVolumeInformationByHandleW(handle, NULL, 0, NULL, NULL, NULL, fs_name, 64)) {
        return 0;
    }
    if (_wcsicmp(fs_name, L"NTFS") == 0 || _wcsicmp(fs_name, L"ReFS") == 0) {
        return 1;
    }
    return 0;
}

int32_t tx_win_inspect_file(
    const char *path,
    int32_t follow_symlinks,
    tx_win_file_info *out_info,
    uint32_t *win32_err
) {
    if (win32_err) *win32_err = 0;
    if (!out_info) {
        if (win32_err) *win32_err = ERROR_INVALID_PARAMETER;
        return -1;
    }
    memset(out_info, 0, sizeof(*out_info));

    wchar_t *wide = tx_utf8_to_win_path(path, win32_err);
    if (!wide) return -1;

    /* Schritt 1: Immer zuerst mit FILE_FLAG_OPEN_REPARSE_POINT und nur
     * FILE_READ_ATTRIBUTES pruefen — loest garantiert keinen Cloud-Download aus. */
    HANDLE link_handle = CreateFileW(
        wide,
        FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        NULL,
        OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT,
        NULL
    );
    if (link_handle == INVALID_HANDLE_VALUE) {
        DWORD err = GetLastError();
        if (win32_err) *win32_err = err;
        free(wide);
        return -1;
    }

    DWORD link_attrs = 0;
    DWORD link_tag = 0;
    tx_query_handle_tag_and_attrs(link_handle, &link_attrs, &link_tag);

    if (tx_is_cloud_attributes(link_attrs, link_tag)) {
        out_info->attributes = link_attrs;
        out_info->reparse_tag = link_tag;
        out_info->is_cloud_placeholder = 1;
        out_info->is_directory = (link_attrs & FILE_ATTRIBUTE_DIRECTORY) != 0 ? 1 : 0;
        out_info->is_reparse_point = (link_attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0 ? 1 : 0;
        out_info->is_readonly = (link_attrs & FILE_ATTRIBUTE_READONLY) != 0 ? 1 : 0;
        CloseHandle(link_handle);
        free(wide);
        return 0;
    }

    HANDLE active = link_handle;
    if (follow_symlinks && (link_attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0 &&
        (link_tag == IO_REPARSE_TAG_SYMLINK || link_tag == IO_REPARSE_TAG_MOUNT_POINT)) {
        HANDLE target_handle = CreateFileW(
            wide,
            FILE_READ_ATTRIBUTES,
            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
            NULL,
            OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS,
            NULL
        );
        if (target_handle == INVALID_HANDLE_VALUE) {
            DWORD err = GetLastError();
            CloseHandle(link_handle);
            free(wide);
            if (win32_err) *win32_err = err;
            return -1;
        }
        CloseHandle(link_handle);
        active = target_handle;
    }

    DWORD attrs = 0;
    DWORD tag = 0;
    tx_query_handle_tag_and_attrs(active, &attrs, &tag);

    BY_HANDLE_FILE_INFORMATION bh;
    memset(&bh, 0, sizeof(bh));
    if (!GetFileInformationByHandle(active, &bh)) {
        DWORD err = GetLastError();
        CloseHandle(active);
        free(wide);
        if (win32_err) *win32_err = err;
        return -1;
    }
    if (attrs == 0) attrs = bh.dwFileAttributes;

    out_info->attributes = attrs;
    out_info->reparse_tag = tag;
    out_info->volume_serial = bh.dwVolumeSerialNumber;
    out_info->file_index = (((uint64_t)bh.nFileIndexHigh) << 32) | (uint64_t)bh.nFileIndexLow;
    out_info->file_size = (((uint64_t)bh.nFileSizeHigh) << 32) | (uint64_t)bh.nFileSizeLow;
    out_info->mtime_100ns = (((uint64_t)bh.ftLastWriteTime.dwHighDateTime) << 32)
        | (uint64_t)bh.ftLastWriteTime.dwLowDateTime;
    out_info->is_cloud_placeholder = tx_is_cloud_attributes(attrs, tag);
    out_info->is_directory = (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0 ? 1 : 0;
    out_info->is_reparse_point = (attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0 ? 1 : 0;
    out_info->is_disk_file = (GetFileType(active) == FILE_TYPE_DISK) ? 1 : 0;
    out_info->is_readonly = (attrs & FILE_ATTRIBUTE_READONLY) != 0 ? 1 : 0;
    out_info->has_stable_file_id = tx_handle_has_stable_file_id(active);

    CloseHandle(active);
    free(wide);
    return 0;
}

int32_t tx_win_open_readonly_regular(
    const char *path,
    void **out_handle,
    int32_t *out_is_cloud,
    uint32_t *win32_err
) {
    if (out_handle) *out_handle = NULL;
    if (out_is_cloud) *out_is_cloud = 0;
    if (win32_err) *win32_err = 0;
    if (!out_handle) {
        if (win32_err) *win32_err = ERROR_INVALID_PARAMETER;
        return -1;
    }

    /* Vorab nicht-hydratisierend pruefen (ohne Inhaltszugriff). */
    tx_win_file_info pre;
    if (tx_win_inspect_file(path, 1, &pre, win32_err) != 0) {
        return -1;
    }
    if (pre.is_cloud_placeholder) {
        if (out_is_cloud) *out_is_cloud = 1;
        return -1;
    }
    if (pre.is_directory || !pre.is_disk_file) {
        if (win32_err) *win32_err = ERROR_ACCESS_DENIED;
        return -1;
    }

    wchar_t *wide = tx_utf8_to_win_path(path, win32_err);
    if (!wide) return -1;

    HANDLE handle = CreateFileW(
        wide,
        GENERIC_READ,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        NULL,
        OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_NO_RECALL,
        NULL
    );
    DWORD open_err = (handle == INVALID_HANDLE_VALUE) ? GetLastError() : 0;
    free(wide);

    if (handle == INVALID_HANDLE_VALUE) {
        if (win32_err) *win32_err = open_err;
        return -1;
    }

    /* Am tatsaechlich geoeffneten Handle Dateityp, Reparse-Tag und
     * Cloud-Attribute gegen TOCTOU absichern. */
    DWORD attrs = 0;
    DWORD tag = 0;
    if (!tx_query_handle_tag_and_attrs(handle, &attrs, &tag) || GetFileType(handle) != FILE_TYPE_DISK) {
        DWORD err = GetLastError();
        CloseHandle(handle);
        if (win32_err) *win32_err = err ? err : ERROR_INVALID_HANDLE;
        return -1;
    }
    if (tx_is_cloud_attributes(attrs, tag)) {
        CloseHandle(handle);
        if (out_is_cloud) *out_is_cloud = 1;
        return -1;
    }
    if ((attrs & FILE_ATTRIBUTE_DIRECTORY) != 0) {
        CloseHandle(handle);
        if (win32_err) *win32_err = ERROR_ACCESS_DENIED;
        return -1;
    }

    *out_handle = (void *)handle;
    return 0;
}

int32_t tx_win_read_handle(
    void *handle,
    void *buffer,
    uint32_t count,
    uint32_t *out_read,
    uint32_t *win32_err
) {
    if (out_read) *out_read = 0;
    if (win32_err) *win32_err = 0;
    if (!handle || (!buffer && count > 0)) {
        if (win32_err) *win32_err = ERROR_INVALID_PARAMETER;
        return -1;
    }
    DWORD read_bytes = 0;
    if (!ReadFile((HANDLE)handle, buffer, (DWORD)count, &read_bytes, NULL)) {
        if (win32_err) *win32_err = GetLastError();
        return -1;
    }
    if (out_read) *out_read = (uint32_t)read_bytes;
    return 0;
}

int32_t tx_win_seek_handle(
    void *handle,
    uint64_t offset,
    uint32_t *win32_err
) {
    if (win32_err) *win32_err = 0;
    if (!handle || offset > (uint64_t)INT64_MAX) {
        if (win32_err) *win32_err = ERROR_INVALID_PARAMETER;
        return -1;
    }
    LARGE_INTEGER pos;
    pos.QuadPart = (LONGLONG)offset;
    if (!SetFilePointerEx((HANDLE)handle, pos, NULL, FILE_BEGIN)) {
        if (win32_err) *win32_err = GetLastError();
        return -1;
    }
    return 0;
}

int32_t tx_win_get_handle_size(
    void *handle,
    uint64_t *out_size,
    uint32_t *win32_err
) {
    if (out_size) *out_size = 0;
    if (win32_err) *win32_err = 0;
    if (!handle || !out_size) {
        if (win32_err) *win32_err = ERROR_INVALID_PARAMETER;
        return -1;
    }
    LARGE_INTEGER size;
    if (!GetFileSizeEx((HANDLE)handle, &size) || size.QuadPart < 0) {
        if (win32_err) *win32_err = GetLastError();
        return -1;
    }
    *out_size = (uint64_t)size.QuadPart;
    return 0;
}

void tx_win_close_handle(void *handle) {
    if (handle && handle != INVALID_HANDLE_VALUE) {
        CloseHandle((HANDLE)handle);
    }
}

static int tx_path_exists_wide(const wchar_t *wide) {
    return GetFileAttributesW(wide) != INVALID_FILE_ATTRIBUTES;
}

/* Ermittelt den Hardlink-Status des Ziels:
 *  1  = Ziel existiert und besitzt mehr als einen Hardlink
 *  0  = Ziel existiert und besitzt hoechstens einen Hardlink
 * -1  = Ziel existiert nicht (FILE_NOT_FOUND / PATH_NOT_FOUND)
 * -2  = Abfrage fehlgeschlagen (Fehlercode in *out_err) */
static int tx_target_hardlink_state_wide(const wchar_t *wide, DWORD *out_err) {
    if (out_err) *out_err = 0;
    HANDLE h = CreateFileW(
        wide,
        FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        NULL,
        OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS,
        NULL
    );
    if (h == INVALID_HANDLE_VALUE) {
        DWORD err = GetLastError();
        if (out_err) *out_err = err;
        if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) {
            return -1;
        }
        return -2;
    }
    BY_HANDLE_FILE_INFORMATION info;
    if (!GetFileInformationByHandle(h, &info)) {
        DWORD err = GetLastError();
        CloseHandle(h);
        if (out_err) *out_err = err;
        return -2;
    }
    CloseHandle(h);
    return info.nNumberOfLinks > 1 ? 1 : 0;
}

int32_t tx_win_replace_file_once(
    const char *source_path,
    const char *dest_path,
    int32_t allow_missing_dest,
    int32_t *out_is_sharing,
    int32_t *out_preserve_source,
    uint32_t *win32_err
) {
    if (out_is_sharing) *out_is_sharing = 0;
    if (out_preserve_source) *out_preserve_source = 0;
    if (win32_err) *win32_err = 0;

    wchar_t *src = tx_utf8_to_win_path(source_path, win32_err);
    if (!src) return -1;
    wchar_t *dst = tx_utf8_to_win_path(dest_path, win32_err);
    if (!dst) {
        free(src);
        return -1;
    }

    /* Besitzt das Ziel mehrere Hardlinks oder ist die Linkanzahl nicht
     * zweifelsfrei abfragbar, darf ReplaceFileW nicht blind aufgerufen werden,
     * da ReplaceFileW Daten in-place fuer alle Hardlinks ueberschreibt. */
    DWORD link_err = 0;
    int link_state = tx_target_hardlink_state_wide(dst, &link_err);
    if (link_state == -1) {
        if (!allow_missing_dest) {
            if (win32_err) *win32_err = link_err ? link_err : ERROR_FILE_NOT_FOUND;
            free(dst);
            free(src);
            return -1;
        }
        /* Ziel fehlt: exklusives MoveFileExW (ohne REPLACE_EXISTING). */
        if (MoveFileExW(src, dst, MOVEFILE_WRITE_THROUGH)) {
            free(dst);
            free(src);
            return 0;
        }
        DWORD move_err = GetLastError();
        if (tx_is_sharing_error(move_err)) {
            if (out_is_sharing) *out_is_sharing = 1;
        }
        if (win32_err) *win32_err = move_err;
        free(dst);
        free(src);
        return -1;
    }
    if (link_state == -2 && tx_is_sharing_error(link_err)) {
        if (out_is_sharing) *out_is_sharing = 1;
        if (win32_err) *win32_err = link_err;
        free(dst);
        free(src);
        return -1;
    }
    if (link_state == 1 || link_state == -2) {
        if (link_state == -2 && !allow_missing_dest && !tx_path_exists_wide(dst)) {
            if (win32_err) *win32_err = link_err ? link_err : ERROR_FILE_NOT_FOUND;
            free(dst);
            free(src);
            return -1;
        }
        if (MoveFileExW(src, dst, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
            free(dst);
            free(src);
            return 0;
        }
        DWORD move_err = GetLastError();
        if (tx_is_sharing_error(move_err)) {
            if (out_is_sharing) *out_is_sharing = 1;
        }
        if (win32_err) *win32_err = move_err;
        free(dst);
        free(src);
        return -1;
    }

    if (ReplaceFileW(
            dst,
            src,
            NULL,
            REPLACEFILE_IGNORE_MERGE_ERRORS | REPLACEFILE_IGNORE_ACL_ERRORS,
            NULL,
            NULL)) {
        free(dst);
        free(src);
        return 0;
    }

    DWORD last_err = GetLastError();
    if (tx_is_sharing_error(last_err)) {
        if (out_is_sharing) *out_is_sharing = 1;
        if (win32_err) *win32_err = last_err;
        free(dst);
        free(src);
        return -1;
    }

    /* Fall A: Dateisystem unterstuetzt ReplaceFileW nicht (z. B. exFAT) oder
     * erstmalige Anlage (z. B. neues Journal) bei allow_missing_dest != 0. */
    int safe_move_fallback =
        (last_err == ERROR_NOT_SUPPORTED || last_err == ERROR_INVALID_FUNCTION)
        || (allow_missing_dest && last_err == ERROR_FILE_NOT_FOUND);

    if (safe_move_fallback) {
        DWORD flags = MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH;
        /* Wenn das Original bei allow_missing_dest == 0 nicht mehr existiert,
         * darf kein geloeschtes Original neu angelegt werden. */
        if (!allow_missing_dest && !tx_path_exists_wide(dst)) {
            if (win32_err) *win32_err = ERROR_FILE_NOT_FOUND;
            free(dst);
            free(src);
            return -1;
        }
        if (MoveFileExW(src, dst, flags)) {
            free(dst);
            free(src);
            return 0;
        }
        last_err = GetLastError();
        if (tx_is_sharing_error(last_err)) {
            if (out_is_sharing) *out_is_sharing = 1;
        }
        if (win32_err) *win32_err = last_err;
        free(dst);
        free(src);
        return -1;
    }

    /* Fall B: Teilfehler bei ReplaceFileW (1176 / 1177):
     * Pruefen, ob das Original bereits fehlt. In dem Fall einmalig versuchen,
     * die gepruefte Ersatzdatei nach dest zu retten; scheitert auch das,
     * muss der Aufrufer source_path fuer die Wiederherstellung erhalten! */
    if (last_err == ERROR_UNABLE_TO_MOVE_REPLACEMENT ||
        last_err == ERROR_UNABLE_TO_MOVE_REPLACEMENT_2) {
        if (!tx_path_exists_wide(dst) && tx_path_exists_wide(src)) {
            if (MoveFileExW(src, dst, MOVEFILE_WRITE_THROUGH)) {
                free(dst);
                free(src);
                return 0;
            }
            DWORD recover_err = GetLastError();
            if (!tx_path_exists_wide(dst) && tx_path_exists_wide(src)) {
                if (out_preserve_source) *out_preserve_source = 1;
            }
            if (win32_err) *win32_err = recover_err ? recover_err : last_err;
            free(dst);
            free(src);
            return -1;
        }
    }

    if (!tx_path_exists_wide(dst) && tx_path_exists_wide(src)) {
        if (out_preserve_source) *out_preserve_source = 1;
    }
    if (win32_err) *win32_err = last_err;
    free(dst);
    free(src);
    return -1;
}

int32_t tx_win_move_exclusive(
    const char *source_path,
    const char *dest_path,
    int32_t *out_exists,
    uint32_t *win32_err
) {
    if (out_exists) *out_exists = 0;
    if (win32_err) *win32_err = 0;

    wchar_t *src = tx_utf8_to_win_path(source_path, win32_err);
    if (!src) return -1;
    wchar_t *dst = tx_utf8_to_win_path(dest_path, win32_err);
    if (!dst) {
        free(src);
        return -1;
    }

    /* Ohne lesbaren Ausgangsstempel nur einen einzigen Versuch zulassen. */
    tx_win_file_info original;
    int stamped = tx_win_inspect_file(source_path, 0, &original, NULL) == 0;
    static const DWORD backoff_ms[] = { 25, 50, 100, 200, 300, 400 };
    const size_t max_attempts = sizeof(backoff_ms) / sizeof(backoff_ms[0]) + 1;
    uint32_t last_err = 0;

    for (size_t attempt = 0; attempt < max_attempts; ++attempt) {
        if (attempt > 0) {
            tx_win_file_info current;
            if (tx_win_inspect_file(source_path, 0, &current, &last_err) != 0) break;
            if (current.volume_serial != original.volume_serial ||
                (original.has_stable_file_id && (!current.has_stable_file_id || current.file_index != original.file_index)) ||
                current.mtime_100ns != original.mtime_100ns || current.file_size != original.file_size ||
                current.is_reparse_point != original.is_reparse_point) {
                last_err = ERROR_FILE_INVALID;
                break;
            }
        }
        if (MoveFileExW(src, dst, MOVEFILE_WRITE_THROUGH)) {
            free(dst);
            free(src);
            return 0;
        }
        last_err = GetLastError();
        if (last_err == ERROR_ALREADY_EXISTS || last_err == ERROR_FILE_EXISTS) {
            if (out_exists) *out_exists = 1;
            break;
        }
        if (stamped && tx_is_sharing_error(last_err) && attempt + 1 < max_attempts) {
            Sleep(backoff_ms[attempt]);
            continue;
        }
        break;
    }

    if (win32_err) *win32_err = last_err;
    free(dst);
    free(src);
    return -1;
}

int32_t tx_win_rename_file(
    const char *source_path,
    const char *dest_path,
    int32_t case_only_same_file,
    char *out_stranded_path,
    size_t stranded_path_len,
    uint32_t *win32_err
) {
    if (win32_err) *win32_err = 0;
    if (out_stranded_path && stranded_path_len > 0) out_stranded_path[0] = '\0';

    if (!case_only_same_file) {
        int32_t exists = 0;
        uint32_t err = 0;
        if (tx_win_move_exclusive(source_path, dest_path, &exists, &err) == 0) {
            return 0;
        }
        if (win32_err) *win32_err = err;
        return -1;
    }

    /* Zweistufiger Case-only-Rename ueber eindeutigen Geschwister-Tempnamen
     * im selben Ordner: unter Windows behandelt der exFAT-Treiber ein
     * einstufiges MoveFileExW("lied.mp3" -> "Lied.mp3") als No-op mit TRUE.
     * Der Zweischritt mit Rollback aktualisiert die Schreibweise auf NTFS
     * und exFAT zuverlaessig. */
    const char *last_sep = strrchr(source_path, '\\');
    const char *last_slash = strrchr(source_path, '/');
    if (last_slash && (!last_sep || last_slash > last_sep)) last_sep = last_slash;
    size_t dir_len = last_sep ? (size_t)(last_sep - source_path + 1) : 0;

    char temp_path[4096];
    DWORD pid = GetCurrentProcessId();
    ULONGLONG tick = GetTickCount64();
    int moved_to_temp = 0;
    uint32_t step1_err = 0;
    for (int counter = 0; counter < 64; ++counter) {
        int written = snprintf(
            temp_path,
            sizeof(temp_path),
            "%.*s.tagx-case-%lu-%llu-%d.tmp",
            (int)dir_len,
            source_path,
            (unsigned long)pid,
            (unsigned long long)tick,
            counter
        );
        if (written <= 0 || (size_t)written >= sizeof(temp_path)) {
            if (win32_err) *win32_err = ERROR_FILENAME_EXCED_RANGE;
            return -1;
        }
        int32_t tmp_exists = 0;
        if (tx_win_move_exclusive(source_path, temp_path, &tmp_exists, &step1_err) == 0) {
            moved_to_temp = 1;
            break;
        }
        if (!tmp_exists) break;
    }
    if (!moved_to_temp) {
        if (win32_err) *win32_err = step1_err ? step1_err : ERROR_ALREADY_EXISTS;
        return -1;
    }

    int32_t step2_exists = 0;
    uint32_t step2_err = 0;
    if (tx_win_move_exclusive(temp_path, dest_path, &step2_exists, &step2_err) == 0) {
        return 0;
    }

    /* Rollback auf Originalnamen; scheitert auch dieser, verbleibenden
     * Temp-Pfad fuer den Aufrufer sichtbar machen. */
    int32_t rollback_exists = 0;
    uint32_t rollback_err = 0;
    if (tx_win_move_exclusive(temp_path, source_path, &rollback_exists, &rollback_err) != 0) {
        if (out_stranded_path && stranded_path_len > 0) {
            snprintf(out_stranded_path, stranded_path_len, "%s", temp_path);
        }
    }
    if (win32_err) *win32_err = step2_err;
    return -1;
}

int tx_win_sqlite_bind_text(sqlite3_stmt *statement, int index, const char *text, int length) {
    return sqlite3_bind_text(statement, index, text, length, SQLITE_TRANSIENT);
}

int32_t tx_win_actual_file_name(const char *path, char *out_name, size_t out_name_size) {
    wchar_t *wide = tx_utf8_to_win_path(path, NULL);
    if (!wide) return -1;
    WIN32_FIND_DATAW entry;
    HANDLE search = FindFirstFileW(wide, &entry);
    free(wide);
    if (search == INVALID_HANDLE_VALUE) return -1;
    FindClose(search);
    if (entry.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) return -1;
    return WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, entry.cFileName, -1,
        out_name, (int)out_name_size, NULL, NULL) > 0 ? 0 : -1;
}

int32_t tx_win_delete_regular_file(
    const char *path,
    const tx_win_file_info *expected,
    uint32_t *win32_err
) {
    if (win32_err) *win32_err = 0;
    wchar_t *wide = tx_utf8_to_win_path(path, win32_err);
    if (!wide) return -1;
    HANDLE file = CreateFileW(wide, DELETE | FILE_READ_ATTRIBUTES, FILE_SHARE_READ, NULL,
        OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    DWORD error = file == INVALID_HANDLE_VALUE ? GetLastError() : 0;
    free(wide);
    if (file != INVALID_HANDLE_VALUE) {
        BY_HANDLE_FILE_INFORMATION info;
        if (!GetFileInformationByHandle(file, &info)) {
            error = GetLastError();
        } else if (info.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)
                   || GetFileType(file) != FILE_TYPE_DISK) {
            error = ERROR_ACCESS_DENIED;
        } else {
            uint64_t index = ((uint64_t)info.nFileIndexHigh << 32) | info.nFileIndexLow;
            uint64_t bytes = ((uint64_t)info.nFileSizeHigh << 32) | info.nFileSizeLow;
            uint64_t modified = ((uint64_t)info.ftLastWriteTime.dwHighDateTime << 32)
                | info.ftLastWriteTime.dwLowDateTime;
            if (expected && (!expected->has_stable_file_id || !index ||
                info.dwVolumeSerialNumber != expected->volume_serial || index != expected->file_index ||
                bytes != expected->file_size || modified != expected->mtime_100ns)) {
                error = ERROR_FILE_INVALID;
            } else {
                FILE_DISPOSITION_INFO disposition = { TRUE };
                if (!SetFileInformationByHandle(file, FileDispositionInfo, &disposition, sizeof(disposition))) {
                    error = GetLastError();
                }
            }
        }
        CloseHandle(file);
    }
    if (win32_err) *win32_err = error;
    return error == 0 ? 0 : -1;
}

int32_t tx_win_remove_empty_dir(
    const char *path,
    uint32_t *win32_err
) {
    if (win32_err) *win32_err = 0;
    wchar_t *wide = tx_utf8_to_win_path(path, win32_err);
    if (!wide) return -1;
    BOOL ok = RemoveDirectoryW(wide);
    DWORD err = ok ? 0 : GetLastError();
    free(wide);
    if (!ok) {
        if (win32_err) *win32_err = err;
        return -1;
    }
    return 0;
}

int32_t tx_win_flush_file(
    const char *path,
    uint32_t *win32_err
) {
    if (win32_err) *win32_err = 0;
    wchar_t *wide = tx_utf8_to_win_path(path, win32_err);
    if (!wide) return -1;

    DWORD saved_attrs = INVALID_FILE_ATTRIBUTES;
    int cleared_readonly = 0;

    HANDLE handle = CreateFileW(
        wide,
        GENERIC_WRITE,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        NULL,
        OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL,
        NULL
    );
    DWORD open_err = (handle == INVALID_HANDLE_VALUE) ? GetLastError() : 0;

    /* Wiederhergestellte schreibgeschuetzte Sicherungskopien erben oft
     * FILE_ATTRIBUTE_READONLY. Fuer FlushFileBuffers kurz aufheben und
     * danach sofort wiederherstellen. */
    if (handle == INVALID_HANDLE_VALUE && open_err == ERROR_ACCESS_DENIED) {
        DWORD attrs = GetFileAttributesW(wide);
        if (attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_READONLY) != 0) {
            if (SetFileAttributesW(wide, attrs & ~FILE_ATTRIBUTE_READONLY)) {
                saved_attrs = attrs;
                cleared_readonly = 1;
                handle = CreateFileW(
                    wide,
                    GENERIC_WRITE,
                    FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                    NULL,
                    OPEN_EXISTING,
                    FILE_ATTRIBUTE_NORMAL,
                    NULL
                );
                open_err = (handle == INVALID_HANDLE_VALUE) ? GetLastError() : 0;
            }
        }
    }

    if (handle == INVALID_HANDLE_VALUE) {
        if (cleared_readonly) {
            SetFileAttributesW(wide, saved_attrs);
        }
        free(wide);
        if (win32_err) *win32_err = open_err;
        return -1;
    }
    BOOL ok = FlushFileBuffers(handle);
    DWORD flush_err = ok ? 0 : GetLastError();
    CloseHandle(handle);
    BOOL restore_ok = TRUE;
    DWORD restore_err = 0;
    if (cleared_readonly) {
        restore_ok = SetFileAttributesW(wide, saved_attrs);
        if (!restore_ok) restore_err = GetLastError();
    }
    free(wide);
    if (!ok) {
        if (win32_err) *win32_err = flush_err;
        return -1;
    }
    if (!restore_ok) {
        if (win32_err) *win32_err = restore_err;
        return -1;
    }
    return 0;
}

static PSECURITY_DESCRIPTOR tx_build_owner_only_sd(void) {
    HANDLE token = NULL;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) {
        return NULL;
    }
    DWORD needed = 0;
    GetTokenInformation(token, TokenUser, NULL, 0, &needed);
    if (needed == 0) {
        CloseHandle(token);
        return NULL;
    }
    TOKEN_USER *user = (TOKEN_USER *)malloc(needed);
    if (!user) {
        CloseHandle(token);
        return NULL;
    }
    LPWSTR sid_str = NULL;
    PSECURITY_DESCRIPTOR sd = NULL;
    if (GetTokenInformation(token, TokenUser, user, needed, &needed) &&
        ConvertSidToStringSidW(user->User.Sid, &sid_str) && sid_str) {
        size_t sddl_len = wcslen(sid_str) + 32;
        wchar_t *sddl = (wchar_t *)malloc(sddl_len * sizeof(wchar_t));
        if (sddl) {
            swprintf(sddl, sddl_len, L"D:P(A;OICI;GA;;;%ls)", sid_str);
            (void)ConvertStringSecurityDescriptorToSecurityDescriptorW(
                sddl, SDDL_REVISION_1, &sd, NULL);
            free(sddl);
        }
        LocalFree(sid_str);
    }
    free(user);
    CloseHandle(token);
    return sd;
}

static int tx_volume_supports_acls(const wchar_t *wide_path) {
    wchar_t root[MAX_PATH];
    memset(root, 0, sizeof(root));
    if (!GetVolumePathNameW(wide_path, root, MAX_PATH)) {
        return 1; /* Im Zweifel ACLs erwarten (strengere Annahme). */
    }
    DWORD flags = 0;
    if (!GetVolumeInformationW(root, NULL, 0, NULL, NULL, &flags, NULL, 0)) {
        return 1;
    }
    return (flags & FILE_PERSISTENT_ACLS) != 0 ? 1 : 0;
}

int32_t tx_win_create_exclusive_dir(
    const char *path,
    int32_t restrict_to_owner,
    int32_t *out_exists,
    uint32_t *win32_err
) {
    if (out_exists) *out_exists = 0;
    if (win32_err) *win32_err = 0;

    wchar_t *wide = tx_utf8_to_win_path(path, win32_err);
    if (!wide) return -1;

    int supports_acls = restrict_to_owner ? tx_volume_supports_acls(wide) : 0;
    PSECURITY_DESCRIPTOR sd = NULL;
    SECURITY_ATTRIBUTES sa;
    SECURITY_ATTRIBUTES *sa_ptr = NULL;
    if (restrict_to_owner && supports_acls) {
        sd = tx_build_owner_only_sd();
        if (!sd) {
            /* Auf NTFS/ACL-Volumes niemals still ohne Benutzer-DACL anlegen. */
            if (win32_err) *win32_err = ERROR_ACCESS_DENIED;
            free(wide);
            return -1;
        }
        memset(&sa, 0, sizeof(sa));
        sa.nLength = sizeof(sa);
        sa.lpSecurityDescriptor = sd;
        sa.bInheritHandle = FALSE;
        sa_ptr = &sa;
    }

    BOOL ok = CreateDirectoryW(wide, sa_ptr);
    DWORD err = ok ? 0 : GetLastError();

    if (sd) LocalFree(sd);
    free(wide);

    if (ok) return 0;
    if (err == ERROR_ALREADY_EXISTS) {
        if (out_exists) *out_exists = 1;
    }
    if (win32_err) *win32_err = err;
    return -1;
}

int32_t tx_win_free_space(
    const char *path,
    uint64_t *out_available,
    uint32_t *win32_err
) {
    if (out_available) *out_available = 0;
    if (win32_err) *win32_err = 0;
    if (!out_available) {
        if (win32_err) *win32_err = ERROR_INVALID_PARAMETER;
        return -1;
    }

    wchar_t *wide = tx_utf8_to_win_path(path, win32_err);
    if (!wide) return -1;

    ULARGE_INTEGER free_caller;
    free_caller.QuadPart = 0;
    BOOL ok = GetDiskFreeSpaceExW(wide, &free_caller, NULL, NULL);
    DWORD err = ok ? 0 : GetLastError();
    free(wide);

    if (!ok) {
        if (win32_err) *win32_err = err;
        return -1;
    }
    *out_available = (uint64_t)free_caller.QuadPart;
    return 0;
}

int32_t tx_win_is_case_sensitive_dir(const char *path) {
    wchar_t *wide = tx_utf8_to_win_path(path, NULL);
    if (!wide) return -1;

    HANDLE handle = CreateFileW(
        wide,
        FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        NULL,
        OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS,
        NULL
    );
    free(wide);
    if (handle == INVALID_HANDLE_VALUE) return -1;

    /* FileCaseSensitiveInfo (23) ab Windows 10 1803: prueft NTFS per-Dir-Flag.
     * Rueckgabe: 1 = case-sensitiv, 0 = case-insensitiv, -1 = unklar. */
    struct {
        ULONG Flags;
    } cs_info;
    cs_info.Flags = 0;
    int32_t result = -1;
    if (GetFileInformationByHandleEx(handle, (FILE_INFO_BY_HANDLE_CLASS)23, &cs_info, sizeof(cs_info))) {
        result = (cs_info.Flags & 0x00000001UL) != 0 ? 1 : 0;
    } else {
        DWORD err = GetLastError();
        /* exFAT/FAT32 kennen kein NTFS-Per-Directory-Case-Sensitivity-Flag. */
        if (err == ERROR_INVALID_FUNCTION || err == ERROR_NOT_SUPPORTED || err == ERROR_INVALID_PARAMETER) {
            result = 0;
        }
    }
    CloseHandle(handle);
    return result;
}

void tx_win_format_error(
    uint32_t win32_err,
    char *buffer,
    size_t buffer_len
) {
    if (!buffer || buffer_len == 0) return;
    buffer[0] = '\0';

    if (win32_err == ERROR_SHARING_VIOLATION || win32_err == ERROR_LOCK_VIOLATION) {
        snprintf(buffer, buffer_len,
                 "file is currently locked by another program (Win32 error %lu)",
                 (unsigned long)win32_err);
        return;
    }

    LPWSTR wide_msg = NULL;
    DWORD flags = FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS;
    DWORD wlen = FormatMessageW(flags, NULL, (DWORD)win32_err, 0, (LPWSTR)&wide_msg, 0, NULL);
    if (wlen > 0 && wide_msg) {
        while (wlen > 0 && (wide_msg[wlen - 1] == L'\r' || wide_msg[wlen - 1] == L'\n' || wide_msg[wlen - 1] == L' ')) {
            wide_msg[--wlen] = L'\0';
        }
        int utf8_len = WideCharToMultiByte(CP_UTF8, 0, wide_msg, -1, buffer, (int)buffer_len, NULL, NULL);
        LocalFree(wide_msg);
        if (utf8_len > 1) return;
    } else if (wide_msg) {
        LocalFree(wide_msg);
    }

    snprintf(buffer, buffer_len, "Win32 error %lu", (unsigned long)win32_err);
}

/* MARK: - Prozesse & Job Objects (P3) */

static wchar_t *tx_utf8_to_wide_raw(const char *text, uint32_t *win32_err) {
    if (!text) return NULL;
    int needed = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, NULL, 0);
    if (needed <= 0) {
        if (win32_err) *win32_err = GetLastError();
        return NULL;
    }
    wchar_t *wide = (wchar_t *)malloc((size_t)needed * sizeof(wchar_t));
    if (!wide) {
        if (win32_err) *win32_err = ERROR_OUTOFMEMORY;
        return NULL;
    }
    if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, wide, needed) != needed) {
        if (win32_err) *win32_err = GetLastError();
        free(wide);
        return NULL;
    }
    return wide;
}

typedef struct {
    wchar_t *data;
    size_t len;
    size_t cap;
} tx_wbuf;

static int tx_wbuf_append(tx_wbuf *b, const wchar_t *s, size_t n) {
    if (b->len + n + 1 > b->cap) {
        size_t next = b->cap ? b->cap * 2 : 256;
        while (next < b->len + n + 1) next *= 2;
        wchar_t *p = (wchar_t *)realloc(b->data, next * sizeof(wchar_t));
        if (!p) return 0;
        b->data = p;
        b->cap = next;
    }
    if (n > 0) memcpy(b->data + b->len, s, n * sizeof(wchar_t));
    b->len += n;
    b->data[b->len] = L'\0';
    return 1;
}

static int tx_wbuf_append_ch(tx_wbuf *b, wchar_t ch) {
    return tx_wbuf_append(b, &ch, 1);
}

/* Windows MSVCRT CommandLineToArgvW-konformes Quoting eines Arguments. */
static int tx_wbuf_append_quoted_arg(tx_wbuf *b, const wchar_t *arg) {
    size_t len = wcslen(arg);
    int needs_quotes = (len == 0);
    for (size_t i = 0; !needs_quotes && i < len; ++i) {
        if (arg[i] == L' ' || arg[i] == L'\t' || arg[i] == L'\n' || arg[i] == L'\v' || arg[i] == L'"') {
            needs_quotes = 1;
        }
    }
    if (!needs_quotes) {
        return tx_wbuf_append(b, arg, len);
    }
    if (!tx_wbuf_append_ch(b, L'"')) return 0;
    size_t backslashes = 0;
    for (size_t i = 0; i < len; ++i) {
        wchar_t ch = arg[i];
        if (ch == L'\\') {
            backslashes++;
        } else if (ch == L'"') {
            for (size_t k = 0; k < backslashes * 2 + 1; ++k) {
                if (!tx_wbuf_append_ch(b, L'\\')) return 0;
            }
            if (!tx_wbuf_append_ch(b, L'"')) return 0;
            backslashes = 0;
        } else {
            for (size_t k = 0; k < backslashes; ++k) {
                if (!tx_wbuf_append_ch(b, L'\\')) return 0;
            }
            backslashes = 0;
            if (!tx_wbuf_append_ch(b, ch)) return 0;
        }
    }
    for (size_t k = 0; k < backslashes * 2; ++k) {
        if (!tx_wbuf_append_ch(b, L'\\')) return 0;
    }
    return tx_wbuf_append_ch(b, L'"');
}

static int tx_cmp_wide_env(const void *a, const void *b) {
    const wchar_t *sa = *(const wchar_t *const *)a;
    const wchar_t *sb = *(const wchar_t *const *)b;
    return _wcsicmp(sa, sb);
}

static wchar_t *tx_build_unicode_env_block(const char *const *envp, size_t envc, uint32_t *win32_err) {
    if (!envp || envc == 0) return NULL;
    wchar_t **entries = (wchar_t **)calloc(envc, sizeof(wchar_t *));
    if (!entries) {
        if (win32_err) *win32_err = ERROR_OUTOFMEMORY;
        return NULL;
    }
    size_t total_chars = 1; /* abschliessende Null */
    for (size_t i = 0; i < envc; ++i) {
        entries[i] = tx_utf8_to_wide_raw(envp[i], win32_err);
        if (!entries[i]) {
            for (size_t j = 0; j < i; ++j) free(entries[j]);
            free(entries);
            return NULL;
        }
        total_chars += wcslen(entries[i]) + 1;
    }
    qsort(entries, envc, sizeof(wchar_t *), tx_cmp_wide_env);

    wchar_t *block = (wchar_t *)malloc((total_chars + 1) * sizeof(wchar_t));
    if (!block) {
        for (size_t i = 0; i < envc; ++i) free(entries[i]);
        free(entries);
        if (win32_err) *win32_err = ERROR_OUTOFMEMORY;
        return NULL;
    }
    wchar_t *cursor = block;
    for (size_t i = 0; i < envc; ++i) {
        size_t len = wcslen(entries[i]) + 1;
        memcpy(cursor, entries[i], len * sizeof(wchar_t));
        cursor += len;
        free(entries[i]);
    }
    *cursor = L'\0';
    free(entries);
    return block;
}

int32_t tx_win_spawn_process(
    const char *executable,
    const char *const *argv,
    size_t argc,
    const char *const *envp,
    size_t envc,
    void **out_process_handle,
    void **out_job_handle,
    void **out_stdout_read,
    void **out_stderr_read,
    uint32_t *win32_err
) {
    if (win32_err) *win32_err = 0;
    if (out_process_handle) *out_process_handle = NULL;
    if (out_job_handle) *out_job_handle = NULL;
    if (out_stdout_read) *out_stdout_read = NULL;
    if (out_stderr_read) *out_stderr_read = NULL;
    if (!executable || !out_process_handle || !out_job_handle || !out_stdout_read || !out_stderr_read) {
        if (win32_err) *win32_err = ERROR_INVALID_PARAMETER;
        return -1;
    }

    wchar_t *wide_exe = tx_utf8_to_win_path(executable, win32_err);
    if (!wide_exe) return -1;

    tx_wbuf cmdline = { NULL, 0, 0 };
    int cmd_ok = tx_wbuf_append_quoted_arg(&cmdline, wide_exe);
    for (size_t i = 0; cmd_ok && i < argc; ++i) {
        wchar_t *wide_arg = tx_utf8_to_wide_raw(argv[i] ? argv[i] : "", win32_err);
        if (!wide_arg) { cmd_ok = 0; break; }
        cmd_ok = tx_wbuf_append_ch(&cmdline, L' ') && tx_wbuf_append_quoted_arg(&cmdline, wide_arg);
        free(wide_arg);
    }
    if (!cmd_ok) {
        if (win32_err && *win32_err == 0) *win32_err = ERROR_OUTOFMEMORY;
        free(cmdline.data);
        free(wide_exe);
        return -1;
    }

    wchar_t *env_block = NULL;
    if (envp && envc > 0) {
        env_block = tx_build_unicode_env_block(envp, envc, win32_err);
        if (!env_block) {
            free(cmdline.data);
            free(wide_exe);
            return -1;
        }
    }

    HANDLE job = CreateJobObjectW(NULL, NULL);
    if (!job) {
        if (win32_err) *win32_err = GetLastError();
        free(env_block);
        free(cmdline.data);
        free(wide_exe);
        return -1;
    }
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION jeli;
    memset(&jeli, 0, sizeof(jeli));
    jeli.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation, &jeli, sizeof(jeli))) {
        if (win32_err) *win32_err = GetLastError();
        CloseHandle(job);
        free(env_block);
        free(cmdline.data);
        free(wide_exe);
        return -1;
    }

    SECURITY_ATTRIBUTES inheritable_sa;
    memset(&inheritable_sa, 0, sizeof(inheritable_sa));
    inheritable_sa.nLength = sizeof(inheritable_sa);
    inheritable_sa.bInheritHandle = TRUE;

    HANDLE stdin_read = NULL, stdin_write = NULL;
    HANDLE stdout_read = NULL, stdout_write = NULL;
    HANDLE stderr_read = NULL, stderr_write = NULL;

    /* Leere, sofort geschlossene Pipe als stdin statt NUL-Device:
     * OpenJDK FileInputStream.available0() (z. B. KoSIT Validator isPiped)
     * scheitert auf dem Windows-NUL-Geraet mit ERROR_INVALID_FUNCTION, liefert
     * auf einer geschlossenen Pipe dagegen sauber 0 (EOF). */
    if (!CreatePipe(&stdin_read, &stdin_write, &inheritable_sa, 0) ||
        !SetHandleInformation(stdin_write, HANDLE_FLAG_INHERIT, 0) ||
        !CreatePipe(&stdout_read, &stdout_write, &inheritable_sa, 0) ||
        !SetHandleInformation(stdout_read, HANDLE_FLAG_INHERIT, 0) ||
        !CreatePipe(&stderr_read, &stderr_write, &inheritable_sa, 0) ||
        !SetHandleInformation(stderr_read, HANDLE_FLAG_INHERIT, 0)) {
        if (win32_err) *win32_err = GetLastError();
        goto fail_handles;
    }

    STARTUPINFOEXW siex;
    memset(&siex, 0, sizeof(siex));
    siex.StartupInfo.cb = sizeof(siex);
    siex.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
    siex.StartupInfo.hStdInput = stdin_read;
    siex.StartupInfo.hStdOutput = stdout_write;
    siex.StartupInfo.hStdError = stderr_write;

    /* Handle-Vererbung strikt auf genau die 3 Standard-Handles beschraenken,
     * damit parallele Prozessstarts niemals fremde Pipe-Schreibenden erben. */
    HANDLE inherit_handles[3] = { stdin_read, stdout_write, stderr_write };
    SIZE_T attr_size = 0;
    InitializeProcThreadAttributeList(NULL, 1, 0, &attr_size);
    LPPROC_THREAD_ATTRIBUTE_LIST attr_list = attr_size > 0 ? (LPPROC_THREAD_ATTRIBUTE_LIST)malloc(attr_size) : NULL;
    BOOL attr_initialized = FALSE;
    if (!attr_list) {
        if (win32_err) *win32_err = ERROR_OUTOFMEMORY;
        goto fail_handles;
    }
    attr_initialized = InitializeProcThreadAttributeList(attr_list, 1, 0, &attr_size);
    if (!attr_initialized ||
        !UpdateProcThreadAttribute(
            attr_list,
            0,
            PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
            inherit_handles,
            sizeof(inherit_handles),
            NULL,
            NULL
        )) {
        if (win32_err) *win32_err = GetLastError();
        if (attr_initialized) {
            DeleteProcThreadAttributeList(attr_list);
        }
        free(attr_list);
        goto fail_handles;
    }
    siex.lpAttributeList = attr_list;

    PROCESS_INFORMATION pi;
    memset(&pi, 0, sizeof(pi));

    DWORD creation_flags = CREATE_NO_WINDOW | CREATE_SUSPENDED | CREATE_UNICODE_ENVIRONMENT | EXTENDED_STARTUPINFO_PRESENT;
    BOOL created = CreateProcessW(
        wide_exe,
        cmdline.data,
        NULL,
        NULL,
        TRUE,
        creation_flags,
        env_block,
        NULL,
        &siex.StartupInfo,
        &pi
    );
    DWORD create_err = created ? 0 : GetLastError();

    DeleteProcThreadAttributeList(attr_list);
    free(attr_list);

    CloseHandle(stdin_read);
    stdin_read = NULL;
    CloseHandle(stdin_write);
    stdin_write = NULL;
    CloseHandle(stdout_write);
    stdout_write = NULL;
    CloseHandle(stderr_write);
    stderr_write = NULL;

    if (!created) {
        if (win32_err) *win32_err = create_err;
        goto fail_handles;
    }

    /* Vor ResumeThread dem Job Object zuordnen, damit kein Enkelprozess
     * jemals ausserhalb des Jobs starten kann. */
    if (!AssignProcessToJobObject(job, pi.hProcess)) {
        DWORD assign_err = GetLastError();
        TerminateProcess(pi.hProcess, 1);
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
        if (win32_err) *win32_err = assign_err;
        goto fail_handles;
    }

    if (ResumeThread(pi.hThread) == (DWORD)-1) {
        DWORD resume_err = GetLastError();
        TerminateJobObject(job, 1);
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
        if (win32_err) *win32_err = resume_err;
        goto fail_handles;
    }

    CloseHandle(pi.hThread);
    free(env_block);
    free(cmdline.data);
    free(wide_exe);

    *out_process_handle = (void *)pi.hProcess;
    *out_job_handle = (void *)job;
    *out_stdout_read = (void *)stdout_read;
    *out_stderr_read = (void *)stderr_read;
    return 0;

fail_handles:
    if (stdin_read) CloseHandle(stdin_read);
    if (stdin_write) CloseHandle(stdin_write);
    if (stdout_write) CloseHandle(stdout_write);
    if (stderr_write) CloseHandle(stderr_write);
    if (stdout_read) CloseHandle(stdout_read);
    if (stderr_read) CloseHandle(stderr_read);
    CloseHandle(job);
    free(env_block);
    free(cmdline.data);
    free(wide_exe);
    return -1;
}

void tx_win_terminate_job(void *job_handle) {
    if (job_handle && job_handle != INVALID_HANDLE_VALUE) {
        (void)TerminateJobObject((HANDLE)job_handle, 1);
    }
}

int32_t tx_win_wait_process(
    void *process_handle,
    uint32_t *out_exit_code,
    uint32_t *win32_err
) {
    if (out_exit_code) *out_exit_code = 0;
    if (win32_err) *win32_err = 0;
    if (!process_handle || process_handle == INVALID_HANDLE_VALUE) {
        if (win32_err) *win32_err = ERROR_INVALID_HANDLE;
        return -1;
    }
    DWORD wait_res = WaitForSingleObject((HANDLE)process_handle, INFINITE);
    if (wait_res != WAIT_OBJECT_0) {
        if (win32_err) *win32_err = GetLastError();
        return -1;
    }
    DWORD code = 0;
    if (!GetExitCodeProcess((HANDLE)process_handle, &code)) {
        if (win32_err) *win32_err = GetLastError();
        return -1;
    }
    if (out_exit_code) *out_exit_code = (uint32_t)code;
    return 0;
}

int32_t tx_win_short_path(
    const char *path,
    char *out_buffer,
    size_t buffer_len
) {
    if (!path || !out_buffer || buffer_len == 0) return -1;
    out_buffer[0] = '\0';
    wchar_t *wide = tx_utf8_to_win_path(path, NULL);
    if (!wide) return -1;
    DWORD needed = GetShortPathNameW(wide, NULL, 0);
    if (needed == 0) {
        free(wide);
        return -1;
    }
    wchar_t *short_w = (wchar_t *)malloc((size_t)needed * sizeof(wchar_t));
    if (!short_w) {
        free(wide);
        return -1;
    }
    DWORD written = GetShortPathNameW(wide, short_w, needed);
    free(wide);
    if (written == 0 || written >= needed) {
        free(short_w);
        return -1;
    }
    /* Optionales \\?\-Praefix entfernen, wenn der Kurzpfad unter MAX_PATH bleibt. */
    const wchar_t *effective = short_w;
    if (written > 4 && written - 4 < MAX_PATH &&
        short_w[0] == L'\\' && short_w[1] == L'\\' && short_w[2] == L'?' && short_w[3] == L'\\' &&
        !(written > 8 && _wcsnicmp(short_w + 4, L"UNC\\", 4) == 0)) {
        effective = short_w + 4;
    }
    int utf8_len = WideCharToMultiByte(CP_UTF8, 0, effective, -1, out_buffer, (int)buffer_len, NULL, NULL);
    free(short_w);
    return utf8_len > 1 ? 0 : -1;
}

/* MARK: - WinHTTP-Systemproxy (P3) */

static int tx_wide_to_utf8_buf(const wchar_t *src, char *dst, size_t dst_len) {
    if (!src || !dst || dst_len == 0) return 0;
    int len = WideCharToMultiByte(CP_UTF8, 0, src, -1, dst, (int)dst_len, NULL, NULL);
    return len > 1 ? 1 : 0;
}

static int tx_host_matches_bypass(const wchar_t *host, const wchar_t *bypass_list) {
    if (!host || !host[0] || !bypass_list || !bypass_list[0]) return 0;
    size_t blen = wcslen(bypass_list);
    wchar_t *copy = (wchar_t *)malloc((blen + 1) * sizeof(wchar_t));
    if (!copy) return 0;
    memcpy(copy, bypass_list, (blen + 1) * sizeof(wchar_t));

    int matched = 0;
    wchar_t *ctx = NULL;
    for (wchar_t *tok = wcstok_s(copy, L";, \t", &ctx); tok; tok = wcstok_s(NULL, L";, \t", &ctx)) {
        if (_wcsicmp(tok, L"<local>") == 0) {
            if (wcschr(host, L'.') == NULL || _wcsicmp(host, L"localhost") == 0) {
                matched = 1;
                break;
            }
            continue;
        }
        /* Einfaches Wildcard-Matching (* am Anfang/Ende) fuer Windows-Bypass-Eintraege. */
        size_t tlen = wcslen(tok);
        if (tlen > 0 && tok[0] == L'*') {
            const wchar_t *suffix = tok + 1;
            size_t slen = wcslen(suffix);
            size_t hlen = wcslen(host);
            if (hlen >= slen && _wcsicmp(host + hlen - slen, suffix) == 0) {
                matched = 1;
                break;
            }
        } else if (tlen > 0 && tok[tlen - 1] == L'*') {
            if (_wcsnicmp(host, tok, tlen - 1) == 0) {
                matched = 1;
                break;
            }
        } else if (_wcsicmp(host, tok) == 0) {
            matched = 1;
            break;
        }
    }
    free(copy);
    return matched;
}

int32_t tx_win_resolve_proxy(
    const char *url,
    char *out_proxy,
    size_t proxy_len,
    int32_t *out_is_direct,
    uint32_t *win32_err
) {
    if (out_proxy && proxy_len > 0) out_proxy[0] = '\0';
    if (out_is_direct) *out_is_direct = 1;
    if (win32_err) *win32_err = 0;
    if (!url || !out_proxy || proxy_len == 0 || !out_is_direct) {
        if (win32_err) *win32_err = ERROR_INVALID_PARAMETER;
        return -1;
    }

    wchar_t *wide_url = tx_utf8_to_wide_raw(url, win32_err);
    if (!wide_url) return -1;

    WINHTTP_CURRENT_USER_IE_PROXY_CONFIG ie_cfg;
    memset(&ie_cfg, 0, sizeof(ie_cfg));
    if (!WinHttpGetIEProxyConfigForCurrentUser(&ie_cfg)) {
        DWORD cfg_err = GetLastError();
        free(wide_url);
        /* Kein Benutzer-Proxy-Profil vorhanden (z. B. Dienst-/SYSTEM-Konto). */
        if (cfg_err == ERROR_FILE_NOT_FOUND || cfg_err == ERROR_PATH_NOT_FOUND) {
            *out_is_direct = 1;
            return 0;
        }
        if (win32_err) *win32_err = cfg_err;
        return -1;
    }

    int has_explicit_pac = (ie_cfg.lpszAutoConfigUrl && ie_cfg.lpszAutoConfigUrl[0]);
    int has_static_proxy = (ie_cfg.lpszProxy && ie_cfg.lpszProxy[0]);

    /* 1. PAC / WPAD ueber WinHttpGetProxyForUrl aufloesen. */
    if (ie_cfg.fAutoDetect || has_explicit_pac) {
        HINTERNET session = WinHttpOpen(
            L"TagExplosion-ProxyProbe/1.0",
            WINHTTP_ACCESS_TYPE_NO_PROXY,
            WINHTTP_NO_PROXY_NAME,
            WINHTTP_NO_PROXY_BYPASS,
            0
        );
        if (session) {
            WINHTTP_AUTOPROXY_OPTIONS opts;
            memset(&opts, 0, sizeof(opts));
            opts.fAutoLogonIfChallenged = FALSE;
            if (has_explicit_pac) {
                opts.dwFlags = WINHTTP_AUTOPROXY_CONFIG_URL;
                opts.lpszAutoConfigUrl = ie_cfg.lpszAutoConfigUrl;
            } else {
                opts.dwFlags = WINHTTP_AUTOPROXY_AUTO_DETECT;
                opts.dwAutoDetectFlags = WINHTTP_AUTO_DETECT_TYPE_DHCP | WINHTTP_AUTO_DETECT_TYPE_DNS_A;
            }
            WINHTTP_PROXY_INFO pinfo;
            memset(&pinfo, 0, sizeof(pinfo));
            BOOL ok = WinHttpGetProxyForUrl(session, wide_url, &opts, &pinfo);
            DWORD pac_err = ok ? 0 : GetLastError();
            WinHttpCloseHandle(session);
            if (ok) {
                int32_t rc = 0;
                if (pinfo.dwAccessType == WINHTTP_ACCESS_TYPE_NAMED_PROXY && pinfo.lpszProxy && pinfo.lpszProxy[0]) {
                    if (tx_wide_to_utf8_buf(pinfo.lpszProxy, out_proxy, proxy_len)) {
                        *out_is_direct = 0;
                    } else {
                        rc = -1;
                    }
                }
                if (pinfo.lpszProxy) GlobalFree(pinfo.lpszProxy);
                if (pinfo.lpszProxyBypass) GlobalFree(pinfo.lpszProxyBypass);
                if (ie_cfg.lpszAutoConfigUrl) GlobalFree(ie_cfg.lpszAutoConfigUrl);
                if (ie_cfg.lpszProxy) GlobalFree(ie_cfg.lpszProxy);
                if (ie_cfg.lpszProxyBypass) GlobalFree(ie_cfg.lpszProxyBypass);
                free(wide_url);
                return rc;
            }
            /* Eine explizit konfigurierte PAC-URL darf bei Ausfall nicht still
             * auf Direktverbindung ausweichen, sofern kein statischer Proxy da ist. */
            if (has_explicit_pac && !has_static_proxy) {
                if (ie_cfg.lpszAutoConfigUrl) GlobalFree(ie_cfg.lpszAutoConfigUrl);
                if (ie_cfg.lpszProxy) GlobalFree(ie_cfg.lpszProxy);
                if (ie_cfg.lpszProxyBypass) GlobalFree(ie_cfg.lpszProxyBypass);
                free(wide_url);
                if (win32_err) *win32_err = pac_err ? pac_err : ERROR_WINHTTP_UNABLE_TO_DOWNLOAD_SCRIPT;
                return -1;
            }
        } else if (has_explicit_pac && !has_static_proxy) {
            DWORD open_err = GetLastError();
            if (ie_cfg.lpszAutoConfigUrl) GlobalFree(ie_cfg.lpszAutoConfigUrl);
            if (ie_cfg.lpszProxy) GlobalFree(ie_cfg.lpszProxy);
            if (ie_cfg.lpszProxyBypass) GlobalFree(ie_cfg.lpszProxyBypass);
            free(wide_url);
            if (win32_err) *win32_err = open_err;
            return -1;
        }
    }

    /* 2. Statischer Systemproxy inkl. Bypass-Pruefung. */
    int32_t rc = 0;
    if (ie_cfg.lpszProxy && ie_cfg.lpszProxy[0]) {
        URL_COMPONENTS uc;
        memset(&uc, 0, sizeof(uc));
        uc.dwStructSize = sizeof(uc);
        wchar_t host_buf[512];
        memset(host_buf, 0, sizeof(host_buf));
        uc.lpszHostName = host_buf;
        uc.dwHostNameLength = (DWORD)(sizeof(host_buf) / sizeof(host_buf[0]));
        int bypassed = 0;
        if (WinHttpCrackUrl(wide_url, 0, 0, &uc)) {
            bypassed = tx_host_matches_bypass(host_buf, ie_cfg.lpszProxyBypass);
        }
        if (!bypassed) {
            if (tx_wide_to_utf8_buf(ie_cfg.lpszProxy, out_proxy, proxy_len)) {
                *out_is_direct = 0;
            } else {
                rc = -1;
            }
        }
    }

    if (ie_cfg.lpszAutoConfigUrl) GlobalFree(ie_cfg.lpszAutoConfigUrl);
    if (ie_cfg.lpszProxy) GlobalFree(ie_cfg.lpszProxy);
    if (ie_cfg.lpszProxyBypass) GlobalFree(ie_cfg.lpszProxyBypass);
    free(wide_url);
    return rc;
}

#endif /* _WIN32 */
