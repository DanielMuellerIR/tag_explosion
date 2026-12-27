// Alle macOS-Paritäts-Dialoge (Sheets) für Tag Explosion Windows (P7):
// - Tag-Regeln (TagRulesSheet: Vorlagen, Bedingungen, Datei laden/speichern, Vorschau-Token, Anwenden)
// - Dateiname <-> Tags (FilenamePatternSheets: Parse & Rename inkl. Live-Vorschau)
// - Online-Lookup (OnlineLookupSheet: MusicBrainz / Discogs / AcoustID, Details, Track-Vorschau, Übernehmen)
// - Konsistenzprüfung (LibraryCheckSheet: check-RPC, Klick springt zur Datei)
// - Versionshistorie / Undo (VersionHistoryView: history, historyDiff, bestätigtes restore)
// - Speicherergebnisse & Konflikte (BatchSaveResults, DirtyConflict, ExternalImport, StaleWrite)
// - Einstellungen (SettingsView 540x600: AppPreferences, Windows Credential Manager, MediaInfo-Pfad)
// - WinGet-Werkzeugangebot (Windows-Pendant zu BrewToolInstallOffer)

import { el, formatBytes, formatDateISO, groupBox, pathBaseName, uniqueId } from "./dom.js";
import { createIcon } from "./icons.js";

function labeledField(grid, labelText, control) {
  const id = control.id || uniqueId("dfld");
  control.id = id;
  grid.append(el("label", { class: "field-label", for: id }, labelText), control);
}

export function hasOpenModal() {
  const existing = document.getElementById("active-sheet-dialog");
  return Boolean(existing && existing.open !== false);
}

function openModal({
  title,
  widthClass = "sheet-md",
  isConflict = false,
  onDismiss = null,
  buildBody,
  buildFooter,
}) {
  const existing = document.getElementById("active-sheet-dialog");
  if (existing) {
    // Einen offenen Konfliktdialog niemals durch einen regulären Dialog ersetzen.
    if (existing.dataset.conflict === "true" && !isConflict) {
      return null;
    }
    existing.remove();
  }

  const titleId = uniqueId("sheet-title");
  const dialog = el("dialog", {
    id: "active-sheet-dialog",
    class: `sheet-dialog ${widthClass}`,
    "aria-labelledby": titleId,
    "data-conflict": isConflict ? "true" : "false",
  });
  const close = () => {
    try {
      dialog.close();
    } catch {
      // Ignorieren
    }
    dialog.remove();
  };
  const dismiss = () => {
    if (typeof onDismiss === "function") {
      onDismiss(close);
    } else {
      close();
    }
  };

  const header = el(
    "div",
    { class: "sheet-header" },
    el("h3", { id: titleId, class: "sheet-title" }, title),
    el(
      "button",
      {
        type: "button",
        class: "icon-plain-btn",
        title: "Esc",
        "aria-label": "Schließen",
        onclick: dismiss,
      },
      createIcon("winClose", { size: 13 })
    )
  );
  const body = el("div", { class: "sheet-body" });
  const footer = el("div", { class: "sheet-footer" });

  dialog.append(header, body, footer);
  dialog.addEventListener("cancel", (ev) => {
    ev.preventDefault();
    dismiss();
  });

  document.body.appendChild(dialog);
  buildBody(body, { close, dismiss });
  if (buildFooter) {
    buildFooter(footer, { close, dismiss });
  } else {
    footer.appendChild(
      el("button", { type: "button", class: "pill-btn", onclick: dismiss }, "Schließen")
    );
  }
  if (typeof dialog.showModal === "function") {
    dialog.showModal();
  } else {
    dialog.setAttribute("open", "");
  }
  return { dialog, close, dismiss };
}

// ===== 1. Tag-Regeln (TagRulesSheet) =====

