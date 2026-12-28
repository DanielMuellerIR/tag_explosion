#ifndef TX_CWIN32SHIM_H
#define TX_CWIN32SHIM_H

#include <stddef.h>
#include <stdint.h>

#ifdef _WIN32
#include <winsqlite/winsqlite3.h>
int tx_win_sqlite_bind_text(sqlite3_stmt *statement, int index, const char *text, int length);
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct tx_win_file_info {
    uint32_t attributes;
    uint32_t reparse_tag;
    uint32_t volume_serial;
    uint64_t file_index;
    uint64_t file_size;
    uint64_t mtime_100ns;
    int32_t is_cloud_placeholder;
    int32_t is_directory;
    int32_t is_reparse_point;
    int32_t is_disk_file;
    int32_t is_readonly;
    /* 1 wenn das Volume stabile NTFS-/ReFS-Datei-IDs garantiert; 0 bei exFAT/FAT/unbekannt. */
    int32_t has_stable_file_id;
} tx_win_file_info;

/* Inspiziert eine Datei handle-basiert ohne Cloud-Platzhalter zu hydratisieren.
 * Rueckgabe: 0 bei Erfolg, sonst -1 mit *win32_err gesetzt. */
int32_t tx_win_inspect_file(
    const char *path,
    int32_t follow_symlinks,
    tx_win_file_info *out_info,
    uint32_t *win32_err
);

/* Prueft ohne Oeffnen von Inhaltsbytes und oeffnet anschliessend ein Lesehandle,
 * an dem Dateityp, Verzeichnisflag und Cloud-Attribute erneut geprueft werden.
 * Das zurueckgegebene Handle muss ueber tx_win_close_handle geschlossen werden. */
int32_t tx_win_open_readonly_regular(
    const char *path,
    void **out_handle,
    int32_t *out_is_cloud,
    uint32_t *win32_err
);

int32_t tx_win_read_handle(
    void *handle,
    void *buffer,
    uint32_t count,
    uint32_t *out_read,
    uint32_t *win32_err
);

int32_t tx_win_seek_handle(
    void *handle,
    uint64_t offset,
    uint32_t *win32_err
);

int32_t tx_win_get_handle_size(
    void *handle,
    uint64_t *out_size,
    uint32_t *win32_err
);

void tx_win_close_handle(void *handle);

/* Ein einzelner Austauschversuch (ReplaceFileW auf NTFS mit dokumentiertem
 * MoveFileExW-Fallback fuer exFAT / nicht unterstuetzte FS).
 * - allow_missing_dest == 0: ERROR_FILE_NOT_FOUND fuehrt NICHT zur Neuanlage.
 * - *out_is_sharing == 1: voruebergehende Sharing-/Lock-Violation -> Aufrufer
 *   prueft den FileStamp erneut und wiederholt mit Backoff.
 * - *out_preserve_source == 1: Teilfehler bei fehlendem Original -> source_path
 *   muss fuer Wiederherstellung erhalten bleiben (nicht im defer loeschen!). */
int32_t tx_win_replace_file_once(
    const char *source_path,
    const char *dest_path,
    int32_t allow_missing_dest,
    int32_t *out_is_sharing,
    int32_t *out_preserve_source,
    uint32_t *win32_err
);

/* Verschiebt source_path exklusiv auf dest_path (ohne Ueberschreiben, ohne Hardlink).
 * Funktioniert auf NTFS und exFAT. Bei bestehendem Ziel: *out_exists = 1. */
int32_t tx_win_move_exclusive(
    const char *source_path,
    const char *dest_path,
    int32_t *out_exists,
    uint32_t *win32_err
);

/* Benennt source_path nach dest_path um (ohne fremde Datei zu ueberschreiben).
 * Bei case_only_same_file != 0 erfolgt stets ein zweistufiges Umbenennen ueber
 * einen eindeutigen Geschwister-Tempnamen mit Rollback (NTFS & exFAT).
 * Scheitert auch der Rollback, wird der verbleibende Temp-Pfad in
 * out_stranded_path eingetragen. */
int32_t tx_win_rename_file(
    const char *source_path,
    const char *dest_path,
    int32_t case_only_same_file,
    char *out_stranded_path,
    size_t stranded_path_len,
    uint32_t *win32_err
);

/* Tatsächlich im Verzeichnis gespeicherter Name eines vom Dateisystem
 * aufgelösten Dateipfads (kein eigener Unicode-Gross-/Kleinvergleich). */
int32_t tx_win_actual_file_name(const char *path, char *out_name, size_t out_name_size);

