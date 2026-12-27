import { renderBatchEditor } from "./batch.js";
import {
  hasOpenModal,
  openBatchResultsDialog,
  openConflictModal,
  openFilenameDialog,
  openHistoryDialog,
  openLibraryCheckDialog,
  openLookupDialog,
  openRulesDialog,
  openSettingsDialog,
  openUpdateDialog,
} from "./dialogs.js";
import { pathBaseName, pathDirName, safeImageDataUrl } from "./dom.js";
import {
  renderAudioExtendedSections,
  renderDocumentEditor,
  renderEbookEditor,
  renderImageEditor,
  renderInvoiceView,
  renderPlaylistEditor,
  renderSidecarEditor,
} from "./editors.js";
import { getLocale, setLocale, t } from "./i18n.js";
import { createIcon } from "./icons.js";
import { createInspector } from "./inspector.js";

const tauri = window.__TAURI__;
const invoke = tauri?.core?.invoke;
const listen = tauri?.event?.listen;

// Exakte Reihenfolge der Primärfelder aus macOS App/Sources/TagExplosionApp/EditorView.swift
const PRIMARY_FIELDS = [
  { key: "TITLE", label: "Titel" },
  { key: "ARTIST", label: "Künstler" },
  { key: "ALBUM", label: "Album" },
  { key: "ALBUMARTIST", label: "Albumkünstler" },
  { key: "GENRE", label: "Genre" },
  { key: "DATE", label: "Jahr" },
  { key: "TRACKNUMBER", label: "Track" },
  { key: "DISCNUMBER", label: "CD" },
  { key: "COMPOSER", label: "Komponist" },
  { key: "COMMENT", label: "Kommentar" },
];

const SUGGESTED_EXTRA_KEYS = [
  "LYRICIST",
  "CONDUCTOR",
  "REMIXER",
  "BPM",
  "COPYRIGHT",
  "ENCODEDBY",
  "LANGUAGE",
  "ISRC",
  "LABEL",
  "COMPILATION",
  "SUBTITLE",
  "ORIGINALDATE",
  "MOOD",
  "MEDIA",
  "SORTALBUM",
  "SORTARTIST",
  "SORTTITLE",
];

// Exakte 7-Spalten-Definition aus macOS DropPlaceholder.swift
const EMPTY_COLUMNS = [
  {
    icon: "audio",
    title: "Audio",
    exts: "aac · aif · aifc · aiff · ape · asf · au · dff · dsf · flac · it · m4a · m4b · m4r · mka · mod · mp2 · mp3 · mpc · oga · ogg · opus · s3m · spx · tta · wav · wma · wv · xm",
    tags: "ID3v1/v2 · MP4-Atome · Vorbis Comments · APEv2 · ASF · RIFF-Info · Matroska-Tags · Tracker-Titel (au nur Anzeige)",
  },
  {
    icon: "image",
    title: "Bilder",
    exts: "arw · avif · bmp · cr2 · cr3 · dng · gif · heic · heif · jpeg · jpg · jxl · nef · orf · pef · png · psd · raf · rw2 · svg · tif · tiff · webp · xmp",
    tags: "EXIF · IPTC · XMP (MWG-harmonisiert)",
  },
  {
    icon: "video",
    title: "Video",
    exts: "3g2 · 3gp · avi · m4v · mkv · mov · mp4 · nfo · ogv · srt · vtt · webm",
    tags: "MP4-Atome · Matroska-Tags (mov/avi/ogv nur Anzeige) · Kodi/Jellyfin-NFO · Untertitel srt/vtt",
  },
  {
    icon: "ebook",
    title: "E-Books",
    exts: "azw3 · epub · fb2 · mobi · pdf",
    dynamicCalibre: true,
  },
  {
    icon: "document",
    title: "Dokumente",
    exts: "cbz · docx · markdown · md · odp · ods · odt · pptx · xlsx",
    tags: "OOXML core.xml · ODF meta.xml · ComicInfo.xml · YAML-Frontmatter",
  },
  {
    icon: "playlist",
    title: "Playlists",
    exts: "cue · m3u · m3u8 · pls · xspf",
    tags: "Cue-Sheet · Extended M3U · PLS · XSPF (Beschriftung editierbar)",
  },
  {
    icon: "invoice",
    title: "E-Rechnungen",
    exts: "pdf · xml",
    tags: "ZUGFeRD · Factur-X · XRechnung · Peppol (CII + UBL, nur Anzeige)",
  },
];

const appState = {
  theme: "light",
  maximized: false,
  altMenuOpen: false,
  calibreAvailable: false,
  sidebarVisible: false,
  lastTotalCount: 0,
  engineState: {
    revision: 0,
    entries: [],
    selection: [],
    total: 0,
    hiddenSelection: 0,
    busy: false,
    loading: false,
    completed: 0,
    count: 0,
    dirty: false,
    selectionDirty: false,
    selectionNeedsSaveReadBack: false,
    batch: [],
    alert: null,
  },
  filter: {
    search: "",
    kind: "all",
    sort: "input",
    dirtyOnly: false,
    errorsOnly: false,
  },
  activeEntryPath: null,
  activeEntry: null,
  activeEntryLoadError: null,
  inspectorPath: null,
  activeTab: "tags", // "tags" | "all" | "invoice" | "technik"
  coverDataUrl: null,
  coverLoadToken: 0,
  mediaInfo: null,
  mediaInfoPath: null,
  mediaInfoLoading: false,
  editQueue: Promise.resolve(),
  editGeneration: 0,
  editorBusyCount: 0,
  editError: null,
  deferredRerenderPath: null,
  pendingBatchFlusher: null,
  lastConflictKey: null,
  pendingCloseAfterConflict: false,
};

let closingInFlight = false;
let toastTimer = null;

// ===== Hilfsfunktionen =====

function showToast(message, durationMs = 3600) {
  const el = document.getElementById("toast");
  if (!el || !message) return;
  el.textContent = String(message);
  el.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => {
    el.hidden = true;
  }, durationMs);
}

function closePopover() {
  const pop = document.getElementById("menu-popover");
  if (pop) {
    pop.hidden = true;
    pop.innerHTML = "";
  }
  document.querySelectorAll('.alt-menu-trigger[aria-expanded="true"]').forEach((btn) => {
    btn.setAttribute("aria-expanded", "false");
  });
}

function openPopover(anchorEl, items, { alignRight = false } = {}) {
  const pop = document.getElementById("menu-popover");
  if (!pop || !anchorEl) return;
  pop.innerHTML = "";

  for (const item of items) {
    if (item.divider) {
      const hr = document.createElement("div");
      hr.className = "menu-divider";
      pop.appendChild(hr);
      continue;
    }
    if (item.heading) {
      const h = document.createElement("div");
      h.className = "menu-heading";
      h.textContent = item.heading;
      pop.appendChild(h);
      continue;
    }
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = `menu-item${item.danger ? " is-danger" : ""}`;
    btn.disabled = Boolean(item.disabled);
    btn.setAttribute("role", "menuitem");

    const labelSpan = document.createElement("span");
    labelSpan.textContent = item.label;
    btn.appendChild(labelSpan);

    if (item.shortcut) {
      const sc = document.createElement("span");
      sc.className = "menu-shortcut";
      sc.textContent = item.shortcut;
      btn.appendChild(sc);
    }
    btn.addEventListener("click", () => {
      closePopover();
      if (item.onSelect) item.onSelect();
    });
    pop.appendChild(btn);
  }

  pop.hidden = false;
  const rect = anchorEl.getBoundingClientRect();
  const popRect = pop.getBoundingClientRect();
  let left = alignRight ? rect.right - popRect.width : rect.left;
  left = Math.max(8, Math.min(left, window.innerWidth - popRect.width - 8));
  let top = rect.bottom + 4;
  if (top + popRect.height > window.innerHeight - 8) {
    top = Math.max(8, rect.top - popRect.height - 4);
  }
  pop.style.left = `${Math.round(left)}px`;
  pop.style.top = `${Math.round(top)}px`;
}

// ===== P5-Sicherheitsinvariante: Koordinierter Close-Flow =====

function showCloseRejection(result, onMessage) {
  if (result?.busy || result?.errorCode) {
    const msg =
      result.error ||
      "Eine Schreiboperation läuft noch. Bitte warten, bis der Vorgang abgeschlossen ist.";
    onMessage(msg);
    window.alert(msg);
    return true;
  }
  return false;
}

async function handleCloseRequest() {
  if (!invoke || closingInFlight) return;
  closingInFlight = true;
  const detailPane = document.getElementById("detail-pane");
  const sidebarEl = document.getElementById("sidebar");
  if (detailPane) {
    detailPane.inert = true;
    detailPane.setAttribute("aria-busy", "true");
  }
  if (sidebarEl) {
    sidebarEl.inert = true;
    sidebarEl.setAttribute("aria-busy", "true");
  }
  const report = (msg) => showToast(msg);
  try {
    // Nach Übertragungsfehlern und Timeouts ausschließlich den Ausfallstatus
    // prüfen. Eine lebende Engine darf in diesem Fall nicht schließen.
    const FLUSH_TIMEOUT = Symbol("flush-timeout");
    let recoveryOnly = false;
    let editFailed = false;
    try {
      const outcome = await Promise.race([
        flushEdits().then(() => "ok"),
        new Promise((resolve) => setTimeout(() => resolve(FLUSH_TIMEOUT), 1500)),
      ]);
      if (outcome === FLUSH_TIMEOUT) {
        recoveryOnly = true;
      }
    } catch (flushError) {
      const msg = `${t("Ungespeicherte Änderungen konnten nicht übernommen werden")}: ${String(flushError)}`;
      report(msg);
      if (hasInvalidEditorInput()) return;
      editFailed = true;
      recoveryOnly = true;
    }

    // Bei Flush-Timeout darf NICHT regulär geschlossen werden (ein verspäteter Edit-Fehler
    // könnte sonst verloren gehen): ausschließlich Recovery-Status abfragen!
    let result;
    if (recoveryOnly) {
      try {
        result = await invoke("close_window", { recoveryOnly: true });
      } catch (recoveryError) {
        report(`${t("Schließen derzeit nicht möglich")}: ${String(recoveryError)}`);
        return;
      }
    } else {
      result = await invoke("close_window", {});
    }
    if (result?.closed) return;
    if (showCloseRejection(result, report)) return;
    if (
      recoveryOnly &&
      !result?.engineFailed &&
      !result?.engineUnresponsive &&
      !result?.recovery
    ) {
      if (editFailed) return;
      report(
        t("Eine Änderung wird noch verarbeitet. Bitte einen Moment warten und erneut schließen.")
      );
      return;
    }

    // Swift erzeugt bei ungespeicherten Änderungen einen ausstehenden Konflikt in result.state.
    if (result?.state?.conflict || result?.state?.staleWrite || result?.state?.externalImport) {
      appState.pendingCloseAfterConflict = true;
      appState.lastConflictKey = null;
      await applyEngineState(result.state, { reloadEntry: false });
      return;
    }
    if (result?.state) {
      await applyEngineState(result.state, { reloadEntry: false });
      const msg =
        "Ungespeicherte Änderungen vorhanden. Bitte speichern oder verwerfen, bevor das Fenster geschlossen wird.";
      report(msg);
      return;
    }

    if (result?.engineFailed || result?.engineUnresponsive || result?.recovery) {
      let promptText;
      if (result.engineUnresponsive) {
        promptText = result.hasPendingMutation
          ? "Die Medienverarbeitung antwortet nicht, während noch eine Änderung aussteht. Fenster trotzdem schließen? Sicherungen bleiben erhalten."
          : "Die Medienverarbeitung antwortet nicht. Fenster trotzdem schließen? Sicherungen bleiben erhalten.";
      } else if (result.engineFailed) {
        promptText =
          "Die Medienverarbeitung ist nicht verfügbar. Fenster trotzdem schließen? Sicherungen bleiben erhalten.";
      } else {
        promptText =
          "Der Ausgang einer Änderung ist unklar. Fenster trotzdem schließen? Sicherungen bleiben erhalten.";
      }
      if (window.confirm(promptText)) {
        try {
          const confirmed = await invoke("close_window", { discard: true });
          if (!confirmed?.closed && !showCloseRejection(confirmed, report)) {
            const msg =
              confirmed?.error ||
              "Das Fenster konnte derzeit nicht geschlossen werden.";
            report(msg);
            window.alert(msg);
          }
        } catch (confirmError) {
          report(String(confirmError));
        }
      }
    }
  } catch (error) {
    const promptText = `Schließen fehlgeschlagen (${String(error)}). Fenster trotzdem schließen? Sicherungen bleiben erhalten.`;
    if (window.confirm(promptText)) {
      try {
        const confirmed = await invoke("close_window", { discard: true });
        if (!confirmed?.closed && !showCloseRejection(confirmed, report)) {
          const msg =
            confirmed?.error ||
            "Das Fenster konnte derzeit nicht geschlossen werden.";
          report(msg);
          window.alert(msg);
        }
      } catch (confirmError) {
        report(String(confirmError));
      }
    }
  } finally {
    closingInFlight = false;
    if (detailPane && appState.editorBusyCount === 0) {
      detailPane.inert = false;
      detailPane.removeAttribute("aria-busy");
    }
    if (sidebarEl) {
      sidebarEl.inert = false;
      sidebarEl.removeAttribute("aria-busy");
    }
  }
}