export async function openRulesDialog(ctx) {
  const { t, callEngine, invoke, applyEngineState, getRevision, getSelectedPaths, showToast } = ctx;
  const paths = getSelectedPaths();
  if (!paths.length) {
    showToast(t("Bitte zuerst mindestens eine Datei auswählen."));
    return;
  }
  let schema;
  try {
    schema = await callEngine("rulesSchema", {});
  } catch (err) {
    showToast(String(err));
    return;
  }

  let doc = structuredClone(schema.templates?.[0]?.document || { version: 1, rules: [] });
  let selectedIdx = 0;
  let previewToken = null;
  let previewSeq = 0;

  const formatChangeVals = (scalar, list) =>
    Array.isArray(list) && list.length > 0 ? list.join(", ") : scalar ?? "";

  openModal({
    title: t("Tag-Regeln"),
    widthClass: "sheet-lg",
    buildBody: (body, { close }) => {
      const errorBox = el("div", { class: "notice-banner is-danger", hidden: true });
      const listCol = el("div", { class: "rules-list-col" });
      const formCol = el("div", { class: "rules-form-col" });
      const previewBox = el("div", { class: "rules-preview-box" });
      const applyBtn = el(
        "button",
        {
          type: "button",
          class: "pill-btn is-primary-pill",
          disabled: true,
          onclick: async () => {
            if (!previewToken) return;
            try {
              const state = await callEngine("rulesApply", {
                paths,
                document: doc,
                token: previewToken,
                revision: getRevision(),
              });
              await applyEngineState(state, { reloadEntry: true });
              close();
              const failedBatch = (state?.batch || []).filter((r) => r.status === "failed");
              if (failedBatch.length > 0) {
                showToast(`${failedBatch.length} ${t("Datei(en) konnten nicht gespeichert werden.")}`);
              } else if (!state?.alert && !state?.conflict && !state?.staleWrite) {
                showToast(t("Tag-Regeln angewendet und gespeichert."));
              }
            } catch (err) {
              errorBox.textContent = String(err);
              errorBox.hidden = false;
            }
          },
        },
        t("Anwenden und speichern")
      );

      const invalidate = () => {
        previewSeq += 1;
        previewToken = null;
        applyBtn.disabled = true;
        previewBox.replaceChildren();
      };

      const templateSelect = el(
        "select",
        {
          class: "sidebar-select",
          "aria-label": t("Vorlage"),
          onchange: () => {
            const tpl = (schema.templates || []).find((x) => x.id === templateSelect.value);
            if (tpl?.document) {
              doc = structuredClone(tpl.document);
              selectedIdx = 0;
              invalidate();
              redraw();
            }
          },
        },
        ...(schema.templates || []).map((tpl) => el("option", { value: tpl.id }, tpl.title))
      );

      const previewBtn = el(
        "button",
        {
          type: "button",
          class: "pill-btn",
          onclick: async () => {
            errorBox.hidden = true;
            const seq = ++previewSeq;
            previewToken = null;
            applyBtn.disabled = true;
            const docSnapshot = structuredClone(doc);
            const docSerialized = JSON.stringify(docSnapshot);
            previewBox.replaceChildren(el("div", { class: "muted-note" }, t("Vorschau wird berechnet …")));
            try {
              const res = await callEngine("rulesPreview", {
                paths,
                document: docSnapshot,
                confirmable: true,
                revision: getRevision(),
              });
              if (seq !== previewSeq || JSON.stringify(doc) !== docSerialized) {
                return;
              }
              previewToken = res.token || null;
              const plans = res.plans || [];
              const changed = plans.filter((p) => (p.changes || []).length > 0);
              if (!changed.length) {
                previewBox.replaceChildren(
                  el("div", { class: "notice-banner is-info" }, t("Keine Änderungen für die Auswahl."))
                );
                applyBtn.disabled = true;
              } else {
                const rows = changed.flatMap((plan) =>
                  (plan.changes || []).map((c) =>
                    el(
                      "tr",
                      {},
                      el("td", {}, pathBaseName(plan.path)),
                      el("td", { class: "mono-cell" }, c.field || ""),
                      el("td", { class: "muted-note" }, formatChangeVals(c.old, c.oldValues)),
                      el("td", {}, formatChangeVals(c.new, c.newValues))
                    )
                  )
                );
                previewBox.replaceChildren(
                  el(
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
                          el("th", {}, t("Datei")),
                          el("th", {}, t("Feld")),
                          el("th", {}, t("Vorher")),
                          el("th", {}, t("Nachher"))
                        )
                      ),
                      el("tbody", {}, ...rows)
                    )
                  )
                );
                applyBtn.disabled = !previewToken;
              }
            } catch (err) {
              if (seq !== previewSeq) return;
              previewToken = null;
              applyBtn.disabled = true;
              errorBox.textContent = String(err);
              errorBox.hidden = false;
              previewBox.replaceChildren();
            }
          },
        },
        t("Vorschau prüfen")
      );

      const loadFileBtn = el(
        "button",
        {
          type: "button",
          class: "pill-btn",
          onclick: async () => {
            const picked = await invoke?.("choose", { purpose: "archive" });
            if (!picked?.[0]) return;
            try {
              const raw = await callEngine("readRules", { source: picked[0] });
              doc = JSON.parse(raw);
              selectedIdx = 0;
              invalidate();
              redraw();
            } catch (err) {
              errorBox.textContent = String(err);
              errorBox.hidden = false;
            }
          },
        },
        t("Regeldatei laden …")
      );

      const saveFileBtn = el(
        "button",
        {
          type: "button",
          class: "pill-btn",
          onclick: async () => {
            const dest = await invoke?.("choose", { purpose: "save", suggested: "rules.json" });
            if (!dest?.[0]) return;
            try {
              const state = await callEngine("saveRules", {
                document: doc,
                destination: dest[0],
                revision: getRevision(),
              });
              invalidate();
              await applyEngineState(state, { reloadEntry: false });
              if (!state?.alert) showToast(t("Regeldatei gespeichert."));
            } catch (err) {
              errorBox.textContent = String(err);
              errorBox.hidden = false;
            }
          },
        },
        t("Speichern …")
      );

      function redraw() {
        doc.rules = Array.isArray(doc.rules) ? doc.rules : [];
        selectedIdx = Math.max(0, Math.min(selectedIdx, doc.rules.length - 1));
        listCol.replaceChildren(
          ...doc.rules.map((r, i) =>
            el(
              "button",
              {
                type: "button",
                class: `file-row rule-list-btn${i === selectedIdx ? " is-selected" : ""}`,
                onclick: () => {
                  selectedIdx = i;
                  redraw();
                },
              },
              `${i + 1}. ${(schema.actions || []).find((a) => a.id === r.action)?.title || r.action} · ${r.field || "*"}`
            )
          ),
          el(
            "div",
            { class: "inline-actions-row" },
            el(
              "button",
              {
                type: "button",
                class: "pill-btn",
                onclick: () => {
                  doc.rules.push({ action: "trim", field: "*" });
                  selectedIdx = doc.rules.length - 1;
                  invalidate();
                  redraw();
                },
              },
              "+ ",
              t("Regel")
            ),
            el(
              "button",
              {
                type: "button",
                class: "pill-btn",
                disabled: doc.rules.length === 0,
                onclick: () => {
                  doc.rules.splice(selectedIdx, 1);
                  invalidate();
                  redraw();
                },
              },
              t("Entfernen")
            )
          )
        );

        formCol.replaceChildren();
        const rule = doc.rules[selectedIdx];
        if (!rule) {
          formCol.appendChild(el("div", { class: "muted-note" }, t("Keine Regel ausgewählt.")));
          return;
        }
        const grid = el("div", { class: "primary-grid wide-labels" });
        const actionSel = el(
          "select",
          {
            class: "sidebar-select",
            onchange: () => {
              rule.action = actionSel.value;
              if (rule.action === "set") rule.value = rule.value ?? "";
              else if (rule.action === "copy") rule.from = rule.from || "ARTIST";
              else if (rule.action === "replace") {
                rule.search = rule.search ?? "";
                rule.replacement = rule.replacement ?? "";
              } else if (rule.action === "case") {
                rule.mode = rule.mode || schema.modes?.[0]?.id || "title";
              }
              invalidate();
              redraw();
            },
          },
          ...(schema.actions || []).map((a) =>
            el("option", { value: a.id, selected: a.id === rule.action }, a.title)
          )
        );
        const fieldIn = el("input", {
          type: "text",
          class: "text-input is-mono",
          value: rule.field || "",
          oninput: () => {
            rule.field = fieldIn.value;
            invalidate();
          },
        });
        labeledField(grid, t("Aktion"), actionSel);
        labeledField(grid, t("Zielfeld"), fieldIn);

        if (rule.action === "set") {
          rule.value = rule.value ?? "";
          const valIn = el("input", {
            type: "text",
            class: "text-input",
            value: rule.value,
            oninput: () => {
              rule.value = valIn.value;
              invalidate();
            },
          });
          labeledField(grid, t("Wert"), valIn);
        } else if (rule.action === "copy") {
          rule.from = rule.from || "ARTIST";
          const fromIn = el("input", {
            type: "text",
            class: "text-input is-mono",
            value: rule.from,
            oninput: () => {
              rule.from = fromIn.value;
              invalidate();
            },
          });
          labeledField(grid, t("Quellfeld"), fromIn);
        } else if (rule.action === "replace") {
          rule.search = rule.search ?? "";
          rule.replacement = rule.replacement ?? "";
          const sIn = el("input", {
            type: "text",
            class: "text-input",
            value: rule.search,
            oninput: () => {
              rule.search = sIn.value;
              invalidate();
            },
          });
          const rIn = el("input", {
            type: "text",
            class: "text-input",
            value: rule.replacement,
            oninput: () => {
              rule.replacement = rIn.value;
              invalidate();
            },
          });
          labeledField(grid, t("Suchen"), sIn);
          labeledField(grid, t("Ersetzen durch"), rIn);
        } else if (rule.action === "case") {
          rule.mode = rule.mode || schema.modes?.[0]?.id || "title";
          const modeSel = el(
            "select",
            {
              class: "sidebar-select",
              onchange: () => {
                rule.mode = modeSel.value;
                invalidate();
              },
            },
            ...(schema.modes || []).map((m) =>
              el("option", { value: m.id, selected: m.id === rule.mode }, m.title)
            )
          );
          labeledField(grid, t("Schreibweise"), modeSel);
        }

        // Medienarten-Filter (`kinds`): leerer Schema-Eintrag (`""`) = „Alle Medienarten“ (exklusiv, entfernt `kinds`)
        if (Array.isArray(schema.kinds) && schema.kinds.length > 0) {
          const specificKinds = new Set(
            Array.isArray(rule.kinds) ? rule.kinds.filter((v) => typeof v === "string" && v !== "") : []
          );
          const kindsWrap = el(
            "div",
            { class: "sidebar-checks" },
            ...schema.kinds.map((k) => {
              const id = typeof k === "string" ? k : k.id;
              const titleText = typeof k === "string" ? k : k.title || k.id;
              const isAll = id === "";
              const cb = el("input", {
                type: "checkbox",
                checked: isAll ? specificKinds.size === 0 : specificKinds.has(id),
                onchange: () => {
                  if (isAll) {
                    specificKinds.clear();
                    delete rule.kinds;
                  } else {
                    if (cb.checked) specificKinds.add(id);
                    else specificKinds.delete(id);
                    if (specificKinds.size > 0) rule.kinds = [...specificKinds];
                    else delete rule.kinds;
                  }
                  invalidate();
                  redraw();
                },
              });
              return el("label", { class: "sidebar-check" }, cb, el("span", {}, titleText));
            })
          );
          grid.append(el("span", { class: "field-label" }, t("Medienarten")), kindsWrap);
        }

        // Bedingung (`when`: Swift CodingKeys = field, is, value, ignoreCase)
        if (Array.isArray(schema.tests) && schema.tests.length > 0) {
          const currentTest = rule.when?.is || rule.when?.test || "";
          const testSel = el(
            "select",
            {
              class: "sidebar-select",
              onchange: () => {
                if (!testSel.value) {
                  delete rule.when;
                } else {
                  const needsValue = !["empty", "notEmpty"].includes(testSel.value);
                  rule.when = {
                    field: rule.when?.field || rule.field || "TITLE",
                    is: testSel.value,
                    ...(needsValue
                      ? {
                          value: rule.when?.value ?? "",
                          ...(rule.when?.ignoreCase ? { ignoreCase: true } : {}),
                        }
                      : {}),
                  };
                }
                invalidate();
                redraw();
              },
            },
            el("option", { value: "", selected: !currentTest }, t("Immer anwenden")),
            ...schema.tests.map((testOpt) => {
              const id = typeof testOpt === "string" ? testOpt : testOpt.id;
              const label = typeof testOpt === "string" ? testOpt : testOpt.title || testOpt.id;
              return el("option", { value: id, selected: currentTest === id }, label);
            })
          );
          labeledField(grid, t("Bedingung"), testSel);

          if (rule.when) {
            const condFieldIn = el("input", {
              type: "text",
              class: "text-input is-mono",
              value: rule.when.field || "",
              oninput: () => {
                rule.when.field = condFieldIn.value;
                invalidate();
              },
            });
            labeledField(grid, t("Prüffeld"), condFieldIn);

            if (!["empty", "notEmpty"].includes(rule.when.is || rule.when.test)) {
              const condValIn = el("input", {
                type: "text",
                class: "text-input",
                value: rule.when.value || "",
                oninput: () => {
                  rule.when.value = condValIn.value;
                  invalidate();
                },
              });
              labeledField(grid, t("Vergleichswert"), condValIn);

              const ignoreCaseCb = el("input", {
                type: "checkbox",
                checked: Boolean(rule.when.ignoreCase),
                onchange: () => {
                  if (ignoreCaseCb.checked) rule.when.ignoreCase = true;
                  else delete rule.when.ignoreCase;
                  invalidate();
                },
              });
              grid.append(
                el("span", { class: "field-label" }, ""),
                el("label", { class: "sidebar-check" }, ignoreCaseCb, el("span", {}, t("Groß-/Kleinschreibung ignorieren")))
              );
            }
          }
        }
        formCol.appendChild(grid);
      }

      redraw();

      body.append(
        el(
          "div",
          { class: "inline-actions-row" },
          el("span", { class: "muted-note" }, `${t("Vorlage")}:`),
          templateSelect,
          loadFileBtn,
          saveFileBtn
        ),
        errorBox,
        el("div", { class: "rules-split" }, listCol, formCol),
        el("div", { class: "inline-actions-row" }, previewBtn, applyBtn),
        previewBox
      );
    },
  });
}

