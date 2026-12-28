// Alle Einzel-Editoren & Read-only-Ansichten für Tag Explosion Windows (P7):
// - Audio/Video-Zusatzabschnitte (Loudness, Podcast, Kapitel-Editor, Lyrics+LRC, Video-NFO)
// - Bilder (ImageEditorView inkl. RAW/XMP-Sidecar, Bewertung, Alle EXIF/IPTC/XMP-Tags)
// - E-Books (EbookEditorView inkl. Cover & eingebettetem ZUGFeRD-/Factur-X-Rechnungs-Tab)
// - Dokumente (DocumentEditorView: OOXML, ODF, CBZ, Markdown)
// - Sidecars (SidecarEditorView: Kodi/Jellyfin NFO, SRT/VTT inkl. Zeitversatz)
// - Playlists & Cue-Sheets (PlaylistEditorView inkl. Export-Menü)
// - E-Rechnungen & lokale KoSIT-/veraPDF-Validierung (InvoiceView + InvoiceValidationView)

import {
  el,
  formatDurationMs,
  groupBox,
  joinCommaList,
  parseDurationToMs,
  pathBaseName,
  pathDirName,
  safeImageDataUrl,
  splitCommaList,
  uniqueId,
} from "./dom.js";
import { createIcon } from "./icons.js";

function formatChapterTimeMs(ms) {
  const n = Math.max(0, Math.round(Number(ms) || 0));
  const rem = n % 1000;
  const base = formatDurationMs(n);
  return rem ? `${base}.${String(rem).padStart(3, "0")}` : base;
}

function labeledRow(grid, labelText, control) {
  const id = control.id || uniqueId("fld");
  control.id = id;
  grid.append(el("label", { class: "field-label", for: id }, labelText), control);
}

const LOUDNESS_LABELS = {
  REPLAYGAIN_TRACK_GAIN: "Track Gain",
  REPLAYGAIN_TRACK_PEAK: "Track Peak",
  REPLAYGAIN_ALBUM_GAIN: "Album Gain",
  REPLAYGAIN_ALBUM_PEAK: "Album Peak",
  R128_TRACK_GAIN: "R128 Track Gain",
  R128_ALBUM_GAIN: "R128 Album Gain",
};

const PODCAST_LABELS = {
  PODCAST: "Podcast",
  PODCASTURL: "Feed-URL",
  PODCASTID: "Episoden-ID",
  PODCASTDESC: "Beschreibung",
  PODCASTCATEGORY: "Kategorie",
  PODCASTKEYWORDS: "Schlagwörter",
  RELEASETIME: "Veröffentlicht",
};

function firstProp(entry, key) {
  const found = (entry.properties || []).find((p) => p.key === key);
  return found ? found.value : "";
}