// ===== Theme & Sprache =====

async function applyTheme(theme) {
  appState.theme = theme === "dark" ? "dark" : "light";
  document.documentElement.dataset.theme = appState.theme;
  if (invoke) {
    try {
      await invoke("set_window_theme", { dark: appState.theme === "dark" });
    } catch {
      // Ignorieren außerhalb von Windows.
    }
  }
}

async function applyLocale(locale) {
  try {
    await flushEdits();
  } catch (err) {
    showToast(String(err));
    return;
  }
  setLocale(locale);
  renderAll();
}

// ===== Engine-Kommunikation & Inspektor =====

async function callEngine(method, params = {}) {
  if (!invoke) throw new Error("Tauri-Bridge nicht verfügbar.");
  return invoke("media", { method, params });
}

const inspector = createInspector({ callEngine, t });

function buildUiContext() {
  return {
    t,
    invoke,
    listen,
    callEngine,
    openPopover,
    applyEngineState,
    syncEngineState: (state) => {
      if (!state) return;
      appState.engineState = state;
      renderChromeAndSidebar();
    },
    showToast,
    getRevision: () => appState.engineState.revision,
    getSelectedPaths: () => [...(appState.engineState.selection || [])],
    selectedPaths: [...(appState.engineState.selection || [])],
    hiddenSelectionCount: appState.engineState.hiddenSelection || 0,
    acquireEditorBusy,
    releaseEditorBusy,
    setBatchFlusher: (fn) => {
      appState.pendingBatchFlusher = fn || null;
    },
    flushEdits,
    isPathDirty: (p) => {
      const visible = appState.engineState.entries?.find((e) => e.path === p);
      if (visible) return Boolean(visible.dirty);
      if (appState.activeEntryPath === p && appState.activeEntry) {
        return Boolean(appState.activeEntry.dirty || appState.engineState.selectionDirty);
      }
      return Boolean(appState.engineState.selectionDirty);
    },
    onConflictClearing: () => {
      appState.lastConflictKey = null;
    },
    onConflictResolved: async (action, state) => {
      const resumeClose = appState.pendingCloseAfterConflict;
      if (action === "cancel") {
        appState.pendingCloseAfterConflict = false;
        return;
      }
      if (!resumeClose) return;
      const hasFollowupConflict = Boolean(
        state?.conflict || state?.staleWrite || state?.externalImport
      );
      if (hasFollowupConflict) {
        // Mehrstufiger Konflikt (z. B. Speichern fehlgeschlagen -> weiterer Konflikt):
        // Schließabsicht bis zur endgültigen Entscheidung erhalten!
        return;
      }
      appState.pendingCloseAfterConflict = false;
      if ((action === "save" || action === "discard" || action === "overwrite") && !state?.dirty) {
        await handleCloseRequest();
      }
    },
    selectPaths,
    queueAudioEdit,
    queueFieldsEdit,
    subTab: appState.activeTab,
    setSubTab: (tab) => {
      if (appState.activeTab === tab) return;
      if (hasInvalidEditorInput()) {
        showToast(t("Ungültige Kapitelzeit. Bitte korrigieren oder verwerfen."));
        return;
      }
      appState.activeTab = tab;
      if (tab === "technik" && appState.activeEntry) {
        loadMediaInfo(appState.activeEntry.path);
      } else {
        renderDetailPane();
      }
    },
    renderTechnikInto: (scroll, entry) => {
      if (appState.mediaInfoPath !== entry.path && !appState.mediaInfoLoading) {
        loadMediaInfo(entry.path);
      }
      renderTechnikTab(scroll, entry);
    },
    getTheme: () => appState.theme,
    applyTheme,
    getLocale,
    applyLocale,
    openRulesDialog: async () => {
      try {
        await flushEdits();
        openRulesDialog(buildUiContext());
      } catch (err) {
        showToast(String(err));
      }
    },
    openFilenameDialog: async (mode) => {
      try {
        await flushEdits();
        openFilenameDialog(mode, buildUiContext());
      } catch (err) {
        showToast(String(err));
      }
    },
    openLookupDialog: async () => {
      try {
        await flushEdits();
        openLookupDialog(buildUiContext());
      } catch (err) {
        showToast(String(err));
      }
    },
    openLibraryCheckDialog: async () => {
      try {
        await flushEdits();
        openLibraryCheckDialog(buildUiContext());
      } catch (err) {
        showToast(String(err));
      }
    },
    openHistoryDialog: async (path) => {
      try {
        await flushEdits();
        openHistoryDialog(path, buildUiContext());
      } catch (err) {
        showToast(String(err));
      }
    },
    openSettingsDialog: () => openSettingsDialog(buildUiContext()),
  };
}

function syncSidebarRule(totalCount) {
  // Exakte SidebarRule aus macOS WindowChrome.swift:
  // Bei <= 1 Datei ausgeblendet, bei > 1 Datei sichtbar; manueller Toggle
  // bleibt erhalten, bis sich die Gesamtanzahl der geladenen Dateien ändert.
  if (totalCount !== appState.lastTotalCount) {
    appState.sidebarVisible = totalCount > 1;
    appState.lastTotalCount = totalCount;
  }
}

function maybePresentEngineConflict(state) {
  if (state.staleWrite) {
    const key = `stale:${state.staleWrite}`;
    if (appState.lastConflictKey !== key) {
      appState.lastConflictKey = key;
      openConflictModal("staleWrite", state.staleWrite, buildUiContext());
    }
    return;
  }
  if (state.externalImport) {
    const key = `ext:${state.externalImport}`;
    if (appState.lastConflictKey !== key) {
      appState.lastConflictKey = key;
      openConflictModal("externalImport", state.externalImport, buildUiContext());
    }
    return;
  }
  if (state.conflict) {
    const key = `conflict:${state.conflict.title}:${state.conflict.message}`;
    if (appState.lastConflictKey !== key) {
      appState.lastConflictKey = key;
      openConflictModal("conflict", state.conflict, buildUiContext());
    }
    return;
  }
  appState.lastConflictKey = null;
}

async function applyEngineState(
  state,
  { reloadEntry = true, allowReplaceInvalid = false, expectedGeneration = undefined } = {}
) {
  if (!state) return;
  appState.engineState = state;
  syncSidebarRule(state.total ?? 0);

  if (state.alert) {
    showToast(state.alert);
    callEngine("clearAlert", {}).catch(() => {});
  }
  maybePresentEngineConflict(state);

  const selected = Array.isArray(state.selection) ? state.selection : [];
  if (selected.length === 1) {
    const nextPath = selected[0];
    const pathChanged = nextPath !== appState.activeEntryPath;
    appState.activeEntryPath = nextPath;
    if (pathChanged) {
      appState.activeEntry = null;
      appState.inspectorPath = null;
      inspector.close();
      appState.activeTab = "tags";
      appState.mediaInfo = null;
      appState.mediaInfoPath = null;
      appState.coverDataUrl = null;
      appState.deferredRerenderPath = null;
      appState.activeEntryLoadError = null;
      renderDetailPane();
    }
    if (reloadEntry || pathChanged || !appState.activeEntry) {
      const targetGen =
        expectedGeneration !== undefined && expectedGeneration !== null
          ? expectedGeneration
          : appState.editGeneration;
      await loadActiveEntry(nextPath, {
        allowReplaceInvalid: pathChanged || allowReplaceInvalid,
        expectedGeneration: targetGen,
      });
    } else {
      renderAll();
    }
  } else {
    appState.activeEntryPath = null;
    appState.activeEntry = null;
    appState.activeEntryLoadError = null;
    appState.inspectorPath = null;
    inspector.close();
    appState.coverDataUrl = null;
    appState.mediaInfo = null;
    appState.mediaInfoPath = null;
    renderAll();
  }
}

function acquireEditorBusy() {
  appState.editorBusyCount += 1;
  const detailPane = document.getElementById("detail-pane");
  if (detailPane) {
    detailPane.inert = true;
    detailPane.setAttribute("aria-busy", "true");
  }
}

function releaseEditorBusy() {
  appState.editorBusyCount = Math.max(0, appState.editorBusyCount - 1);
  const detailPane = document.getElementById("detail-pane");
  if (detailPane && appState.editorBusyCount === 0 && !closingInFlight) {
    detailPane.inert = false;
    detailPane.removeAttribute("aria-busy");
  }
}

function scheduleDeferredRerender(path) {
  appState.deferredRerenderPath = path;
  const queued = appState.editQueue;
  queued
    .catch(() => {})
    .then(async () => {
      if (appState.editQueue !== queued) return;
      if (
        appState.deferredRerenderPath === path &&
        appState.activeEntryPath === path &&
        !appState.editError &&
        !hasInvalidEditorInput()
      ) {
        await loadActiveEntry(path, { expectedGeneration: appState.editGeneration });
      }
    });
}

async function loadActiveEntry(
  path,
  { allowReplaceInvalid = false, expectedGeneration = null } = {}
) {
  const targetGen = expectedGeneration ?? appState.editGeneration;
  try {
    const entry = await callEngine("entry", { path });
    if (appState.activeEntryPath !== path) return;
    if (!allowReplaceInvalid && appState.editError) {
      appState.deferredRerenderPath = path;
      return;
    }
    if (appState.editGeneration !== targetGen) {
      scheduleDeferredRerender(path);
      return;
    }
    if (!allowReplaceInvalid && hasInvalidEditorInput()) {
      appState.deferredRerenderPath = path;
      return;
    }
    if (appState.deferredRerenderPath === path) appState.deferredRerenderPath = null;
    appState.activeEntryLoadError = null;
    appState.activeEntry = entry;
    renderAll();
    loadEntryCover(path, entry);
  } catch (error) {
    showToast(String(error));
    if (!allowReplaceInvalid && appState.editError) {
      appState.deferredRerenderPath = path;
      return;
    }
    if (appState.editGeneration !== targetGen) {
      scheduleDeferredRerender(path);
      return;
    }
    if (allowReplaceInvalid || !hasInvalidEditorInput()) {
      if (!appState.activeEntry && appState.activeEntryPath === path) {
        appState.activeEntryLoadError = { path, message: String(error) };
      }
      renderAll();
    }
  }
}