// ===== 2. Dateiname <-> Tags (Parse & Rename) =====

export function openFilenameDialog(mode, ctx) {
  const { t, callEngine, applyEngineState, getRevision, getSelectedPaths, showToast } = ctx;
  const paths = getSelectedPaths();
  if (!paths.length) {
    showToast(t("Bitte zuerst mindestens eine Datei auswählen."));
    return;
  }

  let currentMode = mode === "parse" ? "parse" : "rename";
  openModal({
    title: t("Dateiname ↔ Tags"),
    widthClass: "sheet-md",
    buildBody: (body, { close }) => {
      const patternIn = el("input", {
        type: "text",
        class: "text-input is-mono",
        value: "%{track} - %{title}",
        "aria-label": t("Muster"),
      });
      const previewEl = el("div", {});
      const errorEl = el("div", { class: "notice-banner is-danger", hidden: true });

      const presets = [
        "%{track} - %{title}",
        "%{artist} - %{title}",
        "%{track} - %{artist} - %{title}",
      ];
      const presetRow = el(
        "div",
        { class: "inline-actions-row" },
        ...presets.map((p) =>
          el(
            "button",
            {
              type: "button",
              class: "pill-btn",
              onclick: () => {
                patternIn.value = p;
                if (currentMode === "rename") loadRenamePreview();
              },
            },
            p
          )
        )
      );

      async function loadRenamePreview() {
        errorEl.hidden = true;
        previewEl.replaceChildren(el("div", { class: "muted-note" }, t("Vorschau wird berechnet …")));
        try {
          const plan = await callEngine("renamePreview", {
            paths,
            pattern: patternIn.value,
          });
          const items = Array.isArray(plan?.items) ? plan.items : Array.isArray(plan) ? plan : [];
          if (!items.length) {
            previewEl.replaceChildren(el("div", { class: "muted-note" }, t("Keine Umbenennungen.")));
            return;
          }
          previewEl.replaceChildren(
            el(
              "div",
              { class: "data-table-wrap" },
              el(
                "table",
                { class: "data-table" },
                el(
                  "thead",
                  {},
                  el("tr", {}, el("th", {}, t("Aktuell")), el("th", {}, t("Neu")), el("th", {}, t("Status")))
                ),
                el(
                  "tbody",
                  {},
                  ...items.map((it) => {
                    const statusText =
                      it.status === "conflict"
                        ? [t("Konflikt"), it.reason].filter(Boolean).join(": ")
                        : it.status === "unchanged"
                          ? t("Unverändert")
                          : it.status || "OK";
                    return el(
                      "tr",
                      {},
                      el("td", {}, pathBaseName(it.source || "")),
                      el("td", {}, pathBaseName(it.target || "")),
                      el("td", { class: "muted-note" }, statusText)
                    );
                  })
                )
              )
            )
          );
        } catch (err) {
          errorEl.textContent = String(err);
          errorEl.hidden = false;
          previewEl.replaceChildren();
        }
      }

      const modeTabs = el(
        "div",
        { class: "segmented", role: "tablist" },
        ...[
          ["rename", t("Nach Muster umbenennen")],
          ["parse", t("Aus Dateiname übernehmen")],
        ].map(([id, label]) =>
          el(
            "button",
            {
              type: "button",
              class: `segmented-btn${currentMode === id ? " is-active" : ""}`,
              onclick: (ev) => {
                currentMode = id;
                modeTabs.querySelectorAll("button").forEach((b) => b.classList.remove("is-active"));
                ev.currentTarget.classList.add("is-active");
                runBtn.textContent =
                  currentMode === "rename" ? t("Umbenennen") : t("Tags übernehmen");
                previewEl.replaceChildren();
                if (currentMode === "rename") loadRenamePreview();
              },
            },
            label
          )
        )
      );

      const runBtn = el(
        "button",
        {
          type: "button",
          class: "pill-btn is-primary-pill",
          onclick: async () => {
            errorEl.hidden = true;
            try {
              if (currentMode === "rename") {
                const state = await callEngine("rename", {
                  paths,
                  pattern: patternIn.value,
                  revision: getRevision(),
                });
                await applyEngineState(state, { reloadEntry: true });
                close();
                if (!state?.alert && !state?.conflict) showToast(t("Dateien umbenannt."));
              } else {
                const res = await callEngine("parseFilename", {
                  paths,
                  pattern: patternIn.value,
                  revision: getRevision(),
                });
                if (res?.state) await applyEngineState(res.state, { reloadEntry: true });
                close();
                if (!res?.state?.alert && !res?.state?.conflict) {
                  showToast(`${res?.applied ?? 0} ${t("Datei(en) übernommen.")}`);
                }
              }
            } catch (err) {
              errorEl.textContent = String(err);
              errorEl.hidden = false;
            }
          },
        },
        currentMode === "rename" ? t("Umbenennen") : t("Tags übernehmen")
      );

      patternIn.addEventListener("change", () => {
        if (currentMode === "rename") loadRenamePreview();
      });

      body.append(
        el("div", { class: "inspector-tabs-wrap" }, modeTabs),
        groupBox(
          t("Muster"),
          patternIn,
          presetRow,
          el(
            "div",
            { class: "muted-note" },
            "%{track} · %{disc} · %{title} · %{artist} · %{album} · %{albumartist} · %{year} · %{genre}"
          )
        ),
        errorEl,
        el(
          "div",
          { class: "inline-actions-row" },
          el("button", { type: "button", class: "pill-btn", onclick: loadRenamePreview }, t("Vorschau")),
          runBtn
        ),
        previewEl
      );
      if (currentMode === "rename") loadRenamePreview();
    },
  });
}

