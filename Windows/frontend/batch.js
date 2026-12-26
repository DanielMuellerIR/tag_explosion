// Alle 4 Stapel-Editoren für Tag Explosion Windows (P7):
// 1. Audio-Batch (BatchEditorView)
// 2. Bild-Batch (ImageBatchEditorView)
// 3. E-Book-Batch (EbookBatchEditorView)
// 4. Dokument-Batch (DocumentBatchEditorView)
// sowie die macOS-identischen Hinweise für Sidecars, E-Rechnungen, Playlists und gemischte Auswahlen.

import { el, groupBox, joinCommaList, safeImageDataUrl, splitCommaList, uniqueId } from "./dom.js";
import { createIcon } from "./icons.js";

function labeledControl(grid, labelText, control, wrapEl = null) {
  const id = control.id || uniqueId("bfld");
  control.id = id;
  grid.append(el("label", { class: "field-label", for: id }, labelText), wrapEl || control);
}

const AUDIO_BATCH_FIELDS = [
  ["ARTIST", "Künstler"],
  ["ALBUM", "Album"],
  ["ALBUMARTIST", "Albumkünstler"],
  ["GENRE", "Genre"],
  ["DATE", "Jahr"],
  ["DISCNUMBER", "CD"],
  ["COMPOSER", "Komponist"],
  ["COMMENT", "Kommentar"],
  ["TITLE", "Titel"],
];

let batchRenderSeq = 0;

function createSerializedBatchFlusher({
  paths,
  pendingChanges,
  applyBtn,
  callEngine,
  syncEngineState,
  applyEngineState,
  getRevision,
}) {
  let inFlight = null;
  return async function flushBatch({ reloadEntry = false } = {}) {
    if (inFlight) {
      await inFlight;
    }
    const keys = Object.keys(pendingChanges);
    if (keys.length === 0) return null;

    const run = (async () => {
      let lastState = null;
      while (Object.keys(pendingChanges).length > 0) {
        const snapshot = {};
        const sentEntries = [];
        for (const [k, v] of Object.entries(pendingChanges)) {
          snapshot[k] = structuredClone(v);
          sentEntries.push([k, v]);
        }
        let state;
        try {
          state = await callEngine("batchEdit", {
            paths,
            changes: snapshot,
            revision: getRevision(),
          });
        } catch (err) {
          // Bei veralteter Revision (z. B. revision_changed) aktuellen Engine-Stand nachladen,
          // ohne pendingChanges oder Flusher zu verlieren, damit der Retry mit aktueller Revision gelingt.
          try {
            const fresh = await callEngine("state", {});
            if (fresh) syncEngineState?.(fresh);
          } catch {
            // Nachladen best-effort
          }
          applyBtn.disabled = Object.keys(pendingChanges).length === 0;
          throw err;
        }
        // Erst nach erfolgreichem RPC genau die unverändert gesendeten Schlüssel entfernen;
        // während des RPC neu eingetippte Werte bleiben erhalten.
        for (const [k, origRef] of sentEntries) {
          if (pendingChanges[k] === origRef) {
            delete pendingChanges[k];
          }
        }
        applyBtn.disabled = Object.keys(pendingChanges).length === 0;
        lastState = state;
        // Solange noch weitere Eingaben anstehen, Detailbereich NICHT neu aufbauen
        // (sonst würde der registrierte Flusher samt offenem Entwurf ersetzt!).
        if (Object.keys(pendingChanges).length > 0) {
          syncEngineState?.(state);
        }
      }
      if (lastState) {
        if (reloadEntry) {
          await applyEngineState(lastState, { reloadEntry: true });
        } else {
          syncEngineState?.(lastState);
        }
      }
      return lastState;
    })();

    inFlight = run;
    try {
      return await run;
    } finally {
      if (inFlight === run) inFlight = null;
    }
  };
}

