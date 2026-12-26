// Datei-Handle, Textfelder, Cover und Audio-Eigenschaften über TagLib.
#include "shim_internal.hpp"

#include <id3v2framefactory.h>
#include <aifffile.h>
#include <apefile.h>
#include <asffile.h>
#include <dsdifffile.h>
#include <dsffile.h>
#include <flacfile.h>
#include <itfile.h>
#include <matroskafile.h>
#include <modfile.h>
#include <mp4file.h>
#include <mpcfile.h>
#include <mpegfile.h>
#include <oggflacfile.h>
#include <opusfile.h>
#include <s3mfile.h>
#include <speexfile.h>
#include <trueaudiofile.h>
#include <vorbisfile.h>
#include <wavfile.h>
#include <wavpackfile.h>
#include <xmfile.h>
#include <taglib.h>
#include <tvariant.h>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

#include <algorithm>
#include <iterator>
#include <limits>
#include <mutex>
#include <utility>
#include <vector>

#define TX_STRINGIFY_INNER(value) #value
#define TX_STRINGIFY(value) TX_STRINGIFY_INNER(value)

using namespace tx_shim;

namespace {

// FrameFactory ist ein prozessweiter TagLib-Singleton. Der Default darf bei
// parallelen Dateiöffnungen genau einmal gesetzt werden.
void configure_frame_factory() {
    static std::once_flag once;
    std::call_once(once, [] {
        TagLib::ID3v2::FrameFactory::instance()->setDefaultTextEncoding(
            TagLib::String::UTF8);
    });
}

#ifdef _WIN32
// Konvertiert einen UTF-8-Dateipfad streng nach UTF-16 für TagLib::FileName
// (vermeidet ANSI-Codepage-Verluste bei Umlauten, Akzenten, CJK und Emojis).
// Führende Schrägstriche aus URL.path (z. B. "/C:/...") werden bereinigt.
bool utf8_to_wide_path(const char* path, std::wstring& out) {
    if (!path || !path[0]) return false;
    const char* effective = path;
    if (effective[0] == '/' && ((effective[1] >= 'A' && effective[1] <= 'Z')
        || (effective[1] >= 'a' && effective[1] <= 'z')) && effective[2] == ':') {
        ++effective;
    }
    const int needed = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, effective, -1, nullptr, 0);
    if (needed <= 1) return false;
    out.resize(static_cast<size_t>(needed - 1));
    if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, effective, -1, out.data(), needed) != needed) {
        out.clear();
        return false;
    }
    std::replace(out.begin(), out.end(), L'/', L'\\');
    // Langpfad-Präfix für Pfade >= 248 Zeichen (greift auch bei LongPathsEnabled=0).
    const bool alreadyExtended = out.size() >= 4 && out[0] == L'\\' && out[1] == L'\\'
        && (out[2] == L'?' || out[2] == L'.') && out[3] == L'\\';
    if (!alreadyExtended && out.size() >= 248) {
        const DWORD fullNeeded = GetFullPathNameW(out.c_str(), 0, nullptr, nullptr);
        if (fullNeeded > 0) {
            std::wstring full(static_cast<size_t>(fullNeeded), L'\0');
            const DWORD written = GetFullPathNameW(out.c_str(), fullNeeded, full.data(), nullptr);
            if (written > 0 && written < fullNeeded) {
                full.resize(static_cast<size_t>(written));
                out = std::move(full);
            }
        }
        if (out.size() >= 2 && out[0] == L'\\' && out[1] == L'\\') {
            out = L"\\\\?\\UNC\\" + out.substr(2);
        } else if (out.size() >= 2 && out[1] == L':') {
            out = L"\\\\?\\" + out;
        }
    }
    return true;
}