// ===== 3. Online-Lookup (OnlineLookupSheet) =====

export async function openLookupDialog(ctx) {
  const { t, callEngine, applyEngineState, getRevision, getSelectedPaths, showToast, openSettingsDialog } = ctx;
  const paths = getSelectedPaths();
  if (!paths.length) {
    showToast(t("Bitte zuerst mindestens eine Datei auswählen."));
    return;
  }

  let initialQuery = { artist: "", album: "", title: "", year: "" };
  try {
    initialQuery = (await callEngine("lookupQuery", { paths })) || initialQuery;
  } catch {
    // Fallback
  }

  openModal({
    title: t("Online nachschlagen"),
    widthClass: "sheet-lg",
    buildBody: (body, { close }) => {
      const sourceSel = el(
        "select",
        { class: "sidebar-select" },
        el("option", { value: "musicbrainz" }, "MusicBrainz"),
        el("option", { value: "discogs" }, "Discogs"),
        el("option", { value: "acoustid" }, "AcoustID (fpcalc)")
      );
      const artistIn = el("input", { type: "text", class: "text-input", value: initialQuery.artist || "" });
      const albumIn = el("input", { type: "text", class: "text-input", value: initialQuery.album || "" });
      const titleIn = el("input", { type: "text", class: "text-input", value: initialQuery.title || "" });
      const yearIn = el("input", { type: "text", class: "text-input", value: initialQuery.year || "" });

      const cbCover = el("input", { type: "checkbox", checked: true });
      const cbIds = el("input", { type: "checkbox", checked: true });
      const cbOverwrite = el("input", { type: "checkbox", checked: false });

      const errorBox = el("div", { class: "notice-banner is-danger", hidden: true });
      const resultsList = el("div", { class: "lookup-results" });
      const previewArea = el("div", {});

      let activeCandidate = null;
      let displayedPreview = null;
      let lookupSeq = 0;
      let searchSeq = 0;

      const currentOptions = () => ({
        includeCover: cbCover.checked,
        includeIdentifiers: cbIds.checked,
        overwriteExisting: cbOverwrite.checked,
      });

      const invalidateLookupPreview = () => {
        lookupSeq += 1;
        displayedPreview = null;
        applyBtn.disabled = true;
      };

      const applyBtn = el(
        "button",
        {
          type: "button",
          class: "pill-btn is-primary-pill",
          disabled: true,
          onclick: async () => {
            if (!displayedPreview) return;
            const opts = currentOptions();
            if (
              displayedPreview.includeCover !== opts.includeCover ||
              displayedPreview.includeIdentifiers !== opts.includeIdentifiers ||
              displayedPreview.overwriteExisting !== opts.overwriteExisting ||
              displayedPreview.revision !== getRevision()
            ) {
              invalidateLookupPreview();
              return;
            }
            try {
              const state = await callEngine("lookupApply", {
                paths: displayedPreview.paths,
                id: displayedPreview.id,
                includeCover: displayedPreview.includeCover,
                includeIdentifiers: displayedPreview.includeIdentifiers,
                overwriteExisting: displayedPreview.overwriteExisting,
                revision: displayedPreview.revision,
              });
              await applyEngineState(state, { reloadEntry: true });
              close();
              if (!state?.alert && !state?.conflict) {
                showToast(t("Online-Treffer in Bearbeitungspuffer übernommen."));
              }
            } catch (err) {
              errorBox.textContent = String(err);
              errorBox.hidden = false;
            }
          },
        },
        t("Treffer übernehmen")
      );

      async function selectCandidate(cand) {
        activeCandidate = cand;
        const seq = ++lookupSeq;
        displayedPreview = null;
        applyBtn.disabled = true;
        errorBox.hidden = true;
        const source = sourceSel.value;
        const opts = currentOptions();
        const rev = getRevision();
        previewArea.replaceChildren(el("div", { class: "muted-note" }, t("Details & Zuordnung werden geladen …")));
        try {
          const details = await callEngine("lookupDetails", { id: cand.id, source });
          if (seq !== lookupSeq || activeCandidate !== cand) return;
          const resolvedId = details?.id || cand.id;
          const plans = await callEngine("lookupPreview", {
            paths,
            id: resolvedId,
            includeCover: opts.includeCover,
            includeIdentifiers: opts.includeIdentifiers,
            overwriteExisting: opts.overwriteExisting,
          });
          if (seq !== lookupSeq || activeCandidate !== cand) return;
          const curOpts = currentOptions();
          if (
            curOpts.includeCover !== opts.includeCover ||
            curOpts.includeIdentifiers !== opts.includeIdentifiers ||
            curOpts.overwriteExisting !== opts.overwriteExisting ||
            getRevision() !== rev
          ) {
            return;
          }
          const rows = (plans || []).flatMap((p) =>
            p.applicable === false
              ? [el("tr", {}, el("td", {}, pathBaseName(p.path)),
                  el("td", { colspan: 2 }, t("Übersprungen – kein passender Titel")))]
              : (p.changes || []).map((c) =>
              el(
                "tr",
                {},
                el("td", {}, pathBaseName(p.path)),
                el("td", { class: "mono-cell" }, c.key || c.field || ""),
                el("td", {}, c.newValue ?? c.new ?? c.after ?? "")
              )
            )
          );
          previewArea.replaceChildren(
            groupBox(
              `${cand.artist || ""} — ${cand.album || ""}`,
              rows.length
                ? el(
                    "div",
                    { class: "data-table-wrap" },
                    el(
                      "table",
                      { class: "data-table" },
                      el("thead", {}, el("tr", {}, el("th", {}, t("Datei")), el("th", {}, t("Feld")), el("th", {}, t("Neu")))),
                      el("tbody", {}, ...rows)
                    )
                  )
                : el("div", { class: "muted-note" }, t("Keine neuen Felder (ggf. „Bestehende überschreiben“ aktivieren)."))
            )
          );
          if (!(plans || []).some((p) => p.applicable !== false)) {
            displayedPreview = null;
            applyBtn.disabled = true;
            return;
          }
          displayedPreview = {
            id: resolvedId,
            source,
            paths: [...paths],
            revision: rev,
            ...opts,
          };
          applyBtn.disabled = false;
        } catch (err) {
          if (seq !== lookupSeq) return;
          displayedPreview = null;
          applyBtn.disabled = true;
          errorBox.textContent = String(err);
          errorBox.hidden = false;
          previewArea.replaceChildren();
        }
      }

      const onOptionChange = () => {
        invalidateLookupPreview();
        if (activeCandidate) {
          selectCandidate(activeCandidate);
        } else {
          previewArea.replaceChildren();
        }
      };
      cbCover.addEventListener("change", onOptionChange);
      cbIds.addEventListener("change", onOptionChange);
      cbOverwrite.addEventListener("change", onOptionChange);
      sourceSel.addEventListener("change", () => {
        searchSeq += 1;
        activeCandidate = null;
        invalidateLookupPreview();
        resultsList.replaceChildren();
        previewArea.replaceChildren();
      });

      const searchBtn = el(
        "button",
        {
          type: "button",
          class: "pill-btn is-primary-pill",
          onclick: async () => {
            errorBox.hidden = true;
            const sSeq = ++searchSeq;
            const source = sourceSel.value;
            activeCandidate = null;
            invalidateLookupPreview();
            resultsList.replaceChildren(el("div", { class: "muted-note" }, t("Suche läuft …")));
            previewArea.replaceChildren();
            try {
              const found = await callEngine("lookupSearch", {
                paths,
                path: paths[0],
                source,
                query: {
                  artist: artistIn.value.trim(),
                  album: albumIn.value.trim(),
                  title: titleIn.value.trim(),
                  year: yearIn.value.trim(),
                },
              });
              if (sSeq !== searchSeq || source !== sourceSel.value) return;
              const list = Array.isArray(found) ? found : [];
              if (!list.length) {
                resultsList.replaceChildren(el("div", { class: "muted-note" }, t("Keine Treffer gefunden.")));
                return;
              }
              resultsList.replaceChildren(
                ...list.map((c) =>
                  el(
                    "button",
                    {
                      type: "button",
                      class: "file-row rule-list-btn",
                      onclick: () => selectCandidate(c),
                    },
                    el(
                      "div",
                      { class: "file-row-text" },
                      el("div", { class: "file-row-title" }, `${c.artist || "?"} — ${c.album || "?"}`),
                      el(
                        "div",
                        { class: "file-row-sub" },
                        [c.year, c.country, c.label, c.trackCount ? `${c.trackCount} Tracks` : null, `${c.score ?? 0}%`]
                          .filter(Boolean)
                          .join(" · ")
                      )
                    )
                  )
                )
              );
            } catch (err) {
              if (sSeq !== searchSeq || source !== sourceSel.value) return;
              errorBox.replaceChildren(
                document.createTextNode(String(err)),
                " ",
                el(
                  "button",
                  {
                    type: "button",
                    class: "pill-btn",
                    onclick: () => {
                      close();
                      openSettingsDialog();
                    },
                  },
                  t("Einstellungen öffnen")
                )
              );
              errorBox.hidden = false;
              resultsList.replaceChildren();
            }
          },
        },
        t("Suchen")
      );

      const grid = el(
        "div",
        { class: "primary-grid" },
        el("label", { class: "field-label" }, t("Dienst")),
        sourceSel,
        el("label", { class: "field-label" }, t("Künstler")),
        artistIn,
        el("label", { class: "field-label" }, t("Album")),
        albumIn,
        el("label", { class: "field-label" }, t("Titel")),
        titleIn,
        el("label", { class: "field-label" }, t("Jahr")),
        yearIn
      );

      body.append(
        groupBox(
          t("Suchkriterien"),
          grid,
          el(
            "div",
            { class: "sidebar-checks" },
            el("label", { class: "sidebar-check" }, cbCover, el("span", {}, t("Cover übernehmen"))),
            el("label", { class: "sidebar-check" }, cbIds, el("span", {}, t("Kennungen (MBID/ISRC)"))),
            el("label", { class: "sidebar-check" }, cbOverwrite, el("span", {}, t("Bestehende überschreiben")))
          ),
          el("div", { class: "inline-actions-row" }, searchBtn, applyBtn)
        ),
        errorBox,
        resultsList,
        previewArea
      );
    },
  });
}

