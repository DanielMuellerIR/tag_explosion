// CTagShim — schlanke C-Schnittstelle über die TagLib-C++-API (MIT-lizenziert).
// Konventionen:
//  - Strings sind UTF-8. Ausgabestrings gehören dem Aufrufer (Freigabe wie
//    bei der jeweiligen Funktion angegeben).
//  - Rückgabewert int: 1 = Erfolg, 0 = Fehler (sofern nicht anders vermerkt).
//  - Arraylängen sind nicht negativ. Bei einer Länge von 0 darf der Zeiger
//    NULL sein. Lesefunktionen geben bei Fehlern keine Teilresultate zurück.
//  - Mehrwertige Tag-Felder werden als wiederholte Key/Value-Paare abgebildet.
#ifndef CTAGSHIM_H
#define CTAGSHIM_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Opakes Handle auf eine geöffnete Mediendatei.
typedef struct tx_file tx_file;

// Öffnet eine Datei (Pfad UTF-8). NULL, wenn sie nicht geöffnet werden kann.
tx_file* tx_open(const char* path);

// Öffnet die bereits erkannte Datei mit dem passenden Leser und einem Nur-Lese-Deskriptor.
typedef enum tx_file_format {
    TX_FILE_MPEG,
    TX_FILE_MP4,
    TX_FILE_VORBIS,
    TX_FILE_OPUS,
    TX_FILE_SPEEX,
    TX_FILE_OGG_FLAC,
    TX_FILE_FLAC,
    TX_FILE_WAV,
    TX_FILE_AIFF,
    TX_FILE_ASF,
    TX_FILE_MATROSKA,
    TX_FILE_WAVPACK,
    TX_FILE_APE,
    TX_FILE_MPC,
    TX_FILE_TTA,
    TX_FILE_DSF,
    TX_FILE_DFF,
    TX_FILE_MOD,
    TX_FILE_S3M,
    TX_FILE_XM,
    TX_FILE_IT
} tx_file_format;

tx_file* tx_open_readonly(const char* path, tx_file_format format);

// Schließt das Handle und gibt alle internen Ressourcen frei.
void tx_close(tx_file* f);

// 1, wenn das Handle nur Lesezugriffe zulässt.
int tx_is_readonly(tx_file* f);

// Schreibt alle über tx_set_* gemachten Änderungen in die Datei. 1 = Erfolg.
int tx_save(tx_file* f);

// ---- Tag-Properties (Textfelder) ------------------------------------------

typedef struct {
    char* key;    // normalisierter Schlüssel, z.B. "ARTIST", "ALBUM", "TRACKNUMBER"
    char* value;  // ein Wert; mehrwertige Felder erscheinen als mehrere Einträge
} tx_prop;

// Liefert alle Properties (sortiert nach Schlüssel). out_count = Anzahl.
// Rückgabe NULL bei 0 Einträgen oder Fehler (out_count unterscheidet: 0 bzw. -1).
tx_prop* tx_get_properties(tx_file* f, int32_t* out_count);
// Begrenzter Export für den Inspektor. max_text gilt pro Schlüssel und Wert in UTF-8.
// max_total enthält auch die Nullterminatoren. Eine Kürzung setzt out_truncated auf 1.
tx_prop* tx_inspect_properties(tx_file* f, int32_t max_rows, int32_t max_text, int32_t max_total,
                               int32_t* out_count, int32_t* out_truncated);
void tx_free_properties(tx_prop* props, int32_t count);

// Ersetzt die komplette Property-Map durch die übergebenen Paare.
// Rückgabe: Anzahl der vom Format abgelehnten Property-Werte (0 = alles
// übernommen), -1 bei Fehler. Bei kollidierenden USLT-Schlüsseln wird 1
// zurückgegeben, bevor Änderungen stattfinden. Erst tx_save() macht Änderungen
// persistent.
int32_t tx_set_properties(tx_file* f, const tx_prop* props, int32_t count);

// ---- Bilder (Cover etc.) ---------------------------------------------------