bool is_win32_local_regular_file(const std::wstring& wide) {
    // Handle-basierte Pruefung ohne Inhaltszugriff (loest keinen Cloud-Download aus).
    HANDLE link = CreateFileW(
        wide.c_str(),
        FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr,
        OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT,
        nullptr
    );
    if (link == INVALID_HANDLE_VALUE) return false;
    FILE_ATTRIBUTE_TAG_INFO tagInfo{};
    DWORD attrs = 0;
    DWORD tag = 0;
    if (GetFileInformationByHandleEx(link, FileAttributeTagInfo, &tagInfo, sizeof(tagInfo))) {
        attrs = tagInfo.FileAttributes;
        tag = tagInfo.ReparseTag;
    } else {
        BY_HANDLE_FILE_INFORMATION bh{};
        if (!GetFileInformationByHandle(link, &bh)) {
            CloseHandle(link);
            return false;
        }
        attrs = bh.dwFileAttributes;
    }
    constexpr DWORD cloudMask = FILE_ATTRIBUTE_OFFLINE | 0x00040000UL | 0x00400000UL;
    auto isCloud = [&](DWORD a, DWORD t) {
        if ((a & cloudMask) != 0) return true;
        if ((a & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
            if (t == 0x80000021UL || (t & 0xFFFF0FFFUL) == 0x9000001AUL) return true;
        }
        return false;
    };
    if (isCloud(attrs, tag) || (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0) {
        CloseHandle(link);
        return false;
    }
    // Falls normaler Symlink/Mount-Point: Ziel ebenfalls pruefen, andere Reparse-Points ablehnen.
    if ((attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
        const bool isSymlink = (tag == 0xA000000CUL || tag == 0xA0000003UL);
        CloseHandle(link);
        if (!isSymlink) return false;
        HANDLE target = CreateFileW(
            wide.c_str(),
            FILE_READ_ATTRIBUTES,
            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
            nullptr,
            OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS,
            nullptr
        );
        if (target == INVALID_HANDLE_VALUE) return false;
        FILE_ATTRIBUTE_TAG_INFO targetInfo{};
        DWORD tAttrs = 0;
        DWORD tTag = 0;
        bool queried = false;
        if (GetFileInformationByHandleEx(target, FileAttributeTagInfo, &targetInfo, sizeof(targetInfo))) {
            tAttrs = targetInfo.FileAttributes;
            tTag = targetInfo.ReparseTag;
            queried = true;
        } else {
            BY_HANDLE_FILE_INFORMATION tbh{};
            if (GetFileInformationByHandle(target, &tbh)) {
                tAttrs = tbh.dwFileAttributes;
                queried = true;
            }
        }
        const bool ok = queried
            && !isCloud(tAttrs, tTag)
            && (tAttrs & FILE_ATTRIBUTE_DIRECTORY) == 0
            && GetFileType(target) == FILE_TYPE_DISK;
        CloseHandle(target);
        return ok;
    }
    const bool ok = GetFileType(link) == FILE_TYPE_DISK;
    CloseHandle(link);
    return ok;
}
#else
struct ReadDescriptor {
    int value;

    ~ReadDescriptor() { if (value >= 0) close(value); }
};
#endif

template <typename Reader>
std::unique_ptr<TagLib::File> read_file(TagLib::FileStream* stream) {
    return std::make_unique<Reader>(stream, true, TagLib::AudioProperties::Average);
}

std::unique_ptr<TagLib::File> typed_file(TagLib::FileStream* stream, tx_file_format format) {
    switch (format) {
        case TX_FILE_MPEG: return read_file<TagLib::MPEG::File>(stream);
        case TX_FILE_MP4: return read_file<TagLib::MP4::File>(stream);
        case TX_FILE_VORBIS: return read_file<TagLib::Vorbis::File>(stream);
        case TX_FILE_OPUS: return read_file<TagLib::Ogg::Opus::File>(stream);
        case TX_FILE_SPEEX: return read_file<TagLib::Ogg::Speex::File>(stream);
        case TX_FILE_OGG_FLAC: return read_file<TagLib::Ogg::FLAC::File>(stream);
        case TX_FILE_FLAC: return read_file<TagLib::FLAC::File>(stream);
        case TX_FILE_WAV: return read_file<TagLib::RIFF::WAV::File>(stream);
        case TX_FILE_AIFF: return read_file<TagLib::RIFF::AIFF::File>(stream);
        case TX_FILE_ASF: return read_file<TagLib::ASF::File>(stream);
        case TX_FILE_MATROSKA: return read_file<TagLib::Matroska::File>(stream);
        case TX_FILE_WAVPACK: return read_file<TagLib::WavPack::File>(stream);
        case TX_FILE_APE: return read_file<TagLib::APE::File>(stream);
        case TX_FILE_MPC: return read_file<TagLib::MPC::File>(stream);
        case TX_FILE_TTA: return read_file<TagLib::TrueAudio::File>(stream);
        case TX_FILE_DSF: return read_file<TagLib::DSF::File>(stream);
        case TX_FILE_DFF: return read_file<TagLib::DSDIFF::File>(stream);
        case TX_FILE_MOD: return read_file<TagLib::Mod::File>(stream);
        case TX_FILE_S3M: return read_file<TagLib::S3M::File>(stream);
        case TX_FILE_XM: return read_file<TagLib::XM::File>(stream);
        case TX_FILE_IT: return read_file<TagLib::IT::File>(stream);
    }
    return nullptr;
}

} // namespace

extern "C" {

tx_file* tx_open(const char* path) try {
    if (!path) return nullptr;
    // TagLibs Latin1-Default führt bei Umlauten in anderen Programmen zu Mojibake.
    configure_frame_factory();
    auto f = std::make_unique<tx_file>();
    // Auch Dateien ohne Schreibrechte sollen anzeigbar sein.
#ifdef _WIN32
    std::wstring wide;
    if (!utf8_to_wide_path(path, wide) || !is_win32_local_regular_file(wide)) return nullptr;
    f->ref = TagLib::FileRef(TagLib::FileName(wide.c_str()), true, TagLib::AudioProperties::Average);
#else
    f->ref = TagLib::FileRef(path, true, TagLib::AudioProperties::Average);
#endif
    if (f->ref.isNull() || !f->ref.file() || !f->ref.file()->isValid()) return nullptr;
    f->readOnly = f->ref.file()->readOnly();
    return f.release();
} catch (...) {
    return nullptr;
}

tx_file* tx_open_readonly(const char* path, tx_file_format format) try {
    if (!path) return nullptr;
#ifdef _WIN32
    std::wstring wide;
    if (!utf8_to_wide_path(path, wide) || !is_win32_local_regular_file(wide)) return nullptr;
    configure_frame_factory();
    auto f = std::make_unique<tx_file>();
    f->stream = std::make_unique<TagLib::FileStream>(TagLib::FileName(wide.c_str()), true);
    if (!f->stream->isOpen()) return nullptr;
#else
    ReadDescriptor descriptor{open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)};
    struct stat status {};
    if (descriptor.value < 0 || fstat(descriptor.value, &status) != 0 || !S_ISREG(status.st_mode))
        return nullptr;
#ifdef __APPLE__
    if ((status.st_flags & SF_DATALESS) != 0) return nullptr;
#endif
    configure_frame_factory();
    auto f = std::make_unique<tx_file>();
    f->stream = std::make_unique<TagLib::FileStream>(descriptor.value, true);
    if (!f->stream->isOpen()) return nullptr;
    // FileStream übernimmt den Deskriptor erst nach erfolgreichem fdopen.
    descriptor.value = -1;
#endif
    auto file = typed_file(f->stream.get(), format);
    if (!file || !file->isValid()) return nullptr;
    const TagLib::FileRef ref(file.get());
    file.release();
    if (ref.isNull()) return nullptr;
    f->ref = ref;
    f->readOnly = true;
    return f.release();
} catch (...) {
    return nullptr;
}

void tx_close(tx_file* f) {
    delete f;
}

int tx_is_readonly(tx_file* f) {
    return (f && f->readOnly) ? 1 : 0;
}

int tx_save(tx_file* f) try {
    if (!f || f->ref.isNull() || f->readOnly) return 0;
    return f->ref.save() ? 1 : 0;
} catch (...) {
    return 0;
}

tx_prop* tx_get_properties(tx_file* f, int32_t* out_count) try {
    if (out_count) *out_count = -1;
    if (!f || f->ref.isNull() || !out_count) return nullptr;

    const TagLib::PropertyMap props = f->ref.properties();
    const auto count = property_count(props);
    auto out = allocate_result<tx_prop, tx_free_properties>(count);
    size_t index = 0;
    for (const auto& [key, values] : props) {
        for (const auto& value : values) {
            out[index].key = dup_string(key);
            out[index].value = dup_string(value);
            ++index;
        }
    }
    *out_count = count;
    return out.release();
} catch (...) {
    return nullptr;
}

tx_prop* tx_inspect_properties(tx_file* f, int32_t max_rows, int32_t max_text, int32_t max_total,
                               int32_t* out_count, int32_t* out_truncated) try {
    if (out_count) *out_count = -1;
    if (out_truncated) *out_truncated = 0;
    if (!f || f->ref.isNull() || !out_count || !out_truncated
        || max_rows < 0 || max_text < 0 || max_total < 0) return nullptr;

    const auto properties = f->ref.properties();
    std::vector<std::pair<std::string, std::string>> fields;
    auto remaining = static_cast<size_t>(max_total);
    bool truncated = false;
    bool full = false;
    for (const auto& [key, values] : properties) {
        const auto name = utf8_prefix(key, max_text, truncated);
        for (const auto& value : values) {
            if (fields.size() >= static_cast<size_t>(max_rows)) { full = true; break; }
            auto text = utf8_prefix(value, max_text, truncated);
            const auto used = name.size() + text.size() + 2;
            if (used > remaining) { full = true; break; }
            remaining -= used;
            fields.emplace_back(name, std::move(text));
        }
        if (full) break;
    }
    const auto count = result_count(fields.size());
    auto out = allocate_result<tx_prop, tx_free_properties>(count);
    for (int32_t index = 0; index < count; ++index) {
        out[index].key = dup_bytes(fields[index].first);
        out[index].value = dup_bytes(fields[index].second);
    }
    *out_count = count;
    *out_truncated = truncated || full;
    return out.release();
} catch (...) {
    return nullptr;
}

void tx_free_properties(tx_prop* props, int32_t count) {
    if (!props) return;
    for (int32_t i = 0; i < count; ++i) {
        std::free(props[i].key);
        std::free(props[i].value);
    }
    std::free(props);
}

int32_t tx_set_properties(tx_file* f, const tx_prop* props, int32_t count) try {
    if (count < 0 || (count > 0 && !props) || !f || f->ref.isNull() || f->readOnly) return -1;

    // Gleiche Schlüssel zu mehrwertigen Einträgen zusammenfassen.
    TagLib::PropertyMap map;
    for (int32_t i = 0; i < count; ++i) {
        const TagLib::String key(props[i].key ? props[i].key : "", TagLib::String::UTF8);
        const TagLib::String value(props[i].value ? props[i].value : "", TagLib::String::UTF8);
        map[key].append(value);
    }
    return set_properties_preserving_lyrics(f, map);
} catch (...) {
    return -1;
}

tx_picture* tx_get_pictures(tx_file* f, int32_t* out_count) {
    return tx_inspect_pictures(f, 0, std::numeric_limits<int32_t>::max(),
                                std::numeric_limits<int32_t>::max(), out_count);
}

tx_picture* tx_inspect_pictures(tx_file* f, int32_t first, int32_t limit,
                                int32_t max_bytes, int32_t* out_count) try {
    if (out_count) *out_count = -1;
    if (!f || f->ref.isNull() || !out_count || first < 0 || limit < 0 || max_bytes < 0)
        return nullptr;

    const auto pics = f->ref.complexProperties("PICTURE");
    const auto skip = std::min<size_t>(pics.size(), first);
    const auto count = result_count(std::min<size_t>(pics.size() - skip, limit));
    auto out = allocate_result<tx_picture, tx_free_pictures>(count);
    auto iterator = pics.begin();
    std::advance(iterator, skip);
    for (int32_t index = 0; index < count; ++index, ++iterator) {
        const auto& pic = *iterator;
        const TagLib::ByteVector data = pic.value("data").toByteVector();
        auto& item = out[index];
        item.size = result_count(data.size());
        if (max_bytes > 0 && item.size <= max_bytes) {
            item.data = static_cast<uint8_t*>(std::malloc(data.size() > 0 ? data.size() : 1));
            if (!item.data) throw std::bad_alloc();
            if (item.size > 0) std::memcpy(item.data, data.data(), data.size());
        }
        item.mime = dup_string(pic.value("mimeType").toString());
        item.picture_type = dup_string(pic.value("pictureType").toString());
        item.description = dup_string(pic.value("description").toString());
    }
    *out_count = count;
    return out.release();
} catch (...) {
    return nullptr;
}

void tx_free_pictures(tx_picture* pics, int32_t count) {
    if (!pics) return;
    for (int32_t i = 0; i < count; ++i) {
        std::free(pics[i].data);
        std::free(pics[i].mime);
        std::free(pics[i].picture_type);
        std::free(pics[i].description);
    }
    std::free(pics);
}

int tx_set_pictures(tx_file* f, const tx_picture* pics, int32_t count) try {
    if (count < 0 || (count > 0 && !pics) || !f || f->ref.isNull() || f->readOnly) return 0;

    TagLib::List<TagLib::VariantMap> list;
    for (int32_t i = 0; i < count; ++i) {
        const auto& picture = pics[i];
        if (picture.size < 0 || (picture.size > 0 && !picture.data)) return 0;

        TagLib::VariantMap map;
        const auto data = picture.size == 0 ? TagLib::ByteVector() : TagLib::ByteVector(
            reinterpret_cast<const char*>(picture.data), static_cast<unsigned int>(picture.size));
        map.insert("data", data);
        if (picture.mime && picture.mime[0])
            map.insert("mimeType", TagLib::String(picture.mime, TagLib::String::UTF8));
        if (picture.picture_type && picture.picture_type[0])
            map.insert("pictureType", TagLib::String(picture.picture_type, TagLib::String::UTF8));
        if (picture.description && picture.description[0])
            map.insert("description", TagLib::String(picture.description, TagLib::String::UTF8));
        list.append(map);
    }
    return f->ref.setComplexProperties("PICTURE", list) ? 1 : 0;
} catch (...) {
    return 0;
}

int tx_get_audio_properties(tx_file* f, tx_audio_properties* out) try {
    if (!out) return 0;
    *out = {};
    if (!f || f->ref.isNull()) return 0;
    const TagLib::AudioProperties* ap = f->ref.audioProperties();
    if (!ap) return 0;
    *out = {ap->lengthInMilliseconds(), ap->bitrate(), ap->sampleRate(), ap->channels()};
    return 1;
} catch (...) {
    return 0;
}

const char* tx_taglib_version(void) {
    return TX_STRINGIFY(TAGLIB_MAJOR_VERSION) "."
           TX_STRINGIFY(TAGLIB_MINOR_VERSION) "."
           TX_STRINGIFY(TAGLIB_PATCH_VERSION);
}

} // extern "C"