// ===== 4. Konsistenzprüfung (LibraryCheckSheet) =====

export function openLibraryCheckDialog(ctx) {
  const { t, callEngine, selectPaths } = ctx;

  openModal({
    title: t("Konsistenzprüfung"),
    widthClass: "sheet-lg",
    buildBody: (body, { close }) => {
      const patternIn = el("input", {
        type: "text",
        class: "text-input is-mono",
        placeholder: t("Optionales Dateinamen-Muster (z. B. %{track} - %{title})"),
        "aria-label": t("Optionales Dateinamen-Muster"),
      });
      const resultBox = el("div", {});

      async function runCheck() {
        resultBox.replaceChildren(el("div", { class: "muted-note" }, t("Dateien werden geprüft …")));
        try {
          const params = { allLoaded: true };
          if (patternIn.value.trim()) params.pattern = patternIn.value.trim();
          const report = await callEngine("check", params);
          const issues = Array.isArray(report?.findings)
            ? report.findings
            : Array.isArray(report?.issues)
              ? report.issues
              : [];
          if (!issues.length) {
            resultBox.replaceChildren(
              el(
                "div",
                { class: "notice-banner is-success" },
                `${t("Keine Auffälligkeiten in")} ${report.checkedFiles} ${t("Datei(en) gefunden.")}`
              )
            );
            return;
          }
          resultBox.replaceChildren(
            el(
              "div",
              { class: "data-table-wrap" },
              el(
                "table",
                { class: "data-table" },
                el(
                  "thead",
                  {},
                  el("tr", {}, el("th", {}, t("Dateien")), el("th", {}, t("Schwere")), el("th", {}, t("Hinweis")))
                ),
                el(
                  "tbody",
                  {},
                  ...issues.map((item) => {
                    const itemFiles = Array.isArray(item.files) && item.files.length > 0
                      ? item.files
                      : [item.path || item.url].filter(Boolean);
                    const fileCell = itemFiles.length
                      ? el(
                          "div",
                          { class: "inline-actions-row" },
                          ...itemFiles.map((filePath) =>
                            el(
                              "button",
                              {
                                type: "button",
                                class: "link-menu-btn",
                                onclick: () => {
                                  selectPaths([filePath]);
                                  close();
                                },
                              },
                              pathBaseName(filePath)
                            )
                          )
                        )
                      : el("span", { class: "muted-note" }, item.group || "—");
                    return el(
                      "tr",
                      {},
                      el("td", {}, fileCell),
                      el("td", { class: "mono-cell" }, item.severity || "info"),
                      el("td", {}, [item.group, item.message || item.description].filter(Boolean).join(" · "))
                    );
                  })
                )
              )
            )
          );
        } catch (err) {
          resultBox.replaceChildren(el("div", { class: "notice-banner is-danger" }, String(err)));
        }
      }

      body.append(
        el(
          "div",
          { class: "inline-form-row" },
          patternIn,
          el("button", { type: "button", class: "pill-btn is-primary-pill", onclick: runCheck }, t("Prüfen"))
        ),
        resultBox
      );
      runCheck();
    },
  });
}

// ===== 5. Versionshistorie / Undo (VersionHistoryView) =====