async function loadEntryCover(path, entry) {
  const token = ++appState.coverLoadToken;
  const hasAudioCover =
    entry?.kind === "audio" && Array.isArray(entry.artworks) && entry.artworks.length > 0;
  if (!hasAudioCover) {
    appState.coverDataUrl = null;
    updateCoverImageDom();
    return;
  }
  try {
    const res = await callEngine("cover", { path, index: 0 });
    if (token !== appState.coverLoadToken || appState.activeEntryPath !== path) return;
    const base64 = typeof res === "string" ? res : res?.data;
    const mime =
      (typeof res === "object" && res?.mimeType) ||
      entry.artworks?.[0]?.mimeType ||
      "image/jpeg";
    appState.coverDataUrl = safeImageDataUrl(mime, base64);
    updateCoverImageDom();
  } catch {
    if (token === appState.coverLoadToken) {
      appState.coverDataUrl = null;
      updateCoverImageDom();
    }
  }
}

function updateCoverImageDom() {
  const container = document.getElementById("cover-well-box");
  if (!container) return;
  const existingImg = container.querySelector("img");
  if (appState.coverDataUrl) {
    if (existingImg) {
      existingImg.src = appState.coverDataUrl;
    } else {
      container.innerHTML = "";
      const img = document.createElement("img");
      img.src = appState.coverDataUrl;
      img.alt = "Cover";
      container.appendChild(img);
    }
  }
}

function hasInvalidEditorInput() {
  return Boolean(document.querySelector('[data-invalid-time="true"]'));
}

async function flushEdits() {
  if (hasInvalidEditorInput()) {
    throw new Error(t("Ungültige Kapitelzeit. Bitte korrigieren oder verwerfen."));
  }
  // Warteschlange bis zum stabilen Ruhezustand abwarten, damit während des Wartens
  // nachgeschobene Edits niemals unvollständig vor close_window/save zurückbleiben.
  let seen;
  do {
    seen = appState.editQueue;
    await seen;
  } while (seen !== appState.editQueue);
  if (hasInvalidEditorInput()) {
    throw new Error(t("Ungültige Kapitelzeit. Bitte korrigieren oder verwerfen."));
  }
  if (appState.editError) {
    // editError bleibt erhalten, bis ein späterer Edit gelingt oder explizit verworfen wird.
    throw appState.editError;
  }
  if (typeof appState.pendingBatchFlusher === "function") {
    const flusher = appState.pendingBatchFlusher;
    await flusher({ reloadEntry: false });
  }
  if (hasInvalidEditorInput()) {
    throw new Error(t("Ungültige Kapitelzeit. Bitte korrigieren oder verwerfen."));
  }
}

async function openFiles(paths) {
  if (!invoke || !Array.isArray(paths) || paths.length === 0) return;
  acquireEditorBusy();
  try {
    await flushEdits();
    const state = await callEngine("open", { paths });
    await applyEngineState(state, { reloadEntry: true });
  } catch (error) {
    showToast(String(error));
  } finally {
    releaseEditorBusy();
  }
}

async function selectPaths(paths) {
  acquireEditorBusy();
  try {
    await flushEdits();
    const state = await callEngine("select", { paths });
    await applyEngineState(state, { reloadEntry: true });
  } catch (error) {
    showToast(String(error));
  } finally {
    releaseEditorBusy();
  }
}

async function applyFilter() {
  acquireEditorBusy();
  try {
    await flushEdits();
    const state = await callEngine("filter", {
      search: appState.filter.search,
      kind: appState.filter.kind === "all" ? null : appState.filter.kind,
      sort: appState.filter.sort,
      dirtyOnly: appState.filter.dirtyOnly,
      errorsOnly: appState.filter.errorsOnly,
    });
    await applyEngineState(state, { reloadEntry: false });
  } catch (error) {
    showToast(String(error));
  } finally {
    releaseEditorBusy();
  }
}

function queueAudioEdit(mutator, { rerender = false } = {}) {
  const entry = appState.activeEntry;
  if (!entry || entry.kind !== "audio") return;
  if (entry.readOnly && !entry.videoNFO) return;
  mutator(entry);
  const path = entry.path;
  const myGen = ++appState.editGeneration;
  if (rerender) appState.deferredRerenderPath = path;
  const values = structuredClone({
    properties: entry.properties || [],
    chapters: entry.chapters || [],
    syncedLyrics: entry.syncedLyrics || [],
    lyricsLanguage: entry.lyricsLanguage ?? "und",
    videoNFO: entry.videoNFO ?? null,
  });
  appState.editQueue = appState.editQueue
    .catch(() => {})
    .then(async () => {
      try {
        const state = await callEngine("edit", {
          path,
          revision: appState.engineState.revision,
          values,
        });
        appState.editError = null;
        appState.engineState = state;
        renderChromeAndSidebar();
        if (
          appState.deferredRerenderPath === path &&
          appState.activeEntryPath === path &&
          myGen === appState.editGeneration &&
          !hasInvalidEditorInput()
        ) {
          await loadActiveEntry(path, { expectedGeneration: myGen });
        }
      } catch (error) {
        appState.editError = error;
        showToast(String(error));
      }
    });
}

function queueFieldsEdit(mutator, { rerender = false } = {}) {
  const entry = appState.activeEntry;
  if (!entry || !entry.fields || entry.readOnly) return;
  mutator(entry.fields);
  const path = entry.path;
  const myGen = ++appState.editGeneration;
  if (rerender) appState.deferredRerenderPath = path;
  const snapshot = structuredClone(entry.fields);
  appState.editQueue = appState.editQueue
    .catch(() => {})
    .then(async () => {
      try {
        const state = await callEngine("edit", {
          path,
          revision: appState.engineState.revision,
          values: { fields: snapshot },
        });
        appState.editError = null;
        appState.engineState = state;
        renderChromeAndSidebar();
        if (
          appState.deferredRerenderPath === path &&
          appState.activeEntryPath === path &&
          myGen === appState.editGeneration &&
          !hasInvalidEditorInput()
        ) {
          await loadActiveEntry(path, { expectedGeneration: myGen });
        }
      } catch (error) {
        appState.editError = error;
        showToast(String(error));
      }
    });
}

function enqueueEditorMutation(fn) {
  // Sperre und Queue-Platz SYNCHRON vor dem ersten await reservieren, sodass
  // parallele Save-/Revert-/Edit-Aufrufe strikt sequentiell mit aktueller Revision laufen.
  acquireEditorBusy();
  const run = appState.editQueue
    .catch(() => {})
    .then(async () => {
      try {
        return await fn();
      } finally {
        releaseEditorBusy();
      }
    });
  appState.editQueue = run.catch(() => {});
  return run;
}

async function saveSelected() {
  try {
    await enqueueEditorMutation(async () => {
      if (hasInvalidEditorInput()) {
        throw new Error(t("Ungültige Kapitelzeit. Bitte korrigieren oder verwerfen."));
      }
      if (appState.editError) throw appState.editError;
      if (typeof appState.pendingBatchFlusher === "function") {
        await appState.pendingBatchFlusher({ reloadEntry: false });
      }
      if (hasInvalidEditorInput()) {
        throw new Error(t("Ungültige Kapitelzeit. Bitte korrigieren oder verwerfen."));
      }
      const genBeforeSave = appState.editGeneration;
      const state = await callEngine("save", {
        revision: appState.engineState.revision,
      });
      await applyEngineState(state, {
        reloadEntry: true,
        expectedGeneration: genBeforeSave,
      });
    });
  } catch (error) {
    showToast(String(error));
  }
}

async function saveAll() {
  try {
    await enqueueEditorMutation(async () => {
      if (hasInvalidEditorInput()) {
        throw new Error(t("Ungültige Kapitelzeit. Bitte korrigieren oder verwerfen."));
      }
      if (appState.editError) throw appState.editError;
      if (typeof appState.pendingBatchFlusher === "function") {
        await appState.pendingBatchFlusher({ reloadEntry: false });
      }
      if (hasInvalidEditorInput()) {
        throw new Error(t("Ungültige Kapitelzeit. Bitte korrigieren oder verwerfen."));
      }
      const genBeforeSave = appState.editGeneration;
      const state = await callEngine("saveAll", {
        revision: appState.engineState.revision,
      });
      await applyEngineState(state, {
        reloadEntry: true,
        expectedGeneration: genBeforeSave,
      });
    });
  } catch (error) {
    showToast(String(error));
  }
}

async function revertSelected() {
  try {
    await enqueueEditorMutation(async () => {
      const state = await callEngine("revert", {
        revision: appState.engineState.revision,
      });
      // Erst nach erfolgreichem Verwerfen Fehler, offenen Entwurf & alte Generation invalidieren,
      // damit ein vor dem Verwerfen gestarteter entry-Reload niemals verworfene Daten zurückbringt.
      appState.pendingBatchFlusher = null;
      appState.editError = null;
      appState.activeEntry = null;
      appState.deferredRerenderPath = null;
      const genAfterRevert = ++appState.editGeneration;
      await applyEngineState(state, {
        reloadEntry: true,
        allowReplaceInvalid: true,
        expectedGeneration: genAfterRevert,
      });
    });
  } catch (error) {
    showToast(String(error));
  }
}

async function removePaths(paths) {
  try {
    await flushEdits();
    const state = await callEngine("remove", {
      paths,
      revision: appState.engineState.revision,
    });
    await applyEngineState(state, { reloadEntry: true });
  } catch (error) {
    showToast(String(error));
  }
}

async function exportTagArchive() {
  const paths = appState.engineState.selection || [];
  if (!paths.length || !invoke) return;
  try {
    await flushEdits();
  } catch (err) {
    showToast(String(err));
    return;
  }
  const dest = await invoke("choose", { purpose: "save", suggested: "tag-archive.json" });
  if (!dest?.[0]) return;
  try {
    const state = await callEngine("export", {
      paths,
      destination: dest[0],
      revision: appState.engineState.revision,
    });
    await applyEngineState(state, { reloadEntry: false });
    if (!state?.alert) showToast(t("Tag-Archiv exportiert."));
  } catch (err) {
    showToast(String(err));
  }
}

async function importTagArchive() {
  if (!invoke) return;
  try {
    await flushEdits();
  } catch (err) {
    showToast(String(err));
    return;
  }
  const src = await invoke("choose", { purpose: "archive" });
  if (!src?.[0]) return;
  try {
    const state = await callEngine("import", {
      source: src[0],
      revision: appState.engineState.revision,
    });
    await applyEngineState(state, { reloadEntry: true });
  } catch (err) {
    showToast(String(err));
  }
}

async function loadMediaInfo(path) {
  if (appState.mediaInfoPath === path && appState.mediaInfo) {
    renderDetailPane();
    return;
  }
  appState.mediaInfoLoading = true;
  appState.mediaInfoPath = path;
  appState.mediaInfo = null;
  renderDetailPane();
  try {
    const info = await callEngine("info", { path });
    if (appState.activeEntryPath !== path) return;
    appState.mediaInfo = info;
  } catch (error) {
    if (appState.activeEntryPath === path) {
      appState.mediaInfo = { error: String(error) };
    }
  } finally {
    appState.mediaInfoLoading = false;
    if (appState.activeEntryPath === path && appState.activeTab === "technik") {
      renderDetailPane();
    }
  }
}

// ===== Rendering: Toolbar, WindowChrome, Alt-Menüleiste, Sidebar =====

