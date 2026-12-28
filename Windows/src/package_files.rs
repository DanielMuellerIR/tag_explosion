//! Gemeinsame Windows-Dateisperren für Deinstallation und Altversionsbereinigung.
use std::fs::{File, OpenOptions};
use std::os::windows::{ffi::OsStrExt, fs::OpenOptionsExt, io::AsRawHandle};
use std::path::Path;
use windows_sys::Win32::{
    Foundation::{GetLastError, ERROR_HANDLE_EOF, GENERIC_READ, INVALID_HANDLE_VALUE},
    Storage::FileSystem::*,
};

// Auch alternative NTFS-Datenströme können Benutzerdaten enthalten.
fn default_stream_only(path: &Path) -> bool {
    let path: Vec<u16> = path.as_os_str().encode_wide().chain(Some(0)).collect();
    let mut stream = WIN32_FIND_STREAM_DATA::default();
    let data = (&raw mut stream).cast();
    // SAFETY: Pfad und Ausgabepuffer leben bis nach dem letzten Win32-Aufruf.
    unsafe {
        let handle = FindFirstStreamW(path.as_ptr(), FindStreamInfoStandard, data, 0);
        if handle == INVALID_HANDLE_VALUE {
            return GetLastError() == ERROR_HANDLE_EOF;
        }
        let plain = stream
            .cStreamName
            .iter()
            .copied()
            .take_while(|c| *c != 0)
            .eq("::$DATA".encode_utf16())
            && FindNextStreamW(handle, data) == 0
            && GetLastError() == ERROR_HANDLE_EOF;
        FindClose(handle);
        plain
    }
}

pub(crate) fn reserve(path: &Path, directory: bool, remove: bool) -> Option<File> {
    let access = if directory {
        FILE_READ_ATTRIBUTES
    } else {
        GENERIC_READ
    };
    let file = OpenOptions::new()
        .read(true)
        .access_mode(access | if remove { DELETE } else { 0 })
        .share_mode(if directory {
            FILE_SHARE_READ | FILE_SHARE_WRITE
        } else {
            0
        })
        .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_BACKUP_SEMANTICS)
        .open(path)
        .ok()?;
    let mut info = BY_HANDLE_FILE_INFORMATION::default();
    // SAFETY: Der eigene Handle bleibt offen und info ist der zugehörige Ausgabepuffer.
    if unsafe { GetFileInformationByHandle(file.as_raw_handle(), &mut info) } == 0
        || info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT != 0
        || (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY != 0) != directory
        || (!directory && info.nNumberOfLinks != 1)
        || (remove && !default_stream_only(path))
    {
        return None;
    }
    Some(file)
}

fn mark(file: &File, delete: bool) -> bool {
    let info = FILE_DISPOSITION_INFO { DeleteFile: delete };
    // SAFETY: FileDispositionInfo erwartet genau diese Struktur und Länge.
    unsafe {
        SetFileInformationByHandle(
            file.as_raw_handle(),
            FileDispositionInfo,
            (&raw const info).cast(),
            size_of_val(&info) as u32,
        ) != 0
    }
}

#[derive(Default)]
pub(crate) struct Package {
    pub(crate) files: Vec<File>,
    pub(crate) folders: Vec<File>,
}

impl Package {
    pub(crate) fn remove(self) -> Option<()> {
        // Ein laufendes Image kann erst bei der Löschvormerkung auffallen.
        // Bis alle Vormerkungen angenommen sind, bleiben sämtliche Handles offen.
        for (i, file) in self.files.iter().enumerate() {
            if !mark(file, true) {
                for earlier in &self.files[..i] {
                    mark(earlier, false);
                }
                return None;
            }
        }
        drop(self.files);
        for folder in self.folders.into_iter().rev() {
            if !mark(&folder, true) {
                return None;
            }
        }
        Some(())
    }
}