export function openHistoryDialog(path, ctx) {
  const { t, callEngine, applyEngineState, getRevision, showToast } = ctx;

  openModal({
    title: `${t("Versionshistorie")} — ${pathBaseName(path)}`,
    widthClass: "sheet-lg",
    buildBody: (body, { close }) => {
      const listEl = el("div", { class: "rules-list-col" });
      const diffEl = el("div", { class: "rules-form-col" });
      const statusEl = el("div", { class: "muted-note" }, t("Sicherungen werden geladen …"));
      body.append(statusEl, el("div", { class: "rules-split" }, listEl, diffEl));

      callEngine("history", { path })
        .then((versions) => {
          const list = Array.isArray(versions) ? versions : [];
          statusEl.textContent = list.length
            ? `${list.length} ${t("Sicherung(en) im Windows-Sitzungsspeicher gefunden.")}`
            : t("Keine Sicherungen für diese Datei vorhanden.");
          if (!list.length) return;

          let selection = 0;
          const showVersion = async (v) => {
            const request = ++selection;
            const id = v.entry?.id || v.id;
            diffEl.replaceChildren(el("div", { class: "muted-note" }, t("Unterschiede werden verglichen …")));
            try {
              const diff = await callEngine("historyDiff", { path, id });
              if (request !== selection) return;
              // Swift BackupHistory.diff liefert direkt `[BackupFieldChange]` mit { key, version, current }.
              const changes = Array.isArray(diff) ? diff : Array.isArray(diff?.changes) ? diff.changes : [];
              const restoreBtn = el(
                "button",
                {
                  type: "button",
                  class: "pill-btn is-primary-pill",
                  onclick: async () => {
                    let isDirty = Boolean(ctx.isPathDirty?.(path));
                    try {
                      const live = await callEngine("entry", { path });
                      if (live && typeof live.dirty === "boolean") {
                        isDirty = live.dirty;
                      }
                    } catch {
                      // Fallback auf vorhandenen Status
                    }
                    const confirmText = isDirty
                      ? t(
                          "Diese Datei hat ungespeicherte Änderungen im Editor, die beim Wiederherstellen verworfen werden. Ein vorhandener Dateistand wird bis zum Beenden der App gesichert. Trotzdem wiederherstellen?"
                        )
                      : t(
                          "Diese Sicherung wiederherstellen? Ein vorhandener Dateistand wird bis zum Beenden der App gesichert."
                        );
                    if (request !== selection) return;
                    const detail = `#${v.number} · ${formatDateISO(v.entry?.date)}\n${v.entry?.originalPath || path}`;
                    if (!window.confirm(`${detail}\n\n${confirmText}`)) {
                      return;
                    }
                    try {
                      const state = await callEngine("restore", {
                        path,
                        id,
                        confirmed: true,
                        revision: getRevision(),
                      });
                      await applyEngineState(state, { reloadEntry: true });
                      close();
                      if (!state?.alert && !state?.conflict) {
                        showToast(t("Version wiederhergestellt."));
                      }
                    } catch (err) {
                      showToast(String(err));
                    }
                  },
                },
                t("Diese Version wiederherstellen")
              );
              diffEl.replaceChildren(
                el(
                  "div",
                  { class: "muted-note" },
                  `${formatDateISO(v.entry?.date)} · ${formatBytes(v.entry?.size)} · ${v.entry?.reason || ""}`
                ),
                changes.length
                  ? el(
                      "div",
                      { class: "data-table-wrap" },
                      el(
                        "table",
                        { class: "data-table" },
                        el("thead", {}, el("tr", {}, el("th", {}, t("Feld")), el("th", {}, t("Sicherung")), el("th", {}, t("Aktuell")))),
                        el(
                          "tbody",
                          {},
                          ...changes.map((c) =>
                            el(
                              "tr",
                              {},
                              el("td", { class: "mono-cell" }, c.key),
                              el("td", {}, c.version ?? "—"),
                              el("td", {}, c.current ?? "—")
                            )
                          )
                        )
                      )
                    )
                  : el("div", { class: "notice-banner is-info" }, t("Keine Tag-Unterschiede oder binäre Änderung.")),
                el("div", { class: "inline-actions-row" }, restoreBtn)
              );
            } catch (err) {
              if (request !== selection) return;
              diffEl.replaceChildren(el("div", { class: "notice-banner is-danger" }, String(err)));
            }
          };

          listEl.replaceChildren(
            ...list.map((v) =>
              el(
                "button",
                {
                  type: "button",
                  class: "file-row rule-list-btn",
                  onclick: () => showVersion(v),
                },
                el(
                  "div",
                  { class: "file-row-text" },
                  el("div", { class: "file-row-title" }, `#${v.number} · ${v.entry?.reason || t("Sicherung")}`),
                  el("div", { class: "file-row-sub" }, formatDateISO(v.entry?.date))
                )
              )
            )
          );
          showVersion(list[0]);
        })
        .catch((err) => {
          statusEl.textContent = String(err);
        });
    },
  });
}

// ===== 6. Speicherergebnisse & Konfliktdialoge =====

export function openBatchResultsDialog(results, ctx) {
  const { t, callEngine, applyEngineState, getRevision, showToast } = ctx;
  const failed = results.filter((r) => r.status === "failed");

  openModal({
    title: t("Speicherergebnisse"),
    widthClass: "sheet-md",
    buildBody: (body) => {
      body.appendChild(
        el(
          "div",
          { class: "data-table-wrap" },
          el(
            "table",
            { class: "data-table" },
            el("thead", {}, el("tr", {}, el("th", {}, t("Datei")), el("th", {}, t("Status")), el("th", {}, t("Hinweis")))),
            el(
              "tbody",
              {},
              ...results.map((r) =>
                el("tr", {}, el("td", {}, pathBaseName(r.path)), el("td", { class: "mono-cell" }, r.status), el("td", {}, r.reason || ""))
              )
            )
          )
        )
      );
    },
    buildFooter: (footer, { close }) => {
      if (failed.length > 0) {
        footer.appendChild(
          el(
            "button",
            {
              type: "button",
              class: "pill-btn is-primary-pill",
              onclick: async () => {
                ctx.acquireEditorBusy();
                try {
                  await ctx.flushEdits();
                  const state = await callEngine("retry", { revision: getRevision() });
                  await applyEngineState(state, { reloadEntry: true });
                  close();
                } catch (err) {
                  showToast(String(err));
                } finally {
                  ctx.releaseEditorBusy();
                }
              },
            },
            t("Fehlgeschlagene wiederholen")
          )
        );
      }
      footer.appendChild(el("button", { type: "button", class: "pill-btn", onclick: close }, t("Schließen")));
    },
  });
}

export function openConflictModal(kind, payload, ctx) {
  const { t, callEngine, applyEngineState, showToast, onConflictClearing, onConflictResolved } = ctx;
  let resolving = false;
  const resolveWith = async (params, close, action) => {
    if (resolving) return;
    resolving = true;
    try {
      const state = await callEngine("resolve", params);
      close();
      // Konfliktschlüssel VOR Zustandsübernahme leeren, damit ein Folgekonsflikt
      // (auch zweimal staleWrite auf derselben Datei) sofort neu erscheint.
      onConflictClearing?.();
      await applyEngineState(state, { reloadEntry: true });
      await onConflictResolved?.(action, state);
    } catch (err) {
      showToast(String(err));
    } finally {
      resolving = false;
    }
  };

  if (kind === "conflict") {
    openModal({
      title: payload.title || t("Ungespeicherte Änderungen"),
      widthClass: "sheet-sm",
      isConflict: true,
      onDismiss: (close) => resolveWith({ dirty: "cancel" }, close, "cancel"),
      buildBody: (body) => body.appendChild(el("p", {}, payload.message || "")),
      buildFooter: (footer, { close }) => {
        footer.append(
          el("button", { type: "button", class: "pill-btn", onclick: () => resolveWith({ dirty: "cancel" }, close, "cancel") }, t("Abbrechen")),
          el("button", { type: "button", class: "pill-btn", onclick: () => resolveWith({ dirty: "discard" }, close, "discard") }, t("Verwerfen")),
          el("button", { type: "button", class: "pill-btn is-primary-pill", onclick: () => resolveWith({ dirty: "save" }, close, "save") }, t("Speichern"))
        );
      },
    });
  } else if (kind === "staleWrite") {
    openModal({
      title: t("Datei extern geändert"),
      widthClass: "sheet-sm",
      isConflict: true,
      onDismiss: (close) => resolveWith({ overwrite: false }, close, "cancel"),
      buildBody: (body) =>
        body.appendChild(
          el(
            "p",
            {},
            `${payload} ${t("wurde seit dem Öffnen von einem anderen Programm verändert. Trotzdem überschreiben?")}`
          )
        ),
      buildFooter: (footer, { close }) => {
        footer.append(
          el("button", { type: "button", class: "pill-btn", onclick: () => resolveWith({ overwrite: false }, close, "cancel") }, t("Abbrechen")),
          el("button", { type: "button", class: "pill-btn is-primary-pill", onclick: () => resolveWith({ overwrite: true }, close, "overwrite") }, t("Überschreiben"))
        );
      },
    });
  } else if (kind === "externalImport") {
    openModal({
      title: t("Externes Archiv importieren"),
      widthClass: "sheet-sm",
      isConflict: true,
      onDismiss: (close) => resolveWith({ external: false }, close, "cancel"),
      buildBody: (body) => body.appendChild(el("p", {}, String(payload || ""))),
      buildFooter: (footer, { close }) => {
        footer.append(
          el("button", { type: "button", class: "pill-btn", onclick: () => resolveWith({ external: false }, close, "cancel") }, t("Abbrechen")),
          el("button", { type: "button", class: "pill-btn is-primary-pill", onclick: () => resolveWith({ external: true }, close, "import") }, t("Importieren"))
        );
      },
    });
  }
}