function computeWindowChrome() {
  const st = appState.engineState;
  const entries = st.entries || [];
  const selectedPaths = st.selection || [];
  const selectedEntries = selectedPaths
    .map((p) => entries.find((e) => e.path === p))
    .filter(Boolean);
  const total = st.total ?? entries.length;

  if (selectedEntries.length === 1) {
    const e = selectedEntries[0];
    const base = e.name || pathBaseName(e.path);
    let sub = base;
    if (e.saving) sub = `${base} · ${t("Speichert …")}`;
    else if (e.dirty) sub = `${base} · ${t("Bearbeitet")}`;
    return {
      title: e.title || base,
      subtitle: sub,
      showDocIcon: true,
    };
  }
  if (total > 0) {
    const dirtyCount = entries.filter((e) => e.dirty).length;
    return {
      title: `${total} ${t("Dateien")}`,
      subtitle: dirtyCount > 0 ? `${dirtyCount} ${t("bearbeitet")}` : "",
      showDocIcon: false,
    };
  }
  return {
    title: t("Tag Explosion"),
    subtitle: "",
    showDocIcon: false,
  };
}

function renderToolbar() {
  const st = appState.engineState;
  const chrome = computeWindowChrome();

  const btnSidebar = document.getElementById("btn-sidebar");
  btnSidebar.innerHTML = "";
  btnSidebar.appendChild(createIcon("sidebar", { size: 17 }));
  btnSidebar.title = t("Seitenleiste ein-/ausblenden");
  btnSidebar.classList.toggle("is-active", appState.sidebarVisible);

  const docIcon = document.getElementById("toolbar-doc-icon");
  docIcon.innerHTML = "";
  if (chrome.showDocIcon) {
    docIcon.appendChild(createIcon("fileDoc", { size: 15 }));
    docIcon.hidden = false;
  } else {
    docIcon.hidden = true;
  }

  document.getElementById("toolbar-title").textContent = chrome.title;
  const subEl = document.getElementById("toolbar-subtitle");
  if (chrome.subtitle) {
    subEl.textContent = chrome.subtitle;
    subEl.hidden = false;
  } else {
    subEl.hidden = true;
  }
  document.title =
    chrome.title === "Tag Explosion" ? "Tag Explosion" : `${chrome.title} — Tag Explosion`;

  const btnOpen = document.getElementById("btn-open");
  btnOpen.innerHTML = "";
  btnOpen.appendChild(createIcon("folder", { size: 17 }));
  btnOpen.title = t("Dateien oder Ordner öffnen (Strg+O)");

  const btnInspector = document.getElementById("btn-inspector");
  const entry = appState.activeEntry;
  const showInspectorToggle = Boolean(entry && entry.kind !== "inspector");
  const inspecting = Boolean(entry && appState.inspectorPath === entry.path);
  btnInspector.hidden = !showInspectorToggle;
  btnInspector.classList.toggle("is-active", inspecting);
  btnInspector.innerHTML = "";
  btnInspector.appendChild(createIcon(inspecting ? "edit" : "inspector", { size: 17 }));
  btnInspector.title = inspecting ? t("Editor") : t("Inspektor");

  const btnSave = document.getElementById("btn-save");
  const canSave =
    !inspecting && Boolean(st.selectionDirty || st.selectionNeedsSaveReadBack) && !st.busy;
  btnSave.disabled = !canSave;
  btnSave.classList.toggle("save-dirty", canSave);
  btnSave.innerHTML = "";
  btnSave.appendChild(
    createIcon(
      st.selectionNeedsSaveReadBack ? "reload" : canSave ? "saveActive" : "save",
      { size: 17 }
    )
  );
  btnSave.title = st.selectionNeedsSaveReadBack
    ? t("Gespeicherten Stand neu einlesen (Strg+S)")
    : t("Änderungen der Auswahl speichern (Strg+S)");

  const dirtyCount = (st.entries || []).filter((e) => e.dirty).length;
  const btnSaveAll = document.getElementById("btn-save-all");
  btnSaveAll.hidden = dirtyCount < 2;
  btnSaveAll.disabled = Boolean(st.busy);
  btnSaveAll.innerHTML = "";
  btnSaveAll.appendChild(createIcon("saveAll", { size: 17 }));
  btnSaveAll.title = t("Alle geänderten Dateien speichern (Strg+Umschalt+S)");

  const btnBatchResults = document.getElementById("btn-batch-results");
  const hasBatchResults = Array.isArray(st.batch) && st.batch.length > 0;
  btnBatchResults.hidden = !hasBatchResults;
  btnBatchResults.innerHTML = "";
  btnBatchResults.appendChild(createIcon("info", { size: 16 }));
  btnBatchResults.title = t("Speicherergebnisse");

  const btnCheck = document.getElementById("btn-check");
  btnCheck.disabled = (st.total ?? 0) === 0;
  btnCheck.innerHTML = "";
  btnCheck.appendChild(createIcon("checkSeal", { size: 17 }));
  btnCheck.title = t("Alle geladenen Dateien auf Konsistenz prüfen");

  const btnMenu = document.getElementById("btn-menu");
  btnMenu.innerHTML = "";
  btnMenu.appendChild(createIcon("menu", { size: 16 }));
  btnMenu.title = t("Menü");

  // Windows-11 Caption-Buttons
  const btnMin = document.getElementById("btn-win-min");
  btnMin.innerHTML = "";
  btnMin.appendChild(createIcon("winMinimize", { size: 15 }));
  btnMin.title = t("Minimieren");

  const btnMax = document.getElementById("btn-win-max");
  btnMax.innerHTML = "";
  btnMax.appendChild(
    createIcon(appState.maximized ? "winRestore" : "winMaximize", { size: 15 })
  );
  btnMax.title = appState.maximized ? t("Wiederherstellen") : t("Maximieren");

  const btnClose = document.getElementById("btn-win-close");
  btnClose.innerHTML = "";
  btnClose.appendChild(createIcon("winClose", { size: 15 }));
  btnClose.title = t("Schließen");
}

function renderAltMenubar() {
  const bar = document.getElementById("alt-menubar");
  bar.hidden = !appState.altMenuOpen;
  bar.innerHTML = "";
  if (!appState.altMenuOpen) return;

  const groups = [
    { label: t("Datei"), items: buildFileMenuItems() },
    { label: t("Bearbeiten"), items: buildEditMenuItems() },
    { label: t("Ansicht"), items: buildViewMenuItems() },
  ];
  for (const group of groups) {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "alt-menu-trigger";
    btn.textContent = group.label;
    btn.setAttribute("aria-expanded", "false");
    btn.addEventListener("click", (ev) => {
      ev.stopPropagation();
      btn.setAttribute("aria-expanded", "true");
      openPopover(btn, group.items);
    });
    bar.appendChild(btn);
  }
}

function buildFileMenuItems() {
  const st = appState.engineState;
  const canSave = Boolean(st.selectionDirty || st.selectionNeedsSaveReadBack) && !st.busy;
  const hasSelection = (st.selection || []).length > 0;
  return [
    { label: t("Dateien öffnen …"), shortcut: "Ctrl+O", onSelect: () => handleMenuAction("open") },
    {
      label: t("Ordner öffnen …"),
      shortcut: "Ctrl+Shift+O",
      onSelect: () => handleMenuAction("folder"),
    },
    { label: t("Neues Fenster"), shortcut: "Ctrl+N", onSelect: () => handleMenuAction("new") },
    { divider: true },
    { label: t("Speichern"), shortcut: "Ctrl+S", disabled: !canSave, onSelect: saveSelected },
    {
      label: t("Alle speichern"),
      shortcut: "Ctrl+Shift+S",
      disabled: !st.dirty || st.busy,
      onSelect: saveAll,
    },
    {
      label: t("Änderungen verwerfen"),
      disabled: !st.selectionDirty || st.busy,
      onSelect: revertSelected,
    },
    { divider: true },
    {
      label: t("Tag-Archiv exportieren …"),
      disabled: !hasSelection,
      onSelect: exportTagArchive,
    },
    { label: t("Tag-Archiv importieren …"), onSelect: importTagArchive },
    { divider: true },
    {
      label: t("Einstellungen …"),
      shortcut: "Ctrl+,",
      onSelect: () => openSettingsDialog(buildUiContext()),
    },
    { divider: true },
    { label: t("Fenster schließen"), shortcut: "Ctrl+W", onSelect: handleCloseRequest },
  ];
}

function buildEditMenuItems() {
  const st = appState.engineState;
  const selected = st.selection || [];
  return [
    {
      label: t("Regeln …"),
      disabled: selected.length === 0,
      onSelect: () => buildUiContext().openRulesDialog(),
    },
    {
      label: t("Dateiname ↔ Tags"),
      disabled: selected.length === 0,
      onSelect: () => buildUiContext().openFilenameDialog("rename"),
    },
    {
      label: t("Online nachschlagen …"),
      disabled: selected.length === 0,
      onSelect: () => buildUiContext().openLookupDialog(),
    },
    {
      label: t("Konsistenzprüfung"),
      disabled: (st.total ?? 0) === 0,
      onSelect: () => buildUiContext().openLibraryCheckDialog(),
    },
    { divider: true },
    {
      label: t("Aus Liste entfernen"),
      disabled: selected.length === 0,
      onSelect: () => removePaths(selected),
    },
    {
      label: t("Im Explorer zeigen"),
      disabled: selected.length !== 1,
      onSelect: () => {
        if (selected[0] && invoke) {
          invoke("reveal_in_explorer", { path: selected[0] }).catch((e) => showToast(String(e)));
        }
      },
    },
  ];
}

function buildViewMenuItems() {
  return [
    {
      label: t("Seitenleiste ein-/ausblenden"),
      shortcut: "Ctrl+\\",
      onSelect: () => {
        appState.sidebarVisible = !appState.sidebarVisible;
        renderChromeAndSidebar();
      },
    },
    { divider: true },
    {
      label: appState.theme === "dark" ? t("Darstellung: Hell") : t("Darstellung: Dunkel"),
      onSelect: () => applyTheme(appState.theme === "dark" ? "light" : "dark"),
    },
    {
      label: getLocale() === "de" ? t("Sprache: English") : t("Sprache: Deutsch"),
      onSelect: () => applyLocale(getLocale() === "de" ? "en" : "de"),
    },
    { divider: true },
    {
      label: t("Nach Updates suchen …"),
      onSelect: () => openUpdateDialog(buildUiContext()),
    },
  ];
}