/* Löscht eine reguläre Datei am geprüften, unverfolgten Handle.
 * expected == NULL erlaubt jede reguläre Datei an diesem Pfad. */
int32_t tx_win_delete_regular_file(
    const char *path,
    const tx_win_file_info *expected,
    uint32_t *win32_err
);

/* Loescht ausschliesslich ein leeres Verzeichnis nicht-rekursiv ueber RemoveDirectoryW. */
int32_t tx_win_remove_empty_dir(
    const char *path,
    uint32_t *win32_err
);

/* Spuelt die Datei per FlushFileBuffers auf den Datentraeger. */
int32_t tx_win_flush_file(
    const char *path,
    uint32_t *win32_err
);

/* Legt ein Verzeichnis exklusiv an (scheitert bei Existenz mit *out_exists = 1).
 * Bei restrict_to_owner != 0 wird auf NTFS eine reine Benutzer-DACL gesetzt;
 * auf exFAT greift das Dateisystem pragmatisch ohne ACL durch. */
int32_t tx_win_create_exclusive_dir(
    const char *path,
    int32_t restrict_to_owner,
    int32_t *out_exists,
    uint32_t *win32_err
);

/* Ermittelt den verfuegbaren freien Speicherplatz (Bytes) fuer den Aufrufer. */
int32_t tx_win_free_space(
    const char *path,
    uint64_t *out_available,
    uint32_t *win32_err
);

/* Prueft, ob das Verzeichnis auf NTFS/Windows Case-Sensitivity aktiviert hat.
 * Rueckgabe: 1 = case-sensitive, 0 = case-insensitive oder unbekannt. */
int32_t tx_win_is_case_sensitive_dir(const char *path);

/* Formatiert einen Win32-Fehlercode lesbar nach UTF-8 (fuer Fehlerdiagnosen). */
void tx_win_format_error(
    uint32_t win32_err,
    char *buffer,
    size_t buffer_len
);

/* Startet einen Kindprozess ueber CreateProcessW mit CREATE_NO_WINDOW,
 * eigenem Job Object (KILL_ON_JOB_CLOSE), NUL als stdin sowie nicht
 * vererbbaren Leseseiten fuer stdout/stderr.
 * Alle zurueckgegebenen Handles muessen per tx_win_close_handle geschlossen werden. */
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
);

/* Beendet den gesamten Prozessbaum des Job Objects sofort (inkl. Enkelprozessen). */
void tx_win_terminate_job(void *job_handle);

/* Wartet auf das Ende eines Prozesses und liefert seinen Exit-Code. */
int32_t tx_win_wait_process(
    void *process_handle,
    uint32_t *out_exit_code,
    uint32_t *win32_err
);

/* Liefert falls verfuegbar den 8.3-Kurzpfad (rein ASCII) fuer Werkzeuge wie
 * OpenJDK java.exe, deren argv-Parser unter Windows ANSI-kodiert arbeitet. */
int32_t tx_win_short_path(
    const char *path,
    char *out_buffer,
    size_t buffer_len
);

/* Ermittelt ueber WinHTTP die Windows-Systemproxy-Route fuer `url`.
 * - *out_is_direct == 1: direkte Verbindung (kein Proxy)
 * - *out_is_direct == 0: Proxy-URL(s) in out_proxy (Semikolon-getrennt). */
int32_t tx_win_resolve_proxy(
    const char *url,
    char *out_proxy,
    size_t proxy_len,
    int32_t *out_is_direct,
    uint32_t *win32_err
);

/* Prueft Bildabmessungen und Alphakanal ueber Windows Imaging Component (WIC). */
int32_t tx_win_wic_probe(
    const uint8_t *data,
    size_t size,
    int32_t *out_width,
    int32_t *out_height,
    int32_t *out_has_alpha
);

/* Dekodiert, skaliert optional und kodiert ein Cover ueber WIC als JPEG oder PNG
 * ohne Metadaten (Transparenz wird fuer JPEG auf Weiss abgeflacht).
 * Der Puffer *out_bytes muss ueber tx_win_free freigegeben werden. */
int32_t tx_win_wic_convert(
    const uint8_t *data,
    size_t size,
    int32_t max_pixel_size,
    int32_t output_png,
    double jpeg_quality,
    uint8_t **out_bytes,
    size_t *out_size,
    char *err_buf,
    size_t err_len
);

void tx_win_free(void *ptr);

#ifdef __cplusplus
}
#endif

#endif /* TX_CWIN32SHIM_H */
