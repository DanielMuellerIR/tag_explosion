// Inhaltsbasierter Inspektor + 4DWP/BAM-Seitenvorschau für Windows.
// Basiert auf demselben Engine-Protokoll wie macOS InspectorView und Linux/frontend/inspector.js
// (mit inspectorCurrent-Stale-Prüfung, Drill-down, Tabellen-Pagination und begrenzten Papiermaßen).

import { el } from "./dom.js";

export function createInspector({ callEngine, t }) {
  let session = null;
  let hostPanel = null;

  function closeHandle(handle) {
    if (handle) callEngine("inspectorClose", { handle }).catch(() => {});
  }

  function close() {
    const previous = session;
    session = null;
    if (hostPanel) hostPanel.replaceChildren();
    closeHandle(previous?.frames?.[0]?.handle);
  }

  function isCurrentFrame(owner, frame) {
    return session === owner && owner.frames.at(-1) === frame && !owner.stale;
  }

  function showProblem(owner, message, error) {
    if (session !== owner || !hostPanel) return;
    hostPanel.replaceChildren(
      el(
        "div",
        { class: "editor-column" },
        el("div", { class: "notice-banner is-info", role: "status" }, t(message)),
        error
          ? el("div", { class: "notice-banner is-danger" }, error.message || String(error))
          : null,
        el(
          "div",
          {},
          el(
            "button",
            {
              type: "button",
              class: "pill-btn",
              onclick: () => open(hostPanel, owner.path, true),
            },
            t("Erneut öffnen")
          )
        )
      )
    );
    hostPanel.scrollTop = 0;
  }

  async function checkCurrent(owner, frame) {
    if (!isCurrentFrame(owner, frame)) return false;
    const valid = await callEngine("inspectorCurrent", { handle: frame.handle });
    if (!isCurrentFrame(owner, frame)) return false;
    if (!valid) {
      owner.stale = true;
      showProblem(owner, "Die Datei wurde seit dem Öffnen des Inspektors geändert.");
    }
    return Boolean(valid);
  }

  function showFrame(frame) {
    if (!hostPanel) return;
    hostPanel.replaceChildren(frame.content);
    hostPanel.scrollTop = frame.scrollTop;
  }

  function disclosure(title, content, collapsible) {
    if (collapsible) {
      return el(
        "details",
        { class: "group-box inspector-disclosure" },
        el("summary", { class: "inspector-summary" }, t(title)),
        el("div", { class: "inspector-disclosure-body" }, content)
      );
    }
    return el(
      "section",
      { class: "group-section" },
      el("div", { class: "group-title" }, t(title)),
      el("div", { class: "group-box" }, content)
    );
  }

  function renderTable(owner, frame, summary) {
    let page = summary.firstPage;
    let filter = "";
    let loading = false;
    const tbody = el("tbody");
    const count = el("span", { class: "muted-note", role: "status" });
    const truncation = el(
      "div",
      { class: "notice-banner is-info", hidden: true },
      t("Die Anzeige ist gekürzt.")
    );
    const errorEl = el("div", {
      class: "notice-banner is-danger",
      role: "status",
      hidden: true,
    });
    const search = el("input", {
      type: "search",
      class: "text-input",
      placeholder: t("Tabellenzeilen filtern"),
      "aria-label": t("Tabellenzeilen filtern"),
    });
    const applyBtn = el("button", { type: "submit", class: "pill-btn" }, t("Filtern"));
    const prevBtn = el(
      "button",
      {
        type: "button",
        class: "pill-btn",
        onclick: () => load(Math.max(0, page.offset - page.limit), filter),
      },
      t("Vorherige Seite")
    );
    const nextBtn = el(
      "button",
      {
        type: "button",
        class: "pill-btn",
        onclick: () => load(page.offset + page.limit, filter),
      },
      t("Nächste Seite")
    );
    const nf = new Intl.NumberFormat();

    function draw() {
      tbody.replaceChildren(
        ...(page.rows || []).map((row) =>
          el(
            "tr",
            {},
            (summary.columns || []).map((_, idx) => el("td", {}, row[idx] ?? ""))
          )
        )
      );
      const len = (page.rows || []).length;
      const end = page.offset + len;
      count.textContent = len
        ? `${nf.format(page.offset + 1)}–${nf.format(end)}${page.totalRows == null ? "" : ` / ${nf.format(page.totalRows)}`}`
        : t("Keine Zeilen");
      applyBtn.disabled = loading;
      truncation.hidden = !page.isTruncated;
      prevBtn.disabled = loading || !page.offset;
      nextBtn.disabled = loading || !page.hasMore;
    }

    async function load(offset, query) {
      if (loading || !isCurrentFrame(owner, frame)) return;
      loading = true;
      errorEl.hidden = true;
      draw();
      try {
        if (!(await checkCurrent(owner, frame))) return;
        const result = await callEngine("inspectorPage", {
          handle: frame.handle,
          tableID: summary.id,
          offset,
          limit: summary.firstPage.limit,
          filter: query,
        });
        if (isCurrentFrame(owner, frame)) {
          page = result;
          filter = query;
        }
      } catch (cause) {
        if (await checkCurrent(owner, frame).catch(() => isCurrentFrame(owner, frame))) {
          errorEl.textContent = `${t("Die Tabelle konnte nicht geladen werden.")} ${cause.message || String(cause)}`;
          errorEl.hidden = false;
        }
      } finally {
        loading = false;
        draw();
      }
    }

    draw();
    return disclosure(summary.title, [
      el(
        "form",
        {
          class: "inline-form-row",
          onsubmit: (ev) => {
            ev.preventDefault();
            load(0, search.value.trim());
          },
        },
        search,
        applyBtn
      ),
      errorEl,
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
              (summary.columns || []).map((col) => el("th", { scope: "col" }, t(col)))
            )
          ),
          tbody
        )
      ),
      el("div", { class: "inline-actions-row" }, prevBtn, nextBtn, count),
      truncation,
    ]);
  }

  function renderImagePreview(owner, frame) {
    const result = el("div", { role: "status" });
    const btn = el(
      "button",
      {
        type: "button",
        class: "pill-btn",
        onclick: async () => {
          if (!isCurrentFrame(owner, frame)) return;
          btn.disabled = true;
          try {
            if (!(await checkCurrent(owner, frame))) return;
            const image = await callEngine("inspectorPreview", { handle: frame.handle });
            if (!isCurrentFrame(owner, frame)) return;
            if (
              /^image\/(?:png|jpeg|gif|webp|bmp|avif)$/.test(image?.mimeType ?? "") &&
              /^[A-Za-z0-9+/]+={0,2}$/.test(image.data ?? "")
            ) {
              result.replaceChildren(
                el("img", {
                  class: "inspector-preview-img",
                  src: `data:${image.mimeType};base64,${image.data}`,
                  alt: t("Bildvorschau"),
                  onerror: () => {
                    result.textContent = t("Die Bildvorschau ist nicht verfügbar.");
                  },
                })
              );
              btn.hidden = true;
            } else {
              result.textContent = t("Die Bildvorschau ist nicht verfügbar.");
            }
          } catch (err) {
            if (await checkCurrent(owner, frame).catch(() => isCurrentFrame(owner, frame))) {
              result.textContent = `${t("Die Bildvorschau ist nicht verfügbar.")} ${err.message || String(err)}`;
            }
          } finally {
            btn.disabled = false;
          }
        },
      },
      t("Bildvorschau laden")
    );
    return el("div", { class: "group-box" }, el("div", {}, btn), result);
  }

  function renderPaper(page, index) {
    const blocks = (page.blocks || []).map((block) => {
      switch (block.kind) {
        case "heading":
          return el("h2", {}, typeof block.text === "string" ? block.text : "");
        case "paragraph":
          return el("p", {}, typeof block.text === "string" ? block.text : "");
        case "table":
          return el(
            "div",
            { class: "data-table-wrap" },
            el(
              "table",
              { class: "data-table" },
              el(
                "tbody",
                {},
                (block.rows || []).map((row) =>
                  el(
                    "tr",
                    {},
                    row.map((cell) => el("td", {}, typeof cell === "string" ? cell : ""))
                  )
                )
              )
            )
          );
        default:
          return null;
      }
    });
    const header =
      typeof page.header === "string" && page.header
        ? el("p", { class: "inspector-paper-header" }, page.header)
        : null;
    const footer =
      typeof page.footer === "string" && page.footer
        ? el("p", { class: "inspector-paper-footer" }, page.footer)
        : null;
    const paper = el(
      "article",
      { class: "inspector-paper", "aria-label": `${t("Seite")} ${index + 1}` },
      el(
        "div",
        { class: "inspector-paper-sheet" },
        header,
        el("div", { class: "inspector-paper-body" }, blocks),
        footer
      )
    );
    const finite = (v, min, max, fb) =>
      Number.isFinite(v) ? Math.min(max, Math.max(min, v)) : fb;
    const width = finite(page.width, 216, 1728, 595);
    const height = finite(page.height, 216, 1728, 842);
    paper.style.setProperty("--paper-ratio", String(finite(width / height, 0.5, 2, 1)));
    for (const edge of ["top", "right", "bottom", "left"]) {
      const margin = finite(page.margins?.[edge], 12, 144, 48);
      paper.style.setProperty(
        `--paper-${edge}`,
        `${Math.min(16, (100 * margin) / width).toFixed(2)}%`
      );
    }
    return paper;
  }

  function renderPagePreviewTabs(owner, frame, metadataNodes) {
    const result = el("div", { class: "inspector-page-result", "aria-busy": "false" });
    const detailsPane = el(
      "div",
      { id: "inspector-details-pane", role: "tabpanel" },
      metadataNodes
    );
    const pagesPane = el(
      "div",
      { id: "inspector-pages-pane", role: "tabpanel", hidden: true },
      el(
        "div",
        { class: "notice-banner is-info" },
        t("Vereinfachte Vorschau ohne Druck- oder Layoutgarantie.")
      ),
      result
    );

    let showingPages = false;
    let loading = false;
    let loaded = false;

    async function loadPages() {
      if (loading || loaded || !isCurrentFrame(owner, frame)) return;
      loading = true;
      result.setAttribute("aria-busy", "true");
      result.replaceChildren(
        el("div", { class: "muted-note", role: "status" }, t("Seitenvorschau wird geladen …"))
      );
      try {
        if (!(await checkCurrent(owner, frame))) return;
        const preview = await callEngine("inspectorPagePreview", { handle: frame.handle });
        if (!(await checkCurrent(owner, frame))) return;
        if (preview?.pages?.length) {
          result.replaceChildren(
            ...(preview.isTruncated
              ? [el("div", { class: "notice-banner is-info" }, t("Die Vorschau ist gekürzt."))]
              : []),
            ...preview.pages.map(renderPaper)
          );
        } else {
          result.replaceChildren(
            el("div", { class: "notice-banner is-info" }, t("Die Seitenvorschau ist nicht verfügbar."))
          );
        }
        loaded = true;
      } catch {
        if (await checkCurrent(owner, frame).catch(() => isCurrentFrame(owner, frame))) {
          result.replaceChildren(
            el("div", { class: "notice-banner is-info" }, t("Die Seitenvorschau ist nicht verfügbar."))
          );
        }
      } finally {
        loading = false;
        result.setAttribute("aria-busy", "false");
      }
    }

    const detailsTab = el(
      "button",
      {
        type: "button",
        class: "segmented-btn is-active",
        role: "tab",
        "aria-selected": "true",
        onclick: () => activate(false),
      },
      t("Inspektor")
    );
    const pagesTab = el(
      "button",
      {
        type: "button",
        class: "segmented-btn",
        role: "tab",
        "aria-selected": "false",
        onclick: () => activate(true),
      },
      t("Seitenvorschau")
    );

    function activate(showPages) {
      if (!isCurrentFrame(owner, frame)) return;
      showingPages = showPages;
      detailsTab.classList.toggle("is-active", !showPages);
      detailsTab.setAttribute("aria-selected", String(!showPages));
      pagesTab.classList.toggle("is-active", showPages);
      pagesTab.setAttribute("aria-selected", String(showPages));
      detailsPane.hidden = showPages;
      pagesPane.hidden = !showPages;
      if (showPages) loadPages();
    }

    return [
      el(
        "div",
        { class: "inspector-tabs-wrap" },
        el("div", { class: "segmented", role: "tablist" }, detailsTab, pagesTab)
      ),
      detailsPane,
      pagesPane,
    ];
  }

  async function enterMember(owner, frame, memberID, btn) {
    if (frame.loadingMember || !isCurrentFrame(owner, frame)) return;
    frame.loadingMember = true;
    btn.disabled = true;
    frame.memberError.textContent = "";
    frame.memberError.hidden = true;
    let result;
    try {
      if (!(await checkCurrent(owner, frame))) return;
      result = await callEngine("inspectorChild", { handle: frame.handle, memberID });
      if (!isCurrentFrame(owner, frame)) {
        closeHandle(result.handle);
        return;
      }
      const child = createFrame(owner, result);
      frame.scrollTop = hostPanel?.scrollTop || 0;
      owner.frames.push(child);
      showFrame(child);
    } catch (error) {
      closeHandle(result?.handle);
      if (await checkCurrent(owner, frame).catch(() => isCurrentFrame(owner, frame))) {
        frame.memberError.textContent = `${t("Der Eintrag konnte nicht geöffnet werden.")} ${error.message || String(error)}`;
        frame.memberError.hidden = false;
      }
    } finally {
      frame.loadingMember = false;
      btn.disabled = false;
    }
  }

  async function leaveTo(owner, index) {
    const leaving = owner.frames[index + 1];
    if (!leaving || session !== owner || owner.stale) return;
    owner.frames.length = index + 1;
    closeHandle(leaving.handle);
    const frame = owner.frames[index];
    showFrame(frame);
    await checkCurrent(owner, frame);
  }

  function createFrame(owner, { handle, displayName, document: doc, hasPreview, hasPagePreview }) {
    const frame = { handle, displayName, scrollTop: 0 };
    const nf = new Intl.NumberFormat();
    const memberError = el("div", {
      class: "notice-banner is-danger",
      role: "status",
      hidden: true,
    });
    frame.memberError = memberError;

    const metadata = [
      doc.detectionNote ? el("div", { class: "notice-banner is-info" }, t(doc.detectionNote)) : null,
      doc.isTruncated
        ? el("div", { class: "notice-banner is-info" }, t("Die Anzeige ist gekürzt."))
        : null,
      doc.warnings?.length
        ? disclosure(
            "Warnungen",
            el(
              "ul",
              { class: "plain-list" },
              doc.warnings.map((w) =>
                el("li", {}, t(w.message), " ", el("code", { class: "mono-badge" }, w.code))
              )
            )
          )
        : null,
      hasPreview ? renderImagePreview(owner, frame) : null,
      ...(doc.sections || []).map((section) =>
        disclosure(
          section.title,
          el(
            "div",
            { class: "mediainfo-grid" },
            (section.fields || []).flatMap((f) => [
              el(
                "div",
                { class: "mediainfo-key" },
                t(f.label),
                f.key || f.type
                  ? el(
                      "div",
                      { class: "muted-note" },
                      [f.key, f.type].filter(Boolean).join(" · ")
                    )
                  : null
              ),
              el("div", { class: "mediainfo-val" }, f.value),
            ])
          ),
          section.isCollapsible
        )
      ),
      ...(doc.textPreviews || []).map((tp) =>
        disclosure(
          tp.title,
          [
            el("pre", { class: "code-preview" }, tp.text),
            tp.isTruncated
              ? el(
                  "div",
                  { class: "muted-note" },
                  `${t("Die Vorschau ist gekürzt.")} · ${nf.format(tp.totalCharacters)} ${t("Zeichen insgesamt")}`
                )
              : null,
          ],
          tp.isCollapsible
        )
      ),
      ...(doc.tables || []).map((summary) => renderTable(owner, frame, summary)),
      doc.embeddedItems?.length
        ? disclosure("Eingebettete Dateien", [
            memberError,
            el(
              "div",
              { class: "inspector-members" },
              doc.embeddedItems.map((item) => {
                const details = [
                  item.formatID,
                  item.mimeType,
                  item.byteSize == null ? null : `${nf.format(item.byteSize)} B`,
                ]
                  .filter(Boolean)
                  .join(" · ");
                const openBtn = item.canDrillDown
                  ? el(
                      "button",
                      {
                        type: "button",
                        class: "pill-btn",
                        onclick: (ev) => enterMember(owner, frame, item.memberID, ev.currentTarget),
                      },
                      t("Öffnen")
                    )
                  : null;
                return el(
                  "div",
                  { class: "layer-row" },
                  el(
                    "div",
                    {},
                    el("div", { class: "row-strong" }, item.displayName),
                    details ? el("div", { class: "muted-note" }, details) : null
                  ),
                  openBtn
                );
              })
            ),
          ])
        : null,
    ];

    const breadcrumb = owner.frames.length
      ? el(
          "nav",
          { class: "inline-actions-row", "aria-label": t("Übergeordnete Dateien") },
          owner.frames.map((anc, idx) =>
            el(
              "button",
              {
                type: "button",
                class: "pill-btn",
                onclick: () => leaveTo(owner, idx),
              },
              `← ${anc.displayName}`
            )
          )
        )
      : null;

    const formatSubtitle = [t(doc.formatDisplayName), doc.formatID, doc.formatVersion]
      .filter((v, idx, arr) => v && arr.indexOf(v) === idx)
      .join(" · ");

    frame.content = el(
      "div",
      { class: "editor-column" },
      breadcrumb,
      el(
        "div",
        { class: "header-info" },
        el("h2", { class: "header-filename" }, displayName),
        formatSubtitle ? el("div", { class: "header-folder" }, formatSubtitle) : null
      ),
      hasPagePreview ? renderPagePreviewTabs(owner, frame, metadata) : metadata
    );
    return frame;
  }

  async function open(panel, path, reload = false) {
    close();
    hostPanel = panel;
    const owner = { path, frames: [], stale: false };
    session = owner;
    panel.replaceChildren(
      el(
        "div",
        { class: "editor-column" },
        el("div", { class: "muted-note", role: "status" }, t("Inspektor wird geladen …"))
      )
    );
    let result;
    try {
      result = await callEngine(
        "inspectorOpen",
        reload ? { path, reload: true } : { path }
      );
      if (session !== owner) {
        closeHandle(result.handle);
        return;
      }
      const frame = createFrame(owner, result);
      owner.frames.push(frame);
      showFrame(frame);
    } catch (error) {
      closeHandle(result?.handle);
      showProblem(owner, "Die Datei konnte nicht untersucht werden.", error);
    }
  }

  return { open, close };
}