function renderSidebar() {
  const sidebar = document.getElementById("sidebar");
  sidebar.hidden = !appState.sidebarVisible;
  if (!appState.sidebarVisible) return;

  const st = appState.engineState;
  const entries = st.entries || [];
  const selectedSet = new Set(st.selection || []);

  const searchInput = document.getElementById("sidebar-search");
  searchInput.placeholder = t("Dateiname, Titel oder Interpret");
  if (document.activeElement !== searchInput) {
    searchInput.value = appState.filter.search;
  }

  const kindSelect = document.getElementById("sidebar-kind");
  const kinds = [
    ["all", t("Alle Medienarten")],
    ["audio", t("Audio")],
    ["image", t("Bilder")],
    ["ebook", t("E-Books")],
    ["document", t("Dokumente")],
    ["playlist", t("Playlists")],
    ["sidecar", t("Sidecars")],
    ["invoice", t("E-Rechnungen")],
  ];
  kindSelect.innerHTML = "";
  for (const [val, label] of kinds) {
    const opt = document.createElement("option");
    opt.value = val;
    opt.textContent = label;
    opt.selected = appState.filter.kind === val;
    kindSelect.appendChild(opt);
  }

  const sortSelect = document.getElementById("sidebar-sort");
  const sorts = [
    ["input", t("Öffnungsreihenfolge")],
    ["filename", t("Dateiname")],
    ["title", t("Titel")],
    ["artist", t("Interpret")],
  ];
  sortSelect.innerHTML = "";
  for (const [val, label] of sorts) {
    const opt = document.createElement("option");
    opt.value = val;
    opt.textContent = label;
    opt.selected = appState.filter.sort === val;
    sortSelect.appendChild(opt);
  }

  document.getElementById("label-filter-dirty").textContent = t("Ungespeichert");
  document.getElementById("label-filter-errors").textContent = t("Fehler");
  document.getElementById("filter-dirty").checked = appState.filter.dirtyOnly;
  document.getElementById("filter-errors").checked = appState.filter.errorsOnly;

  const hiddenCount = Math.max(0, (st.total ?? entries.length) - entries.length);
  document.getElementById("sidebar-summary").textContent =
    `${selectedSet.size} ${t("ausgewählt")} · ${hiddenCount} ${t("ausgeblendet")}`;

  // Lade- / Batch-Fortschritt unten in der Seitenleiste
  const progWrap = document.getElementById("sidebar-progress");
  const progBar = document.getElementById("sidebar-progress-bar");
  const progText = document.getElementById("sidebar-progress-text");
  const cancelBtn = document.getElementById("btn-cancel-op");
  cancelBtn.textContent = t("Abbrechen");
  if (st.loading && (st.count ?? 0) > 0) {
    progWrap.hidden = false;
    progBar.max = Math.max(1, st.count);
    progBar.value = st.completed ?? 0;
    progText.textContent = `${st.completed ?? 0} / ${st.count}`;
  } else if (st.coverTotal > 0) {
    progWrap.hidden = false;
    progBar.max = Math.max(1, st.coverTotal);
    progBar.value = st.coverCompleted ?? 0;
    progText.textContent = `${st.coverCompleted ?? 0} / ${st.coverTotal}`;
  } else {
    progWrap.hidden = true;
  }

  const list = document.getElementById("file-list");
  list.innerHTML = "";
  if (entries.length === 0) {
    const empty = document.createElement("div");
    empty.className = "sidebar-empty";
    empty.appendChild(createIcon("playlist", { size: 28 }));
    const title = document.createElement("div");
    title.className = "sidebar-empty-title";
    title.textContent = t("Keine Dateien");
    const desc = document.createElement("div");
    desc.className = "sidebar-empty-desc";
    desc.textContent = t("Mediendateien hierher ziehen oder mit Strg+O öffnen");
    empty.append(title, desc);
    list.appendChild(empty);
    return;
  }

  let activeDescendantId = null;
  entries.forEach((entry, rowIndex) => {
    const rowId = `file-row-${rowIndex}`;
    const isSel = selectedSet.has(entry.path);
    const isPrimary = (st.selection || [])[0] === entry.path;
    if (isPrimary) activeDescendantId = rowId;
    const row = document.createElement("div");
    row.id = rowId;
    row.className = `file-row${isSel ? " is-selected" : ""}${isPrimary ? " is-active-descendant" : ""}`;
    row.setAttribute("role", "option");
    row.setAttribute("aria-selected", isSel ? "true" : "false");

    const textCol = document.createElement("div");
    textCol.className = "file-row-text";

    const titleEl = document.createElement("div");
    titleEl.className = "file-row-title";
    titleEl.textContent = entry.title || entry.name || pathBaseName(entry.path);

    const subEl = document.createElement("div");
    subEl.className = "file-row-sub";
    subEl.textContent = entry.subtitle || entry.name || pathBaseName(entry.path);

    textCol.append(titleEl, subEl);
    row.appendChild(textCol);

    const indicators = document.createElement("div");
    indicators.className = "file-row-indicators";
    if (entry.saving) {
      const sp = document.createElement("span");
      sp.className = "save-spinner";
      sp.title = t("Speichert …");
      indicators.appendChild(sp);
    }
    if (entry.dirty) {
      const dot = document.createElement("span");
      dot.className = "dirty-dot";
      dot.title = t("Ungespeicherte Änderungen");
      indicators.appendChild(dot);
    }
    if (indicators.childElementCount > 0) {
      row.appendChild(indicators);
    }

    row.addEventListener("click", (ev) => {
      if (ev.ctrlKey || ev.metaKey) {
        const next = new Set(st.selection || []);
        if (next.has(entry.path)) next.delete(entry.path);
        else next.add(entry.path);
        selectPaths([...next]);
      } else {
        selectPaths([entry.path]);
      }
    });
    row.addEventListener("contextmenu", (ev) => {
      ev.preventDefault();
      openPopover(row, [
        { label: t("Aus Liste entfernen"), onSelect: () => removePaths([entry.path]) },
        {
          label: t("Im Explorer zeigen"),
          onSelect: () => {
            if (invoke) {
              invoke("reveal_in_explorer", { path: entry.path }).catch((e) => showToast(String(e)));
            }
          },
        },
      ]);
    });
    list.appendChild(row);
  });
  if (activeDescendantId) {
    list.setAttribute("aria-activedescendant", activeDescendantId);
  } else {
    list.removeAttribute("aria-activedescendant");
  }
}

// ===== Rendering: Empty State (7 Spalten) =====

function renderEmptyState(pane) {
  pane.classList.add("is-empty");
  const root = document.createElement("div");
  root.className = "empty-state";

  const heroIcon = document.createElement("div");
  heroIcon.className = "empty-hero-icon";
  heroIcon.appendChild(createIcon("tagCircle", { size: 58, viewBox: "0 0 24 24" }));

  const copy = document.createElement("div");
  copy.className = "empty-hero-copy";
  const h1 = document.createElement("h1");
  h1.className = "empty-hero-title";
  h1.textContent = t("Tag Explosion");
  const sub = document.createElement("p");
  sub.className = "empty-hero-subtitle";
  sub.textContent = t(
    "Audio-, Bild-, Video-, E-Book-, Dokument-, Playlist- und E-Rechnungs-Dateien oder Ordner hierher ziehen,\num Metadaten anzuzeigen und zu bearbeiten."
  );
  copy.append(h1, sub);

  const grid = document.createElement("div");
  grid.className = "format-grid";
  for (const col of EMPTY_COLUMNS) {
    const colEl = document.createElement("div");
    colEl.className = "format-col";

    const head = document.createElement("div");
    head.className = "format-col-head";
    head.appendChild(createIcon(col.icon, { size: 15 }));
    const titleSpan = document.createElement("span");
    titleSpan.textContent = t(col.title);
    head.appendChild(titleSpan);

    const exts = document.createElement("div");
    exts.className = "format-col-exts";
    exts.textContent = col.exts;

    const tags = document.createElement("div");
    tags.className = "format-col-tags";
    if (col.dynamicCalibre) {
      tags.textContent = appState.calibreAvailable
        ? t("EPUB-OPF · PDF Info/XMP · Calibre (mobi/azw3/fb2)")
        : t("EPUB-OPF · PDF Info/XMP (mobi/azw3/fb2 mit Calibre)");
    } else {
      tags.textContent = t(col.tags);
    }

    colEl.append(head, exts, tags);
    grid.appendChild(colEl);
  }

  root.append(heroIcon, copy, grid);
  pane.appendChild(root);
}

// ===== Rendering: Audio-Einzeleditor (Tags + Technik) =====

function formatAudioSummary(audio) {
  if (!audio) return "";
  const seconds = Math.floor((audio.lengthMilliseconds || 0) / 1000);
  const mins = Math.floor(seconds / 60);
  const secs = String(seconds % 60).padStart(2, "0");
  const channels =
    audio.channels === 1 ? t("Mono") : `${audio.channels} ${t("Kanäle")}`;
  return `${mins}:${secs} · ${audio.bitrateKbps} kbps · ${audio.sampleRateHz} Hz · ${channels}`;
}

function firstPropValue(entry, key) {
  const found = (entry.properties || []).find((p) => p.key === key);
  return found ? found.value : "";
}

function setSinglePropValue(entry, key, value) {
  const props = entry.properties || [];
  const idx = props.findIndex((p) => p.key === key);
  if (value === "") {
    if (idx >= 0) props.splice(idx, 1);
  } else if (idx >= 0) {
    props[idx].value = value;
  } else {
    props.push({ key, value });
  }
  entry.properties = props;
}

function buildCoverToolsItems(entry, hasCover) {
  const path = entry.path;
  const cover = entry.artworks?.[0];
  const mime = (cover?.analysis?.mimeType || cover?.mimeType || "").toLowerCase();
  const extension = {
    "image/jpeg": "jpg", "image/png": "png", "image/gif": "gif",
    "image/webp": "webp", "image/bmp": "bmp", "image/tiff": "tif",
    "image/avif": "avif", "image/heic": "heic",
  }[mime] || "bin";
  const runCover = async (method, params) => {
    try {
      const state = await callEngine(method, {
        path,
        revision: appState.engineState.revision,
        ...params,
      });
      await applyEngineState(state, { reloadEntry: true });
    } catch (error) {
      showToast(String(error));
    }
  };
  return [
    {
      label: t("Bild auswählen …"),
      disabled: entry.readOnly,
      onSelect: async () => {
        if (!invoke) return;
        const picked = await invoke("choose", { purpose: "cover" });
        if (picked?.[0]) await runCover("setCover", { source: picked[0] });
      },
    },
    {
      label: t("Exportieren …"),
      disabled: !hasCover,
      onSelect: async () => {
        if (!invoke) return;
        const dest = await invoke("choose", {
          purpose: "save",
          suggested: `${pathBaseName(path).replace(/\.[^.]+$/, "")}-cover.${extension}`,
        });
        if (dest?.[0]) await runCover("exportCover", { destination: dest[0], index: 0 });
      },
    },
    {
      label: t("Cover entfernen"),
      disabled: entry.readOnly || !hasCover,
      danger: true,
      onSelect: () => runCover("removeCover", { index: 0 }),
    },
    { divider: true },
    { heading: t("Verkleinern auf …") },
    ...[500, 800, 1000, 1200].map((px) => ({
      label: `${px} px`,
      disabled: entry.readOnly || !hasCover,
      onSelect: () => runCover("convertCover", { index: 0, maxPixelSize: px }),
    })),
    { divider: true },
    {
      label: t("Nach JPEG wandeln"),
      disabled: entry.readOnly || !hasCover,
      onSelect: () => runCover("convertCover", { index: 0, format: "jpeg" }),
    },
    {
      label: t("Bild-Metadaten entfernen"),
      disabled: entry.readOnly || !hasCover,
      onSelect: () => runCover("convertCover", { index: 0, stripMetadata: true }),
    },
    { divider: true },
    {
      label: t("Ordner-Cover übernehmen"),
      disabled: entry.readOnly,
      onSelect: () => runCover("folderCover", {}),
    },
  ];
}