typedef struct {
    uint8_t* data;
    int32_t size;
    char* mime;          // MIME-Type, kann leer sein
    char* picture_type;  // z.B. "Front Cover"; leer = unbekannt
    char* description;   // Freitext, kann leer sein
} tx_picture;

// Liefert alle Bilder. NULL bei 0 Einträgen oder Fehler (out_count 0 bzw. -1).
tx_picture* tx_get_pictures(tx_file* f, int32_t* out_count);
// Liest einen Ausschnitt. Bei max_bytes == 0 oder einem zu großen Bild
// enthält der Eintrag nur Metadaten und die Bytegröße, ohne Datenkopie.
tx_picture* tx_inspect_pictures(tx_file* f, int32_t first, int32_t limit,
                                int32_t max_bytes, int32_t* out_count);
void tx_free_pictures(tx_picture* pics, int32_t count);

// Ersetzt alle eingebetteten Bilder. size darf nicht negativ sein. Bei
// positiver Größe muss data auf die angegebenen Bytes zeigen.
// Erst tx_save() macht die Änderung persistent.
int tx_set_pictures(tx_file* f, const tx_picture* pics, int32_t count);

// ---- Audio-Eigenschaften (read-only) ---------------------------------------

typedef struct {
    int32_t length_ms;
    int32_t bitrate_kbps;
    int32_t sample_rate_hz;
    int32_t channels;
} tx_audio_properties;

// 1 = Werte gefüllt, 0 = keine Audio-Eigenschaften verfügbar oder Fehler.
// Bei 0 werden alle Ausgabefelder auf 0 gesetzt, falls out angegeben ist.
int tx_get_audio_properties(tx_file* f, tx_audio_properties* out);

// ---- Kapitel (Hörbücher, Podcasts) -----------------------------------------
//
// Getragen werden Kapitel von drei Containern:
//  - MP3: ID3v2 CHAP-Frames (Start/Ende in ms, Titel als eingebettetes TIT2)
//    plus ein CTOC-Frame als Top-Level-Inhaltsverzeichnis;
//  - MP4/M4A/M4B: Nero-Kapitel (`chpl`-Atom) und QuickTime-Kapitelspur;
//    gelesen wird die QuickTime-Spur, hilfsweise `chpl`, geschrieben werden
//    beide. MP4 kennt nur Startzeiten; end_ms ist beim Lesen deshalb -1.
//  - Matroska/WebM: `Chapters`-Element; gelesen wird die Standard-Edition
//    (sonst die erste), geschrieben genau eine Standard-Edition.
// Alle anderen Formate melden 0 bei tx_chapters_supported().

typedef struct {
    char* title;        // UTF-8; Eigentum des Aufrufers nach tx_get_chapters
    int64_t start_ms;   // Beginn in Millisekunden
    int64_t end_ms;     // Ende in Millisekunden; -1 = vom Format nicht geliefert
} tx_chapter;

// 1, wenn das Format der Datei Kapitel lesen UND schreiben kann, sonst 0.
int tx_chapters_supported(tx_file* f);
// Ob Kapitel ein eigenständiges Ende speichern (MP3, Matroska).
int tx_chapter_end_times_supported(tx_file* f);

// Liefert die Kapitel in Abspielreihenfolge. out_count = Anzahl; NULL bei 0
// Einträgen oder Fehler (out_count unterscheidet: 0 bzw. -1). Das Array und
// alle Titel gehören danach dem Aufrufer: mit tx_free_chapters freigeben.
tx_chapter* tx_get_chapters(tx_file* f, int32_t* out_count);
void tx_free_chapters(tx_chapter* chapters, int32_t count);

// Ersetzt alle Kapitel der Datei durch die übergebenen (count 0 = alle
// entfernen). Der Shim kopiert die Daten; die Puffer des Aufrufers dürfen
// nach der Rückkehr freigegeben werden. 1 = Erfolg, 0 = Fehler oder Format
// ohne Kapitel. Erst tx_save() macht die Änderung persistent.
int tx_set_chapters(tx_file* f, const tx_chapter* chapters, int32_t count);

