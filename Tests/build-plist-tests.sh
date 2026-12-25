#!/usr/bin/env bash
# Regression fuer die Erzeugung der Bundle-Info.plist. Ein echter lokaler
# Build prueft die Grenze vollstaendig, ohne App-Start oder Installation.

set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
feed='https://example.invalid/appcast.xml?channel=test&arch=arm64'

# Die Plist entsteht unabhängig von der Optimierungsstufe. Debug verwendet
# die bereits von swift test gebauten Artefakte statt eines zweiten Release-Baus.
SPARKLE_FEED_URL="$feed" "$root/build.sh" --debug

plist="$root/build/macos/TagExplosion.app/Contents/Info.plist"
plutil -lint "$plist" >/dev/null
actual=$(plutil -extract SUFeedURL raw -o - "$plist")
[ "$actual" = "$feed" ] || {
    echo "FEHLER: SUFeedURL wurde nicht unveraendert in die Info.plist geschrieben." >&2
    exit 1
}


# Für dasselbe Archiv darf der Finder nur die ursprüngliche Typkennung
# sehen. Seine Vorschau bleibt beim Anbieter des Formats.
python3 - "$plist" <<'PY'
from pathlib import Path
import plistlib
import sys

info = Path(sys.argv[1])
app = plistlib.loads(info.read_bytes())
helper = info.parent / "Library/LoginItems/Tag Explosion Finder.app/Contents"
agent = plistlib.loads((helper / "Info.plist").read_bytes())
assert agent["CFBundleIdentifier"] == app["CFBundleIdentifier"] + ".finder"
assert agent["CFBundleVersion"] == app["CFBundleVersion"]
assert agent["LSUIElement"] and "CFBundleDocumentTypes" not in agent
assert (helper / "MacOS" / agent["CFBundleExecutable"]).is_file()
assert (helper / "Resources/en.lproj/Localizable.strings").is_file()
preview = plistlib.loads((info.parent / "PlugIns/TagExplosionPreview.appex/Contents/Info.plist").read_bytes())
types = preview["NSExtension"]["NSExtensionAttributes"]["QLSupportedContentTypes"]
sidecar = "de.danielmueller.wwwoerter"
imports = [t for t in app["UTImportedTypeDeclarations"]
           if "wwwoerter" in t["UTTypeTagSpecification"]["public.filename-extension"]]
assert [t["UTTypeIdentifier"] for t in imports] == [sidecar]
assert "public.archive" in imports[0]["UTTypeConformsTo"]
assert any(sidecar in item["LSItemContentTypes"] for item in app["CFBundleDocumentTypes"])
assert sidecar not in types
assert {"com.apple.m4a-audio", "com.apple.protected-mpeg-4-audio-b", "public.mp3"} <= set(types)
# Für diese Audioformate kann der Finder bei exakter Registrierung von
# seiner Musikvorschau zur Erweiterung wechseln. Die Öffnungsregeln bleiben gleich.
extra_audio = {"com.microsoft.windows-media-wma", "org.videolan.tta", "org.videolan.wv"}
assert extra_audio <= set(types), extra_audio - set(types)
assert not extra_audio.intersection(t["UTTypeIdentifier"] for key in
    ("UTImportedTypeDeclarations", "UTExportedTypeDeclarations") for t in app.get(key, []))
assert {"openFilesInTagExplosion", "previewMetadataInTagExplosion"} <= {s["NSMessage"] for s in app["NSServices"]}
PY
echo "Build-Plist-Test: OK"