// ===== 7. Einstellungen (540x600 gruppiertes Formular) & WinGet-Werkzeugangebot =====

const WINGET_TOOLS = [
  { key: "MediaInfo", name: "MediaInfo CLI", cmd: "winget install MediaArea.MediaInfo" },
  { key: "ExifTool", name: "ExifTool", cmd: "winget install OliverBetz.ExifTool" },
  { key: "Calibre", name: "Calibre (ebook-meta)", cmd: "winget install calibre.calibre" },
  { key: "ImageMagick", name: "ImageMagick (Fallback)", cmd: "winget install ImageMagick.ImageMagick" },
  { key: "Chromaprint", name: "Chromaprint (fpcalc)", cmd: "winget install AcoustID.fpcalc" },
];

export async function openSettingsDialog(ctx) {
  const { t, callEngine, invoke, showToast, getTheme, applyTheme, getLocale, applyLocale } = ctx;
  let prefs = {};
  let tools = {};
  let winIntegration = null;
  try {
    prefs = (await callEngine("preferences", {})) || {};
    tools = (await callEngine("tools", {})) || {};
  } catch (err) {
    showToast(String(err));
  }
  try {
    winIntegration = (await invoke?.("windows_integration_status")) || null;
  } catch {
    winIntegration = null;
  }

  openModal({
    title: t("Einstellungen"),
    widthClass: "sheet-settings",
    buildBody: (body) => {
      const savePref = async (patch) => {
        try {
          prefs = await callEngine("preferences", { values: patch });
          return prefs;
        } catch (err) {
          showToast(String(err));
        }
      };

      const makeToggle = (key, labelText, noteText) => {
        const cb = el("input", {
          type: "checkbox",
          checked: Boolean(prefs[key]),
          onchange: async () => {
            const previous = Boolean(prefs[key]);
            cb.disabled = true;
            try {
              const confirmed = await savePref({ [key]: cb.checked });
              cb.checked = confirmed ? Boolean(confirmed[key]) : previous;
            } finally {
              cb.disabled = false;
            }
          },
        });
        return el(
          "div",
          { class: "setting-row" },
          el("label", { class: "sidebar-check" }, cb, el("span", {}, labelText)),
          noteText ? el("div", { class: "muted-note" }, noteText) : null
        );
      };

      // 1. Dateisicherheit & Schreiben
      body.appendChild(
        groupBox(
          t("Dateisicherheit & Formate"),
          makeToggle(
            "trashBackupBeforeSave",
            t("Abgesicherter Modus (Sitzungssicherung vor dem Speichern)"),
            t("Speichert Sicherungen unter %LOCALAPPDATA%\\TagExplosion\\Backups\\ und räumt sie beim regulären Beenden auf.")
          ),
          makeToggle("autoBackupBeforeBatchSave", t("Automatische Sicherung vor Stapeländerungen")),
          makeToggle("writeImageSidecar", t("Bild-Metadaten bevorzugt in XMP-Sidecar schreiben")),
          makeToggle("writeID3v23", t("ID3v2.3 statt ID3v2.4 schreiben (für ältere Player)"))
        )
      );

      // 2. Online-Dienste & Windows Credential Manager
      const discogsIn = el("input", {
        type: "password",
        class: "text-input",
        placeholder: t("Neues Discogs-Token im Windows Credential Manager speichern"),
      });
      const acoustIn = el("input", {
        type: "password",
        class: "text-input",
        placeholder: t("Neuen AcoustID-Key im Windows Credential Manager speichern"),
      });

      const credBtn = (account, inputEl) =>
        el(
          "button",
          {
            type: "button",
            class: "pill-btn",
            onclick: async () => {
              try {
                await invoke?.("save_credential", { account, value: inputEl.value.trim() });
                inputEl.value = "";
                showToast(t("Im Windows Credential Manager gespeichert."));
              } catch (err) {
                showToast(String(err));
              }
            },
          },
          t("Speichern")
        );

      body.appendChild(
        groupBox(
          t("Online-Lookup (Opt-in & Credential Manager)"),
          makeToggle("onlineServicesAllowed", t("Online-Dienste (MusicBrainz, Discogs, AcoustID) freigeben")),
          makeToggle(
            "privacyAcknowledged",
            t("Datenschutzhinweis akzeptieren (Anfragen senden Metadaten/Fingerprints an gewählten Dienst)")
          ),
          el("div", { class: "inline-form-row" }, discogsIn, credBtn("discogs-token", discogsIn)),
          el("div", { class: "inline-form-row" }, acoustIn, credBtn("acoustid-client-key", acoustIn))
        )
      );

      // 3. Externe Werkzeuge & WinGet-Angebot
      const miPathIn = el("input", {
        type: "text",
        class: "text-input is-mono",
        value: prefs.mediaInfoExecutablePath || "",
        placeholder: "MediaInfo.exe (automatisch über PATH)",
      });
      body.appendChild(
        groupBox(
          t("Externe Werkzeuge (WinGet-Angebot)"),
          el(
            "div",
            { class: "inline-form-row" },
            miPathIn,
            el(
              "button",
              {
                type: "button",
                class: "pill-btn",
                onclick: async () => {
                  const picked = await invoke?.("choose", { purpose: "tool" });
                  if (picked?.[0]) {
                    miPathIn.value = picked[0];
                    await savePref({ mediaInfoExecutablePath: picked[0] });
                  }
                },
              },
              t("Auswählen …")
            ),
            el(
              "button",
              {
                type: "button",
                class: "pill-btn",
                onclick: () => savePref({ mediaInfoExecutablePath: miPathIn.value.trim() }),
              },
              t("Übernehmen")
            )
          ),
          ...WINGET_TOOLS.map((tool) => {
            const ok = Boolean(tools[tool.key]);
            return el(
              "div",
              { class: "layer-row" },
              el(
                "div",
                {},
                el("div", { class: "row-strong" }, `${tool.name} — ${ok ? t("Verfügbar") : t("Nicht gefunden")}`),
                !ok ? el("code", { class: "mono-badge" }, tool.cmd) : null
              ),
              !ok
                ? el(
                    "button",
                    {
                      type: "button",
                      class: "pill-btn",
                      onclick: async () => {
                        try {
                          await navigator.clipboard?.writeText(tool.cmd);
                          showToast(`${t("WinGet-Befehl kopiert")}: ${tool.cmd}`);
                        } catch {
                          showToast(tool.cmd);
                        }
                      },
                    },
                    t("Befehl kopieren")
                  )
                : el("span", { class: "muted-note" }, "OK")
            );
          })
        )
      );

      // 4. Darstellung & Sprache
      body.appendChild(
        groupBox(
          t("Darstellung & Sprache"),
          el(
            "div",
            { class: "inline-actions-row" },
            el(
              "button",
              {
                type: "button",
                class: "pill-btn",
                onclick: () => applyTheme(getTheme() === "dark" ? "light" : "dark"),
              },
              getTheme() === "dark" ? t("Darstellung: Hell") : t("Darstellung: Dunkel")
            ),
            el(
              "button",
              {
                type: "button",
                class: "pill-btn",
                onclick: () => applyLocale(getLocale() === "de" ? "en" : "de"),
              },
              getLocale() === "de" ? t("Sprache: English") : t("Sprache: Deutsch")
            )
          )
        )
      );

      // 5. Windows-Integration (HKCU) & Signierte Updates
      const pathCb = el("input", {
        type: "checkbox",
        checked: Boolean(winIntegration?.pathEnabled),
        disabled: !winIntegration,
        onchange: async () => {
          const next = pathCb.checked;
          try {
            const actual = await invoke?.("set_windows_path_enabled", { enabled: next });
            pathCb.checked = Boolean(actual);
            showToast(
              actual
                ? t("tagx wurde in den Benutzer-PATH eingetragen (wirkt in neuen Terminals).")
                : t("tagx wurde aus dem Benutzer-PATH entfernt.")
            );
          } catch (err) {
            pathCb.checked = !next;
            showToast(String(err));
          }
        },
      });
      const ctxMenuCb = el("input", {
        type: "checkbox",
        checked: Boolean(winIntegration?.contextMenuEnabled),
        disabled: !winIntegration?.installed,
        onchange: async () => {
          const next = ctxMenuCb.checked;
          try {
            const actual = await invoke?.("set_windows_context_menu_enabled", { enabled: next });
            ctxMenuCb.checked = Boolean(actual);
            showToast(
              actual
                ? t("Explorer-Kontextmenü aktiviert (HKCU).")
                : t("Explorer-Kontextmenü deaktiviert.")
            );
          } catch (err) {
            ctxMenuCb.checked = !next;
            showToast(String(err));
          }
        },
      });
      const updateBtn = el(
        "button",
        {
          type: "button",
          class: "pill-btn",
          onclick: () => openUpdateDialog(ctx),
        },
        t("Nach Updates suchen …")
      );
      body.appendChild(
        groupBox(
          t("Windows-Integration & Updates"),
          el(
            "div",
            { class: "setting-row" },
            el("label", { class: "sidebar-check" }, pathCb, el("span", {}, t("CLI (tagx) im Benutzer-PATH eintragen"))),
            el(
              "div",
              { class: "muted-note" },
              winIntegration?.binDir
                ? `${t("Ordner")}: ${winIntegration.binDir}`
                : t("Trägt nur das eigene bin-Verzeichnis unter HKCU\\Environment ein.")
            )
          ),
          el(
            "div",
            { class: "setting-row" },
            el(
              "label",
              { class: "sidebar-check" },
              ctxMenuCb,
              el("span", {}, t("Explorer-Kontextmenü („Mit Tag Explosion öffnen“, HKCU)"))
            ),
            !winIntegration?.installed
              ? el(
                  "div",
                  { class: "muted-note" },
                  t("Verfügbar nach regulärer Per-User-Installation (launcher.exe).")
                )
              : null
          ),
          el("div", { class: "inline-actions-row" }, updateBtn)
        )
      );
    },
  });
}