// ---- Lyrics und feste Felder außerhalb der PropertyMap ---------------------
//
// Unsynchronisierte Lyrics laufen als Property "LYRICS" über tx_get_/
// tx_set_properties. Was die PropertyMap nicht abbildet, kommt hier:
//  - die Sprache des ID3v2-USLT-Frames (ISO 639-2, drei Buchstaben),
//  - synchronisierte Lyrics (ID3v2 SYLT: Zeitstempel in ms + Text),
//  - Podcast-Felder ohne PropertyMap-Schlüssel: ID3v2-Textframes wie TKWD/
//    TVSN/TVEP, das PCST-Flag, MP4-Atome wie keyw/ldes und das pcst-Flag.
// ID3v2-Träger sind MP3/MP2, WAV, AIFF und DSF; MP4-Atome gelten für alle
// MP4-Container (m4a, m4b, mp4, m4v, 3gp …).

typedef struct {
    char* text;         // UTF-8; Eigentum des Aufrufers nach tx_get_synced_lyrics
    int64_t time_ms;    // Zeitpunkt in Millisekunden ab Dateianfang
} tx_synced_line;

// 1, wenn die Datei einen ID3v2-Tag tragen kann (und damit SYLT/USLT-Sprache).
int tx_id3v2_supported(tx_file* f);

// Sprache des ersten USLT-Frames (drei Buchstaben, z.B. "deu"; "XXX" =
// unbekannt). NULL bei fehlendem USLT, Format ohne ID3v2 oder Fehler.
// Aufrufer gibt mit free() frei.
char* tx_get_lyrics_language(tx_file* f);

// Setzt die Sprache aller USLT-Frames. Ohne USLT-Frame passiert nichts (1).
// 0 = Format ohne ID3v2, Sprache hat nicht genau drei Bytes oder Fehler.
// Erst tx_save() macht die Änderung persistent.
int tx_set_lyrics_language(tx_file* f, const char* language);

// Zeilen des ersten SYLT-Frames mit Millisekunden-Zeitstempeln, nach Zeit
// sortiert. out_count = Anzahl; NULL bei 0 Einträgen oder Fehler (out_count
// unterscheidet: 0 bzw. -1). out_language (optional) erhält die Sprache des
// Frames (Aufrufer gibt mit free() frei) oder NULL. Ein leerer Frame kann eine
// Sprache haben. Bei Fehler bleibt out_language NULL. Array und Texte mit
// tx_free_synced_lyrics freigeben.
tx_synced_line* tx_get_synced_lyrics(tx_file* f, int32_t* out_count, char** out_language);
void tx_free_synced_lyrics(tx_synced_line* lines, int32_t count);

// Ersetzt alle SYLT-Frames durch genau einen mit den übergebenen Zeilen
// (count 0 = alle entfernen, außer preserve_empty ist gesetzt: leerer Frame).
// time_ms muss als vorzeichenlose 32-Bit-Zahl darstellbar sein. language
// enthält drei Bytes, bei NULL oder anderer Länge wird "XXX" gespeichert.
// Der Shim kopiert die Daten. 1 = Erfolg, 0 = Fehler oder Format ohne ID3v2.
int tx_set_synced_lyrics(tx_file* f, const tx_synced_line* lines, int32_t count,
                         const char* language, int preserve_empty);

// Feld außerhalb der PropertyMap: id3_frame ist eine ID3v2-Frame-ID (vier
// Bytes, z.B. "TKWD"; "PCST" = Podcast-Flag), mp4_atom ein MP4-Atomname
// (z.B. "keyw"; "pcst" = Podcast-Flag). Leer/NULL = für dieses Format kein
// Speicherort. Flags liefern "1", wenn gesetzt.
// 1, wenn das Format der Datei einen der beiden Speicherorte hat.
int tx_native_field_supported(tx_file* f, const char* id3_frame, const char* mp4_atom);
// Wert (UTF-8, Aufrufer gibt mit free() frei) oder NULL bei Fehlen oder Fehler.
char* tx_get_native_field(tx_file* f, const char* id3_frame, const char* mp4_atom);
char* tx_inspect_native_field(tx_file* f, const char* id3_frame, const char* mp4_atom,
                              int32_t max_text, int32_t* out_truncated);