function renderAudioTagsTab(scroll, entry) {
  const col = document.createElement("div");
  col.className = "editor-column";

  const writableSet = Array.isArray(entry.writableKeys) ? new Set(entry.writableKeys) : null;
  const isWritable = (key) => !entry.readOnly && (!writableSet || writableSet.has(key));
  const artworks = entry.artworks || [];
  const frontArt = artworks[0] || null;
  const supportsArtwork = !entry.readOnly && !writableSet;

  // 1. Header: CoverWell (180x180) + Dateiinfos & Aktionen
  const header = document.createElement("div");
  header.className = "editor-header";

  const coverWrap = document.createElement("div");
  coverWrap.className = "cover-well-wrap";

  const coverBox = document.createElement("div");
  coverBox.id = "cover-well-box";
  coverBox.className = `cover-well${!supportsArtwork ? " is-readonly" : ""}`;
  if (frontArt && appState.coverDataUrl) {
    const img = document.createElement("img");
    img.src = appState.coverDataUrl;
    img.alt = "Cover";
    coverBox.appendChild(img);
  } else {
    const ph = document.createElement("div");
    ph.className = "cover-placeholder";
    ph.appendChild(
      createIcon(supportsArtwork ? "coverPlaceholder" : "coverBlocked", { size: 32 })
    );
    const phText = document.createElement("div");
    phText.className = "cover-placeholder-text";
    phText.textContent = supportsArtwork
      ? t("Cover hierher\nziehen")
      : t("Kein Cover\nin diesem Format");
    ph.appendChild(phText);
    coverBox.appendChild(ph);
  }

  if (supportsArtwork) {
    coverBox.addEventListener("click", async () => {
      if (!invoke) return;
      const picked = await invoke("choose", { purpose: "cover" });
      if (picked?.[0]) {
        try {
          const state = await callEngine("setCover", {
            path: entry.path,
            source: picked[0],
            revision: appState.engineState.revision,
          });
          await applyEngineState(state, { reloadEntry: true });
        } catch (error) {
          showToast(String(error));
        }
      }
    });
    coverBox.addEventListener("contextmenu", (ev) => {
      ev.preventDefault();
      openPopover(coverBox, buildCoverToolsItems(entry, Boolean(frontArt)));
    });
  }
  coverWrap.appendChild(coverBox);

  const metaRow = document.createElement("div");
  metaRow.className = "cover-meta-row";
  if (frontArt) {
    const infoLines = document.createElement("div");
    infoLines.className = "cover-info-lines";
    const summary = document.createElement("div");
    summary.className = "cover-summary";
    const extraCount = artworks.length - 1;
    summary.textContent =
      (frontArt.summary || "") + (extraCount > 0 ? ` · +${extraCount} ${t("weitere")}` : "");
    infoLines.appendChild(summary);

    if (Array.isArray(frontArt.issues) && frontArt.issues.length > 0) {
      const issues = document.createElement("div");
      issues.className = "cover-issues";
      issues.appendChild(createIcon("warning", { size: 12 }));
      const span = document.createElement("span");
      span.textContent = frontArt.issues.join(", ");
      issues.appendChild(span);
      infoLines.appendChild(issues);
    }
    metaRow.appendChild(infoLines);
  }

  if (supportsArtwork || frontArt) {
    const gearBtn = document.createElement("button");
    gearBtn.type = "button";
    gearBtn.className = "icon-plain-btn";
    gearBtn.title = t("Cover-Werkzeuge");
    gearBtn.appendChild(createIcon("gear", { size: 14 }));
    gearBtn.addEventListener("click", (ev) => {
      ev.stopPropagation();
      openPopover(gearBtn, buildCoverToolsItems(entry, Boolean(frontArt)));
    });
    metaRow.appendChild(gearBtn);
  }
  coverWrap.appendChild(metaRow);
  header.appendChild(coverWrap);

  const infoCol = document.createElement("div");
  infoCol.className = "header-info";
  const fileHeading = document.createElement("h2");
  fileHeading.className = "header-filename";
  fileHeading.textContent = pathBaseName(entry.path);

  const folderText = document.createElement("div");
  folderText.className = "header-folder";
  folderText.textContent = pathDirName(entry.path);
  infoCol.append(fileHeading, folderText);

  if (entry.audio) {
    const audioLine = document.createElement("div");
    audioLine.className = "header-audio-summary";
    audioLine.textContent = formatAudioSummary(entry.audio);
    infoCol.appendChild(audioLine);
  }

  const actionsRow1 = document.createElement("div");
  actionsRow1.className = "header-actions";
  if (entry.supportsFilenamePatterns) {
    const fnBtn = document.createElement("button");
    fnBtn.type = "button";
    fnBtn.className = "link-menu-btn";
    fnBtn.append(createIcon("filename", { size: 14 }));
    const lbl = document.createElement("span");
    lbl.textContent = t("Dateiname");
    fnBtn.append(lbl, createIcon("chevronDown", { size: 11 }));
    fnBtn.addEventListener("click", (ev) => {
      ev.stopPropagation();
      openPopover(fnBtn, [
        {
          label: t("Aus Dateiname übernehmen …"),
          onSelect: () => openFilenameDialog("parse", buildUiContext()),
        },
        {
          label: t("Nach Muster umbenennen …"),
          onSelect: () => openFilenameDialog("rename", buildUiContext()),
        },
      ]);
    });
    actionsRow1.appendChild(fnBtn);
  }

  const lookupBtn = document.createElement("button");
  lookupBtn.type = "button";
  lookupBtn.className = "pill-btn";
  lookupBtn.append(createIcon("globe", { size: 13 }));
  const lookupLbl = document.createElement("span");
  lookupLbl.textContent = t("Online nachschlagen …");
  lookupBtn.appendChild(lookupLbl);
  lookupBtn.addEventListener("click", () => buildUiContext().openLookupDialog());
  actionsRow1.appendChild(lookupBtn);
  infoCol.appendChild(actionsRow1);

  const actionsRow2 = document.createElement("div");
  actionsRow2.className = "header-actions-row2";
  const histBtn = document.createElement("button");
  histBtn.type = "button";
  histBtn.className = "pill-btn";
  histBtn.append(createIcon("history", { size: 13 }));
  const histLbl = document.createElement("span");
  histLbl.textContent = t("Versionen …");
  histBtn.appendChild(histLbl);
  histBtn.addEventListener("click", () => buildUiContext().openHistoryDialog(entry.path));
  actionsRow2.appendChild(histBtn);

  const rulesBtn = document.createElement("button");
  rulesBtn.type = "button";
  rulesBtn.className = "pill-btn";
  rulesBtn.textContent = t("Regeln …");
  rulesBtn.addEventListener("click", () => buildUiContext().openRulesDialog());
  actionsRow2.appendChild(rulesBtn);
  infoCol.appendChild(actionsRow2);

  header.appendChild(infoCol);
  col.appendChild(header);

  if (entry.readOnly) {
    const banner = document.createElement("div");
    banner.className = "notice-banner is-warning";
    banner.appendChild(createIcon("lock", { size: 15 }));
    const txt = document.createElement("span");
    txt.textContent = t(
      "Diese Datei ist schreibgeschützt — Änderungen können nicht gespeichert werden."
    );
    banner.appendChild(txt);
    col.appendChild(banner);
  }
  if (writableSet) {
    const banner = document.createElement("div");
    banner.className = "notice-banner is-info";
    banner.appendChild(createIcon("info", { size: 15 }));
    const txt = document.createElement("span");
    txt.textContent = t(
      "Tracker-Modul: Dieses Format speichert nur Titel und Kommentar (Sample-Namen); die übrigen Felder sind gesperrt."
    );
    banner.appendChild(txt);
    col.appendChild(banner);
  }

  // 2. Primärfelder GroupBox ("Tags")
  const primarySection = document.createElement("section");
  primarySection.className = "group-section";
  const primaryTitle = document.createElement("div");
  primaryTitle.className = "group-title";
  primaryTitle.textContent = t("Tags");
  const primaryBox = document.createElement("div");
  primaryBox.className = "group-box";

  const grid = document.createElement("div");
  grid.className = "primary-grid";

  for (const field of PRIMARY_FIELDS) {
    const label = document.createElement("label");
    label.className = "field-label";
    label.textContent = t(field.label);
    const inputId = `field-${field.key}`;
    label.htmlFor = inputId;

    const control = document.createElement("div");
    control.className = "field-control";

    const input = document.createElement("input");
    input.id = inputId;
    input.type = "text";
    input.className = "text-input";
    input.value = firstPropValue(entry, field.key);
    input.disabled = !isWritable(field.key);
    input.addEventListener("input", () => {
      queueAudioEdit((e) => setSinglePropValue(e, field.key, input.value));
    });

    const copyBtn = document.createElement("button");
    copyBtn.type = "button";
    copyBtn.className = "copy-field-btn";
    copyBtn.disabled = !isWritable(field.key);
    copyBtn.title = t("Aus anderem Feld kopieren");
    copyBtn.append(createIcon("copyField", { size: 14 }), createIcon("chevronDown", { size: 10 }));
    copyBtn.addEventListener("click", (ev) => {
      ev.stopPropagation();
      const nonEmptySources = PRIMARY_FIELDS.filter(
        (src) => src.key !== field.key && firstPropValue(entry, src.key) !== ""
      );
      const items =
        nonEmptySources.length > 0
          ? nonEmptySources.map((src) => ({
              label: `${t(src.label)} (${firstPropValue(entry, src.key).slice(0, 26)})`,
              onSelect: async () => {
                try {
                  const state = await callEngine("copyField", {
                    paths: [entry.path],
                    source: src.key,
                    target: field.key,
                    revision: appState.engineState.revision,
                  });
                  await applyEngineState(state, { reloadEntry: true });
                } catch (error) {
                  showToast(String(error));
                }
              },
            }))
          : [{ label: t("Keine weiteren Felder"), disabled: true }];
      openPopover(copyBtn, items, { alignRight: true });
    });

    control.append(input, copyBtn);
    grid.append(label, control);
  }
  primaryBox.appendChild(grid);
  primarySection.append(primaryTitle, primaryBox);
  col.appendChild(primarySection);

  // 3. Weitere Felder GroupBox
  const sectionKeys = new Set(PRIMARY_FIELDS.map((f) => f.key));
  if (!entry.readOnly && entry.supportsLyrics) {
    sectionKeys.add("LYRICS");
    sectionKeys.add("UNSYNCEDLYRICS");
  }
  if (!entry.readOnly && entry.supportsLoudness && Array.isArray(entry.loudnessKeys)) {
    for (const k of entry.loudnessKeys) sectionKeys.add(k);
  }
  if (!entry.readOnly && entry.supportsPodcast && Array.isArray(entry.podcastKeys)) {
    for (const k of entry.podcastKeys) sectionKeys.add(k);
  }

  const extraIndices = [];
  (entry.properties || []).forEach((prop, idx) => {
    if (!sectionKeys.has(prop.key)) extraIndices.push(idx);
  });

  const extraSection = document.createElement("section");
  extraSection.className = "group-section";
  const extraTitle = document.createElement("div");
  extraTitle.className = "group-title";
  extraTitle.textContent = t("Weitere Felder");
  const extraBox = document.createElement("div");
  extraBox.className = "group-box";

  if (extraIndices.length === 0) {
    const emptyNote = document.createElement("div");
    emptyNote.className = "muted-note";
    emptyNote.textContent = t("Keine weiteren Felder");
    extraBox.appendChild(emptyNote);
  } else {
    for (const idx of extraIndices) {
      // Stabile Objektidentität statt Array-Index: Leeren eines Primärfelds verschiebt
      // nachfolgende Indizes in entry.properties, darf aber niemals das falsche Zusatzfeld treffen.
      const prop = entry.properties[idx];
      const row = document.createElement("div");
      row.className = "extra-row";

      const keyIn = document.createElement("input");
      keyIn.type = "text";
      keyIn.className = "text-input is-mono extra-key-input";
      keyIn.placeholder = t("FELD");
      keyIn.setAttribute("aria-label", t("Feldname"));
      keyIn.value = prop.key;
      keyIn.disabled = entry.readOnly || Boolean(writableSet);
      keyIn.addEventListener("input", () => {
        queueAudioEdit((e) => {
          const curIdx = (e.properties || []).indexOf(prop);
          if (curIdx >= 0) e.properties[curIdx].key = keyIn.value.toUpperCase();
        });
      });

      const valIn = document.createElement("input");
      valIn.type = "text";
      valIn.className = "text-input extra-val-input";
      valIn.placeholder = t("Wert");
      valIn.setAttribute("aria-label", t("Feldwert"));
      valIn.value = prop.value;
      valIn.disabled = entry.readOnly || Boolean(writableSet);
      valIn.addEventListener("input", () => {
        queueAudioEdit((e) => {
          const curIdx = (e.properties || []).indexOf(prop);
          if (curIdx >= 0) e.properties[curIdx].value = valIn.value;
        });
      });

      const delBtn = document.createElement("button");
      delBtn.type = "button";
      delBtn.className = "icon-plain-btn";
      delBtn.disabled = entry.readOnly || Boolean(writableSet);
      delBtn.title = t("Feld entfernen");
      delBtn.setAttribute("aria-label", t("Feld entfernen"));
      delBtn.appendChild(createIcon("minusCircle", { size: 16 }));
      delBtn.addEventListener("click", () => {
        queueAudioEdit(
          (e) => {
            const curIdx = (e.properties || []).indexOf(prop);
            if (curIdx >= 0) e.properties.splice(curIdx, 1);
          },
          { rerender: true }
        );
      });

      row.append(keyIn, valIn, delBtn);
      extraBox.appendChild(row);
    }
  }

  if (!entry.readOnly && !writableSet) {
    const footer = document.createElement("div");
    footer.className = "extra-footer";
    const addBtn = document.createElement("button");
    addBtn.type = "button";
    addBtn.className = "pill-btn";
    addBtn.appendChild(createIcon("plusCircle", { size: 13 }));
    const addSpan = document.createElement("span");
    addSpan.textContent = t("Feld hinzufügen");
    addBtn.appendChild(addSpan);
    addBtn.addEventListener("click", (ev) => {
      ev.stopPropagation();
      const existing = new Set((entry.properties || []).map((p) => p.key));
      const suggestions = SUGGESTED_EXTRA_KEYS.filter((k) => !existing.has(k));
      openPopover(addBtn, [
        {
          label: `${t("Feld hinzufügen")} …`,
          onSelect: () =>
            queueAudioEdit(
              (e) => {
                e.properties.push({ key: "CUSTOM", value: "" });
              },
              { rerender: true }
            ),
        },
        { divider: true },
        ...suggestions.map((key) => ({
          label: key,
          onSelect: () =>
            queueAudioEdit(
              (e) => {
                e.properties.push({ key, value: "" });
              },
              { rerender: true }
            ),
        })),
      ]);
    });
    footer.appendChild(addBtn);
    extraBox.appendChild(footer);
  }

  extraSection.append(extraTitle, extraBox);
  col.appendChild(extraSection);

  // 4. Erweiterte Audio-Abschnitte (Lyrics+LRC, Loudness, Podcast, Kapitel-Editor, Video-NFO)
  renderAudioExtendedSections(col, entry, buildUiContext());

  // 5. Tag-Schichten (Swift TagLayer: kind, version, present, strippable, fields)
  if (Array.isArray(entry.layers) && entry.layers.length > 0) {
    const presentLayers = entry.layers.filter((l) => l.present !== false);
    if (presentLayers.length > 0) {
      const sec = document.createElement("section");
      sec.className = "group-section";
      const title = document.createElement("div");
      title.className = "group-title";
      title.textContent = t("Tag-Schichten");
      const box = document.createElement("div");
      box.className = "group-box";
      const formatLayerName = (l) => {
        if (l.kind === "id3v1") return "ID3v1";
        if (l.kind === "id3v2") return l.version ? `ID3v2.${l.version}` : "ID3v2";
        if (l.kind === "ape") return l.version ? `APEv${l.version}` : "APE";
        if (l.kind === "info") return "RIFF INFO";
        if (l.kind === "vorbis") return "Vorbis";
        return l.name || l.kind || String(l);
      };
      const isEntryDirty = Boolean(
        appState.engineState.selectionDirty ||
          entry.dirty ||
          appState.engineState.entries?.find((e) => e.path === entry.path)?.dirty
      );
      for (const layer of presentLayers) {
        const row = document.createElement("div");
        row.className = "layer-row";
        const lbl = document.createElement("span");
        const countSuffix =
          Array.isArray(layer.fields) && layer.fields.length > 0
            ? ` (${layer.fields.length})`
            : "";
        lbl.textContent = `${formatLayerName(layer)}${countSuffix}`;
        row.appendChild(lbl);
        if (layer.strippable && !entry.readOnly) {
          const stripBtn = document.createElement("button");
          stripBtn.type = "button";
          stripBtn.className = "pill-btn";
          stripBtn.setAttribute("data-strip-layer-path", entry.path);
          stripBtn.disabled = isEntryDirty;
          stripBtn.title = isEntryDirty
            ? t("Bitte zuerst ungespeicherte Änderungen speichern oder verwerfen.")
            : t("Tag-Schicht entfernen");
          stripBtn.textContent = t("Entfernen");
          stripBtn.addEventListener("click", async () => {
            try {
              await flushEdits();
            } catch (error) {
              showToast(String(error));
              return;
            }
            const dirtyNow = Boolean(
              appState.engineState.selectionDirty ||
                appState.engineState.entries?.find((e) => e.path === entry.path)?.dirty
            );
            if (dirtyNow) {
              showToast(t("Bitte zuerst ungespeicherte Änderungen speichern oder verwerfen."));
              return;
            }
            if (
              !window.confirm(
                `${formatLayerName(layer)} ${t("aus dieser Datei dauerhaft entfernen? Die Datei wird vorher gesichert.")}`
              )
            ) {
              return;
            }
            try {
              const state = await callEngine("stripLayer", {
                path: entry.path,
                layer: layer.kind,
                revision: appState.engineState.revision,
              });
              await applyEngineState(state, { reloadEntry: true });
            } catch (error) {
              showToast(String(error));
            }
          });
          row.appendChild(stripBtn);
        }
        box.appendChild(row);
      }
      sec.append(title, box);
      col.appendChild(sec);
    }
  }

  scroll.appendChild(col);
}

