#!/usr/bin/env python3
"""Linux-AppDir vervollständigen, prüfen und erst danach neu als AppImage packen."""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
from urllib.request import urlopen
from validation_source_archives import create_archive

root = Path(__file__).resolve().parent.parent
version = (root / 'VERSION').read_text().strip()
bundles = root / 'Linux/target/release/bundle/appimage'
appdir = bundles / 'TagExplosion.AppDir'
if appdir.exists():
    shutil.rmtree(appdir)
(appdir / 'usr/bin').mkdir(parents=True)
shutil.copy2(root / 'Linux/target/release/tag-explosion-linux', appdir / 'usr/bin/tag-explosion-linux')
shutil.copy2(root / '.build/release/tagx-engine', appdir / 'usr/bin/tagx-engine')
shutil.copy2(root / '.build/release/tagx', appdir / 'usr/bin/tagx')
(appdir / 'usr/bin/tagx').chmod(0o755)
(appdir / 'tag-explosion.desktop').write_text('[Desktop Entry]\nType=Application\nName=Tag Explosion\nExec=tag-explosion-linux %F\nIcon=tag-explosion\nCategories=Utility;\nTerminal=false\n')
shutil.copy2(root / 'Linux/icons/icon.png', appdir / 'tag-explosion.png')
resources = appdir / 'usr/share/tag-explosion'
resources.mkdir(parents=True, exist_ok=True)
output = root / 'dist/linux'
output.mkdir(parents=True, exist_ok=True)

# Die Laufzeitinventare und passenden Quellen bleiben dieselben verbindlichen
# Prüfer wie im Mac-Release; Linux bekommt lediglich die passende Temurin-JRE.
policy = hashlib.sha256((root / 'licenses/validation/components.lock.json').read_bytes()).hexdigest()[:16]
kosit = root / '.validation-build' / ('linux-xrechnung-' + policy)
kosit_sources = Path(str(kosit) + '-sources')
if not kosit.exists():
    subprocess.run(['python3', str(root / 'scripts/prepare-xrechnung-validator.py'), '--os', 'linux', '--arch', 'x86_64', '--output', str(kosit), '--sources-output', str(kosit_sources)], check=True)
subprocess.run(['python3', str(root / 'scripts/validation_compliance.py'), str(kosit), '--sources', str(kosit_sources)], check=True)
pdf_policy = hashlib.sha256((root / 'licenses/pdf-validation/components.lock.json').read_bytes()).hexdigest()[:16]
pdf = root / '.validation-build' / ('pdf-' + pdf_policy)
pdf_sources = Path(str(pdf) + '-sources')
if not pdf.exists():
    subprocess.run(['python3', str(root / 'scripts/prepare-pdf-validator.py'), '--output', str(pdf), '--sources-output', str(pdf_sources)], check=True)
subprocess.run(['python3', str(root / 'scripts/pdf_validation_compliance.py'), str(pdf), '--sources', str(pdf_sources)], check=True)
for origin, name in [(kosit, 'XRechnungValidator'), (pdf, 'PDFValidator')]:
    destination = resources / name
    if destination.exists():
        shutil.rmtree(destination)
    shutil.copytree(origin, destination, symlinks=True)
for sources, suffix in [(kosit_sources, 'validation-sources'), (pdf_sources, 'pdf-validation-sources')]:
    archive = output / f'TagExplosion-{version}-linux-{suffix}.zip'
    create_archive(sources, archive)

# GTK/WebKit und die Grafikbibliotheken bleiben beim Desktop. Ein altes GTK
# neben einem neuen System-WebKit mischt ABIs. Nur die Engine bekommt einen
# eigenen Suchpfad für ihre fest zusammengestellten Bibliotheken.
library_root = appdir / 'usr/lib'
if library_root.exists():
    shutil.rmtree(library_root)
library_directory = library_root / 'tagx'
library_directory.mkdir(parents=True, exist_ok=True)
system_libraries = re.compile(r'^(ld-linux|lib(?:c|m|pthread|dl|rt|resolv|util)\.so)')
engine = appdir / 'usr/bin/tagx-engine'
cli = appdir / 'usr/bin/tagx'
# Nur die zwei ausgelieferten Swift-Programme verkleinern. Die Buildprodukte
# bleiben für die Diagnose erhalten. RUNPATH erst danach mit patchelf setzen.
for executable in (engine, cli):
    subprocess.run(['strip', '--strip-unneeded', str(executable)], check=True)