export function renderBatchEditor(pane, selectedEntries, ctx) {
  const { t, callEngine } = ctx;
  ctx.setBatchFlusher?.(null);
  const renderToken = String(++batchRenderSeq);
  pane.dataset.batchRenderToken = renderToken;

  // Vollständige Engine-Auswahl berücksichtigen (inkl. durch Filter ausgeblendeter Dateien).
  const paths =
    Array.isArray(ctx.selectedPaths) && ctx.selectedPaths.length > 0
      ? ctx.selectedPaths
      : selectedEntries.map((e) => e.path);
  const hiddenCount = Number(ctx.hiddenSelectionCount || 0);
  const visibleKinds = new Set(selectedEntries.map((e) => e.kind));

  // Wenn keine ausgeblendeten Dateien vorliegen, bekannte gemischte/Einzeltypen sofort abweisen.
  if (hiddenCount === 0) {
    if (visibleKinds.size !== 1) {
      renderBatchUnavailable(
        pane,
        t("Gemischte Auswahl"),
        t(
          "Wählen Sie eine Datei aus. Audio, Bilder, E-Books und Dokumente lassen sich auch je Typ gemeinsam bearbeiten."
        )
      );
      return;
    }

    const kind = selectedEntries[0].kind;
    if (kind === "sidecar") {
      renderBatchUnavailable(
        pane,
        t("Sidecars einzeln auswählen"),
        t("NFO- und Untertiteldateien werden einzeln bearbeitet.")
      );
      return;
    }
    if (kind === "invoice") {
      renderBatchUnavailable(
        pane,
        t("E-Rechnungen einzeln auswählen"),
        t("E-Rechnungen werden nur angezeigt und einzeln geöffnet.")
      );
      return;
    }
    if (kind === "playlist") {
      renderBatchUnavailable(
        pane,
        t("Playlists einzeln auswählen"),
        t("Playlists und Cue-Sheets werden einzeln bearbeitet.")
      );
      return;
    }
    if (!["audio", "image", "ebook", "document"].includes(kind)) {
      renderBatchUnavailable(
        pane,
        t("Dateien einzeln auswählen"),
        t("Diese Medienart wird nur einzeln angezeigt.")
      );
      return;
    }
  }

  const scroll = el("div", { class: "editor-scroll" });
  const col = el("div", { class: "editor-column" });
  col.appendChild(el("div", { class: "muted-note" }, t("Stapelansicht wird geladen …")));
  scroll.appendChild(col);
  pane.appendChild(scroll);

  callEngine("batchInfo", { paths })
    .then((info) => {
      if (!pane.isConnected || pane.dataset.batchRenderToken !== renderToken) return;
      // Swift DesktopPresentation.batchInfo liefert den Typ unter `info.first.kind`.
      const kind = info?.first?.kind || info?.kind || selectedEntries[0]?.kind;
      if (!["audio", "image", "ebook", "document"].includes(kind)) {
        pane.replaceChildren();
        renderBatchUnavailable(
          pane,
          t("Dateien einzeln auswählen"),
          t("Diese Medienart wird nur einzeln angezeigt.")
        );
        return;
      }
      col.replaceChildren();
      if (hiddenCount > 0) {
        col.appendChild(
          el(
            "div",
            { class: "notice-banner is-info" },
            `${hiddenCount} ${t("weitere ausgewählte Datei(en) sind durch den aktiven Filter ausgeblendet, werden aber mitbearbeitet.")}`
          )
        );
      }
      if (kind === "audio") renderAudioBatchInto(col, paths, info, ctx);
      else if (kind === "image") renderImageBatchInto(col, paths, info, ctx);
      else if (kind === "ebook") renderEbookBatchInto(col, paths, info, ctx);
      else if (kind === "document") renderDocumentBatchInto(col, paths, info, ctx);
    })
    .catch((err) => {
      if (!pane.isConnected || pane.dataset.batchRenderToken !== renderToken) return;
      const msg = String(err || "");
      if (msg.includes("desselben Typs") || msg.includes("mixed_selection")) {
        pane.replaceChildren();
        renderBatchUnavailable(
          pane,
          t("Gemischte Auswahl"),
          t(
            "Wählen Sie eine Datei aus. Audio, Bilder, E-Books und Dokumente lassen sich auch je Typ gemeinsam bearbeiten."
          )
        );
        return;
      }
      col.replaceChildren(el("div", { class: "notice-banner is-danger" }, msg));
    });
}

function renderBatchUnavailable(pane, title, description) {
  pane.appendChild(
    el(
      "div",
      { class: "empty-state" },
      el("div", { class: "empty-hero-icon" }, createIcon("lock", { size: 42 })),
      el(
        "div",
        { class: "empty-hero-copy" },
        el("h2", { class: "empty-hero-title" }, title),
        el("p", { class: "empty-hero-subtitle" }, description)
      )
    )
  );
}