function renderTechnikTab(scroll) {
  const col = document.createElement("div");
  col.className = "editor-column";

  if (appState.mediaInfoLoading) {
    const note = document.createElement("div");
    note.className = "muted-note";
    note.textContent = t("MediaInfo wird geladen …");
    col.appendChild(note);
    scroll.appendChild(col);
    return;
  }

  const info = appState.mediaInfo;
  if (!info || info.error) {
    const banner = document.createElement("div");
    banner.className = "notice-banner is-info";
    banner.textContent = info?.error || t("MediaInfo ist nicht verfügbar.");
    col.appendChild(banner);
    scroll.appendChild(col);
    return;
  }

  const tracks = Array.isArray(info.tracks) ? info.tracks : [];
  if (tracks.length === 0) {
    const banner = document.createElement("div");
    banner.className = "notice-banner is-info";
    banner.textContent = t("MediaInfo ist nicht verfügbar.");
    col.appendChild(banner);
  } else {
    for (const track of tracks) {
      const sec = document.createElement("section");
      sec.className = "group-section";
      const title = document.createElement("div");
      title.className = "group-title";
      title.textContent = track.title || track.type || "Track";
      const box = document.createElement("div");
      box.className = "group-box";
      const grid = document.createElement("div");
      grid.className = "mediainfo-grid";
      for (const field of track.fields || []) {
        const k = document.createElement("div");
        k.className = "mediainfo-key";
        k.textContent = field.label || field.key || "";
        const v = document.createElement("div");
        v.className = "mediainfo-val";
        v.textContent = field.value || "";
        grid.append(k, v);
      }
      box.appendChild(grid);
      sec.append(title, box);
      col.appendChild(sec);
    }
  }
  scroll.appendChild(col);
}

function renderDetailPane() {
  const pane = document.getElementById("detail-pane");
  // Vor jedem Neuaufbau den Batch-Render-Token invalidieren, damit verspätete
  // batchInfo-/mixed_selection-Antworten niemals einen Einzeleditor überschreiben.
  delete pane.dataset.batchRenderToken;
  appState.pendingBatchFlusher = null;
  pane.innerHTML = "";
  const st = appState.engineState;
  const selected = st.selection || [];

  if (selected.length === 0) {
    inspector.close();
    renderEmptyState(pane);
    return;
  }

  pane.classList.remove("is-empty");

  if (selected.length > 1) {
    inspector.close();
    const entriesMap = new Map((st.entries || []).map((e) => [e.path, e]));
    const selectedEntries = selected.map((p) => entriesMap.get(p)).filter(Boolean);
    renderBatchEditor(pane, selectedEntries, buildUiContext());
    return;
  }

  const entry = appState.activeEntry;
  if (!entry) {
    if (appState.activeEntryLoadError?.path === selected[0]) {
      const targetPath = selected[0];
      const col = document.createElement("div");
      col.className = "editor-column";
      const banner = document.createElement("div");
      banner.className = "notice-banner is-danger";
      banner.textContent = `${t("Eintrag konnte nicht geladen werden")}: ${appState.activeEntryLoadError.message}`;
      const retryBtn = document.createElement("button");
      retryBtn.type = "button";
      retryBtn.className = "pill-btn";
      retryBtn.textContent = t("Erneut laden");
      retryBtn.addEventListener("click", () => {
        appState.activeEntryLoadError = null;
        loadActiveEntry(targetPath, {
          allowReplaceInvalid: true,
          expectedGeneration: appState.editGeneration,
        });
      });
      col.append(banner, retryBtn);
      pane.appendChild(col);
    }
    return;
  }

  if (entry.detectedFormat?.hasExtensionMismatch) {
    const mismatch = document.createElement("div");
    mismatch.className = "notice-banner is-info mismatch-banner";
    mismatch.appendChild(createIcon("lock", { size: 15 }));
    const txt = document.createElement("span");
    txt.textContent = t(
      "Schreibgeschützt: Die Dateiendung fehlt oder passt nicht zum Inhalt."
    );
    mismatch.appendChild(txt);
    pane.appendChild(mismatch);
  }

  // Inhaltsbasierter Inspektor (entweder Dateiart `inspector` oder per Toolbar-Toggle)
  if (entry.kind === "inspector" || appState.inspectorPath === entry.path) {
    const scroll = document.createElement("div");
    scroll.className = "editor-scroll";
    pane.appendChild(scroll);
    inspector.open(scroll, entry.path, false);
    return;
  }

  inspector.close();
  const ctx = buildUiContext();

  switch (entry.kind) {
    case "image":
      renderImageEditor(pane, entry, ctx);
      return;
    case "ebook":
      renderEbookEditor(pane, entry, ctx);
      return;
    case "document":
      renderDocumentEditor(pane, entry, ctx);
      return;
    case "sidecar":
      renderSidecarEditor(pane, entry, ctx);
      return;
    case "playlist":
      renderPlaylistEditor(pane, entry, ctx);
      return;
    case "invoice":
      renderInvoiceView(pane, entry, ctx);
      return;
    default:
      break;
  }

  // Audio/Video Einzeleditor: Segmented Control (Tags | Technik)
  const tabsBar = document.createElement("div");
  tabsBar.className = "editor-tabs-bar";
  const segmented = document.createElement("div");
  segmented.className = "segmented";
  segmented.setAttribute("role", "tablist");

  for (const [id, label] of [
    ["tags", t("Tags")],
    ["technik", t("Technik")],
  ]) {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = `segmented-btn${appState.activeTab === id ? " is-active" : ""}`;
    btn.setAttribute("role", "tab");
    btn.setAttribute("aria-selected", appState.activeTab === id ? "true" : "false");
    btn.textContent = label;
    btn.addEventListener("click", () => {
      if (appState.activeTab === id) return;
      if (hasInvalidEditorInput()) {
        showToast(t("Ungültige Kapitelzeit. Bitte korrigieren oder verwerfen."));
        return;
      }
      appState.activeTab = id;
      if (id === "technik") {
        loadMediaInfo(entry.path);
      } else {
        renderDetailPane();
      }
    });
    segmented.appendChild(btn);
  }
  tabsBar.appendChild(segmented);
  pane.appendChild(tabsBar);

  const scroll = document.createElement("div");
  scroll.className = "editor-scroll";
  if (appState.activeTab === "technik") {
    renderTechnikTab(scroll);
  } else {
    renderAudioTagsTab(scroll, entry);
  }
  pane.appendChild(scroll);
}