function setSingleProp(entry, key, value) {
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

// ===== 1. Audio-Zusatzabschnitte (Loudness, Podcast, Kapitel-Editor, LRC, Video-NFO) =====

export function renderAudioExtendedSections(col, entry, ctx) {
  const { t, queueAudioEdit, callEngine, invoke, applyEngineState, getRevision, showToast } = ctx;

  // 1a. Lyrics + Sprache + LRC Import/Export
  if (!entry.readOnly && entry.supportsLyrics) {
    const langInput = el("input", {
      type: "text",
      class: "text-input is-mono",
      value: entry.lyricsLanguage || "und",
      maxlength: "3",
      placeholder: "und",
      oninput: () =>
        queueAudioEdit((e) => {
          e.lyricsLanguage = langInput.value.trim() || "und";
        }),
    });
    const ta = el("textarea", {
      class: "text-area",
      value: firstProp(entry, "LYRICS") || firstProp(entry, "UNSYNCEDLYRICS"),
      oninput: () => queueAudioEdit((e) => setSingleProp(e, "LYRICS", ta.value)),
    });
    const actions = [];
    if (entry.supportsSyncedLyrics) {
      actions.push(
        el(
          "button",
          {
            type: "button",
            class: "pill-btn",
            onclick: async () => {
              const picked = await invoke?.("choose", { purpose: "files" });
              if (!picked?.[0]) return;
              try {
                const state = await callEngine("importLRC", {
                  path: entry.path,
                  source: picked[0],
                  revision: getRevision(),
                });
                await applyEngineState(state, { reloadEntry: true });
              } catch (err) {
                showToast(String(err));
              }
            },
          },
          t("LRC importieren …")
        )
      );
      if (Array.isArray(entry.syncedLyrics) && entry.syncedLyrics.length > 0) {
        actions.push(
          el(
            "button",
            {
              type: "button",
              class: "pill-btn",
              onclick: async () => {
                const dest = await invoke?.("choose", {
                  purpose: "save",
                  suggested: `${pathBaseName(entry.path).replace(/\.[^.]+$/, "")}.lrc`,
                });
                if (!dest?.[0]) return;
                try {
                  const state = await callEngine("exportLRC", {
                    path: entry.path,
                    destination: dest[0],
                    revision: getRevision(),
                  });
                  await applyEngineState(state, { reloadEntry: false });
                  if (!state?.alert) showToast(t("Exportiert."));
                } catch (err) {
                  showToast(String(err));
                }
              },
            },
            t("LRC exportieren …")
          )
        );
      }
    }
    col.appendChild(
      groupBox(
        t("Liedtext"),
        el(
          "div",
          { class: "inline-actions-row" },
          el("span", { class: "muted-note" }, `${t("Sprache")}:`),
          el("div", { class: "compact-input-wrap" }, langInput),
          ...actions
        ),
        ta,
        Array.isArray(entry.syncedLyrics) && entry.syncedLyrics.length > 0
          ? el(
              "div",
              { class: "muted-note" },
              `${t("Synchronisierte Zeilen")}: ${entry.syncedLyrics.length}`
            )
          : null
      )
    );
  }

  // 1b. Loudness (ReplayGain / R128)
  if (!entry.readOnly && entry.supportsLoudness && Array.isArray(entry.loudnessKeys) && entry.loudnessKeys.length > 0) {
    const grid = el("div", { class: "primary-grid wide-labels" });
    for (const key of entry.loudnessKeys) {
      const inp = el("input", {
        type: "text",
        class: "text-input is-mono",
        value: firstProp(entry, key),
        oninput: () => queueAudioEdit((e) => setSingleProp(e, key, inp.value)),
      });
      grid.append(el("label", { class: "field-label" }, LOUDNESS_LABELS[key] || key), inp);
    }
    col.appendChild(groupBox(t("Lautstärke (ReplayGain / R128)"), grid));
  }

  // 1c. Podcast
  if (!entry.readOnly && entry.supportsPodcast && Array.isArray(entry.podcastKeys) && entry.podcastKeys.length > 0) {
    const grid = el("div", { class: "primary-grid wide-labels" });
    for (const key of entry.podcastKeys) {
      const inp = el("input", {
        type: "text",
        class: "text-input",
        value: firstProp(entry, key),
        oninput: () => queueAudioEdit((e) => setSingleProp(e, key, inp.value)),
      });
      grid.append(el("label", { class: "field-label" }, t(PODCAST_LABELS[key] || key)), inp);
    }
    col.appendChild(groupBox(t("Podcast"), grid));
  }

  // 1d. Kapitel (editierbar + Import/Export; Swift Chapter nutzt JSON-Keys `start` & `end` in ms)
  if (entry.supportsChapters) {
    const chapters = entry.chapters || [];
    const explicitEnds = entry.supportsChapterEndTimes !== false;
    const endFields = new Map();
    const startOf = (chapter) => chapter.start ?? chapter.startMilliseconds ?? 0;
    const derivedEnd = (chapter, list) => {
      const next = list[list.indexOf(chapter) + 1];
      return Math.max(startOf(chapter), next ? startOf(next) : (entry.audio?.lengthMilliseconds ?? 0));
    };
    const refreshDerivedEnds = (edited) => {
      if (explicitEnds) return;
      for (const chapter of edited.chapters) {
        chapter.end = derivedEnd(chapter, edited.chapters);
        const field = endFields.get(chapter);
        if (field) field.value = formatChapterTimeMs(chapter.end);
      }
    };
    const rows =
      chapters.length === 0
        ? [el("div", { class: "muted-note" }, t("Keine Kapitel vorhanden"))]
        : chapters.map((ch) => {
            const timeInput = (key, value, label, derived = false) => {
              const input = el("input", {
                type: "text",
                class: "text-input is-mono chapter-time-input",
                value: formatChapterTimeMs(value),
                disabled: entry.readOnly,
                readonly: derived,
                "aria-label": label,
                title: label,
                oninput: () => {
                  if (derived) return;
                  const ms = parseDurationToMs(input.value);
                  if (ms == null) {
                    input.setAttribute("data-invalid-time", "true");
                    input.setAttribute("aria-invalid", "true");
                    return;
                  }
                  input.removeAttribute("data-invalid-time");
                  input.removeAttribute("aria-invalid");
                  queueAudioEdit((e) => {
                    const idx = e.chapters.indexOf(ch);
                    if (idx >= 0) {
                      e.chapters[idx][key] = ms;
                      refreshDerivedEnds(e);
                    }
                  });
                },
              });
              return input;
            };
            const startIn = timeInput("start", startOf(ch), t("Kapitelbeginn"));
            const endIn = timeInput("end", explicitEnds ? (ch.end ?? ch.endMilliseconds ?? 0) : derivedEnd(ch, chapters),
              t("Kapitelende"), !explicitEnds);
            endFields.set(ch, endIn);
            const titleIn = el("input", {
              type: "text",
              class: "text-input",
              value: ch.title || "",
              disabled: entry.readOnly,
              "aria-label": t("Kapiteltitel"),
              oninput: () =>
                queueAudioEdit((e) => {
                  const idx = e.chapters.indexOf(ch);
                  if (idx >= 0) e.chapters[idx].title = titleIn.value;
                }),
            });
            const delBtn = el(
              "button",
              {
                type: "button",
                class: "icon-plain-btn",
                disabled: entry.readOnly,
                title: t("Kapitel entfernen"),
                "aria-label": t("Kapitel entfernen"),
                onclick: () =>
                  queueAudioEdit(
                    (e) => {
                      const idx = e.chapters.indexOf(ch);
                      if (idx >= 0) {
                        e.chapters.splice(idx, 1);
                        endFields.delete(ch);
                        row.remove();
                        refreshDerivedEnds(e);
                      }
                    },
                    { rerender: true }
                  ),
              },
              createIcon("minusCircle", { size: 15 })
            );
            const row = el("div", { class: "chapter-edit-row" }, startIn, endIn, titleIn, delBtn);
            return row;
          });

    const footerBtns = [];
    if (!entry.readOnly) {
      footerBtns.push(
        el(
          "button",
          {
            type: "button",
            class: "pill-btn",
            onclick: () =>
              queueAudioEdit(
                (e) => {
                  const last = e.chapters.at(-1);
                  const lastStart = last ? (last.start ?? last.startMilliseconds ?? 0) : -60000;
                  const nextStart = Math.max(0, last?.end ?? last?.endMilliseconds ?? lastStart + 60000);
                  e.chapters.push({
                    start: nextStart,
                    end: nextStart + 60000,
                    title: `${t("Kapitel")} ${e.chapters.length + 1}`,
                  });
                  refreshDerivedEnds(e);
                },
                { rerender: true }
              ),
          },
          createIcon("plusCircle", { size: 13 }),
          t("Kapitel hinzufügen")
        ),
        el(
          "button",
          {
            type: "button",
            class: "pill-btn",
            onclick: async () => {
              const picked = await invoke?.("choose", { purpose: "files" });
              if (!picked?.[0]) return;
              try {
                const state = await callEngine("importChapters", {
                  path: entry.path,
                  source: picked[0],
                  revision: getRevision(),
                });
                await applyEngineState(state, { reloadEntry: true });
              } catch (err) {
                showToast(String(err));
              }
            },
          },
          t("Importieren …")
        )
      );
    }
    if (chapters.length > 0) {
      footerBtns.push(
        el(
          "button",
          {
            type: "button",
            class: "pill-btn",
            onclick: async () => {
              const dest = await invoke?.("choose", {
                purpose: "save",
                suggested: `${pathBaseName(entry.path).replace(/\.[^.]+$/, "")}-chapters.txt`,
              });
              if (!dest?.[0]) return;
              try {
                const state = await callEngine("exportChapters", {
                  path: entry.path,
                  destination: dest[0],
                  revision: getRevision(),
                });
                await applyEngineState(state, { reloadEntry: false });
                if (!state?.alert) showToast(t("Exportiert."));
              } catch (err) {
                showToast(String(err));
              }
            },
          },
          t("Exportieren …")
        )
      );
    }
    col.appendChild(
      groupBox(
        t("Kapitel"),
        ...rows,
        footerBtns.length ? el("div", { class: "inline-actions-row" }, ...footerBtns) : null
      )
    );
  }

  // 1e. Video-NFO-Sidecar (falls neben Video vorhanden)
  if (entry.videoNFO) {
    col.appendChild(
      renderNfoFieldsGroup(
        entry.videoNFO,
        false,
        (mutator) =>
          queueAudioEdit((e) => {
            if (e.videoNFO) mutator(e.videoNFO);
          }),
        t,
        t("Video-NFO (Kodi / Jellyfin)")
      )
    );
  }
}

// ===== 2. Bilder (ImageEditorView: Vorschau, Core-Felder, RAW/XMP-Sidecar, Alle EXIF/IPTC/XMP-Tags) =====

export function renderImageEditor(pane, entry, ctx) {
  const {
    t,
    queueFieldsEdit,
    callEngine,
    openPopover,
    openHistoryDialog,
    openFilenameDialog,
    applyEngineState,
    getRevision,
    showToast,
  } = ctx;

  let activeTab = ctx.subTab || "tags";
  const tabsBar = el(
    "div",
    { class: "editor-tabs-bar" },
    el(
      "div",
      { class: "segmented segmented-3", role: "tablist" },
      ...[
        ["tags", t("Metadaten")],
        ["all", t("Alle Tags")],
        ["technik", t("Technik")],
      ].map(([id, label]) =>
        el(
          "button",
          {
            type: "button",
            class: `segmented-btn${activeTab === id ? " is-active" : ""}`,
            role: "tab",
            "aria-selected": String(activeTab === id),
            onclick: () => ctx.setSubTab(id),
          },
          label
        )
      )
    )
  );
  pane.appendChild(tabsBar);

  const scroll = el("div", { class: "editor-scroll" });
  pane.appendChild(scroll);

  if (activeTab === "technik") {
    ctx.renderTechnikInto(scroll, entry);
    return;
  }

  if (activeTab === "all") {
    const col = el("div", { class: "editor-column" });
    scroll.appendChild(col);
    const body = el("div", { class: "muted-note" }, t("EXIF/IPTC/XMP-Tags werden geladen …"));
    col.appendChild(body);
    callEngine("imageMetadata", { path: entry.path })
      .then((groups) => {
        col.replaceChildren();
        const list = Array.isArray(groups) ? groups : [];
        if (!list.length) {
          col.appendChild(el("div", { class: "notice-banner is-info" }, t("Keine EXIF/IPTC/XMP-Daten gefunden.")));
          return;
        }
        for (const group of list) {
          const grid = el("div", { class: "mediainfo-grid" });
          for (const field of group.fields || []) {
            grid.append(
              el("div", { class: "mediainfo-key" }, field.key || ""),
              el("div", { class: "mediainfo-val" }, field.value || "")
            );
          }
          col.appendChild(groupBox(group.name || group.group || "EXIF", grid));
        }
      })
      .catch((err) => {
        col.replaceChildren(el("div", { class: "notice-banner is-danger" }, String(err)));
      });
    return;
  }

  // Tab: Metadaten
  const fields = entry.fields || {};
  const sidecarSet = new Set(entry.sidecarFields || []);
  const col = el("div", { class: "editor-column" });

  // Header mit echter Bildvorschau (`imagePreview`)
  const previewBox = el(
    "div",
    { class: "cover-well is-readonly" },
    el(
      "div",
      { class: "cover-placeholder" },
      createIcon("image", { size: 32 }),
      el("div", { class: "cover-placeholder-text" }, t("Vorschau"))
    )
  );
  callEngine("imagePreview", { path: entry.path })
    .then((img) => {
      const url = safeImageDataUrl(img?.mimeType, img?.data);
      if (url) {
        previewBox.replaceChildren(
          el("img", { src: url, alt: pathBaseName(entry.path) })
        );
      }
    })
    .catch(() => {});

  const headerInfo = el(
    "div",
    { class: "header-info" },
    el("h2", { class: "header-filename" }, pathBaseName(entry.path)),
    el("div", { class: "header-folder" }, pathDirName(entry.path)),
    entry.sidecar
      ? el("div", { class: "muted-note" }, `Sidecar: ${pathBaseName(entry.sidecar)}`)
      : null,
    el(
      "div",
      { class: "header-actions" },
      entry.supportsFilenamePatterns
        ? el(
            "button",
            {
              type: "button",
              class: "pill-btn",
              onclick: () => openFilenameDialog("rename"),
            },
            createIcon("filename", { size: 13 }),
            t("Dateiname …")
          )
        : null,
      el(
        "button",
        {
          type: "button",
          class: "pill-btn",
          onclick: () => openHistoryDialog(entry.path),
        },
        createIcon("history", { size: 13 }),
        t("Versionen …")
      )
    )
  );
  col.appendChild(
    el("div", { class: "editor-header" }, el("div", { class: "cover-well-wrap" }, previewBox), headerInfo)
  );

  if (entry.readOnly) {
    col.appendChild(
      el(
        "div",
        { class: "notice-banner is-warning" },
        createIcon("lock", { size: 15 }),
        t("Diese Datei ist schreibgeschützt — Änderungen können nicht gespeichert werden.")
      )
    );
  }
  if (entry.writeDestination) {
    col.appendChild(
      el(
        "div",
        { class: "notice-banner is-info" },
        createIcon("info", { size: 15 }),
        entry.writeDestination
      )
    );
  }

  const grid = el("div", { class: "primary-grid wide-labels" });
  const textFields = [
    ["title", t("Titel"), false],
    ["description", t("Beschreibung"), true],
    ["keywords", t("Schlagwörter"), false],
    ["creator", t("Urheber"), false],
    ["copyright", t("Copyright"), false],
    ["dateTimeOriginal", t("Aufnahmedatum"), false],
  ];

  for (const [key, labelText, isArea] of textFields) {
    const fromSidecar = sidecarSet.has(key);
    const labelNode = el(
      "label",
      { class: "field-label" },
      labelText,
      fromSidecar ? el("span", { class: "sidecar-badge", title: "XMP Sidecar" }, "XMP") : null
    );
    const initialVal = key === "keywords" ? joinCommaList(fields.keywords) : fields[key] || "";
    const input = isArea
      ? el("textarea", {
          class: "text-area",
          value: initialVal,
          disabled: entry.readOnly,
          oninput: () =>
            queueFieldsEdit((f) => {
              f[key] = input.value;
            }),
        })
      : el("input", {
          type: "text",
          class: `text-input${key === "dateTimeOriginal" ? " is-mono" : ""}`,
          value: initialVal,
          disabled: entry.readOnly,
          placeholder: key === "keywords" ? t("Kommagetrennt") : "",
          oninput: () =>
            queueFieldsEdit((f) => {
              f[key] = key === "keywords" ? splitCommaList(input.value) : input.value;
            }),
        });

    const canCopy = ["title", "description", "keywords", "creator", "copyright"].includes(key);
    if (canCopy && !entry.readOnly) {
      const copyBtn = el(
        "button",
        {
          type: "button",
          class: "copy-field-btn",
          title: t("Aus EXIF/IPTC/XMP-Tag kopieren"),
          onclick: async (ev) => {
            ev.stopPropagation();
            try {
              const raw = await callEngine("rawImageTags", { paths: [entry.path] });
              const map = raw?.[entry.path] || {};
              const keys = Object.keys(map).sort();
              const items = keys.length
                ? keys.slice(0, 40).map((srcKey) => ({
                    label: `${srcKey}: ${String(map[srcKey]).slice(0, 32)}`,
                    onSelect: async () => {
                      const state = await callEngine("copyField", {
                        paths: [entry.path],
                        source: srcKey,
                        target: key,
                        revision: getRevision(),
                      });
                      await applyEngineState(state, { reloadEntry: true });
                    },
                  }))
                : [{ label: t("Keine weiteren Felder"), disabled: true }];
              openPopover(copyBtn, items, { alignRight: true });
            } catch (err) {
              showToast(String(err));
            }
          },
        },
        createIcon("copyField", { size: 14 }),
        createIcon("chevronDown", { size: 10 })
      );
      grid.append(labelNode, el("div", { class: "field-control" }, input, copyBtn));
    } else {
      grid.append(labelNode, input);
    }
  }

  // Bewertung (`ratingOptions`)
  const ratingSelect = el(
    "select",
    {
      class: "sidebar-select rating-select",
      disabled: entry.readOnly,
      onchange: () => {
        const val = ratingSelect.value === "" ? null : Number(ratingSelect.value);
        queueFieldsEdit((f) => {
          f.rating = val;
        });
      },
    },
    ...(entry.ratingOptions || [
      { value: null, label: t("Keine Bewertung") },
      { value: 0, label: "0" },
      { value: 1, label: "★" },
      { value: 2, label: "★★" },
      { value: 3, label: "★★★" },
      { value: 4, label: "★★★★" },
      { value: 5, label: "★★★★★" },
    ]).map((opt) =>
      el(
        "option",
        {
          value: opt.value == null ? "" : String(opt.value),
          selected: (fields.rating ?? null) === (opt.value ?? null),
        },
        opt.label
      )
    )
  );
  grid.append(el("label", { class: "field-label" }, t("Bewertung")), ratingSelect);

  col.appendChild(groupBox(t("Bild-Metadaten"), grid));
  scroll.appendChild(col);
}

// ===== 3. E-Books (EbookEditorView inkl. Cover & eingebettetem ZUGFeRD-Rechnungs-Tab) =====

export function renderEbookEditor(pane, entry, ctx) {
  const { t, queueFieldsEdit, callEngine, invoke, applyEngineState, getRevision, showToast, openHistoryDialog } = ctx;
  const isPdf = entry.detectedFormat?.subformat === "pdf";
  let activeTab = ctx.subTab || "tags";

  const tabSpecs = [
    ["tags", t("Metadaten")],
    ...(isPdf ? [["invoice", t("E-Rechnung")]] : []),
    ["technik", t("Technik")],
  ];
  pane.appendChild(
    el(
      "div",
      { class: "editor-tabs-bar" },
      el(
        "div",
        { class: `segmented${tabSpecs.length === 3 ? " segmented-3" : ""}`, role: "tablist" },
        ...tabSpecs.map(([id, label]) =>
          el(
            "button",
            {
              type: "button",
              class: `segmented-btn${activeTab === id ? " is-active" : ""}`,
              role: "tab",
              "aria-selected": String(activeTab === id),
              onclick: () => ctx.setSubTab(id),
            },
            label
          )
        )
      )
    )
  );

  const scroll = el("div", { class: "editor-scroll" });
  pane.appendChild(scroll);

  if (activeTab === "technik") {
    ctx.renderTechnikInto(scroll, entry);
    return;
  }
  if (activeTab === "invoice") {
    renderEmbeddedPdfInvoiceTab(scroll, entry, ctx);
    return;
  }

  const fields = entry.fields || {};
  const col = el("div", { class: "editor-column" });

  // CoverWell für E-Books (EPUB/Calibre)
  const coverBox = el(
    "div",
    {
      class: `cover-well${!entry.supportsCover || entry.readOnly ? " is-readonly" : ""}`,
      onclick: async () => {
        if (!entry.supportsCover || entry.readOnly) return;
        const picked = await invoke?.("choose", { purpose: "cover" });
        if (!picked?.[0]) return;
        try {
          const state = await callEngine("setCover", {
            path: entry.path,
            source: picked[0],
            revision: getRevision(),
          });
          await applyEngineState(state, { reloadEntry: true });
        } catch (err) {
          showToast(String(err));
        }
      },
    },
    el(
      "div",
      { class: "cover-placeholder" },
      createIcon(entry.supportsCover ? "ebook" : "coverBlocked", { size: 32 }),
      el(
        "div",
        { class: "cover-placeholder-text" },
        entry.supportsCover ? t("Cover auswählen") : t("Kein Cover\nin diesem Format")
      )
    )
  );
  if (entry.hasCover) {
    callEngine("cover", { path: entry.path, index: 0 })
      .then((b64) => {
        const url = safeImageDataUrl("image/jpeg", b64);
        if (url) {
          coverBox.replaceChildren(el("img", { src: url, alt: "Cover" }));
        }
      })
      .catch(() => {});
  }

  col.appendChild(
    el(
      "div",
      { class: "editor-header" },
      el("div", { class: "cover-well-wrap" }, coverBox),
      el(
        "div",
        { class: "header-info" },
        el("h2", { class: "header-filename" }, pathBaseName(entry.path)),
        el("div", { class: "header-folder" }, pathDirName(entry.path)),
        el(
          "div",
          { class: "header-actions" },
          el(
            "button",
            { type: "button", class: "pill-btn", onclick: () => openHistoryDialog(entry.path) },
            createIcon("history", { size: 13 }),
            t("Versionen …")
          )
        )
      )
    )
  );

  const grid = el("div", { class: "primary-grid wide-labels" });
  const specs = [
    ["title", t("Titel"), "text"],
    ["authors", t("Autoren"), "comma"],
    ...(entry.supportsSeries
      ? [
          ["series", t("Reihe"), "text"],
          ["seriesIndex", t("Band"), "text"],
        ]
      : []),
    ["publisher", t("Verlag"), "text"],
    ["language", t("Sprache"), "text"],
    ["date", t("Datum"), "text"],
    ["isbn", "ISBN", "text"],
    ["subjects", t("Schlagwörter"), "comma"],
    ["description", t("Beschreibung"), "area"],
  ];

  for (const [key, labelText, kind] of specs) {
    const val = kind === "comma" ? joinCommaList(fields[key]) : fields[key] || "";
    const control =
      kind === "area"
        ? el("textarea", {
            class: "text-area",
            value: val,
            disabled: entry.readOnly,
            oninput: () =>
              queueFieldsEdit((f) => {
                f[key] = control.value;
              }),
          })
        : el("input", {
            type: "text",
            class: "text-input",
            value: val,
            disabled: entry.readOnly,
            placeholder: kind === "comma" ? t("Kommagetrennt") : "",
            oninput: () =>
              queueFieldsEdit((f) => {
                f[key] = kind === "comma" ? splitCommaList(control.value) : control.value;
              }),
          });
    grid.append(el("label", { class: "field-label" }, labelText), control);
  }
  col.appendChild(groupBox(t("E-Book-Metadaten"), grid));
  scroll.appendChild(col);
}

function renderEmbeddedPdfInvoiceTab(scroll, entry, ctx) {
  const { t, callEngine } = ctx;
  const col = el("div", { class: "editor-column" });
  scroll.appendChild(col);
  col.appendChild(el("div", { class: "muted-note" }, t("Eingebettete E-Rechnung wird geprüft …")));
  callEngine("invoice", { path: entry.path })
    .then((doc) => {
      col.replaceChildren();
      renderInvoiceDocumentInto(col, entry, doc, ctx);
    })
    .catch((err) => {
      col.replaceChildren(
        el(
          "div",
          { class: "notice-banner is-info" },
          `${t("Keine eingebettete ZUGFeRD-/Factur-X-Rechnung gefunden.")} (${String(err)})`
        )
      );
    });
}

// ===== 4. Dokumente (DocumentEditorView: OOXML, ODF, CBZ, Markdown) =====

export function renderDocumentEditor(pane, entry, ctx) {
  const { t, queueFieldsEdit, callEngine, openHistoryDialog } = ctx;
  const fields = entry.fields || {};
  const supported = Array.isArray(entry.supportedFields) ? new Set(entry.supportedFields) : null;
  const scroll = el("div", { class: "editor-scroll" });
  const col = el("div", { class: "editor-column" });

  const headerChildren = [];
  if (entry.hasCover) {
    const coverBox = el("div", { class: "cover-well is-readonly" });
    callEngine("cover", { path: entry.path, index: 0 })
      .then((b64) => {
        const url = safeImageDataUrl("image/jpeg", b64);
        if (url) {
          coverBox.replaceChildren(el("img", { src: url, alt: "Cover" }));
        }
      })
      .catch(() => {});
    headerChildren.push(el("div", { class: "cover-well-wrap" }, coverBox));
  }

  const infoItems = Array.isArray(entry.info) ? entry.info : [];
  const infoSummary = infoItems
    .slice(0, 3)
    .map((item) => [item.label, item.value].filter(Boolean).join(": "))
    .filter(Boolean)
    .join(" · ");

  headerChildren.push(
    el(
      "div",
      { class: "header-info" },
      el("h2", { class: "header-filename" }, pathBaseName(entry.path)),
      el("div", { class: "header-folder" }, pathDirName(entry.path)),
      infoSummary ? el("div", { class: "header-audio-summary" }, infoSummary) : null,
      el(
        "div",
        { class: "header-actions" },
        el(
          "button",
          { type: "button", class: "pill-btn", onclick: () => openHistoryDialog(entry.path) },
          createIcon("history", { size: 13 }),
          t("Versionen …")
        )
      )
    )
  );
  col.appendChild(el("div", { class: "editor-header" }, ...headerChildren));

  const grid = el("div", { class: "primary-grid wide-labels" });
  const allSpecs = [
    ["title", t("Titel"), "text"],
    ["authors", t("Autoren"), "comma"],
    ["subject", t("Thema"), "text"],
    ["keywords", t("Schlagwörter"), "comma"],
    ["publisher", t("Verlag"), "text"],
    ["language", t("Sprache"), "text"],
    ["category", t("Kategorie"), "text"],
    ["created", t("Erstellt"), "text"],
    ["description", t("Beschreibung"), "area"],
  ];

  for (const [key, labelText, kind] of allSpecs) {
    if (supported && !supported.has(key)) continue;
    const val = kind === "comma" ? joinCommaList(fields[key]) : fields[key] || "";
    const control =
      kind === "area"
        ? el("textarea", {
            class: "text-area",
            value: val,
            disabled: entry.readOnly,
            oninput: () =>
              queueFieldsEdit((f) => {
                f[key] = control.value;
              }),
          })
        : el("input", {
            type: "text",
            class: "text-input",
            value: val,
            disabled: entry.readOnly,
            placeholder: kind === "comma" ? t("Kommagetrennt") : "",
            oninput: () =>
              queueFieldsEdit((f) => {
                f[key] = kind === "comma" ? splitCommaList(control.value) : control.value;
              }),
          });
    labeledRow(grid, labelText, control);
  }
  col.appendChild(groupBox(t("Dokument-Metadaten"), grid));
  if (infoItems.length > 0) {
    const infoGrid = el("div", { class: "mediainfo-grid" });
    for (const item of infoItems) {
      infoGrid.append(
        el("div", { class: "mediainfo-key" }, item.label || ""),
        el("div", { class: "mediainfo-val" }, item.value || "")
      );
    }
    col.appendChild(groupBox(t("Dokument-Informationen"), infoGrid));
  }
  scroll.appendChild(col);
  pane.appendChild(scroll);
}

// ===== 5. Sidecars (Kodi/Jellyfin NFO + SRT/VTT inkl. Zeitversatz) =====

function renderNfoFieldsGroup(fields, readOnly, onMutate, t, title) {
  const grid = el("div", { class: "primary-grid wide-labels" });
  const specs = [
    ["title", t("Titel"), "text"],
    ["originalTitle", t("Originaltitel"), "text"],
    ["sortTitle", t("Sortiertitel"), "text"],
    ["year", t("Jahr"), "text"],
    ["premiered", t("Erstausstrahlung"), "text"],
    ["studio", t("Studio"), "text"],
    ["genres", t("Genres"), "comma"],
    ["tags", t("Schlagwörter"), "comma"],
    ["directors", t("Regie"), "comma"],
    ["credits", t("Drehbuch"), "text"],
    ["tagline", t("Slogan"), "text"],
    ["outline", t("Kurzbeschreibung"), "area"],
    ["plot", t("Handlung"), "area"],
  ];
  for (const [key, labelText, kind] of specs) {
    const val = kind === "comma" ? joinCommaList(fields[key]) : fields[key] || "";
    const control =
      kind === "area"
        ? el("textarea", {
            class: "text-area",
            value: val,
            disabled: readOnly,
            oninput: () =>
              onMutate((f) => {
                f[key] = control.value;
              }),
          })
        : el("input", {
            type: "text",
            class: "text-input",
            value: val,
            disabled: readOnly,
            placeholder: kind === "comma" ? t("Kommagetrennt") : "",
            oninput: () =>
              onMutate((f) => {
                f[key] = kind === "comma" ? splitCommaList(control.value) : control.value;
              }),
          });
    labeledRow(grid, labelText, control);
  }
  return groupBox(title, grid);
}

export function renderSidecarEditor(pane, entry, ctx) {
  const { t, queueFieldsEdit, callEngine, applyEngineState, getRevision, showToast, openHistoryDialog } = ctx;
  const scroll = el("div", { class: "editor-scroll" });
  const col = el("div", { class: "editor-column" });

  col.appendChild(
    el(
      "div",
      { class: "header-info" },
      el("h2", { class: "header-filename" }, pathBaseName(entry.path)),
      el("div", { class: "header-folder" }, pathDirName(entry.path)),
      el(
        "div",
        { class: "header-actions" },
        el(
          "button",
          { type: "button", class: "pill-btn", onclick: () => openHistoryDialog(entry.path) },
          createIcon("history", { size: 13 }),
          t("Versionen …")
        )
      )
    )
  );

  if (entry.subkind === "nfo") {
    if (entry.readOnly) {
      col.appendChild(
        el(
          "div",
          { class: "notice-banner is-warning" },
          createIcon("lock", { size: 15 }),
          t("Diese NFO-Datei ist schreibgeschützt (z. B. reine URL-NFO).")
        )
      );
    }
    if (entry.fields) {
      col.appendChild(
        renderNfoFieldsGroup(entry.fields, entry.readOnly, queueFieldsEdit, t, t("Kodi / Jellyfin NFO"))
      );
    }
    if (Array.isArray(entry.urls) && entry.urls.length > 0) {
      col.appendChild(
        groupBox(
          "URLs",
          ...entry.urls.map((u) => el("div", { class: "mediainfo-val is-mono" }, u))
        )
      );
    }
  } else if (entry.subkind === "subtitle") {
    const info = entry.info || {};
    const infoGrid = el("div", { class: "mediainfo-grid" });
    infoGrid.append(
      el("div", { class: "mediainfo-key" }, t("Format")),
      el("div", { class: "mediainfo-val" }, String(info.format || "").toUpperCase()),
      el("div", { class: "mediainfo-key" }, t("Einträge")),
      el("div", { class: "mediainfo-val" }, String(info.cueCount ?? 0)),
      el("div", { class: "mediainfo-key" }, t("Erster Zeitstempel")),
      el("div", { class: "mediainfo-val" }, formatDurationMs(info.firstStartMilliseconds)),
      el("div", { class: "mediainfo-key" }, t("Letzter Zeitstempel")),
      el("div", { class: "mediainfo-val" }, formatDurationMs(info.lastEndMilliseconds))
    );
    col.appendChild(groupBox(t("Untertitel-Übersicht"), infoGrid));

    if (Array.isArray(entry.supportedFields) && entry.supportedFields.length > 0 && entry.fields) {
      const grid = el("div", { class: "primary-grid wide-labels" });
      for (const [key, labelText] of [
        ["title", t("Titel")],
        ["language", t("Sprache")],
      ]) {
        const inp = el("input", {
          type: "text",
          class: "text-input",
          value: entry.fields[key] || "",
          disabled: entry.readOnly,
          oninput: () =>
            queueFieldsEdit((f) => {
              f[key] = inp.value;
            }),
        });
        grid.append(el("label", { class: "field-label" }, labelText), inp);
      }
      col.appendChild(groupBox(t("WebVTT-Kopf"), grid));
    }

    // Zeitversatz (`shiftSubtitle`)
    if (!entry.readOnly) {
      const shiftInput = el("input", {
        type: "number",
        step: "100",
        class: "text-input is-mono",
        value: "0",
        placeholder: "ms (z. B. 500 oder -1000)",
      });
      const applyShift = async (ms) => {
        const delta = Math.round(ms);
        if (!Number.isFinite(delta) || delta === 0) return;
        try {
          await ctx.flushEdits?.();
          const beforeEntry = await callEngine("entry", { path: entry.path });
          if (beforeEntry?.dirty || ctx.isPathDirty?.(entry.path)) {
            showToast(t("Bitte zuerst ungespeicherte Änderungen speichern oder verwerfen."));
            return;
          }
          const cueCount = Number(beforeEntry?.info?.cueCount ?? 0);
          const beforeStart = beforeEntry?.info?.firstStartMilliseconds;
          if (cueCount <= 0 || typeof beforeStart !== "number") {
            showToast(t("Die Untertiteldatei enthält keine verschiebbaren Einträge."));
            return;
          }
          const state = await callEngine("shiftSubtitle", {
            path: entry.path,
            milliseconds: delta,
            revision: getRevision(),
          });
          await applyEngineState(state, { reloadEntry: true });
          const afterEntry = await callEngine("entry", { path: entry.path }).catch(() => null);
          const visibleAfter = (state?.entries || []).find((e) => e.path === entry.path);
          const hasError = Boolean(afterEntry?.error || visibleAfter?.error);
          const afterStart = afterEntry?.info?.firstStartMilliseconds;
          const shiftedConfirmed =
            afterEntry != null &&
            !hasError &&
            !afterEntry.dirty &&
            typeof afterStart === "number" &&
            afterStart === beforeStart + delta;
          if (!state?.alert && !state?.conflict && shiftedConfirmed) {
            showToast(`${t("Zeitversatz angewendet")}: ${delta > 0 ? "+" : ""}${delta} ms`);
          }
        } catch (err) {
          showToast(String(err));
        }
      };
      col.appendChild(
        groupBox(
          t("Zeitversatz"),
          el(
            "div",
            { class: "inline-form-row" },
            el("span", { class: "muted-note" }, "ms:"),
            shiftInput,
            el(
              "button",
              { type: "button", class: "pill-btn", onclick: () => applyShift(Number(shiftInput.value)) },
              t("Verschieben & speichern")
            ),
            el("button", { type: "button", class: "pill-btn", onclick: () => applyShift(-500) }, "−0,5 s"),
            el("button", { type: "button", class: "pill-btn", onclick: () => applyShift(500) }, "+0,5 s")
          )
        )
      );
    }
  }

  scroll.appendChild(col);
  pane.appendChild(scroll);
}

// ===== 6. Playlists & Cue-Sheets (PlaylistEditorView inkl. Export-Menü) =====

export function renderPlaylistEditor(pane, entry, ctx) {
  const { t, queueFieldsEdit, openHistoryDialog } = ctx;
  const fields = entry.fields || {};
  const playlistData = entry.playlist || {};
  const supported = Array.isArray(entry.supportedFields) ? new Set(entry.supportedFields) : null;
  const scroll = el("div", { class: "editor-scroll" });
  const col = el("div", { class: "editor-column" });

  col.appendChild(
    el(
      "div",
      { class: "header-info" },
      el("h2", { class: "header-filename" }, pathBaseName(entry.path)),
      el("div", { class: "header-folder" }, pathDirName(entry.path)),
      el(
        "div",
        { class: "header-actions" },
        el(
          "button",
          { type: "button", class: "pill-btn", onclick: () => openHistoryDialog(entry.path) },
          createIcon("history", { size: 13 }),
          t("Versionen …")
        )
      )
    )
  );

  const headerSpecs = [
    ["title", t("Titel")],
    ["performer", t("Interpret")],
    ["genre", t("Genre")],
    ["date", t("Jahr")],
  ].filter(([k]) => !supported || supported.has(k));

  if (headerSpecs.length > 0) {
    const grid = el("div", { class: "primary-grid wide-labels" });
    for (const [key, labelText] of headerSpecs) {
      const inp = el("input", {
        type: "text",
        class: "text-input",
        value: fields[key] || "",
        disabled: entry.readOnly,
        oninput: () =>
          queueFieldsEdit((f) => {
            f[key] = inp.value;
          }),
      });
      labeledRow(grid, labelText, inp);
    }
    col.appendChild(groupBox(t("Playlist-Kopf"), grid));
  }

  // `fields.entries` enthält nur bearbeitbare Beschriftungen (title, performer);
  // `entry.playlist.entries` liefert die zugehörigen Pfade, Dauer und Auflösungsstatus.
  const editableEntries = Array.isArray(fields.entries) ? fields.entries : [];
  const sourceEntries = Array.isArray(playlistData.entries) ? playlistData.entries : [];
  const rowCount = Math.max(editableEntries.length, sourceEntries.length);
  const canEditEntryTitle = !supported || supported.has("entryTitle");
  const canEditEntryPerformer = !supported || supported.has("entryPerformer");

  const tableRows = Array.from({ length: rowCount }, (_, idx) => {
    const editable = editableEntries[idx] || {};
    const source = sourceEntries[idx] || {};
    const titleCell = canEditEntryTitle
      ? el("input", {
          type: "text",
          class: "text-input",
          value: editable.title ?? source.title ?? "",
          disabled: entry.readOnly,
          "aria-label": `${t("Titel")} ${idx + 1}`,
          oninput: (ev) =>
            queueFieldsEdit((f) => {
              if (f.entries?.[idx]) f.entries[idx].title = ev.target.value;
            }),
        })
      : el("span", { class: "muted-note" }, editable.title ?? source.title ?? "");
    const perfCell = canEditEntryPerformer
      ? el("input", {
          type: "text",
          class: "text-input",
          value: editable.performer ?? source.performer ?? "",
          disabled: entry.readOnly,
          "aria-label": `${t("Interpret")} ${idx + 1}`,
          oninput: (ev) =>
            queueFieldsEdit((f) => {
              if (f.entries?.[idx]) f.entries[idx].performer = ev.target.value;
            }),
        })
      : el("span", { class: "muted-note" }, editable.performer ?? source.performer ?? "");
    const locText = source.location || editable.location || "";
    const statusNote = source.isRemote
      ? " (URL)"
      : source.location && source.exists === false
        ? ` (${t("fehlt")})`
        : "";
    return el(
      "tr",
      {},
      el("td", { class: "mono-cell" }, String(source.number ?? idx + 1)),
      el("td", {}, titleCell),
      el("td", {}, perfCell),
      el("td", { class: "muted-note" }, `${locText}${statusNote}`)
    );
  });

  col.appendChild(
    groupBox(
      `${t("Einträge")} (${rowCount})`,
      rowCount === 0
        ? el("div", { class: "muted-note" }, t("Keine Einträge"))
        : el(
            "div",
            { class: "data-table-wrap" },
            el(
              "table",
              { class: "data-table" },
              el(
                "thead",
                {},
                el(
                  "tr",
                  {},
                  el("th", {}, "#"),
                  el("th", {}, t("Titel")),
                  el("th", {}, t("Interpret")),
                  el("th", {}, t("Datei"))
                )
              ),
              el("tbody", {}, ...tableRows)
            )
          )
    )
  );

  if (Array.isArray(playlistData.info) && playlistData.info.length > 0) {
    const infoGrid = el("div", { class: "mediainfo-grid" });
    for (const item of playlistData.info) {
      infoGrid.append(
        el("div", { class: "mediainfo-key" }, item.label || ""),
        el("div", { class: "mediainfo-val" }, item.value || "")
      );
    }
    col.appendChild(groupBox(t("Weitere Angaben"), infoGrid));
  }

  scroll.appendChild(col);
  pane.appendChild(scroll);
}

// ===== 7. E-Rechnungen & lokale KoSIT-/veraPDF-Validierung (InvoiceView) =====

export function renderInvoiceView(pane, entry, ctx) {
  const scroll = el("div", { class: "editor-scroll" });
  const col = el("div", { class: "editor-column" });
  renderInvoiceDocumentInto(col, entry, entry.invoice, ctx);
  scroll.appendChild(col);
  pane.appendChild(scroll);
}

export function renderInvoiceDocumentInto(col, entry, doc, ctx) {
  const { t, callEngine, invoke, getRevision, showToast } = ctx;
  if (!doc) {
    col.appendChild(
      el("div", { class: "notice-banner is-info" }, t("Rechnungsdaten sind nicht verfügbar."))
    );
    return;
  }

  const summary = doc.summary || {};
  const validationArea = el("div", { class: "validation-area" });
  const validateBtn = el(
    "button",
    {
      type: "button",
      class: "pill-btn is-primary-pill",
      onclick: async () => {
        validateBtn.disabled = true;
        validationArea.replaceChildren(
          el("div", { class: "muted-note", role: "status" }, t("Lokale Rechnungsprüfung läuft …"))
        );
        try {
          const res = await callEngine("validate", { path: entry.path });
          renderValidationResult(validationArea, res, entry, ctx);
        } catch (err) {
          validationArea.replaceChildren(
            el("div", { class: "notice-banner is-danger" }, String(err))
          );
        } finally {
          validateBtn.disabled = false;
        }
      },
    },
    createIcon("checkSeal", { size: 14 }),
    t("Rechnung lokal prüfen (KoSIT / veraPDF)")
  );

  const profileLabel =
    typeof doc.profile === "string"
      ? doc.profile
      : [doc.profile?.standard, doc.profile?.profile].filter(Boolean).join(" — ") ||
        doc.profile?.guidelineID ||
        "";

  col.appendChild(
    el(
      "div",
      { class: "header-info" },
      el("h2", { class: "header-filename" }, pathBaseName(entry.path)),
      el(
        "div",
        { class: "header-folder" },
        [profileLabel, doc.syntax, doc.documentKind].filter(Boolean).join(" · ")
      ),
      el("div", { class: "header-actions" }, validateBtn)
    )
  );
  col.appendChild(validationArea);

  // Übersicht (exakte Felder aus EInvoiceSummary: BT-1, BT-2, BT-27, BT-44, BT-5, BT-115)
  const summaryGrid = el("div", { class: "mediainfo-grid" });
  const summaryRows = [
    [t("Rechnungsnummer"), summary.invoiceNumber],
    [t("Rechnungsdatum"), summary.issueDate],
    [t("Verkäufer"), summary.sellerName],
    [t("Käufer"), summary.buyerName],
    [t("Währung"), summary.currency],
    [t("Zahlbetrag"), summary.payableAmount],
    [t("Profil-URN (BT-24)"), doc.profile?.guidelineID],
  ].filter(([, v]) => v != null && String(v).trim() !== "");

  for (const [k, v] of summaryRows) {
    summaryGrid.append(
      el("div", { class: "mediainfo-key" }, k),
      el("div", { class: "mediainfo-val" }, String(v))
    );
  }
  if (summaryRows.length > 0) {
    col.appendChild(groupBox(t("Rechnungsübersicht"), summaryGrid));
  }

  // Grundvalidierungs-Warnungen
  if (Array.isArray(doc.warnings) && doc.warnings.length > 0) {
    col.appendChild(
      groupBox(
        t("Hinweise der Grundprüfung"),
        ...doc.warnings.map((w) =>
          el("div", { class: "notice-banner is-warning" }, w.message || String(w))
        )
      )
    );
  }

  // Alle EN-16931-Felder (EInvoiceField: term, termName, element, path, value, valueNote)
  const fields = Array.isArray(doc.fields) ? doc.fields : [];
  const searchInput = el("input", {
    type: "search",
    class: "text-input",
    placeholder: t("EN-16931-Felder filtern (z. B. BT-24, IBAN …)"),
    "aria-label": t("EN-16931-Felder filtern (z. B. BT-24, IBAN …)"),
  });
  const tbody = el("tbody");
  const drawFields = () => {
    const q = searchInput.value.trim().toLowerCase();
    const filtered = q
      ? fields.filter((f) =>
          [f.term, f.termName, f.element, f.path, f.value, f.valueNote]
            .filter(Boolean)
            .some((s) => String(s).toLowerCase().includes(q))
        )
      : fields;
    tbody.replaceChildren(
      ...filtered.map((f) => {
        const displayVal = f.valueNote ? `${f.value || ""} (${f.valueNote})` : f.value || "";
        return el(
          "tr",
          {},
          el("td", { class: "mono-cell" }, f.term || ""),
          el("td", {}, f.termName || f.element || ""),
          el("td", { class: "selectable-cell" }, displayVal)
        );
      })
    );
  };
  searchInput.addEventListener("input", drawFields);
  drawFields();

  col.appendChild(
    groupBox(
      `${t("Alle Felder (EN 16931)")} (${fields.length})`,
      searchInput,
      el(
        "div",
        { class: "data-table-wrap" },
        el(
          "table",
          { class: "data-table" },
          el(
            "thead",
            {},
            el("tr", {}, el("th", {}, "BT"), el("th", {}, t("Bezeichnung")), el("th", {}, t("Wert")))
          ),
          tbody
        )
      )
    )
  );
}

function renderValidationResult(container, res, entry, ctx) {
  const { t, callEngine, invoke, applyEngineState, getRevision, showToast } = ctx;
  const result = res?.result || {};
  const status = result.status || "";
  const isCurrent = res?.current !== false;
  let bannerClass = "notice-banner is-info";
  if (status === "passed") bannerClass = "notice-banner is-success";
  else if (status === "passedWithWarnings" || status === "partial") bannerClass = "notice-banner is-warning";
  else if (["failed", "technicalError", "stale", "timedOut"].includes(status)) {
    bannerClass = "notice-banner is-danger";
  }

  const exportBtn = el(
    "button",
    {
      type: "button",
      class: "pill-btn",
      disabled: !isCurrent,
      onclick: async () => {
        const dest = await invoke?.("choose", {
          purpose: "save",
          suggested: `${pathBaseName(entry.path).replace(/\.[^.]+$/, "")}-pruefbericht.txt`,
        });
        if (!dest?.[0]) return;
        try {
          const state = await callEngine("exportValidation", {
            destination: dest[0],
            revision: getRevision(),
          });
          await applyEngineState?.(state, { reloadEntry: false });
          if (!state?.alert) showToast(t("Prüfbericht exportiert."));
        } catch (err) {
          showToast(String(err));
        }
      },
    },
    t("Prüfbericht exportieren …")
  );

  const steps = (res?.steps || []).map((step) =>
    el(
      "div",
      { class: "layer-row" },
      el("span", {}, step.title || ""),
      el("span", { class: "muted-note" }, step.status || "")
    )
  );

  const issues = (Array.isArray(result.issues) ? result.issues : []).slice(0, 60).map((issue) => {
    const cls =
      issue.severity === "error"
        ? "notice-banner is-danger"
        : issue.severity === "warning"
          ? "notice-banner is-warning"
          : "notice-banner is-info";
    const text = [issue.code, issue.message, issue.location].filter(Boolean).join(" — ");
    return el("div", { class: cls }, text);
  });

  container.replaceChildren(
    groupBox(
      t("Ergebnis der lokalen Rechnungsprüfung"),
      el("div", { class: bannerClass }, res?.title || status),
      !isCurrent
        ? el(
            "div",
            { class: "notice-banner is-warning" },
            t("Die Datei wurde seit der Prüfung verändert. Bitte erneut prüfen.")
          )
        : null,
      result.notice ? el("div", { class: "muted-note" }, result.notice) : null,
      ...steps,
      ...issues,
      el("div", { class: "inline-actions-row" }, exportBtn)
    )
  );
}