function renderAudioBatchInto(col, paths, info, ctx) {
  const {
    t,
    callEngine,
    invoke,
    openPopover,
    applyEngineState,
    getRevision,
    showToast,
    openRulesDialog,
    openFilenameDialog,
    openLookupDialog,
  } = ctx;

  const mixedSet = new Set(info.mixed || []);
  const common = info.common || {};
  const writableSet = Array.isArray(info.writableKeys) ? new Set(info.writableKeys) : null;
  const isWritable = (k) => !info.readOnly && (!writableSet || writableSet.has(k));

  const coverBox = el(
    "div",
    { class: `cover-well${info.readOnly ? " is-readonly" : ""}` },
    el(
      "div",
      { class: "cover-placeholder" },
      createIcon("coverPlaceholder", { size: 32 }),
      el("div", { class: "cover-placeholder-text" }, t("Gemeinsames Cover"))
    )
  );
  callEngine("batchCoverPreview", { paths })
    .then((res) => {
      const url = safeImageDataUrl(res?.mimeType, res?.data);
      if (url) {
        coverBox.replaceChildren(el("img", { src: url, alt: "Cover" }));
      }
    })
    .catch(() => {});

  const runBatchCover = async (params) => {
    try {
      await ctx.flushEdits?.();
      const state = await callEngine("batchCover", {
        paths,
        revision: getRevision(),
        ...params,
      });
      await applyEngineState(state, { reloadEntry: true });
    } catch (err) {
      showToast(String(err));
    }
  };

  const gearBtn = el(
    "button",
    {
      type: "button",
      class: "icon-plain-btn",
      title: t("Cover-Werkzeuge"),
      disabled: info.readOnly,
      onclick: (ev) => {
        ev.stopPropagation();
        openPopover(gearBtn, [
          {
            label: t("Bild für alle setzen …"),
            onSelect: async () => {
              const picked = await invoke?.("choose", { purpose: "cover" });
              if (picked?.[0]) await runBatchCover({ action: "set", source: picked[0] });
            },
          },
          {
            label: t("Cover bei allen entfernen"),
            danger: true,
            onSelect: () => runBatchCover({ action: "remove" }),
          },
          { divider: true },
          {
            label: t("Ordner-Cover übernehmen"),
            onSelect: () => runBatchCover({ action: "folder" }),
          },
          { divider: true },
          { heading: t("Verkleinern auf …") },
          ...[500, 800, 1000, 1200].map((px) => ({
            label: `${px} px`,
            onSelect: () => runBatchCover({ action: "convert", maxPixelSize: px }),
          })),
          {
            label: t("Nach JPEG wandeln"),
            onSelect: () => runBatchCover({ action: "convert", format: "jpeg" }),
          },
          {
            label: t("Bild-Metadaten entfernen"),
            onSelect: () => runBatchCover({ action: "convert", stripMetadata: true }),
          },
        ]);
      },
    },
    createIcon("gear", { size: 14 })
  );

  col.appendChild(
    el(
      "div",
      { class: "editor-header" },
      el(
        "div",
        { class: "cover-well-wrap" },
        coverBox,
        el("div", { class: "cover-meta-row" }, gearBtn)
      ),
      el(
        "div",
        { class: "header-info" },
        el("h2", { class: "header-filename" }, `${paths.length} ${t("Audio-Dateien ausgewählt")}`),
        el(
          "div",
          { class: "header-folder" },
          t("Geänderte Felder werden für alle ausgewählten Dateien übernommen.")
        ),
        el(
          "div",
          { class: "header-actions" },
          el(
            "button",
            {
              type: "button",
              class: "pill-btn",
              disabled: info.readOnly,
              onclick: async () => {
                try {
                  await ctx.flushEdits?.();
                  const state = await callEngine("batchNumber", {
                    paths,
                    revision: getRevision(),
                  });
                  await applyEngineState(state, { reloadEntry: true });
                } catch (err) {
                  showToast(String(err));
                }
              },
            },
            t("Tracks nummerieren")
          ),
          el(
            "button",
            {
              type: "button",
              class: "pill-btn",
              disabled: info.readOnly,
              onclick: async () => {
                try {
                  await ctx.flushEdits?.();
                  const state = await callEngine("batchTitles", {
                    paths,
                    revision: getRevision(),
                  });
                  await applyEngineState(state, { reloadEntry: true });
                } catch (err) {
                  showToast(String(err));
                }
              },
            },
            t("Titel aus Dateinamen")
          ),
          el(
            "button",
            {
              type: "button",
              class: "pill-btn",
              onclick: () => openFilenameDialog("rename"),
            },
            createIcon("filename", { size: 13 }),
            t("Dateiname …")
          ),
          el(
            "button",
            {
              type: "button",
              class: "pill-btn",
              onclick: () => openRulesDialog(),
            },
            t("Regeln …")
          ),
          el(
            "button",
            {
              type: "button",
              class: "pill-btn",
              onclick: () => openLookupDialog(),
            },
            createIcon("globe", { size: 13 }),
            t("Online nachschlagen …")
          ),
          (() => {
            const plExportBtn = el(
              "button",
              {
                type: "button",
                class: "pill-btn",
                onclick: (ev) => {
                  ev.stopPropagation();
                  const formats = [
                    ["m3u8", "Extended M3U8 (.m3u8)"],
                    ["m3u", "Extended M3U (.m3u)"],
                    ["pls", "PLS (.pls)"],
                    ["xspf", "XSPF (.xspf)"],
                  ];
                  openPopover(
                    plExportBtn,
                    formats.map(([fmt, label]) => ({
                      label: `${t("Playlist exportieren als")} ${label}`,
                      onSelect: async () => {
                        try {
                          await ctx.flushEdits?.();
                        } catch (err) {
                          showToast(String(err));
                          return;
                        }
                        const dest = await invoke?.("choose", {
                          purpose: "save",
                          suggested: `playlist.${fmt}`,
                        });
                        if (!dest?.[0]) return;
                        try {
                          const state = await callEngine("exportPlaylist", {
                            paths,
                            destination: dest[0],
                            format: fmt,
                            absolutePaths: false,
                            title: "",
                            revision: getRevision(),
                          });
                          await applyEngineState(state, { reloadEntry: false });
                          if (!state?.alert) showToast(t("Playlist exportiert."));
                        } catch (err) {
                          showToast(String(err));
                        }
                      },
                    }))
                  );
                },
              },
              t("Playlist exportieren …"),
              createIcon("chevronDown", { size: 11 })
            );
            return plExportBtn;
          })()
        )
      )
    )
  );

  if (info.readOnly) {
    col.appendChild(
      el(
        "div",
        { class: "notice-banner is-warning" },
        createIcon("lock", { size: 15 }),
        t("Mindestens eine ausgewählte Datei ist schreibgeschützt.")
      )
    );
  }

  const pendingChanges = {};
  const applyBtn = el(
    "button",
    {
      type: "button",
      class: "pill-btn is-primary-pill",
      disabled: true,
      onclick: async () => {
        try {
          const state = await flushBatch({ reloadEntry: true });
          if (state && !state.alert && !state.conflict) {
            showToast(t("Stapeländerungen übernommen."));
          }
        } catch (err) {
          showToast(String(err));
        }
      },
    },
    t("Änderungen übernehmen")
  );
  const flushBatch = createSerializedBatchFlusher({
    paths,
    pendingChanges,
    applyBtn,
    callEngine,
    syncEngineState: ctx.syncEngineState,
    applyEngineState,
    getRevision,
  });
  ctx.setBatchFlusher?.(flushBatch);

  const grid = el("div", { class: "primary-grid" });
  const sourceKeys = info.sourceKeys || AUDIO_BATCH_FIELDS.map(([k]) => k);

  for (const [key, labelDe] of AUDIO_BATCH_FIELDS) {
    const isMixed = mixedSet.has(key);
    const val = Array.isArray(common[key]) ? common[key][0] || "" : "";
    const inp = el("input", {
      type: "text",
      class: "text-input",
      value: isMixed ? "" : val,
      placeholder: isMixed ? t("<gemischte Werte>") : "",
      disabled: !isWritable(key),
      oninput: () => {
        pendingChanges[key] = inp.value === "" ? [] : [inp.value];
        applyBtn.disabled = Object.keys(pendingChanges).length === 0;
      },
    });
    const copyBtn = el(
      "button",
      {
        type: "button",
        class: "copy-field-btn",
        disabled: !isWritable(key),
        title: t("Aus anderem Feld kopieren"),
        onclick: (ev) => {
          ev.stopPropagation();
          const items = sourceKeys
            .filter((sk) => sk !== key)
            .map((sk) => ({
              label: sk,
              onSelect: async () => {
                try {
                  await ctx.flushEdits?.();
                  const state = await callEngine("copyField", {
                    paths,
                    source: sk,
                    target: key,
                    revision: getRevision(),
                  });
                  await applyEngineState(state, { reloadEntry: true });
                } catch (err) {
                  showToast(String(err));
                }
              },
            }));
          openPopover(copyBtn, items, { alignRight: true });
        },
      },
      createIcon("copyField", { size: 14 }),
      createIcon("chevronDown", { size: 10 })
    );
    labeledControl(grid, t(labelDe), inp, el("div", { class: "field-control" }, inp, copyBtn));
  }

  col.appendChild(
    groupBox(t("Gemeinsame Tags"), grid, el("div", { class: "inline-actions-row" }, applyBtn))
  );

  if (Array.isArray(info.loudnessKeys) && info.loudnessKeys.length > 0 && !info.readOnly) {
    const loudLabels = {
      REPLAYGAIN_TRACK_GAIN: "Track Gain",
      REPLAYGAIN_TRACK_PEAK: "Track Peak",
      REPLAYGAIN_ALBUM_GAIN: "Album Gain",
      REPLAYGAIN_ALBUM_PEAK: "Album Peak",
      R128_TRACK_GAIN: "R128 Track Gain",
      R128_ALBUM_GAIN: "R128 Album Gain",
    };
    const loudGrid = el("div", { class: "primary-grid wide-labels" });
    for (const key of info.loudnessKeys) {
      const isMixed = mixedSet.has(key);
      const val = Array.isArray(common[key]) ? common[key][0] || "" : "";
      const inp = el("input", {
        type: "text",
        class: "text-input is-mono",
        value: isMixed ? "" : val,
        placeholder: isMixed ? t("<gemischte Werte>") : "",
        oninput: () => {
          pendingChanges[key] = inp.value === "" ? [] : [inp.value];
          applyBtn.disabled = Object.keys(pendingChanges).length === 0;
        },
      });
      labeledControl(loudGrid, loudLabels[key] || key, inp);
    }
    col.appendChild(groupBox(t("Lautstärke (ReplayGain / R128)"), loudGrid));
  }
}