function renderChromeAndSidebar() {
  renderToolbar();
  renderAltMenubar();
  renderSidebar();
  // P3: Entfernen-Buttons für Tag-Schichten nach jeder Bearbeitung live synchronisieren
  // (inkl. selectionDirty für ausgefilterte Einzeldateien und aktuellem Tooltip).
  document.querySelectorAll("[data-strip-layer-path]").forEach((btn) => {
    const p = btn.getAttribute("data-strip-layer-path");
    const dirtyNow = Boolean(
      appState.engineState.selectionDirty ||
        appState.engineState.entries?.find((e) => e.path === p)?.dirty
    );
    btn.disabled = dirtyNow;
    btn.title = dirtyNow
      ? t("Bitte zuerst ungespeicherte Änderungen speichern oder verwerfen.")
      : t("Tag-Schicht entfernen");
  });
}

function renderAll() {
  renderChromeAndSidebar();
  renderDetailPane();
}

// ===== Aktionen & Tastenkürzel =====

async function handleMenuAction(action) {
  if (!invoke || hasOpenModal()) return;
  switch (action) {
    case "new":
      await flushEdits().catch(() => {});
      await invoke("new_window", {});
      break;
    case "close":
    case "quit":
      await handleCloseRequest();
      break;
    case "open": {
      const paths = await invoke("choose", { purpose: "files" });
      await openFiles(paths);
      break;
    }
    case "folder": {
      const paths = await invoke("choose", { purpose: "folder" });
      await openFiles(paths);
      break;
    }
    case "save":
      await saveSelected();
      break;
    case "saveAll":
      await saveAll();
      break;
    case "revert":
      await revertSelected();
      break;
    case "history": {
      const target = appState.activeEntryPath || appState.engineState.selection?.[0];
      if (target) {
        await buildUiContext().openHistoryDialog(target);
      }
      break;
    }
    case "settings":
      openSettingsDialog(buildUiContext());
      break;
    case "updates":
      openUpdateDialog(buildUiContext());
      break;
    default:
      break;
  }
}

function toggleInspectorForCurrent() {
  const entry = appState.activeEntry;
  if (!entry || entry.kind === "inspector") return;
  if (hasInvalidEditorInput()) {
    showToast(t("Ungültige Kapitelzeit. Bitte korrigieren oder verwerfen."));
    return;
  }
  appState.inspectorPath = appState.inspectorPath === entry.path ? null : entry.path;
  renderAll();
}

function bindStaticControls() {
  document.getElementById("btn-sidebar").addEventListener("click", () => {
    appState.sidebarVisible = !appState.sidebarVisible;
    renderChromeAndSidebar();
  });

  document.getElementById("btn-open").addEventListener("click", () => handleMenuAction("open"));
  document.getElementById("btn-inspector").addEventListener("click", toggleInspectorForCurrent);
  document.getElementById("btn-save").addEventListener("click", saveSelected);
  document.getElementById("btn-save-all").addEventListener("click", saveAll);
  document.getElementById("btn-batch-results").addEventListener("click", () => {
    const results = appState.engineState.batch || [];
    if (results.length) openBatchResultsDialog(results, buildUiContext());
  });
  document.getElementById("btn-check").addEventListener("click", () => {
    buildUiContext().openLibraryCheckDialog();
  });
  document.getElementById("btn-cancel-op").addEventListener("click", () => {
    callEngine("cancel", {}).catch(() => {});
  });

  const btnMenu = document.getElementById("btn-menu");
  btnMenu.addEventListener("click", (ev) => {
    ev.stopPropagation();
    openPopover(
      btnMenu,
      [
        ...buildFileMenuItems(),
        { divider: true },
        ...buildEditMenuItems(),
        { divider: true },
        ...buildViewMenuItems(),
      ],
      { alignRight: true }
    );
  });

  // Native Windows Caption-Buttons
  document.getElementById("btn-win-min").addEventListener("click", () => {
    invoke?.("window_minimize").catch(() => {});
  });
  document.getElementById("btn-win-max").addEventListener("click", async () => {
    try {
      const max = await invoke?.("window_toggle_maximize");
      appState.maximized = Boolean(max);
      renderToolbar();
    } catch {
      // Ignorieren
    }
  });
  document.getElementById("btn-win-close").addEventListener("click", handleCloseRequest);

  document.getElementById("toolbar-drag").addEventListener("dblclick", async () => {
    try {
      const max = await invoke?.("window_toggle_maximize");
      appState.maximized = Boolean(max);
      renderToolbar();
    } catch {
      // Ignorieren
    }
  });

  // Seitenleisten-Filter
  let searchTimer = null;
  document.getElementById("sidebar-search").addEventListener("input", (ev) => {
    appState.filter.search = ev.target.value;
    clearTimeout(searchTimer);
    searchTimer = setTimeout(applyFilter, 120);
  });
  document.getElementById("sidebar-kind").addEventListener("change", (ev) => {
    appState.filter.kind = ev.target.value;
    applyFilter();
  });
  document.getElementById("sidebar-sort").addEventListener("change", (ev) => {
    appState.filter.sort = ev.target.value;
    applyFilter();
  });
  document.getElementById("filter-dirty").addEventListener("change", (ev) => {
    appState.filter.dirtyOnly = ev.target.checked;
    applyFilter();
  });
  document.getElementById("filter-errors").addEventListener("change", (ev) => {
    appState.filter.errorsOnly = ev.target.checked;
    applyFilter();
  });

  // Tastaturnavigation in der Dateiliste (ArrowUp / ArrowDown)
  document.getElementById("file-list").addEventListener("keydown", (ev) => {
    const entries = appState.engineState.entries || [];
    if (!entries.length) return;
    const current = appState.engineState.selection?.[0];
    const idx = entries.findIndex((e) => e.path === current);
    if (ev.key === "ArrowDown") {
      ev.preventDefault();
      const next = entries[Math.min(entries.length - 1, idx + 1)];
      if (next) selectPaths([next.path]);
    } else if (ev.key === "ArrowUp") {
      ev.preventDefault();
      const prev = entries[Math.max(0, idx - 1)];
      if (prev) selectPaths([prev.path]);
    }
  });

  document.addEventListener("click", (ev) => {
    const pop = document.getElementById("menu-popover");
    if (pop && !pop.hidden && !pop.contains(ev.target)) {
      closePopover();
    }
  });
}

function registerKeyboardShortcuts() {
  let altAlone = false;
  window.addEventListener("keydown", (event) => {
    if (hasOpenModal()) {
      altAlone = false;
      return;
    }

    if (event.key === "Alt" && !event.ctrlKey && !event.shiftKey && !event.metaKey) {
      altAlone = true;
      return;
    }
    altAlone = false;

    if (event.key === "Escape") {
      closePopover();
      if (appState.altMenuOpen) {
        appState.altMenuOpen = false;
        renderAltMenubar();
      }
      return;
    }

    if (event.ctrlKey && !event.metaKey) {
      const key = event.key.toLowerCase();
      if (key === "o" && !event.shiftKey && !event.altKey) {
        event.preventDefault();
        handleMenuAction("open");
      } else if (key === "o" && event.shiftKey && !event.altKey) {
        event.preventDefault();
        handleMenuAction("folder");
      } else if (key === "s" && (event.shiftKey || event.altKey)) {
        event.preventDefault();
        saveAll();
      } else if (key === "s" && !event.shiftKey && !event.altKey) {
        event.preventDefault();
        saveSelected();
      } else if (key === "w" && !event.shiftKey && !event.altKey) {
        event.preventDefault();
        handleCloseRequest();
      } else if (key === "n" && !event.shiftKey && !event.altKey) {
        event.preventDefault();
        handleMenuAction("new");
      } else if (key === "i" && !event.shiftKey && !event.altKey) {
        event.preventDefault();
        toggleInspectorForCurrent();
      } else if (key === "," && !event.shiftKey && !event.altKey) {
        event.preventDefault();
        openSettingsDialog(buildUiContext());
      } else if (key === "f" && !event.shiftKey && !event.altKey) {
        event.preventDefault();
        if (!appState.sidebarVisible) {
          appState.sidebarVisible = true;
          renderChromeAndSidebar();
        }
        document.getElementById("sidebar-search")?.focus();
      } else if (key === "a" && !event.shiftKey && !event.altKey) {
        const tag = document.activeElement?.tagName;
        if (tag !== "INPUT" && tag !== "TEXTAREA") {
          event.preventDefault();
          const allPaths = (appState.engineState.entries || []).map((e) => e.path);
          if (allPaths.length) selectPaths(allPaths);
        }
      } else if (event.key === "\\") {
        event.preventDefault();
        appState.sidebarVisible = !appState.sidebarVisible;
        renderChromeAndSidebar();
      }
    }
  });

  window.addEventListener("keyup", (event) => {
    if (hasOpenModal()) {
      altAlone = false;
      return;
    }
    if (event.key === "Alt" && altAlone) {
      altAlone = false;
      appState.altMenuOpen = !appState.altMenuOpen;
      closePopover();
      renderAltMenubar();
    }
  });
}

// ===== Startsequenz =====

async function init() {
  bindStaticControls();
  registerKeyboardShortcuts();

  const mediaDark = window.matchMedia?.("(prefers-color-scheme: dark)");
  if (mediaDark?.matches) {
    document.documentElement.dataset.theme = "dark";
    appState.theme = "dark";
  }

  // Listener zwingend VOR `hello` registrieren (P5-Sicherheitsinvariante:
  // Fenster bleibt auch bei hängender/fehlgeschlagener Engine sofort schließbar).
  if (listen) {
    await listen("request-close", handleCloseRequest);
    await listen("open-files", (event) => openFiles(event.payload));
    await listen("drop-files", (event) => openFiles(event.payload));
    await listen("drop-hover", (event) => {
      const overlay = document.getElementById("drop-overlay");
      if (overlay) overlay.hidden = !event.payload;
    });
    await listen("window-maximized", (event) => {
      appState.maximized = Boolean(event.payload);
      renderToolbar();
    });
    await listen("menu-action", (event) => handleMenuAction(event.payload));
  }

  if (invoke) {
    try {
      const opts = await invoke("ui_startup_options");
      if (opts?.locale) setLocale(opts.locale);
      if (opts?.theme) await applyTheme(opts.theme);
      appState.maximized = Boolean(opts?.maximized);
      if (!opts?.themeOverride && mediaDark?.addEventListener) {
        mediaDark.addEventListener("change", (ev) => {
          applyTheme(ev.matches ? "dark" : "light");
        });
      }
    } catch {
      // Fallback auf Default
    }
  }

  renderAll();

  if (!invoke) return;

  try {
    await callEngine("hello", {});
    try {
      const tools = await callEngine("tools", {});
      appState.calibreAvailable = Boolean(tools?.Calibre);
      renderDetailPane();
    } catch {
      // Optional
    }
    const initial = await invoke("startup_files");
    if (Array.isArray(initial) && initial.length > 0) {
      await openFiles(initial);
    } else {
      const st = await callEngine("state", {});
      await applyEngineState(st, { reloadEntry: false });
    }
  } catch (error) {
    showToast(String(error), 6000);
  }
}

init();