queue = [engine, cli]
inspected = set()
origins = {}
while queue:
    binary = queue.pop()
    if binary in inspected:
        continue
    inspected.add(binary)
    result = subprocess.run(['ldd', str(binary)], capture_output=True, text=True,
                            env=dict(os.environ, LD_LIBRARY_PATH=str(library_directory)))
    if result.returncode or 'not found' in result.stdout:
        raise SystemExit('Bibliotheksprüfung fehlgeschlagen: ' + result.stdout + result.stderr)
    for name, source in re.findall(r'^\s*(\S+)\s+=>\s+(/\S+)', result.stdout, flags=re.M):
        if system_libraries.match(name):
            continue
        destination = library_directory / name
        if not destination.exists():
            origin = Path(source).resolve()
            shutil.copy2(origin, destination)
            origins[name] = str(origin)
        queue.append(destination)
if 'liblzma.so.5' not in origins:
    raise SystemExit('liblzma fehlt in den Engine-Bibliotheken')
(resources / 'library-origins.json').write_text(json.dumps(origins, indent=2) + '\n')
# RUNPATH wirkt nur beim Laden dieser ELF-Dateien. Ein globaler
# LD_LIBRARY_PATH würde auch Systemwerkzeuge wie MediaInfo beeinflussen.
for executable in (engine, cli):
    subprocess.run(['patchelf', '--set-rpath', '$ORIGIN/../lib/tagx', str(executable)], check=True)
for library in library_directory.iterdir():
    subprocess.run(['patchelf', '--set-rpath', '$ORIGIN', str(library)], check=True)
resolved_library_directory = library_directory.resolve()
for executable in (engine, cli):
    # Strukturelle ELF-Prüfung: kein absolutes DT_NEEDED und exakter DT_RUNPATH.
    dynamic = subprocess.run(['readelf', '-d', str(executable)], check=True, capture_output=True, text=True).stdout
    needed = re.findall(r'\(NEEDED\)\s+Shared library:\s+\[([^\]]+)\]', dynamic)
    if any('/' in item for item in needed):
        raise SystemExit(f'{executable.name} enthält absoluten DT_NEEDED-Pfad: {needed}')
    runpaths = re.findall(r'\((?:RUNPATH|RPATH)\)\s+Library (?:runpath|rpath):\s+\[([^\]]+)\]', dynamic)
    if runpaths != ['$ORIGIN/../lib/tagx']:
        raise SystemExit(f'{executable.name} hat unerwarteten RUNPATH: {runpaths}')
    result = subprocess.run(['ldd', str(executable)], capture_output=True, text=True,
                            env={key: value for key, value in os.environ.items() if key != 'LD_LIBRARY_PATH'})
    if result.returncode or 'not found' in result.stdout:
        raise SystemExit(f'{executable.name}-RUNPATH unvollständig: ' + result.stdout + result.stderr)
    for name, source in re.findall(r'^\s*(\S+)\s+=>\s+(/\S+)', result.stdout, flags=re.M):
        if system_libraries.match(name):
            continue
        if Path(source).resolve().parent != resolved_library_directory:
            raise SystemExit(f'{executable.name} lädt {name} außerhalb von usr/lib/tagx: {source}')
for library in library_directory.iterdir():
    dynamic = subprocess.run(['readelf', '-d', str(library)], check=True, capture_output=True, text=True).stdout
    needed = re.findall(r'\(NEEDED\)\s+Shared library:\s+\[([^\]]+)\]', dynamic)
    if any('/' in item for item in needed):
        raise SystemExit(f'{library.name} enthält absoluten DT_NEEDED-Pfad: {needed}')
    runpaths = re.findall(r'\((?:RUNPATH|RPATH)\)\s+Library (?:runpath|rpath):\s+\[([^\]]+)\]', dynamic)
    if runpaths != ['$ORIGIN']:
        raise SystemExit(f'{library.name} hat unerwarteten RUNPATH: {runpaths}')
launcher = appdir / 'AppRun'
if launcher.exists() or launcher.is_symlink():
    launcher.unlink()
launcher.write_text(
    "#!/bin/sh\n"
    "set -eu\n"
    "here=\"$(CDPATH= cd -- \"$(dirname -- \"$0\")\" && pwd)\"\n"
    "case \"${ARGV0:-}\" in\n"
    "    tagx|*/tagx)\n"
    "        exec \"$here/usr/bin/tagx\" \"$@\"\n"
    "        ;;\n"
    "esac\n"
    "if [ \"${1:-}\" = \"--tagx\" ]; then\n"
    "    shift\n"
    "    exec \"$here/usr/bin/tagx\" \"$@\"\n"
    "fi\n"
    "export GDK_BACKEND=\"${GDK_BACKEND:-wayland,x11}\"\n"
    "exec \"$here/usr/bin/tag-explosion-linux\" \"$@\"\n"
)
launcher.chmod(0o755)
subprocess.run(['python3', str(root / 'scripts/linux-notices.py'), str(appdir)], check=True)