function renderFieldBatchHelper(col, paths, info, ctx, title, specs, { includeRating = false } = {}) {
  const { t, callEngine, applyEngineState, getRevision, showToast, openRulesDialog } = ctx;
  const mixedSet = new Set(info.mixed || []);
  const common = info.common || {};
  const supported = Array.isArray(info.supportedFields) ? new Set(info.supportedFields) : null;
  const pendingChanges = {};
  const applyBtn = el(
    "button",
    {
      type: "button",
      class: "pill-btn is-primary-pill",
      disabled: true,
      onclick: async () => {
        try {
          const state = await flushBatch({ reloadEntry: true });
          if (state && !state.alert && !state.conflict) {
            showToast(t("Stapeländerungen übernommen."));
          }
        } catch (err) {
          showToast(String(err));
        }
      },
    },
    t("Änderungen übernehmen")
  );
  const flushBatch = createSerializedBatchFlusher({
    paths,
    pendingChanges,
    applyBtn,
    callEngine,
    syncEngineState: ctx.syncEngineState,
    applyEngineState,
    getRevision,
  });
  ctx.setBatchFlusher?.(flushBatch);

  col.appendChild(
    el(
      "div",
      { class: "header-info" },
      el("h2", { class: "header-filename" }, `${paths.length} ${title}`),
      el(
        "div",
        { class: "header-folder" },
        t("Geänderte Felder werden für alle ausgewählten Dateien übernommen.")
      ),
      el(
        "div",
        { class: "header-actions" },
        el("button", { type: "button", class: "pill-btn", onclick: () => openRulesDialog() }, t("Regeln …"))
      )
    )
  );

  if (info.readOnly) {
    col.appendChild(
      el(
        "div",
        { class: "notice-banner is-warning" },
        createIcon("lock", { size: 15 }),
        t("Mindestens eine ausgewählte Datei ist schreibgeschützt.")
      )
    );
  }

  const grid = el("div", { class: "primary-grid wide-labels" });
  for (const [key, labelDe, kind] of specs) {
    if (supported && !supported.has(key)) continue;
    const isMixed = mixedSet.has(key);
    const val = isMixed
      ? ""
      : kind === "comma"
        ? joinCommaList(common[key])
        : common[key] || "";
    const control =
      kind === "area"
        ? el("textarea", {
            class: "text-area",
            value: val,
            placeholder: isMixed ? t("<gemischte Werte>") : "",
            disabled: info.readOnly,
            oninput: () => {
              pendingChanges[key] = control.value;
              applyBtn.disabled = false;
            },
          })
        : el("input", {
            type: "text",
            class: "text-input",
            value: val,
            placeholder: isMixed
              ? t("<gemischte Werte>")
              : kind === "comma"
                ? t("Kommagetrennt")
                : "",
            disabled: info.readOnly,
            oninput: () => {
              pendingChanges[key] =
                kind === "comma" ? splitCommaList(control.value) : control.value;
              applyBtn.disabled = false;
            },
          });
    labeledControl(grid, t(labelDe), control);
  }

  if (includeRating) {
    const isMixed = mixedSet.has("rating");
    const sel = el(
      "select",
      {
        class: "sidebar-select rating-select",
        disabled: info.readOnly,
        onchange: () => {
          if (sel.value === "__keep__") delete pendingChanges.rating;
          else pendingChanges.rating = sel.value === "" ? null : Number(sel.value);
          applyBtn.disabled = Object.keys(pendingChanges).length === 0;
        },
      },
      ...(isMixed ? [el("option", { value: "__keep__", selected: true }, t("<gemischte Werte>"))] : []),
      el("option", { value: "", selected: !isMixed && common.rating == null }, t("Keine Bewertung")),
      ...[0, 1, 2, 3, 4, 5].map((n) =>
        el(
          "option",
          { value: String(n), selected: !isMixed && common.rating === n },
          n === 0 ? "0" : "★".repeat(n)
        )
      )
    );
    labeledControl(grid, t("Bewertung"), sel);
  }

  col.appendChild(
    groupBox(t("Gemeinsame Metadaten"), grid, el("div", { class: "inline-actions-row" }, applyBtn))
  );
}