// ===== 8. Signierter Windows-Update-Dialog =====

export function openUpdateDialog(ctx) {
  const { t, invoke, listen, flushEdits, showToast } = ctx;
  let installing = false;
  openModal({
    title: t("Software-Update"),
    widthClass: "sheet-sm",
    onDismiss: (close) => {
      if (installing) return;
      close();
    },
    buildBody: (body) => {
      const statusEl = el("div", { class: "muted-note" }, t("Prüfe signierten Updatekanal …"));
      const notesEl = el("div", { class: "muted-note", hidden: true });
      const bannerEl = el("div", { class: "notice-banner", hidden: true });
      const progWrap = el("div", { hidden: true });
      const progBar = el("progress", { value: 0, max: 100, style: "width: 100%" });
      const progText = el("div", { class: "muted-note" }, "");
      progWrap.append(progBar, progText);
      const actionsRow = el("div", { class: "inline-actions-row" });

      body.append(statusEl, notesEl, progWrap, bannerEl, actionsRow);

      let unlistenProgress = null;

      const checkNow = async () => {
        statusEl.textContent = t("Prüfe signierten Updatekanal …");
        notesEl.hidden = true;
        bannerEl.hidden = true;
        progWrap.hidden = true;
        actionsRow.replaceChildren();
        try {
          const result = await invoke?.("check_update");
          if (!result?.available) {
            statusEl.textContent = t("Tag Explosion ist auf dem neuesten Stand.");
            return;
          }
          const ver = String(result.version || "");
          statusEl.textContent = `${t("Neue signierte Version verfügbar")}: ${ver}`;
          if (result.notes) {
            notesEl.textContent = String(result.notes);
            notesEl.hidden = false;
          }
          const installBtn = el(
            "button",
            {
              type: "button",
              class: "pill-btn is-primary-pill",
              onclick: async () => {
                if (installing) return;
                installing = true;
                installBtn.disabled = true;
                bannerEl.hidden = true;
                try {
                  await flushEdits?.();
                  progWrap.hidden = false;
                  progBar.value = 0;
                  progBar.max = 100;
                  progText.textContent = t("Lade signiertes Paket …");
                  if (listen) {
                    unlistenProgress = await listen("update-progress", (ev) => {
                      const d = Number(ev.payload?.downloaded || 0);
                      const tot = Number(ev.payload?.total || 0);
                      if (tot > 0) {
                        progBar.max = tot;
                        progBar.value = d;
                        const pct = Math.min(100, Math.round((d / tot) * 100));
                        progText.textContent = `${pct}% (${formatBytes(d)} / ${formatBytes(tot)})`;
                      }
                    });
                  }
                  const res = await invoke?.("install_update", { version: ver });
                  if (res?.installed) {
                    progWrap.hidden = true;
                    bannerEl.className = "notice-banner is-success";
                    bannerEl.textContent = `${t("Update installiert")}: ${ver}. ${t("Bitte Tag Explosion neu starten, um die neue Version zu verwenden.")}`;
                    bannerEl.hidden = false;
                    actionsRow.replaceChildren();
                    showToast(`${t("Update installiert")}: ${ver}`);
                  }
                } catch (err) {
                  progWrap.hidden = true;
                  bannerEl.className = "notice-banner is-danger";
                  bannerEl.textContent = String(err);
                  bannerEl.hidden = false;
                  installBtn.disabled = false;
                } finally {
                  installing = false;
                  if (typeof unlistenProgress === "function") {
                    unlistenProgress();
                    unlistenProgress = null;
                  }
                }
              },
            },
            t("Jetzt aktualisieren")
          );
          actionsRow.replaceChildren(installBtn);
        } catch (err) {
          statusEl.textContent = "";
          bannerEl.className = "notice-banner is-danger";
          bannerEl.textContent = String(err);
          bannerEl.hidden = false;
        }
      };

      checkNow();
    },
  });
}