// Setzt den Wert; leer/NULL entfernt das Feld. 1 = Erfolg, 0 = Format ohne
// Speicherort oder Fehler. Erst tx_save() macht die Änderung persistent.
int tx_set_native_field(tx_file* f, const char* id3_frame, const char* mp4_atom,
                        const char* value);

// ---- Tag-Schichten (ID3v1, ID3v2, APEv2, RIFF INFO, Vorbis) --------------------
//
// Manche Container tragen mehrere Tag-Schichten nebeneinander, z. B. MP3 mit
// ID3v1 am Dateiende und ID3v2 am Anfang, dazu manchmal noch APEv2. Die
// Property-Schnittstelle oben vereinheitlicht das; hier werden die Schichten
// einzeln gemeldet und entfernt. Unterstützt: MP3/MP2 (ID3v1, ID3v2, APE),
// WAV (ID3v2, RIFF INFO), AIFF und DSF (nur ID3v2), FLAC (Vorbis, ID3v1,
// ID3v2), APE/MPC/WavPack (APEv2, ID3v1), TrueAudio (ID3v1, ID3v2).
// Alle anderen Formate liefern 0 Schichten.

// Bitmaske der Schichtarten; auch als Argument von tx_layers_strip.
typedef enum {
    TX_LAYER_ID3V1  = 1,
    TX_LAYER_ID3V2  = 2,
    TX_LAYER_APE    = 4,
    TX_LAYER_INFO   = 8,   // RIFF INFO (WAV)
    TX_LAYER_VORBIS = 16   // Vorbis Comment (FLAC)
} tx_layer_kind;

typedef struct {
    int32_t kind;        // tx_layer_kind
    int32_t version;     // ID3v2: 2/3/4, ID3v1: 1, APE: 1/2; 0 = keine Versionsangabe
    int32_t present;     // 1 = Schicht ist in der Datei vorhanden
    int32_t strippable;  // 1 = tx_layers_strip kann diese Schicht entfernen
    char* keys;          // Property-Schlüssel der Schicht, durch '\n' getrennt;
                         // leer, wenn die Schicht fehlt oder keine Felder hat
} tx_layer;

// Liefert alle Schichten, die das Format kennt (auch fehlende, mit present=0).
// out_count = Anzahl; NULL bei 0 Einträgen oder Fehler (out_count 0 bzw. -1).
// Array und keys gehören danach dem Aufrufer: mit tx_free_layers freigeben.
tx_layer* tx_layers_get(tx_file* f, int32_t* out_count);
void tx_free_layers(tx_layer* layers, int32_t count);

// Entfernt die Schichten der Maske (OR aus tx_layer_kind) und schreibt die
// Datei SOFORT — ein tx_save() ist danach weder nötig noch erwünscht (es
// könnte eine entfernte Schicht aus einer anderen neu erzeugen). Das Handle
// danach nur noch schließen. 1 = Erfolg, 0 = Fehler, Format ohne Schichten
// oder Maske mit einer nicht entfernbaren Schicht.
// FLAC: TagLib behält den Vorbis-Block mit Vendor-String; die Felder sind weg.
int tx_layers_strip(tx_file* f, int32_t mask);

// Wie tx_save(), schreibt ID3v2 aber in der gewünschten Version (3 = ID3v2.3,
// 4 = ID3v2.4). Wirkt bei MP3/MP2, WAV, AIFF, DSF und DSDIFF; andere Formate
// speichern wie tx_save(). 1 = Erfolg.
int tx_save_id3v2(tx_file* f, int32_t id3v2_version);

// ---- Sonstiges --------------------------------------------------------------

// Version der beim Bau verwendeten TagLib-Header, z.B. "2.3.0". Statisch.
const char* tx_taglib_version(void);

#ifdef __cplusplus
}
#endif

#endif // CTAGSHIM_H
