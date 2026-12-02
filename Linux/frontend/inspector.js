export function createInspector({ panel, request, node, button, t }) {
  let session;

  function closeHandle(handle) {
    if (handle) request("inspectorClose", { handle }).catch(() => {});
  }

  function close() {
    const previous = session;
    session = null;
    panel.replaceChildren();
    closeHandle(previous?.frames[0]?.handle);
  }

  function currentFrame(owner, frame) {
    return session === owner && owner.frames.at(-1) === frame && !owner.stale;
  }

  function showProblem(owner, message, error) {
    if (session !== owner) return;
    panel.replaceChildren(node("div", { class: "editor-content" },
      node("p", { class: "notice", role: "status" }, t(message)),
      error ? node("p", { class: "notice" }, error.message || String(error)) : null,
      button("Erneut öffnen", () => open(owner.path, true)),
    ));
    panel.scrollTop = 0;
  }

  async function checkCurrent(owner, frame) {
    if (!currentFrame(owner, frame)) return false;
    const valid = await request("inspectorCurrent", { handle: frame.handle });
    if (!currentFrame(owner, frame)) return false;
    if (!valid) {
      owner.stale = true;
      showProblem(owner, "Die Datei wurde seit dem Öffnen des Inspektors geändert.");
    }
    return valid;
  }

  async function verify() {
    const owner = session;
    const frame = owner?.frames.at(-1);
    if (!frame || owner.checking || owner.stale) return;
    owner.checking = true;
    try {
      await checkCurrent(owner, frame);
    } finally {
      owner.checking = false;
    }
  }

  function showFrame(frame) {
    panel.replaceChildren(frame.content);
    panel.scrollTop = frame.scrollTop;
  }

  async function open(path, reload = false) {
    close();
    const owner = { path, frames: [], stale: false };
    session = owner;
    panel.replaceChildren(node("p", { class: "editor-content notice", role: "status" }, t("Inspektor wird geladen …")));
    let result;
    try {
      result = await request("inspectorOpen", reload ? { path, reload: true } : { path });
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

  async function enter(owner, frame, memberID, control) {
    if (frame.loadingMember || !currentFrame(owner, frame)) return;
    frame.loadingMember = true;
    control.disabled = true;
    frame.memberError.textContent = "";
    let result;
    try {
      if (!await checkCurrent(owner, frame)) return;
      result = await request("inspectorChild", { handle: frame.handle, memberID });
      if (!currentFrame(owner, frame)) {
        closeHandle(result.handle);
        return;
      }
      const child = createFrame(owner, result);
      frame.scrollTop = panel.scrollTop;
      frame.returnFocus = control;
      owner.frames.push(child);
      showFrame(child);
      panel.focus({ preventScroll: true });
    } catch (error) {
      closeHandle(result?.handle);
      if (await checkCurrent(owner, frame).catch(() => currentFrame(owner, frame))) {
        frame.memberError.textContent =
          `${t("Der Eintrag konnte nicht geöffnet werden.")} ${error.message || String(error)}`;
      }
    } finally {
      frame.loadingMember = false;
      control.disabled = false;
    }
  }

  async function leave(owner, index) {
    const leaving = owner.frames[index + 1];
    if (!leaving || session !== owner || owner.stale) return;
    owner.frames.length = index + 1;
    closeHandle(leaving.handle);
    const frame = owner.frames[index];
    showFrame(frame);
    frame.returnFocus?.focus({ preventScroll: true });
    await checkCurrent(owner, frame);
  }

  function disclosure(title, content, collapsible) {
    if (collapsible) return node("details", { class: "group inspector-disclosure" },
      node("summary", {}, t(title)), content);
    return node("section", { class: "group" }, node("h3", {}, t(title)), content);
  }

  function table(owner, frame, summary) {
    let page = summary.firstPage;
    let filter = "";
    let loading = false;
    const rows = node("tbody");
    const count = node("span", { role: "status" });
    const truncation = node("p", { class: "notice", hidden: true }, t("Die Anzeige ist gekürzt."));
    const error = node("p", { class: "notice", role: "status", hidden: true });
    const search = node("input", { type: "search", "aria-label": t("Tabellenzeilen filtern") });
    const apply = node("button", { type: "submit" }, t("Filtern"));
    const previous = button("Vorherige Seite", () => load(Math.max(0, page.offset - page.limit), filter));
    const next = button("Nächste Seite", () => load(page.offset + page.limit, filter));
    const number = new Intl.NumberFormat();

    function draw() {
      rows.replaceChildren(...page.rows.map(row => node("tr", {},
        summary.columns.map((_, index) => node("td", {}, row[index] ?? "")))));
      const end = page.offset + page.rows.length;
      count.textContent = page.rows.length
        ? `${number.format(page.offset + 1)}–${number.format(end)}${page.totalRows == null ? "" : ` / ${number.format(page.totalRows)}`}`
        : t("Keine Zeilen");
      apply.disabled = loading;
      truncation.hidden = !page.isTruncated;
      previous.disabled = loading || !page.offset;
      next.disabled = loading || !page.hasMore;
    }

    async function load(offset, query) {
      if (loading || !currentFrame(owner, frame)) return;
      loading = true;
      error.hidden = true;
      draw();
      try {
        if (!await checkCurrent(owner, frame)) return;
        const result = await request("inspectorPage", {
          handle: frame.handle, tableID: summary.id, offset,
          limit: summary.firstPage.limit, filter: query,
        });
        if (currentFrame(owner, frame)) {
          page = result;
          filter = query;
        }
      } catch (cause) {
        if (await checkCurrent(owner, frame).catch(() => currentFrame(owner, frame))) {
          error.textContent = `${t("Die Tabelle konnte nicht geladen werden.")} ${cause.message || String(cause)}`;
          error.hidden = false;
        }
      } finally {
        loading = false;
        draw();
      }
    }

    draw();
    const section = disclosure(summary.title, [
      node("form", { class: "row inspector-filter", onsubmit: event => {
        event.preventDefault();
        load(0, search.value.trim());
      } }, search, apply),
      error,
      node("div", { class: "table-wrap" }, node("table", {},
        node("thead", {}, node("tr", {}, summary.columns.map(column => node("th", { scope: "col" }, t(column))))),
        rows)),
      node("div", { class: "row inspector-pagination" }, previous, next, count),
      truncation,
    ]);
    section.setAttribute("data-inspector-table", summary.id);
    return section;
  }

  function preview(owner, frame) {
    const result = node("div", { role: "status" });
    const control = button("Bildvorschau laden", async () => {
      if (!currentFrame(owner, frame)) return;
      control.disabled = true;
      try {
        if (!await checkCurrent(owner, frame)) return;
        const image = await request("inspectorPreview", { handle: frame.handle });
        if (!currentFrame(owner, frame)) return;
        if (/^image\/(?:png|jpeg|gif|webp|bmp|avif)$/.test(image?.mimeType ?? "") &&
            /^[A-Za-z0-9+/]+={0,2}$/.test(image.data ?? "")) {
          result.replaceChildren(node("img", {
            class: "inspector-preview",
            src: `data:${image.mimeType};base64,${image.data}`,
            alt: t("Bildvorschau"),
            onerror: () => { result.textContent = t("Die Bildvorschau ist nicht verfügbar."); },
          }));
          control.hidden = true;
        } else {
          result.textContent = t("Die Bildvorschau ist nicht verfügbar.");
        }
      } catch (error) {
        if (await checkCurrent(owner, frame).catch(() => currentFrame(owner, frame))) {
          result.textContent = `${t("Die Bildvorschau ist nicht verfügbar.")} ${error.message || String(error)}`;
        }
      } finally {
        control.disabled = false;
      }
    });
    return node("div", { class: "group" }, control, result);
  }

  function renderPaper(page, index) {
    const blocks = page.blocks.map(block => {
      switch (block.kind) {
        case "heading":
          return node("h2", {}, typeof block.text === "string" ? block.text : "");
        case "paragraph":
          return node("p", {}, typeof block.text === "string" ? block.text : "");
        case "table":
          return node("div", { class: "table-wrap" }, node("table", {}, node("tbody", {},
            (block.rows ?? []).map(row => node("tr", {},
              row.map(cell => node("td", {}, typeof cell === "string" ? cell : "")))))));
        default:
          return null;
      }
    });
    const header = typeof page.header === "string" && page.header
      ? node("p", { class: "inspector-paper-header" }, page.header) : null;
    const footer = typeof page.footer === "string" && page.footer
      ? node("p", { class: "inspector-paper-footer" }, page.footer) : null;
    const paper = node("article", { class: "inspector-paper", "aria-label": `${t("Seite")} ${index + 1}` },
      node("div", { class: "inspector-paper-sheet" },
        header, node("div", { class: "inspector-paper-body" }, blocks), footer));
    // Nur begrenzte Zahlen gelangen in die fest vorgegebenen CSS-Eigenschaften.
    const finite = (value, min, max, fallback) =>
      Number.isFinite(value) ? Math.min(max, Math.max(min, value)) : fallback;
    const width = finite(page.width, 216, 1728, 595);
    const height = finite(page.height, 216, 1728, 842);
    paper.style.setProperty("--paper-ratio", String(finite(width / height, 0.5, 2, 1)));
    for (const edge of ["top", "right", "bottom", "left"]) {
      const margin = finite(page.margins?.[edge], 12, 144, 48);
      paper.style.setProperty(`--paper-${edge}`, `${Math.min(16, 100 * margin / width).toFixed(2)}%`);
    }
    return paper;
  }

  function pagePreviewTabs(owner, frame, metadata) {
    const result = node("div", { class: "inspector-page-result", "aria-busy": "false" });
    const details = node("div", { id: "inspector-details-pane", role: "tabpanel",
      "aria-labelledby": "inspector-details-tab", tabindex: "0" }, metadata);
    const pages = node("div", { id: "inspector-pages-pane", role: "tabpanel",
      "aria-labelledby": "inspector-pages-tab", tabindex: "0", hidden: true },
      node("p", { class: "notice" }, t("Vereinfachte Vorschau ohne Druck- oder Layoutgarantie.")),
      result);
    let showingPages = false;
    let loading = false;
    let loaded = false;
    const scroll = [0, 0];

    function unavailable() {
      result.replaceChildren(node("p", { class: "notice", role: "status" },
        t("Die Seitenvorschau ist nicht verfügbar.")));
    }

    async function loadPages() {
      if (loading || loaded || !currentFrame(owner, frame)) return;
      loading = true;
      result.setAttribute("aria-busy", "true");
      result.replaceChildren(node("p", { class: "notice", role: "status" }, t("Seitenvorschau wird geladen …")));
      try {
        if (!await checkCurrent(owner, frame)) return;
        const preview = await request("inspectorPagePreview", { handle: frame.handle });
        if (!await checkCurrent(owner, frame)) return;
        if (preview?.pages.length) {
          result.replaceChildren(
            ...(preview.isTruncated ? [node("p", { class: "notice", role: "status" }, t("Die Vorschau ist gekürzt."))] : []),
            ...preview.pages.map(renderPaper),
          );
        } else {
          unavailable();
        }
        loaded = true;
      } catch {
        if (await checkCurrent(owner, frame).catch(() => currentFrame(owner, frame))) unavailable();
      } finally {
        loading = false;
        result.setAttribute("aria-busy", "false");
      }
    }

    function activate(showPages) {
      if (!currentFrame(owner, frame)) return;
      for (const [index, control] of tabs.entries()) {
        const selected = index === Number(showPages);
        control.setAttribute("aria-selected", String(selected));
        control.setAttribute("tabindex", selected ? "0" : "-1");
      }
      if (showPages !== showingPages) {
        scroll[Number(showingPages)] = panel.scrollTop;
        showingPages = showPages;
        details.hidden = showPages;
        pages.hidden = !showPages;
        panel.scrollTop = scroll[Number(showPages)];
      }
      if (showPages) return loadPages();
    }

    const tabs = [
      button("Inspektor", () => activate(false), { id: "inspector-details-tab", role: "tab",
        "aria-controls": "inspector-details-pane", "aria-selected": "true", tabindex: "0" }),
      button("Seitenvorschau", () => activate(true), { id: "inspector-pages-tab", role: "tab",
        "aria-controls": "inspector-pages-pane", "aria-selected": "false", tabindex: "-1" }),
    ];
    return [
      node("div", { class: "inspector-view-tabs", role: "tablist", "aria-label": t("Ansichten"),
        onkeydown: event => {
          const index = tabs.indexOf(event.target);
          if (index < 0) return;
          let next;
          switch (event.key) {
            case "ArrowLeft":
            case "ArrowRight": next = 1 - index; break;
            case "Home": next = 0; break;
            case "End": next = 1; break;
            default: return;
          }
          event.preventDefault();
          for (const [i, tab] of tabs.entries()) tab.setAttribute("tabindex", i === next ? "0" : "-1");
          tabs[next].focus({ preventScroll: true });
        },
      }, tabs),
      details,
      pages,
    ];
  }

  function createFrame(owner, { handle, displayName, document, hasPreview, hasPagePreview }) {
    const frame = { handle, displayName, scrollTop: 0 };
    const number = new Intl.NumberFormat();
    const memberError = node("p", { class: "notice inspector-member-error", role: "status" });
    frame.memberError = memberError;
    const metadata = [
      document.detectionNote ? node("p", { class: "notice" }, t(document.detectionNote)) : null,
      document.isTruncated ? node("p", { class: "notice" }, t("Die Anzeige ist gekürzt.")) : null,
      document.warnings.length ? disclosure("Warnungen", node("ul", {},
        document.warnings.map(warning => node("li", {}, t(warning.message),
          " ", node("code", {}, warning.code))))) : null,
      hasPreview ? preview(owner, frame) : null,
      document.sections.map(section => disclosure(section.title,
        node("dl", { class: "inspector-fields" },
          section.fields.map(field => [
            node("dt", {}, t(field.label), field.key || field.type
              ? node("small", { class: "attribute" }, [field.key, field.type].filter(Boolean).join(" · ")) : null),
            node("dd", {}, field.value),
          ])), section.isCollapsible)),
      document.textPreviews.map(text => disclosure(text.title, [
        node("pre", {}, text.text),
        text.isTruncated ? node("p", { class: "notice" },
          `${t("Die Vorschau ist gekürzt.")} · ${number.format(text.totalCharacters)} ${t("Zeichen insgesamt")}`) : null,
      ], text.isCollapsible)),
      document.tables.map(summary => table(owner, frame, summary)),
      document.embeddedItems.length ? disclosure("Eingebettete Dateien", [
        memberError,
        node("ul", { class: "inspector-members" }, document.embeddedItems.map(item => {
          const details = [item.formatID, item.mimeType, item.byteSize == null ? null : `${number.format(item.byteSize)} B`];
          const openItem = button("Öffnen", () => enter(owner, frame, item.memberID, openItem), {
            "aria-label": `${t("Öffnen")}: ${item.displayName}`,
          });
          return node("li", {}, node("div", {}, node("strong", {}, item.displayName),
            node("small", { class: "attribute" }, details.filter(Boolean).join(" · "))),
            item.canDrillDown ? openItem : null);
        })),
      ]) : null,
    ];
    frame.content = node("div", { class: "editor-content inspector-document" },
      owner.frames.length ? node("nav", { class: "row inspector-ancestors", "aria-label": t("Übergeordnete Dateien") },
        owner.frames.map((ancestor, index) => button(ancestor.displayName, () => leave(owner, index)))) : null,
      node("h1", {}, displayName),
      node("p", { class: "technical" }, [t(document.formatDisplayName), document.formatID, document.formatVersion]
        .filter((value, index, values) => value && values.indexOf(value) === index).join(" · ")),
      hasPagePreview ? pagePreviewTabs(owner, frame, metadata) : metadata,
    );
    return frame;
  }

  return { open, close, verify };
}