shutil.copy2(root / 'Linux/frontend/fonts/OFL.txt', resources / 'legal/Inter-OFL.txt')
for name in ['LICENSE', 'THIRD-PARTY-NOTICES.md', 'VERSION']:
    shutil.copy2(root / name, resources / name)
shutil.copy2(root / 'docs/linux.md', resources / 'Linux.md')
cli_guide = root / 'docs/cli-agents.md'
if cli_guide.is_file():
    shutil.copy2(cli_guide, resources / 'CLI-Agents.md')
manifest = {'identifier': 'io.github.danielmuellerir.tagexplosion', 'version': version, 'os': 'linux', 'architecture': 'x86_64', 'glibcBaseline': '2.39',
            'validationPolicySHA256': hashlib.sha256((root / 'licenses/validation/components.lock.json').read_bytes()).hexdigest(),
            'pdfValidationPolicySHA256': hashlib.sha256((root / 'licenses/pdf-validation/components.lock.json').read_bytes()).hexdigest()}
(resources / 'package.json').write_text(json.dumps(manifest, indent=2) + '\n')

# Gepinntes offizielles AppImage-Werkzeug; auch dessen eingebettete Runtime
# wird wiederverwendet. Es gibt keinen unversionierten Runtime-Nachdownload.
cache = root / '.build/appimage-tool'
cache.mkdir(parents=True, exist_ok=True)
tool = cache / 'appimagetool-1.9.1-x86_64.AppImage'
expected = 'ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0'
if not tool.exists():
    with urlopen('https://github.com/AppImage/appimagetool/releases/download/1.9.1/appimagetool-x86_64.AppImage', timeout=60) as response:
        tool.write_bytes(response.read())
if hashlib.sha256(tool.read_bytes()).hexdigest() != expected:
    raise SystemExit('AppImage-Bauwerkzeug hat eine unerwartete Prüfsumme')
tool.chmod(0o755)
offset = int(subprocess.check_output([str(tool), '--appimage-offset'], text=True).strip())
runtime = cache / 'runtime-x86_64'
runtime.write_bytes(tool.read_bytes()[:offset])
archive = output / f'TagExplosion-{version}-x86_64.AppImage'
subprocess.run([str(tool), '--appimage-extract-and-run', '--runtime-file', str(runtime), '--mksquashfs-opt', '-processors', '--mksquashfs-opt', '3', str(appdir), str(archive)], check=True,
               env=dict(os.environ, ARCH='x86_64', NO_STRIP='1'))
archive.chmod(0o755)

# Headless-Funktionsprüfung des fertigen AppImage vor der Signatur:
# prüft --tagx, Symlink-Dispatch (ARGV0=tagx) und gebündelte Validatoren ohne Display/FUSE.
clean_env = {k: v for k, v in os.environ.items()
             if k not in ('DISPLAY', 'WAYLAND_DISPLAY', 'LD_LIBRARY_PATH') and not k.startswith('TAGX_')}
version_out = subprocess.run(
    [str(archive), '--appimage-extract-and-run', '--tagx', '--version'],
    check=True, capture_output=True, text=True, env=clean_env,
).stdout.strip()
if version_out != version:
    raise SystemExit(f'AppImage-CLI meldet Version {version_out!r} statt {version!r}')
caps = json.loads(subprocess.run(
    [str(archive), '--appimage-extract-and-run', '--tagx', 'capabilities', '--json'],
    check=True, capture_output=True, text=True, env=clean_env,
).stdout)
if (caps.get('version') != version
        or not caps.get('installation', {}).get('hasBundledResources')
        or not caps.get('validators', {}).get('kositAvailable')
        or not caps.get('validators', {}).get('pdfAvailable')):
    raise SystemExit('AppImage-CLI erkennt gebündelte Ressourcen oder Validatoren nicht')
with tempfile.TemporaryDirectory(prefix='tagx-appimage-dispatch-') as temporary:
    symlink = Path(temporary) / 'tagx'
    symlink.symlink_to(archive)
    via_link = subprocess.run(
        [str(symlink), '--version'],
        check=True, capture_output=True, text=True,
        env=dict(clean_env, APPIMAGE_EXTRACT_AND_RUN='1'),
    ).stdout.strip()
    if via_link != version:
        raise SystemExit(f'AppImage-Symlink-Dispatch meldet Version {via_link!r} statt {version!r}')

manifest['appimageSHA256'] = hashlib.sha256(archive.read_bytes()).hexdigest()
(output / 'package-manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
shutil.copy2(root / 'Linux/install.py', output / 'install.py')
shutil.copy2(root / 'Linux/updates.pub', output / 'updates.pub')
print('PACKAGE OK:', archive)

shutil.copy2(root / 'Linux/icons/icon.png', output / 'icon.png')