function renderImageBatchInto(col, paths, info, ctx) {
  renderFieldBatchHelper(
    col,
    paths,
    info,
    ctx,
    ctx.t("Bilder ausgewählt"),
    [
      ["title", "Titel", "text"],
      ["description", "Beschreibung", "area"],
      ["keywords", "Schlagwörter", "comma"],
      ["creator", "Urheber", "text"],
      ["copyright", "Copyright", "text"],
      ["dateTimeOriginal", "Aufnahmedatum", "text"],
    ],
    { includeRating: true }
  );
}

function renderEbookBatchInto(col, paths, info, ctx) {
  renderFieldBatchHelper(col, paths, info, ctx, ctx.t("E-Books ausgewählt"), [
    ["title", "Titel", "text"],
    ["authors", "Autoren", "comma"],
    ["series", "Reihe", "text"],
    ["seriesIndex", "Band", "text"],
    ["publisher", "Verlag", "text"],
    ["language", "Sprache", "text"],
    ["date", "Datum", "text"],
    ["isbn", "ISBN", "text"],
    ["subjects", "Schlagwörter", "comma"],
    ["description", "Beschreibung", "area"],
  ]);
}

function renderDocumentBatchInto(col, paths, info, ctx) {
  renderFieldBatchHelper(col, paths, info, ctx, ctx.t("Dokumente ausgewählt"), [
    ["title", "Titel", "text"],
    ["authors", "Autoren", "comma"],
    ["subject", "Thema", "text"],
    ["keywords", "Schlagwörter", "comma"],
    ["publisher", "Verlag", "text"],
    ["language", "Sprache", "text"],
    ["category", "Kategorie", "text"],
    ["description", "Beschreibung", "area"],
  ]);
}
