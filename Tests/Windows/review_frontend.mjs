// Automatische Vertrags- und Regressionstests für das Windows-Frontend (Phase P7).
// Importiert die echten ES-Module aus Windows/frontend/ mit realen Swift-JSON-Verträgen
// und prüft alle P1/P2-Verhaltensinvarianten (inkl. realem app.js).
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const frontendDir = path.resolve(__dirname, '../../Windows/frontend');

// --- Deterministischer DOM-Double für Node ---
class MockClassList {
  constructor() { this.set = new Set(); }
  syncFromString(str) { this.set = new Set(String(str || '').split(/\s+/).filter(Boolean)); }
  toString() { return [...this.set].join(' '); }
  add(...names) { for (const n of names) if (n) this.set.add(n); }
  remove(...names) { for (const n of names) this.set.delete(n); }
  toggle(name, force) {
    if (force === undefined) {
      if (this.set.has(name)) { this.set.delete(name); return false; }
      this.set.add(name); return true;
    }
    if (force) this.set.add(name); else this.set.delete(name);
    return !!force;
  }
  contains(name) { return this.set.has(name); }
}

class MockNode {
  constructor(nodeType, tagName = null, text = '') {
    this.nodeType = nodeType;
    this.tagName = tagName ? tagName.toUpperCase() : null;
    this.children = [];
    this.parentNode = null;
    this.attributes = new Map();
    this.dataset = {};
    this.style = { setProperty(k, v) { this[k] = v; } };
    this.events = new Map();
    this.classList = new MockClassList();
    this._text = text;
    this._innerHTML = '';
    this.value = '';
    this.checked = false;
    this.disabled = false;
    this.hidden = false;
    this.open = false;
    this.readOnly = false;
    this.type = '';
    this.id = '';
    this.src = '';
    this.alt = '';
    this.title = '';
    this.placeholder = '';
    this.tabIndex = 0;
  }
  get className() { return this.classList.toString(); }
  set className(v) { this.classList.syncFromString(v); }
  get childElementCount() { return this.children.filter((c) => c.nodeType === 1).length; }
  get isConnected() {
    let p = this;
    while (p) { if (p === body) return true; p = p.parentNode; }
    return false;
  }
  get innerHTML() { return this._innerHTML; }
  set innerHTML(v) {
    this._innerHTML = String(v ?? '');
    if (this._innerHTML === '') {
      for (const c of this.children) c.parentNode = null;
      this.children = [];
    }
  }
  get textContent() {
    if (this.nodeType === 3) return this._text;
    return this.children.map((c) => c.textContent).join('');
  }
  set textContent(v) {
    const s = String(v ?? '');
    if (this.nodeType === 3) {
      this._text = s;
    } else {
      for (const c of this.children) c.parentNode = null;
      this.children = s ? [new MockNode(3, null, s)] : [];
      if (this.children[0]) this.children[0].parentNode = this;
    }
  }
  appendChild(child) {
    if (child.parentNode) child.parentNode.removeChild(child);
    child.parentNode = this;
    this.children.push(child);
    return child;
  }
  removeChild(child) {
    const idx = this.children.indexOf(child);
    if (idx >= 0) { this.children.splice(idx, 1); child.parentNode = null; }
    return child;
  }
  remove() { if (this.parentNode) this.parentNode.removeChild(this); }
  append(...items) {
    for (const item of items) {
      if (item === null || item === undefined || item === false) continue;
      if (item instanceof MockNode) this.appendChild(item);
      else this.appendChild(new MockNode(3, null, String(item)));
    }
  }
  replaceChildren(...items) {
    for (const c of this.children) c.parentNode = null;
    this.children = [];
    this.append(...items);
  }
  contains(node) {
    let cur = node;
    while (cur) { if (cur === this) return true; cur = cur.parentNode; }
    return false;
  }
  setAttribute(name, value) {
    const str = String(value);
    this.attributes.set(name, str);
    if (name === 'id') this.id = str;
    if (name === 'type') this.type = str;
    if (name === 'class') this.className = str;
    if (name === 'hidden') this.hidden = true;
    if (name.startsWith('data-')) {
      const camel = name.slice(5).replace(/-([a-z])/g, (_, ch) => ch.toUpperCase());
      this.dataset[camel] = str;
    }
  }
  getAttribute(name) {
    if (name === 'id' && this.id) return this.id;
    return this.attributes.has(name) ? this.attributes.get(name) : null;
  }
  removeAttribute(name) {
    this.attributes.delete(name);
    if (name === 'hidden') this.hidden = false;
  }
  addEventListener(type, fn) {
    if (!this.events.has(type)) this.events.set(type, []);
    this.events.get(type).push(fn);
  }
  removeEventListener(type, fn) {
    const list = this.events.get(type);
    if (!list) return;
    const idx = list.indexOf(fn);
    if (idx >= 0) list.splice(idx, 1);
  }
  dispatchEvent(evt) {
    evt.target = evt.target || this;
    evt.currentTarget = this;
    evt.preventDefault = evt.preventDefault || (() => { evt.defaultPrevented = true; });
    evt.stopPropagation = evt.stopPropagation || (() => {});
    for (const fn of [...(this.events.get(evt.type) || [])]) fn(evt);
  }
  click() {
    if (this.disabled) return;
    this.dispatchEvent({ type: 'click' });
  }
  focus() { globalThis.document.activeElement = this; }
  showModal() { this.open = true; }
  close() { this.open = false; this.dispatchEvent({ type: 'close' }); }
  matches(selector) {
    const bareAttr = selector.match(/^\[([^=\]]+)\]$/);
    if (bareAttr) return this.attributes.has(bareAttr[1]);
    const bareAttrVal = selector.match(/^\[([^=\]]+)="([^"]+)"\]$/);
    if (bareAttrVal) return this.getAttribute(bareAttrVal[1]) === bareAttrVal[2];
    const attrMatch = selector.match(/^([^[]+)\[([^=\]]+)="([^"]+)"\]$/);
    if (attrMatch) {
      const [, base, attr, val] = attrMatch;
      return this.matches(base) && this.getAttribute(attr) === val;
    }
    if (selector.startsWith('#')) return this.id === selector.slice(1);
    if (selector.startsWith('.')) {
      return selector.slice(1).split('.').every((c) => this.classList.contains(c));
    }
    if (selector.includes('.')) {
      const [tag, ...classes] = selector.split('.');
      if (tag && this.tagName !== tag.toUpperCase()) return false;
      return classes.every((c) => this.classList.contains(c));
    }
    return this.tagName === selector.toUpperCase();
  }
  querySelectorAll(selector) {
    const parts = selector.split(',').map((s) => s.trim()).filter(Boolean);
    const out = [];
    const walk = (node) => {
      for (const c of node.children) {
        if (c.nodeType === 1) {
          if (parts.some((p) => c.matches(p))) out.push(c);
          walk(c);
        }
      }
    };
    walk(this);
    return out;
  }
  querySelector(selector) { return this.querySelectorAll(selector)[0] || null; }
  getBoundingClientRect() { return { left: 10, top: 10, right: 110, bottom: 40, width: 100, height: 30 }; }
}

function allNodes(root) {
  const out = [];
  const walk = (n) => { out.push(n); for (const c of n.children || []) walk(c); };
  walk(root);
  return out;
}

function findButton(root, textMatch) {
  return allNodes(root).find((n) =>
    n.tagName === 'BUTTON' &&
    (typeof textMatch === 'string' ? n.textContent.includes(textMatch) : textMatch.test(n.textContent))
  );
}

function deferred() {
  let resolve, reject;
  const promise = new Promise((res, rej) => { resolve = res; reject = rej; });
  return { promise, resolve, reject };
}

const body = new MockNode(1, 'body');
const docEvents = new Map();
const winEvents = new Map();
const docEl = new MockNode(1, 'html');
globalThis.Node = MockNode;
globalThis.HTMLElement = MockNode;
globalThis.document = {
  body,
  documentElement: docEl,
  activeElement: null,
  createElement: (tag) => new MockNode(1, tag),
  createElementNS: (_ns, tag) => new MockNode(1, tag),
  createTextNode: (text) => new MockNode(3, null, String(text ?? '')),
  getElementById: (id) => body.querySelector(`#${id}`),
  querySelector: (sel) => body.querySelector(sel),
  querySelectorAll: (sel) => body.querySelectorAll(sel),
  addEventListener: (type, fn) => {
    if (!docEvents.has(type)) docEvents.set(type, []);
    docEvents.get(type).push(fn);
  },
  removeEventListener() {},
};
globalThis.window = {
  innerWidth: 1100,
  innerHeight: 760,
  confirm: () => true,
  alert: () => {},
  addEventListener: (type, fn) => {
    if (!winEvents.has(type)) winEvents.set(type, []);
    winEvents.get(type).push(fn);
  },
  removeEventListener() {},
  matchMedia: () => ({ matches: false, addEventListener() {} }),
};

async function flushMicrotasks(rounds = 12) {
  for (let i = 0; i < rounds; i++) {
    await new Promise((resolve) => setImmediate(resolve));
  }
}

// --- Echte Produktionsmodule importieren ---
const dom = await import('../../Windows/frontend/dom.js');
const i18n = await import('../../Windows/frontend/i18n.js');
const icons = await import('../../Windows/frontend/icons.js');
const { createInspector } = await import('../../Windows/frontend/inspector.js');
const editors = await import('../../Windows/frontend/editors.js');
const { renderBatchEditor } = await import('../../Windows/frontend/batch.js');
const dialogs = await import('../../Windows/frontend/dialogs.js');

const { t, setLocale, getLocale } = i18n;

// 1. dom.js, Windows-Pfade & sichere Bild-URLs (P3)
{
  assert.equal(dom.pathBaseName('C:\\Musik\\Übung\\01 Track.mp3'), '01 Track.mp3');
  assert.equal(dom.pathDirName('C:\\Musik\\Übung\\01 Track.mp3'), 'C:\\Musik\\Übung');
  assert.equal(dom.pathBaseName('/home/user/test.flac'), 'test.flac');
  assert.deepEqual(dom.splitCommaList('Rock, Jazz, Ambient'), ['Rock', 'Jazz', 'Ambient']);
  assert.equal(dom.joinCommaList(['Rock', 'Jazz']), 'Rock, Jazz');
  assert.equal(dom.formatDurationMs(125400), '2:05');
  assert.equal(dom.parseDurationToMs('02:05.400'), 125400);
  assert.equal(dom.parseDurationToMs('1:02:03'), 3723000);
  assert.equal(dom.parseDurationToMs(''), null, 'Leere Kapitelzeit muss null liefern');
  assert.equal(dom.parseDurationToMs('1::2'), null, 'Leere Komponente (1::2) muss null liefern');
  assert.equal(dom.parseDurationToMs('1:'), null, 'Unvollständige Zeitangabe (1:) muss null liefern');
  assert.ok(dom.formatBytes(1536).includes('1.5'));
  assert.ok(dom.formatDateISO('2026-12-26T10:30:00Z').includes('2026'));

  // P3: Nur Rasterbilder + gültiges Base64 akzeptieren
  assert.equal(dom.safeImageDataUrl('image/png', 'iVBORw0KGgo='), 'data:image/png;base64,iVBORw0KGgo=');
  assert.equal(dom.safeImageDataUrl('image/svg+xml', 'PHN2Zz4='), null);
  assert.equal(dom.safeImageDataUrl('image/png', 'bad!data'), null);
  assert.equal(dom.safeImageDataUrl('text/html', 'abc='), null);
}

// 2. i18n.js & icons.js
{
  setLocale('de');
  assert.equal(getLocale(), 'de');
  assert.equal(t('Einstellungen'), 'Einstellungen');
  setLocale('en');
  assert.equal(getLocale(), 'en');
  assert.equal(t('Einstellungen'), 'Settings');
  setLocale('de');

  for (const name of ['folder', 'save', 'checkSeal', 'gear', 'inspector', 'audio', 'image', 'ebook', 'document', 'invoice', 'playlist', 'fileDoc', 'menu']) {
    const svg = icons.createIcon(name, { size: 16 });
    assert.equal(svg.tagName, 'SVG');
    assert.ok(String(svg.innerHTML || '').length > 0, `Icon ${name} darf nicht leer sein`);
  }
}

// 3. Inhaltsbasierter Inspektor inkl. 4DWP/BAM-Seitenvorschau & Drill-Down
{
  const rpcCalls = [];
  const callEngine = async (method, params) => {
    rpcCalls.push({ method, params });
    if (method === 'inspectorOpen') {
      return {
        handle: 'ins-1',
        displayName: 'Brief.4dwp',
        hasPreview: false,
        hasPagePreview: true,
        document: {
          formatDisplayName: '4D Write Pro',
          formatID: '4dwp',
          formatVersion: '1',
          sections: [{ title: 'Allgemein', fields: [{ label: 'Format', value: '4DWP' }] }],
          tables: [
            {
              id: 'tbl-1',
              title: 'Absätze',
              columns: ['Nr', 'Text'],
              firstPage: { offset: 0, limit: 50, totalRows: 2, hasMore: false, rows: [['1', 'Hallo Welt'], ['2', 'Zweiter Absatz']] },
            },
          ],
          embeddedItems: [
            { memberID: 'child-img', displayName: 'Logo.png', formatID: 'png', mimeType: 'image/png', byteSize: 512, canDrillDown: true },
          ],
        },
      };
    }
    if (method === 'inspectorCurrent') return true;
    if (method === 'inspectorPagePreview') {
      return {
        isTruncated: false,
        pages: [
          {
            width: 595, height: 842,
            margins: { top: 48, right: 48, bottom: 48, left: 48 },
            header: 'Kopfzeile', footer: 'Seite 1',
            blocks: [{ kind: 'heading', text: 'Angebot' }, { kind: 'paragraph', text: 'Seite 1 Inhalt' }],
          },
        ],
      };
    }
    if (method === 'inspectorChild') {
      return {
        handle: 'ins-2', displayName: 'Logo.png', hasPreview: true, hasPagePreview: false,
        document: { formatDisplayName: 'PNG', formatID: 'png', sections: [] },
      };
    }
    if (method === 'inspectorPreview') return { mimeType: 'image/png', data: 'iVBORw0KGgo=' };
    if (method === 'inspectorClose') return { closed: true };
    return {};
  };

  const inspector = createInspector({ callEngine, t });
  const pane = new MockNode(1, 'main');
  await inspector.open(pane, 'C:\\Docs\\Brief.4dwp');
  await flushMicrotasks();

  const pagesTab = findButton(pane, 'Seitenvorschau');
  assert.ok(pagesTab);
  pagesTab.click();
  await flushMicrotasks();
  assert.ok(rpcCalls.some((c) => c.method === 'inspectorPagePreview'));
  assert.ok(pane.textContent.includes('Seite 1 Inhalt'));
  const paper = pane.querySelector('article');
  assert.ok(paper && paper.style['--paper-ratio']);

  findButton(pane, 'Öffnen').click();
  await flushMicrotasks();
  assert.ok(rpcCalls.some((c) => c.method === 'inspectorChild'));
  findButton(pane, 'Bildvorschau laden').click();
  await flushMicrotasks();
  assert.ok(rpcCalls.some((c) => c.method === 'inspectorPreview'));

  await inspector.close();
  assert.ok(rpcCalls.some((c) => c.method === 'inspectorClose'));
}

// 4. Alle Einzel-Editoren mit echten Swift-JSON-Strukturen
{
  let revision = 6;
  const sent = [];
  const ctx = {
    t,
    subTab: 'tags',
    setSubTab: () => {},
    renderTechnikInto: () => {},
    openPopover: () => {},
    openHistoryDialog: (p) => sent.push({ method: 'openHistory', path: p }),
    openFilenameDialog: (m) => sent.push({ method: 'openFilename', mode: m }),
    getRevision: () => revision,
    applyEngineState: async (state) => {
      if (state?.revision != null) revision = state.revision;
      sent.push({ method: 'applyEngineState', state });
    },
    queueAudioEdit: (mutator) => {
      const target = {
        properties: [],
        chapters: [{ title: 'Intro', start: 12500, end: 30000 }],
        videoNFO: { title: 'Film', credits: 'Autor A' },
      };
      mutator(target);
      sent.push({ method: 'queueAudioEdit', target });
    },
    queueFieldsEdit: (mutator) => {
      const fields = { title: 'Test', credits: 'Autor A', entries: [{ title: 'T1', performer: 'P1' }] };
      mutator(fields);
      sent.push({ method: 'queueFieldsEdit', fields });
    },
    callEngine: async (method, params) => {
      sent.push({ method, params });
      if (method === 'cover') return 'iVBORw0KGgo=';
      if (method === 'imagePreview') return { mimeType: 'image/jpeg', data: '/9j/4AAQ=' };
      if (method === 'exportChapters' || method === 'exportLRC' || method === 'exportValidation') {
        return { revision: params.revision + 1, entries: [], selection: [], alert: null };
      }
      if (method === 'validate') {
        return {
          current: true,
          title: 'Prüfung bestanden',
          steps: [{ title: 'XSD & Schematron', status: 'Bestanden' }],
          result: {
            schemaVersion: 1,
            status: 'passed',
            notice: 'KoSIT 1.6.3',
            issues: [{ severity: 'information', code: 'INFO-1', location: '/Invoice', message: 'Hinweis' }],
          },
        };
      }
      if (method === 'shiftSubtitle') return { revision: params.revision + 1, entries: [], alert: 'Bitte zuerst speichern' };
      return {};
    },
    invoke: async () => ['C:\\Temp\\export.txt'],
    showToast: (msg) => sent.push({ method: 'toast', msg }),
  };

  // 4a. Kapitel mit echten Swift-Keys `start` & `end` (ms-Erhalt!) + exportChapters aktualisiert Revision!
  {
    const col = new MockNode(1, 'div');
    editors.renderAudioExtendedSections(col, {
      path: 'C:\\Audio\\song.mp3',
      kind: 'audio',
      supportsLyrics: true,
      supportsSyncedLyrics: true,
      lyricsLanguage: 'deu',
      syncedLyrics: [{ time: 1000, text: 'Zeile 1' }],
      supportsChapters: true,
      chapters: [{ title: 'Intro', start: 12500, end: 30000 }],
      properties: [{ key: 'LYRICS', values: ['Zeile 1'] }],
      readOnly: false,
    }, ctx);
    assert.ok(allNodes(col).some((n) => n.value === '0:12.500'), 'Kapitel-Start 12500 ms muss als 0:12.500 angezeigt werden');
    findButton(col, /Kapitel hinzufügen/i).click();
    const added = sent.find((s) => s.method === 'queueAudioEdit')?.target.chapters[1];
    assert.equal(added.start, 30000);
    assert.ok(added && typeof added.start === 'number' && typeof added.end === 'number' && !('startMilliseconds' in added), 'Swift Chapter-Keys müssen start/end sein');

    const revBefore = revision;
    findButton(col, /^Exportieren/i).click();
    await flushMicrotasks();
    assert.equal(revision, revBefore + 1, 'exportChapters muss die Revision im Frontend nachführen');
  }

  // MP4 speichert nur Beginne; das Ende folgt dem nächsten Beginn oder der Medienlänge.
  {
    const col = new MockNode(1, 'div');
    const entry = {
      path: 'C:/Audio/book.m4b',
      kind: 'audio',
      supportsChapters: true,
      supportsChapterEndTimes: false,
      audio: { lengthMilliseconds: 45000 },
      chapters: [{ title: 'Eins', start: 0, end: 100 }, { title: 'Zwei', start: 20000, end: 30000 }],
    };
    editors.renderAudioExtendedSections(col, entry, {
      ...ctx,
      queueAudioEdit: (mutator) => mutator(entry),
    });
    const begins = allNodes(col).filter((node) => node.getAttribute?.('aria-label') === 'Kapitelbeginn');
    const ends = allNodes(col).filter((node) => node.getAttribute?.('aria-label') === 'Kapitelende');
    assert.deepEqual(ends.map((node) => node.value), ['0:20', '0:45']);
    assert.ok(ends.every((node) => node.getAttribute('readonly') === ''));
    begins[1].value = '0:25.000';
    begins[1].dispatchEvent({ type: 'input' });
    assert.equal(ends[0].value, '0:25');
    assert.equal(entry.chapters[0].end, 25000);
  }

  // 4b. NFO `credits` ist ein String (kein Array!) & SRT-Shift unterdrückt falschen Erfolg bei state.alert!
  {
    const nfoPane = new MockNode(1, 'main');
    editors.renderSidecarEditor(nfoPane, {
      path: 'C:\\Video\\movie.nfo',
      kind: 'sidecar',
      subkind: 'nfo',
      fields: { title: 'Testfilm', credits: 'Autor Eins' },
      readOnly: false,
    }, ctx);
    const creditsInput = allNodes(nfoPane).find((n) => n.tagName === 'INPUT' && n.value === 'Autor Eins');
    assert.ok(creditsInput, 'NFO credits Eingabefeld erwartet');
    creditsInput.value = 'Autor Eins, Autor Zwei';
    creditsInput.dispatchEvent({ type: 'input' });
    const nfoEdit = sent.filter((s) => s.method === 'queueFieldsEdit').at(-1);
    assert.equal(typeof nfoEdit.fields.credits, 'string', 'NFO credits muss String bleiben, kein Array');

    const toastsBefore = sent.filter((s) => s.method === 'toast').length;
    const srtPane = new MockNode(1, 'main');
    editors.renderSidecarEditor(srtPane, {
      path: 'C:\\Video\\film.srt',
      kind: 'sidecar',
      subkind: 'subtitle',
      info: { format: 'srt', cueCount: 0, firstStartMilliseconds: null, lastEndMilliseconds: null },
      readOnly: false,
    }, {
      ...ctx,
      callEngine: async (method, params) => {
        if (method === 'entry') return { path: params.path, dirty: false, info: { cueCount: 0, firstStartMilliseconds: null } };
        return ctx.callEngine(method, params);
      },
    });
    findButton(srtPane, /\+0,5 s/).click();
    await flushMicrotasks();
    const srtToasts = sent.slice(toastsBefore).filter((s) => s.method === 'toast');
    assert.ok(srtToasts.every((x) => !String(x.msg).includes('Zeitversatz angewendet')), 'Leere Untertiteldatei darf niemals Erfolg melden');
  }

  // 4c. Dokument-Editor: `info` als `[DocumentInfoItem]`
  {
    const pane = new MockNode(1, 'main');
    editors.renderDocumentEditor(pane, {
      path: 'C:\\Docs\\Bericht.docx',
      kind: 'document',
      info: [{ label: 'Seiten', value: '14' }, { label: 'Anwendung', value: 'LibreOffice' }],
      fields: { title: 'Quartalsbericht', authors: ['Daniel'] },
      supportedFields: ['title', 'authors', 'subject'],
      readOnly: false,
    }, ctx);
    assert.ok(pane.textContent.includes('LibreOffice') && pane.textContent.includes('14'));
  }

  // 4d. Playlist-Editor: trennt `playlist.entries` und `fields.entries`, kein falscher Self-Export/CUE
  {
    const pane = new MockNode(1, 'main');
    editors.renderPlaylistEditor(pane, {
      path: 'C:\\Musik\\mix.m3u8',
      kind: 'playlist',
      supportedFields: ['title', 'entryTitle'],
      fields: { title: 'Abendmix', entries: [{ title: 'Track 1', performer: '' }] },
      playlist: {
        format: 'm3u8',
        entries: [{ number: 1, location: '01_song.mp3', exists: true, title: 'Track 1', performer: '' }],
        info: [{ label: 'Kodierung', value: 'UTF-8' }],
      },
      readOnly: false,
    }, ctx);
    assert.ok(pane.textContent.includes('01_song.mp3'));
    assert.equal(findButton(pane, /Exportieren/i), undefined, 'Playlist-Einzeleditor darf nicht die Playlist selbst exportieren');
  }

  // 4e. E-Rechnung: echte `EInvoiceProfile`/`EInvoiceField`/`InvoiceValidationResult`-Struktur + grüner Status `passed` + Export-Revision
  {
    const pane = new MockNode(1, 'main');
    editors.renderInvoiceView(pane, {
      path: 'C:\\Rechnungen\\xrechnung.xml',
      kind: 'invoice',
      invoice: {
        syntax: 'ubl',
        documentKind: 'invoice',
        profile: { standard: 'XRechnung', profile: '3.0', guidelineID: 'urn:cen.eu:en16931:2017#compliant#urn:xeinkauf.de:kosit:xrechnung_3.0' },
        summary: { invoiceNumber: 'INV-42', issueDate: '2026-12-26', currency: 'EUR', payableAmount: '119.00' },
        fields: [
          { level: 1, element: 'cbc:ID', path: '/Invoice/cbc:ID', term: 'BT-1', termName: 'Rechnungsnummer', value: 'INV-42' },
        ],
      },
      readOnly: true,
    }, ctx);
    assert.ok(pane.textContent.includes('XRechnung — 3.0') && !pane.textContent.includes('[object Object]'));
    assert.ok(pane.textContent.includes('Rechnungsnummer') && pane.textContent.includes('INV-42'));
    assert.ok(!pane.textContent.includes('Brutto'), 'payableAmount darf nicht zusätzlich als Brutto bezeichnet werden');

    findButton(pane, /prüfen/i).click();
    await flushMicrotasks();
    assert.ok(pane.querySelector('.is-success'), 'Status passed muss grün (is-success) erscheinen');
    assert.ok(pane.textContent.includes('INFO-1'), 'result.issues müssen gerendert werden');
    const revBefore = revision;
    findButton(pane, /Prüfbericht exportieren/i).click();
    await flushMicrotasks();
    assert.equal(revision, revBefore + 1, 'exportValidation muss die Revision aktualisieren');
  }
}

// 5. Batch-Editoren: echtes Swift `info.first.kind`, vollständig ausgefilterte Auswahl, echtes `revision_changed` lädt Revision nach & Retry gelingt, Playlist-Export flusht zuerst!
{
  const batchCalls = [];
  let registeredFlusher = null;
  let currentRev = 3;
  let engineRev = 5;
  const pane = new MockNode(1, 'main');
  body.replaceChildren(pane);
  let popoverItems = [];
  renderBatchEditor(pane, [], {
    t,
    selectedPaths: ['C:\\Test\\1.mp3', 'C:\\Test\\2.mp3'],
    hiddenSelectionCount: 2,
    getRevision: () => currentRev,
    setBatchFlusher: (fn) => { registeredFlusher = fn; },
    syncEngineState: (st) => { if (st?.revision != null) currentRev = st.revision; },
    flushEdits: async () => { if (registeredFlusher) await registeredFlusher({ reloadEntry: false }); },
    applyEngineState: async (st) => { if (st?.revision != null) currentRev = st.revision; },
    openPopover: (_anchor, items) => { popoverItems = items; },
    callEngine: async (method, params) => {
      batchCalls.push({ method, params });
      if (method === 'batchInfo') {
        // Exakter Swift-Vertrag aus DesktopPresentation.batchInfo: `first.kind`, NICHT `info.kind`!
        return { first: { kind: 'audio', path: 'C:\\Test\\1.mp3' }, common: { ARTIST: ['Band'] }, mixed: ['TITLE'], readOnly: false };
      }
      if (method === 'batchCoverPreview') return { state: 'none' };
      if (method === 'state') {
        return { revision: engineRev, entries: [], selection: ['C:\\Test\\1.mp3', 'C:\\Test\\2.mp3'] };
      }
      if (method === 'batchEdit') {
        if (params.revision !== engineRev) {
          throw new Error('revision_changed');
        }
        engineRev += 1;
        return { revision: engineRev, entries: [], selection: ['C:\\Test\\1.mp3', 'C:\\Test\\2.mp3'] };
      }
      return { revision: engineRev, entries: [], selection: ['C:\\Test\\1.mp3', 'C:\\Test\\2.mp3'] };
    },
    invoke: async () => ['C:\\Temp\\list.m3u8'],
    showToast: () => {},
    openRulesDialog: () => {},
    openFilenameDialog: () => {},
    openLookupDialog: () => {},
  });
  await flushMicrotasks();
  assert.ok(pane.textContent.includes('ausgeblendet'), 'Vollständig ausgefilterte Mehrfachauswahl muss Batch-Editor via info.first.kind öffnen');
  assert.equal(typeof registeredFlusher, 'function', 'Batch-Flusher muss registriert werden');

  // Echtes `revision_changed` (Client hat Rev 3, Engine hat Rev 5) lädt frische Rev 5 nach, ohne pendingChanges zu verlieren!
  const artistInput = allNodes(pane).find((n) => n.tagName === 'INPUT' && n.value === 'Band');
  artistInput.value = 'Neue Band';
  artistInput.dispatchEvent({ type: 'input' });
  await assert.rejects(() => registeredFlusher({ reloadEntry: false }), /revision_changed/);
  assert.equal(currentRev, 5, 'Nach revision_changed muss der Flusher die aktuelle Engine-Revision nachgeladen haben');

  // Playlist-Export auf ausgewählten Audio-Dateien flusht offene Batch-Änderungen mit aktueller Revision 5 zuerst & bietet kein CUE!
  const plBtn = findButton(pane, /Playlist exportieren/i);
  assert.ok(plBtn);
  plBtn.click();
  assert.ok(popoverItems.length === 4 && popoverItems.every((i) => !i.label.includes('.cue')));
  await popoverItems[0].onSelect();
  const editIdx = batchCalls.findLastIndex((c) => c.method === 'batchEdit');
  const exportIdx = batchCalls.findLastIndex((c) => c.method === 'exportPlaylist');
  assert.ok(editIdx >= 0 && exportIdx > editIdx, 'Playlist-Export muss offene Batch-Änderungen vor dem Export erfolgreich flushen');
  assert.equal(batchCalls[editIdx].params.revision, 5, 'Retry-Flush muss die nachgeladene Revision 5 senden');
  assert.equal(batchCalls[editIdx].params.changes.ARTIST?.[0], 'Neue Band');
}

// 6. Dialog-Vertrags- & Race-Tests (Regeln, Filename, Lookup-Race, LibraryCheck, History, BatchResults, Konflikt-Escape)
{
  let revision = 10;
  const dialogCalls = [];
  let rulesPreviewDeferred = null;
  let lookupDetailsA = null;
  let lookupDetailsB = null;

  const dialogCtx = {
    t,
    getRevision: () => revision,
    getSelectedPaths: () => ['C:\\Audio\\01 - Song.mp3'],
    acquireEditorBusy: () => dialogCalls.push({ method: 'lock' }),
    releaseEditorBusy: () => dialogCalls.push({ method: 'unlock' }),
    flushEdits: async () => { dialogCalls.push({ method: 'flush' }); revision += 1; },
    selectPaths: (paths) => dialogCalls.push({ selectPaths: paths }),
    applyEngineState: async (state) => {
      if (state?.revision != null) revision = state.revision;
      dialogCalls.push({ applyEngineState: state });
    },
    getTheme: () => 'light',
    applyTheme: () => {},
    getLocale: () => 'de',
    applyLocale: () => {},
    openSettingsDialog: () => {},
    callEngine: async (method, params) => {
      dialogCalls.push({ method, params });
      if (method === 'rulesSchema') {
        return {
          actions: [{ id: 'trim', title: 'Trimmen' }, { id: 'copy', title: 'Kopieren' }, { id: 'case', title: 'Schreibweise' }],
          modes: [{ id: 'title', title: 'Titel' }, { id: 'upper', title: 'GROSS' }],
          tests: [{ id: 'empty', title: 'Ist leer' }, { id: 'contains', title: 'Enthält' }],
          kinds: [{ id: '', title: 'Alle Medienarten' }, { id: 'audio', title: 'Audio/Video' }, { id: 'image', title: 'Bilder' }],
          templates: [
            { id: 'clean', title: 'Bereinigen', document: { version: 1, rules: [{ action: 'trim', field: 'TITLE' }] } },
            { id: 'upper', title: 'Großschreibung', document: { version: 1, rules: [{ action: 'case', field: 'TITLE', mode: 'upper' }] } },
          ],
        };
      }
      if (method === 'rulesPreview') {
        if (rulesPreviewDeferred) return rulesPreviewDeferred.promise;
        return {
          token: 'tok-123',
          plans: [{ path: 'C:\\Audio\\01 - Song.mp3', changes: [{ field: 'TITLE', old: ' Alt ', new: 'Alt' }] }],
        };
      }
      if (method === 'saveRules') return { revision: params.revision + 1, entries: [], selection: [] };
      if (method === 'renamePreview') {
        return {
          items: [
            { source: 'C:\\Audio\\01 - Song.mp3', target: '01 - Artist - Song.mp3', status: 'conflict', reason: 'Ziel existiert bereits' },
          ],
        };
      }
      if (method === 'lookupQuery') return { artist: 'Artist', album: 'Album', title: 'Song' };
      if (method === 'lookupSearch') {
        return [
          { id: 'cand-A', artist: 'A', album: 'Album A', score: 90 },
          { id: 'cand-B', artist: 'B', album: 'Album B', score: 95 },
        ];
      }
      if (method === 'lookupDetails') {
        if (params.id === 'cand-A' && lookupDetailsA) return lookupDetailsA.promise;
        if (params.id === 'cand-B' && lookupDetailsB) return lookupDetailsB.promise;
        return { id: params.id };
      }
      if (method === 'lookupPreview') {
        return [
          { path: 'C:\\Audio\\01 - Song.mp3', applicable: true, changes: [{ key: 'ALBUM', newValue: params.id }] },
          { path: 'C:\\Audio\\02 - Song.mp3', applicable: false, changes: [{ key: 'ALBUM', newValue: 'Falsches Album' }] },
        ];
      }
      if (method === 'lookupApply') return { revision: params.revision + 1, entries: [], selection: [] };
      if (method === 'check') {
        return {
          findings: [
            { code: 'missingYear', severity: 'warning', group: 'Album X', message: 'Jahr fehlt', files: ['C:\\Audio\\01 - Song.mp3', 'C:\\Audio\\02 - Song.mp3'] },
          ],
        };
      }
      if (method === 'history') {
        return [{ number: 1, entry: { id: 'snap-1', date: '2026-12-26T10:00:00Z', size: 4096, reason: 'Vor Speichern' } }];
      }
      if (method === 'historyDiff') {
        // Swift BackupHistory.diff liefert direkt ein Array `[BackupFieldChange]`!
        return [{ key: 'TITLE', version: 'Alter Titel', current: 'Neuer Titel' }];
      }
      if (method === 'resolve') return { revision: revision + 1, entries: [], selection: [] };
      if (method === 'retry') return { revision: revision + 1, entries: [], selection: [] };
      return {};
    },
    invoke: async (cmd, args) => {
      dialogCalls.push({ invoke: cmd, args });
      if (cmd === 'choose') return ['C:\\Temp\\rules.json'];
      return null;
    },
    showToast: () => {},
  };

  // 6a. Regeln-Vorschau: echte Swift-Keys `old`/`new` + verspätete Vorschau darf Apply nach Änderung NICHT reaktivieren + saveRules aktualisiert Revision
  {
    body.replaceChildren();
    await dialogs.openRulesDialog(dialogCtx);
    await flushMicrotasks();
    const dlg = body.querySelector('dialog');
    assert.ok(dlg.getAttribute('aria-labelledby'), 'Dialog braucht aria-labelledby');
    const applyBtn = findButton(dlg, /Anwenden/i);
    const previewBtn = findButton(dlg, /Vorschau/i);

    // 1. Regelbedingung (when.is + ignoreCase) & exklusives kinds ("") entsprechen Swift-Vertrag!
    const allSelects = allNodes(dlg).filter((n) => n.tagName === 'SELECT');
    const condSel = allSelects.find((s) => allNodes(s).some((o) => o.value === 'contains'));
    assert.ok(condSel, 'Bedingungs-Auswahl erwartet');
    condSel.value = 'contains';
    condSel.dispatchEvent({ type: 'change' });
    await flushMicrotasks();
    // Spezifische Medienart Audio anhaken -> kinds: ["audio"], kein ""!
    const audioCb = allNodes(dlg).find((n) => n.tagName === 'LABEL' && n.textContent.includes('Audio/Video'))?.querySelector('input');
    assert.ok(audioCb);
    audioCb.checked = true;
    audioCb.dispatchEvent({ type: 'change' });
    await flushMicrotasks();

    previewBtn.click();
    await flushMicrotasks();
    const lastPreviewParams = dialogCalls.filter((c) => c.method === 'rulesPreview').at(-1)?.params;
    const firstRule = lastPreviewParams?.document?.rules?.[0];
    assert.equal(firstRule?.when?.is, 'contains', 'Regelbedingung muss Swift-Key `when.is` senden');
    assert.equal(firstRule?.when?.test, undefined, 'when.test darf nicht gesendet werden');
    assert.deepEqual(firstRule?.kinds, ['audio'], 'kinds darf keinen leeren String "" enthalten');
    assert.ok(dlg.textContent.includes('Alt') && applyBtn.disabled === false);

    // 2. Verspätete Vorschau nach Änderung wird verworfen
    rulesPreviewDeferred = deferred();
    previewBtn.click();
    const tplSel = allNodes(dlg).find((n) => n.tagName === 'SELECT');
    tplSel.value = 'upper';
    tplSel.dispatchEvent({ type: 'change' });
    rulesPreviewDeferred.resolve({
      token: 'stale-tok',
      plans: [{ path: 'C:\\Audio\\01 - Song.mp3', changes: [{ field: 'TITLE', old: 'x', new: 'y' }] }],
    });
    rulesPreviewDeferred = null;
    await flushMicrotasks();
    assert.equal(applyBtn.disabled, true, 'Verspätete Regelvorschau darf Apply nach Änderung nicht aktivieren');

    // 3. saveRules aktualisiert Revision
    const revBefore = revision;
    findButton(dlg, /^Speichern …$/).click();
    await flushMicrotasks();
    assert.equal(revision, revBefore + 1, 'saveRules muss Revision aktualisieren');
    dlg.close();
  }

  // 6b. Dateiname-Dialog: `%{track} - %{title}` + `target` + Konfliktgrund
  {
    body.replaceChildren();
    dialogs.openFilenameDialog('rename', dialogCtx);
    await flushMicrotasks();
    const dlg = body.querySelector('dialog');
    const patternInput = allNodes(dlg).find((n) => n.tagName === 'INPUT');
    assert.equal(patternInput.value, '%{track} - %{title}', 'Vorgabemuster muss Swift-Syntax %{...} verwenden');
    assert.ok(dlg.textContent.includes('01 - Artist - Song.mp3') && dlg.textContent.includes('Ziel existiert bereits'));
    dlg.close();
  }

  // 6c. Lookup-Race: Treffer A (langsam) vs Treffer B (schnell) -> verspätete Antwort von A darf B NICHT überschreiben!
  {
    body.replaceChildren();
    await dialogs.openLookupDialog(dialogCtx);
    await flushMicrotasks();
    const dlg = body.querySelector('dialog');
    findButton(dlg, /Suchen/i).click();
    await flushMicrotasks();

    lookupDetailsA = deferred();
    lookupDetailsB = deferred();
    const candABtn = findButton(dlg, 'Album A');
    const candBBtn = findButton(dlg, 'Album B');
    const applyBtn = findButton(dlg, /Treffer übernehmen/i);

    candABtn.click();
    candBBtn.click();
    lookupDetailsB.resolve({ id: 'cand-B-resolved' });
    await flushMicrotasks();
    assert.equal(applyBtn.disabled, false);
    assert.ok(dlg.textContent.includes('Übersprungen') && !dlg.textContent.includes('Falsches Album'));
    // Jetzt trifft A verspätet ein!
    lookupDetailsA.resolve({ id: 'cand-A-resolved' });
    await flushMicrotasks();
    lookupDetailsA = null;
    lookupDetailsB = null;

    applyBtn.click();
    await flushMicrotasks();
    const appliedCall = dialogCalls.find((c) => c.method === 'lookupApply');
    assert.equal(appliedCall?.params?.id, 'cand-B-resolved', 'lookupApply muss den tatsächlich angezeigten Treffer B senden');
  }

  // 6d. Library Check: echte `files: [String]` rendern & Klick wählt Datei
  {
    body.replaceChildren();
    dialogs.openLibraryCheckDialog(dialogCtx);
    await flushMicrotasks();
    const dlg = body.querySelector('dialog');
    assert.deepEqual(dialogCalls.find(c => c.method === 'check').params, { allLoaded: true });
    const file2Btn = findButton(dlg, '02 - Song.mp3');
    assert.ok(file2Btn, 'LibraryCheck muss alle Einträge aus finding.files einzeln anklickbar darstellen');
    file2Btn.click();
    assert.ok(dialogCalls.some((c) => c.selectPaths?.[0] === 'C:\\Audio\\02 - Song.mp3'));
  }

  // 6e. Versionshistorie: `historyDiff` direkt als Array mit `key`, `version`, `current` & Dirty-Warnung auch bei ausgefilterter Datei via live `entry.dirty`!
  {
    let confirmMsg = '';
    const prevConfirm = globalThis.window.confirm;
    globalThis.window.confirm = (msg) => { confirmMsg = msg; return true; };
    body.replaceChildren();
    dialogs.openHistoryDialog('C:\\Audio\\01 - Song.mp3', {
      ...dialogCtx,
      isPathDirty: () => false, // ausgefiltert -> nicht in state.entries!
      callEngine: async (method, params) => {
        if (method === 'entry') return { path: params.path, dirty: true };
        return dialogCtx.callEngine(method, params);
      },
    });
    await flushMicrotasks();
    const dlg = body.querySelector('dialog');
    assert.ok(dlg.textContent.includes('Alter Titel') && dlg.textContent.includes('Neuer Titel'), 'historyDiff-Array muss version & current anzeigen');
    findButton(dlg, /wiederherstellen/i).click();
    await flushMicrotasks();
    assert.ok(confirmMsg.includes('#1') && confirmMsg.includes('01 - Song.mp3'));
    assert.ok(confirmMsg.includes('ungespeicherte Änderungen') && confirmMsg.includes('verworfen'), 'Bei ausgefilterter dirty-Datei muss Restore via live entry.dirty warnen');
    globalThis.window.confirm = prevConfirm;
  }

  // Alte Vergleiche dürfen die zuletzt gewählte Sicherung nicht verdrängen.
  {
    body.replaceChildren();
    const first = deferred();
    const restored = [];
    const prevConfirm = window.confirm;
    window.confirm = (text) => text.includes('#2') && text.includes('film.nfo');
    dialogs.openHistoryDialog('film.mp4', {
      ...dialogCtx,
      callEngine: async (method, params) => {
        if (method === 'history') return [1, 2].map(number => ({
          number, entry: { id: String(number), date: '2026-12-26T10:00:00Z', originalPath: 'film.nfo' },
        }));
        if (method === 'historyDiff') return params.id === '1' ? first.promise : [{ key: 'TITLE', version: 'Version zwei' }];
        if (method === 'restore') restored.push(params.id);
        return {};
      },
    });
    await flushMicrotasks();
    const dlg = body.querySelector('dialog');
    findButton(dlg, /#2/).click();
    await flushMicrotasks();
    first.resolve([{ key: 'TITLE', version: 'Version eins' }]);
    await flushMicrotasks();
    assert.ok(dlg.textContent.includes('Version zwei') && !dlg.textContent.includes('Version eins'));
    findButton(dlg, /wiederherstellen/i).click();
    await flushMicrotasks();
    assert.deepEqual(restored, ['2']);
    window.confirm = prevConfirm;
  }

  // 6f. Batch-Save-Ergebnisse: `success` gilt NICHT als Fehler!
  {
    body.replaceChildren();
    dialogs.openBatchResultsDialog([
      { path: 'C:\\Audio\\ok.mp3', status: 'success', reason: '' },
    ], dialogCtx);
    await flushMicrotasks();
    let dlg = body.querySelector('dialog');
    assert.equal(findButton(dlg, /wiederholen/i), undefined, 'Erfolgreiche Einträge (status=success) dürfen keinen Wiederholen-Button auslösen');
    dlg.close();

    body.replaceChildren();
    dialogs.openBatchResultsDialog([
      { path: 'C:\\Audio\\bad.mp3', status: 'failed', reason: 'Gesperrt' },
    ], dialogCtx);
    await flushMicrotasks();
    dlg = body.querySelector('dialog');
    const before = dialogCalls.length;
    const previousRevision = revision;
    findButton(dlg, /wiederholen/i).click();
    await flushMicrotasks();
    const retry = dialogCalls.slice(before);
    assert.deepEqual(retry.map(c => c.method).filter(Boolean), ['lock', 'flush', 'retry', 'unlock']);
    assert.equal(retry.find(c => c.method === 'retry').params.revision, previousRevision + 1);
  }

  // 6g. Konfliktdialog: Escape ruft `resolve({ dirty: "cancel" })` auf & anderer Dialog darf Konflikt nicht verdrängen!
  {
    body.replaceChildren();
    const beforeResolves = dialogCalls.filter((c) => c.method === 'resolve').length;
    dialogs.openConflictModal('conflict', { title: 'Ungespeichert', message: 'Speichern?' }, dialogCtx);
    await flushMicrotasks();
    const conflictDlg = body.querySelector('dialog');
    assert.ok(conflictDlg && conflictDlg.dataset.conflict === 'true');

    // Versuch, normalen Dialog zu öffnen, darf Konfliktdialog nicht ersetzen
    dialogs.openBatchResultsDialog([{ path: 'a.mp3', status: 'success', reason: '' }], dialogCtx);
    assert.equal(body.querySelector('dialog'), conflictDlg, 'Offener Konfliktdialog darf nicht verdrängt werden');

    // Escape (cancel-Event) muss resolve({ dirty: "cancel" }) aufrufen!
    conflictDlg.dispatchEvent({ type: 'cancel' });
    await flushMicrotasks();
    const resolves = dialogCalls.filter((c) => c.method === 'resolve');
    assert.equal(resolves.length, beforeResolves + 1);
    assert.equal(resolves.at(-1).params.dirty, 'cancel', 'Escape im Konfliktdialog muss dirty="cancel" auflösen');
  }

  // 6h. P8: Einstellungen (Windows-Integration HKCU) & signierter Update-Dialog
  {
    body.replaceChildren();
    const p8Calls = [];
    let updateFailsDirty = true;
    const p8Ctx = {
      ...dialogCtx,
      flushEdits: async () => {},
      listen: async () => () => {},
      getTheme: () => 'light',
      applyTheme: () => {},
      getLocale: () => 'de',
      applyLocale: () => {},
      invoke: async (cmd, args = {}) => {
        p8Calls.push({ cmd, args });
        if (cmd === 'windows_integration_status') {
          return {
            installed: true,
            installRoot: 'C:\\Users\\Test\\AppData\\Local\\Programs\\TagExplosion',
            binDir: 'C:\\Users\\Test\\AppData\\Local\\Programs\\TagExplosion\\bin',
            pathEnabled: false,
            contextMenuEnabled: false,
            currentVersion: '0.61.2',
          };
        }
        if (cmd === 'set_windows_path_enabled') return Boolean(args.enabled);
        if (cmd === 'set_windows_context_menu_enabled') return Boolean(args.enabled);
        if (cmd === 'check_update') return { available: true, version: '0.62.0', notes: 'Windows P8 Update' };
        if (cmd === 'install_update') {
          if (updateFailsDirty) {
            throw new Error('Bitte zuerst ungespeicherte Änderungen speichern oder verwerfen.');
          }
          return { installed: true, restartRequired: true, version: args.version };
        }
        return {};
      },
    };
    const saving = deferred();
    await dialogs.openSettingsDialog({
      ...p8Ctx,
      callEngine: (method, params) => method === 'preferences' && params.values
        ? saving.promise : p8Ctx.callEngine(method, params),
    });
    await flushMicrotasks(10);
    const settingsDlg = body.querySelector('dialog');
    assert.ok(settingsDlg.textContent.includes('Windows-Integration & Updates'));
    const backup = allNodes(settingsDlg).find(n => n.tagName === 'INPUT' && n.parentNode?.textContent.includes('Sitzungssicherung'));
    backup.checked = true;
    backup.dispatchEvent({ type: 'change' });
    assert.equal(backup.disabled, true);
    saving.reject(new Error('Speichern fehlgeschlagen'));
    await flushMicrotasks();
    assert.equal(backup.checked, false);
    assert.equal(backup.disabled, false);
    const pathCb = allNodes(settingsDlg).find(
      (n) => n.tagName === 'INPUT' && n.getAttribute('type') === 'checkbox' && n.parentNode?.textContent?.includes('Benutzer-PATH')
    );
    assert.ok(pathCb, 'PATH-Checkbox erwartet');
    pathCb.checked = true;
    pathCb.dispatchEvent({ type: 'change' });
    await flushMicrotasks(10);
    assert.ok(p8Calls.some((c) => c.cmd === 'set_windows_path_enabled' && c.args.enabled === true));

    // Update-Dialog öffnen -> schlägt bei dirty-Entwurf sauber mit Fehlerbanner fehl, danach Erfolg
    findButton(settingsDlg, /Nach Updates suchen/i).click();
    await flushMicrotasks(10);
    const updDlg = body.querySelector('dialog');
    assert.ok(updDlg.textContent.includes('0.62.0'));
    const updBtn = findButton(updDlg, /Jetzt aktualisieren/i);
    assert.ok(updBtn);
    updBtn.click();
    await flushMicrotasks(10);
    assert.ok(updDlg.textContent.includes('ungespeicherte Änderungen'), 'Dirty-Blockade muss im Update-Dialog sichtbar sein');
    assert.equal(updBtn.disabled, false, 'Nach Fehler muss Update-Button wieder aktiv sein');

    updateFailsDirty = false;
    updBtn.click();
    await flushMicrotasks(10);
    assert.ok(updDlg.textContent.includes('Update installiert') && updDlg.textContent.includes('0.62.0'));
    updDlg.close();
  }
}

// 7. End-to-End-Regression gegen das ECHTE `Windows/frontend/app.js`
//    Prüft P1 #1 (Audio-Zusatzfeld nach Leeren eines Primärfelds) & P1 #2 (Close mit ungespeicherten Änderungen)!
{
  // Echtes index.html-Gerüst in body aufbauen
  body.replaceChildren();
  const buildAppShell = () => {
    const mk = (tag, id, attrs = {}) => {
      const n = new MockNode(1, tag);
      if (id) n.setAttribute('id', id);
      for (const [k, v] of Object.entries(attrs)) n.setAttribute(k, v);
      return n;
    };
    const shell = mk('div', null, { class: 'app-shell' });
    const toolbar = mk('header', 'toolbar');
    toolbar.append(
      mk('button', 'btn-sidebar'),
      mk('span', 'toolbar-doc-icon'),
      mk('div', 'toolbar-title'),
      mk('div', 'toolbar-subtitle'),
      mk('div', 'toolbar-drag'),
      mk('button', 'btn-open'),
      mk('button', 'btn-inspector'),
      mk('button', 'btn-save'),
      mk('button', 'btn-save-all'),
      mk('button', 'btn-batch-results'),
      mk('button', 'btn-check'),
      mk('button', 'btn-menu'),
      mk('button', 'btn-win-min'),
      mk('button', 'btn-win-max'),
      mk('button', 'btn-win-close')
    );
    const sidebar = mk('aside', 'sidebar');
    sidebar.append(
      mk('input', 'sidebar-search'),
      mk('select', 'sidebar-kind'),
      mk('select', 'sidebar-sort'),
      mk('input', 'filter-dirty'),
      mk('span', 'label-filter-dirty'),
      mk('input', 'filter-errors'),
      mk('span', 'label-filter-errors'),
      mk('div', 'sidebar-summary'),
      mk('div', 'file-list', { role: 'listbox', 'aria-multiselectable': 'true' }),
      (() => {
        const p = mk('div', 'sidebar-progress');
        p.append(mk('progress', 'sidebar-progress-bar'), mk('span', 'sidebar-progress-text'), mk('button', 'btn-cancel-op'));
        return p;
      })()
    );
    shell.append(toolbar, mk('nav', 'alt-menubar'), sidebar, mk('main', 'detail-pane'));
    body.append(shell, mk('div', 'menu-popover'), mk('div', 'drop-overlay'), mk('div', 'toast'));
  };
  buildAppShell();

  const appRpcs = [];
  const tauriListeners = new Map();
  let appRevision = 1;
  let closeCalls = 0;
  let closeDeferred = null;
  let audioDirty = false;
  let failNextEdit = false;
  let failNextEntry = false;
  let editDeferred = null;
  let entryDeferred = null;
  let saveDeferred = null;
  let saveDeferredOnCall = 0;
  let totalSaveCalls = 0;
  let infoDeferred = null;
  let audioChapters = [{ title: 'Intro', start: 500, end: 15000 }];
  let nextOpenSelection = null;
  const audioPath = 'C:\\Audio\\Track.mp3';
  const audioPathB = 'C:\\Audio\\TrackB.mp3';

  const makeEngineState = (extra = {}) => ({
    revision: appRevision,
    entries: [{ path: audioPath, name: 'Track.mp3', title: 'Track', subtitle: 'Track.mp3', kind: 'audio', dirty: audioDirty, saving: false, error: null }],
    selection: [audioPath],
    total: 1,
    hiddenSelection: 0,
    busy: false,
    loading: false,
    completed: 0,
    count: 0,
    dirty: audioDirty,
    selectionDirty: audioDirty,
    batch: [],
    alert: null,
    ...extra,
  });

  globalThis.window.__TAURI__ = {
    event: {
      listen: async (name, cb) => { tauriListeners.set(name, cb); },
    },
    core: {
      invoke: async (cmd, args = {}) => {
        appRpcs.push({ cmd, args });
        if (cmd === 'ui_startup_options') return { locale: 'de', theme: 'light', maximized: false };
        if (cmd === 'startup_files') return [];
        if (cmd === 'set_window_theme') return null;
        if (cmd === 'close_window') {
          if (args?.recoveryOnly) return { closed: false, recovery: false };
          closeCalls += 1;
          if (closeDeferred) {
            const p = closeDeferred.promise;
            closeDeferred = null;
            return p;
          }
          if (closeCalls === 1) {
            return {
              closed: false,
              state: makeEngineState({
                dirty: true,
                conflict: { title: 'Ungespeicherte Änderungen', message: 'Vor dem Schließen speichern?' },
              }),
            };
          }
          return { closed: true };
        }
        if (cmd === 'media') {
          const { method, params } = args;
          if (method === 'state') return makeEngineState();
          if (method === 'tools') return { MediaInfo: true, ExifTool: true, Calibre: false, ImageMagick: true, Chromaprint: true };
          if (method === 'entry') {
            // Snapshot VOR dem Warten einfrieren, genau wie eine echte verspätete IPC-Antwort!
            const chapterSnapshot = structuredClone(audioChapters);
            const dirtySnapshot = audioDirty;
            if (entryDeferred) {
              const p = entryDeferred.promise;
              entryDeferred = null;
              await p;
            }
            if (failNextEntry) {
              failNextEntry = false;
              throw new Error('entry_temp_error');
            }
            if (params.path === audioPathB) {
              return {
                path: audioPathB, kind: 'audio', readOnly: true, dirty: false,
                properties: [], artworks: [], chapters: [], syncedLyrics: [],
                lyricsLanguage: '', videoNFO: { title: 'Filmtitel' },
              };
            }
            return {
              path: audioPath,
              kind: 'audio',
              readOnly: false,
              dirty: dirtySnapshot,
              properties: [
                { key: 'TITLE', value: 'Original' },
                { key: 'X1', value: 'V1' },
                { key: 'X2', value: 'V2' },
              ],
              artworks: [],
              supportsChapters: true,
              chapters: chapterSnapshot,
              syncedLyrics: [],
              layers: [{ kind: 'id3v1', version: 1, present: true, strippable: true, fields: ['TITLE'] }],
            };
          }
          if (method === 'info') {
            if (infoDeferred) {
              const p = infoDeferred.promise;
              infoDeferred = null;
              return p;
            }
            return { sections: [] };
          }
          if (method === 'edit') {
            if (editDeferred) {
              const p = editDeferred.promise;
              editDeferred = null;
              await p;
            }
            if (failNextEdit) {
              failNextEdit = false;
              throw new Error('edit_rejected');
            }
            if (params?.revision !== appRevision) {
              throw new Error(`revision_changed (got ${params?.revision}, expected ${appRevision})`);
            }
            if (Array.isArray(params?.values?.chapters)) {
              audioChapters = structuredClone(params.values.chapters);
            }
            appRevision += 1;
            audioDirty = true;
            return makeEngineState();
          }
          if (method === 'open') {
            const sel = nextOpenSelection ?? [audioPath];
            nextOpenSelection = null;
            return makeEngineState({ selection: sel });
          }
          if (method === 'select') {
            const sel = Array.isArray(params?.paths) ? params.paths : [audioPath];
            return makeEngineState({ selection: sel });
          }
          if (method === 'save') {
            totalSaveCalls += 1;
            if (saveDeferred && (saveDeferredOnCall === 0 || totalSaveCalls === saveDeferredOnCall)) {
              const p = saveDeferred.promise;
              saveDeferred = null;
              saveDeferredOnCall = 0;
              await p;
            }
            appRevision += 1;
            audioDirty = false;
            return makeEngineState();
          }
          if (method === 'revert') {
            appRevision += 1;
            audioDirty = false;
            audioChapters = [{ title: 'Intro', start: 500, end: 15000 }];
            return makeEngineState();
          }
          if (method === 'resolve') {
            appRevision += 1;
            audioDirty = false;
            return makeEngineState({ dirty: false, conflict: null });
          }
        }
        return {};
      },
    },
  };

  await import('../../Windows/frontend/app.js');
  await flushMicrotasks(20);

  // P1 #1: Primärfeld TITLE leeren (entfernt Index 0 aus properties), dann Zusatzfeld X1 ändern -> X1 (NICHT X2!) wird aktualisiert!
  const pane = globalThis.document.getElementById('detail-pane');
  const titleInput = allNodes(pane).find((n) => n.tagName === 'INPUT' && n.value === 'Original');
  const x1ValInput = allNodes(pane).find((n) => n.tagName === 'INPUT' && n.value === 'V1');
  assert.ok(titleInput && x1ValInput, 'TITLE und X1 Eingabefelder müssen im echten app.js gerendert sein');

  titleInput.value = '';
  titleInput.dispatchEvent({ type: 'input' });
  x1ValInput.value = 'V1-NEU';
  x1ValInput.dispatchEvent({ type: 'input' });
  await flushMicrotasks(20);

  const editCalls = appRpcs.filter((r) => r.cmd === 'media' && r.args.method === 'edit');
  assert.ok(editCalls.length >= 2);
  const lastProps = editCalls.at(-1).args.params.values.properties;
  assert.deepEqual(
    lastProps,
    [{ key: 'X1', value: 'V1-NEU' }, { key: 'X2', value: 'V2' }],
    'Nach Leeren von TITLE muss die Bearbeitung von X1 exakt X1 treffen und X2 unverändert lassen!'
  );

  // Tag-Schicht `present: true, strippable: true` wird nach Bearbeitung sofort gesperrt (P3)!
  const stripLayerBtn = findButton(pane, /^Entfernen$/);
  assert.ok(pane.textContent.includes('ID3v1') && stripLayerBtn, 'Tag-Schicht mit present+strippable muss Entfernen-Button zeigen');
  assert.equal(stripLayerBtn.disabled, true, 'Nach Bearbeitung (dirty=true) muss Tag-Schicht-Entfernen sofort gesperrt sein');

  // P1 #1 (Runde 2): Fehlgeschlagenes edit stoppt handleCloseRequest (kein stiller Datenverlust)!
  failNextEdit = true;
  x1ValInput.value = 'V1-FEHLER';
  x1ValInput.dispatchEvent({ type: 'input' });
  await flushMicrotasks(20);
  globalThis.document.getElementById('btn-win-close').click();
  await flushMicrotasks(20);
  assert.equal(closeCalls, 0, 'Fehlgeschlagener Edit darf kein reguläres Schließen auslösen');
  assert.equal(appRpcs.filter((r) => r.cmd === 'close_window').at(-1).args.recoveryOnly, true);

  // Nach erfolgreichem Folge-Edit ist editError behoben -> jetzt gezielt ungültige Kapitelzeit + Ctrl+W (ohne Blur) prüfen!
  x1ValInput.value = 'V1-OK';
  x1ValInput.dispatchEvent({ type: 'input' });
  await flushMicrotasks(20);

  const chapterTimeIn = allNodes(pane).find((n) => n.tagName === 'INPUT' && n.value === '0:00.500');
  assert.ok(chapterTimeIn, 'Kapitelbeginn-Eingabefeld erwartet');
  chapterTimeIn.value = '';
  chapterTimeIn.dispatchEvent({ type: 'input' });
  // Technik-Tab & Ctrl+I dürfen bei ungültiger Kapitelzeit den Editor NICHT verwerfen!
  findButton(pane, /^Technik$/)?.click();
  for (const fn of winEvents.get('keydown') || []) {
    fn({ key: 'i', ctrlKey: true, shiftKey: false, altKey: false, metaKey: false, preventDefault() {} });
  }
  assert.ok(globalThis.document.querySelector('[data-invalid-time="true"]'), 'Tab-/Inspektorwechsel darf ungültige Kapitelzeit nicht entfernen');
  for (const fn of winEvents.get('keydown') || []) {
    fn({ key: 'w', ctrlKey: true, shiftKey: false, altKey: false, metaKey: false, preventDefault() {} });
  }
  await flushMicrotasks(20);
  assert.equal(closeCalls, 0, 'Leere/ungültige Kapitelzeit im fokussierten Feld muss Ctrl+W auch nach Tab-/Inspektorversuch abfangen');

  chapterTimeIn.value = '0:02.500';
  chapterTimeIn.dispatchEvent({ type: 'input' });
  await flushMicrotasks(20);
  assert.equal(
    appRpcs.filter((r) => r.cmd === 'media' && r.args.method === 'edit').at(-1).args.params.values.chapters[0].start,
    2500,
    'Gültige Kapitelzeit muss bereits bei input (ohne Blur) in die editQueue übernommen werden'
  );

  // Löschen entfernt den Fehlerzustand der betroffenen Zeile sofort,
  // lässt aber eine weitere ungültige Zeile stehen.
  {
    const add = findButton(pane, /Kapitel hinzufügen/i);
    add.click();
    await flushMicrotasks(20);
    const rows = allNodes(pane).filter((n) => n.className === 'chapter-edit-row');
    const end1 = allNodes(rows[0]).find((n) => n.getAttribute?.('aria-label') === 'Kapitelende');
    const end2 = allNodes(rows[1]).find((n) => n.getAttribute?.('aria-label') === 'Kapitelende');
    end1.value = '';
    end1.dispatchEvent({ type: 'input' });
    end2.value = '';
    end2.dispatchEvent({ type: 'input' });
    allNodes(rows[1]).find((n) => n.getAttribute?.('aria-label') === 'Kapitel entfernen').click();
    assert.equal(rows[1].parentNode, null);
    assert.equal(end1.getAttribute('data-invalid-time'), 'true');
    await flushMicrotasks(20);
    assert.equal(appRpcs.filter((r) => r.cmd === 'media' && r.args.method === 'edit').at(-1).args.params.values.chapters.length, 1);
    end1.value = '0:35.000';
    end1.dispatchEvent({ type: 'input' });
    await flushMicrotasks(20);
    assert.equal(globalThis.document.querySelector('[data-invalid-time="true"]'), null);
  }

  // 1. Verspätete MediaInfo-Antwort nach Wechsel Technik -> Tags darf ungültige Kapitelzeit NICHT verwerfen!
  infoDeferred = deferred();
  const lateInfo = infoDeferred;
  findButton(pane, /^Technik$/)?.click();
  await flushMicrotasks(5);
  findButton(pane, /^Tags$/)?.click();
  await flushMicrotasks(5);
  const chTimeAfterTab = allNodes(pane).find((n) => n.tagName === 'INPUT' && n.value === '0:02.500');
  assert.ok(chTimeAfterTab);
  chTimeAfterTab.value = '1::2';
  chTimeAfterTab.dispatchEvent({ type: 'input' });
  lateInfo.resolve({ sections: [] });
  await flushMicrotasks(15);
  assert.ok(globalThis.document.querySelector('[data-invalid-time="true"]'), 'Verspätete MediaInfo-Antwort darf ungültige Kapitelzeit im Tags-Tab nicht entfernen');
  chTimeAfterTab.value = '0:02.500';
  chTimeAfterTab.dispatchEvent({ type: 'input' });
  await flushMicrotasks(15);

  // 2. Während "Kapitel hinzufügen" (rerender: true) + Ctrl+S läuft, wird 1::2 eingegeben -> loadActiveEntry darf es NICHT löschen und save darf NICHT laufen!
  editDeferred = deferred();
  const slowEdit = editDeferred;
  findButton(pane, /Kapitel hinzufügen/i).click();
  const savesBefore = appRpcs.filter((r) => r.cmd === 'media' && r.args.method === 'save').length;
  for (const fn of winEvents.get('keydown') || []) {
    fn({ key: 's', ctrlKey: true, shiftKey: false, altKey: false, metaKey: false, preventDefault() {} });
  }
  chTimeAfterTab.value = '1::2';
  chTimeAfterTab.dispatchEvent({ type: 'input' });
  slowEdit.resolve();
  await flushMicrotasks(25);
  assert.equal(
    appRpcs.filter((r) => r.cmd === 'media' && r.args.method === 'save').length,
    savesBefore,
    'Verzögertes Kapitel hinzufügen (rerender:true) darf ungültige Kapitelzeit vor save nicht entfernen'
  );
  // Wieder gültige Zeit herstellen -> vorgemerkter Neuaufbau holt das 2. Kapitel sofort nach!
  chTimeAfterTab.value = '0:02.500';
  chTimeAfterTab.dispatchEvent({ type: 'input' });
  await flushMicrotasks(25);
  assert.equal(
    allNodes(pane).filter((n) => n.getAttribute?.('aria-label') === 'Kapitelbeginn').length,
    2,
    'Nach Korrektur der Kapitelzeit muss der zurückgestellte Neuaufbau beide Kapitel anzeigen'
  );

  // Gleicher Test für Entfernen + zwei schnelle gültige Korrekturen bei verzögertem `edit` UND verzögertem `entry`!
  editDeferred = deferred();
  const slowDel = editDeferred;
  const delBtns = allNodes(pane).filter((n) => n.getAttribute?.('aria-label') === 'Kapitel entfernen');
  delBtns[1].click();
  const firstChIn = allNodes(pane).find((n) => n.getAttribute?.('aria-label') === 'Kapitelbeginn');
  firstChIn.value = '1::2';
  firstChIn.dispatchEvent({ type: 'input' });
  slowDel.resolve();
  await flushMicrotasks(20);
  // Variante A (verzögertes edit): 0:03.500 gefolgt von 0:04.500 -> Editor und Engine bleiben bei 4500 ms!
  editDeferred = deferred();
  const slowCorr = editDeferred;
  firstChIn.value = '0:03.500';
  firstChIn.dispatchEvent({ type: 'input' });
  firstChIn.value = '0:04.500';
  firstChIn.dispatchEvent({ type: 'input' });
  slowCorr.resolve();
  await flushMicrotasks(25);
  assert.equal(
    allNodes(pane).filter((n) => n.getAttribute?.('aria-label') === 'Kapitelbeginn').length,
    1,
    'Nach Korrektur der Kapitelzeit muss der zurückgestellte Neuaufbau das entfernte Kapitel ausblenden'
  );
  assert.equal(
    allNodes(pane).find((n) => n.getAttribute?.('aria-label') === 'Kapitelbeginn')?.value,
    '0:04.500',
    'Verzögertes edit darf neuere Korrektur 0:04.500 nicht durch 0:03.500 überschreiben'
  );

  // Variante B (verzögertes entry): während loadActiveEntry wartet, ändert Nutzer auf 0:05.500 -> stale entry wird verworfen!
  entryDeferred = deferred();
  const slowEntry = entryDeferred;
  findButton(pane, /Kapitel hinzufügen/i).click();
  await flushMicrotasks(10);
  const chInBeforeEntry = allNodes(pane).find((n) => n.getAttribute?.('aria-label') === 'Kapitelbeginn');
  chInBeforeEntry.value = '0:05.500';
  chInBeforeEntry.dispatchEvent({ type: 'input' });
  slowEntry.resolve();
  await flushMicrotasks(25);
  assert.equal(
    allNodes(pane).find((n) => n.getAttribute?.('aria-label') === 'Kapitelbeginn')?.value,
    '0:05.500',
    'Verspätete entry-Antwort darf neuere Eingabe 0:05.500 nicht überschreiben'
  );
  assert.equal(audioChapters[0].start, 5500);

  // Variante C: Zwei parallele Ctrl+S während laufendem Edit; Save #2 wird gezielt eingefroren -> Editor bleibt bis NACH Save #2 `inert`!
  editDeferred = deferred();
  const pendingEditForDoubleSave = editDeferred;
  saveDeferred = deferred();
  const holdSave2 = saveDeferred;
  saveDeferredOnCall = totalSaveCalls + 2;
  const chInDoubleSave = allNodes(pane).find((n) => n.getAttribute?.('aria-label') === 'Kapitelbeginn');
  chInDoubleSave.value = '0:06.500';
  chInDoubleSave.dispatchEvent({ type: 'input' });
  const savesBeforeDouble = appRpcs.filter((r) => r.cmd === 'media' && r.args.method === 'save').length;
  for (const fn of winEvents.get('keydown') || []) {
    fn({ key: 's', ctrlKey: true, shiftKey: false, altKey: false, metaKey: false, preventDefault() {} });
    fn({ key: 's', ctrlKey: true, shiftKey: false, altKey: false, metaKey: false, preventDefault() {} });
  }
  assert.equal(pane.inert, true, 'Bei eingereihten Saves muss #detail-pane sofort inert sein');
  pendingEditForDoubleSave.resolve();
  await flushMicrotasks(25);
  // Save #1 ist fertig, Save #2 hält noch an holdSave2 -> Editor MUSS weiter inert + aria-busy sein!
  assert.equal(totalSaveCalls, savesBeforeDouble + 2, 'Save #2 muss bereits gestartet sein und auf holdSave2 warten');
  assert.equal(pane.inert, true, 'Zwischen Save #1 und Save #2 muss #detail-pane durchgehend inert bleiben');
  assert.equal(pane.getAttribute('aria-busy'), 'true');
  holdSave2.resolve();
  await flushMicrotasks(35);
  assert.equal(pane.inert, false, 'Nach Abschluss beider seriellen Saves muss #detail-pane wieder freigegeben sein');
  assert.equal(pane.getAttribute('aria-busy'), null);
  const doubleSaveCalls = appRpcs.filter((r) => r.cmd === 'media' && r.args.method === 'save').slice(savesBeforeDouble);
  assert.equal(doubleSaveCalls.length, 2);
  assert.notEqual(doubleSaveCalls[0].args.params.revision, doubleSaveCalls[1].args.params.revision, 'Zweiter Save muss die neue Revision des ersten Save verwenden');
  assert.equal(audioChapters[0].start, 6500);

  // Variante D1 (echter ausstehender Reload mit altem 6500-ms-Snapshot + abgelehnter Edit 0:07.500):
  // editError muss verhindern, dass der alte 6500-ms-Snapshot die Eingabe 0:07.500 überschreibt!
  entryDeferred = deferred();
  const staleEntryD1 = entryDeferred;
  const openD1 = tauriListeners.get('open-files')?.({ payload: [audioPath] });
  await flushMicrotasks(10);
  failNextEdit = true;
  const chInFailReload = allNodes(pane).find((n) => n.getAttribute?.('aria-label') === 'Kapitelbeginn');
  chInFailReload.value = '0:07.500';
  chInFailReload.dispatchEvent({ type: 'input' });
  await flushMicrotasks(15);
  staleEntryD1.resolve();
  await openD1;
  await flushMicrotasks(20);
  assert.equal(
    allNodes(pane).find((n) => n.getAttribute?.('aria-label') === 'Kapitelbeginn')?.value,
    '0:07.500',
    'Bei gesetztem editError darf nachgeholter/ausstehender Reload 0:07.500 nicht durch alten 0:06.500-Snapshot überschreiben'
  );
  // Erfolgreicher Folge-Edit (cleart editError) -> Engine hat 7500 ms!
  chInFailReload.value = '0:07.500';
  chInFailReload.dispatchEvent({ type: 'input' });
  await flushMicrotasks(25);
  assert.equal(audioChapters[0].start, 7500);

  // Variante D2 (echter älterer 7500-ms-Snapshot friert ein; Folge-Edit 0:08.500 schließt VOR Freigabe ab;
  // nach Freigabe MUSS scheduleDeferredRerender einen ZUSÄTZLICHEN entry-Aufruf auslösen und 0:08.500 anzeigen!)
  entryDeferred = deferred();
  const independentEntry = entryDeferred;
  const openPending = tauriListeners.get('open-files')?.({ payload: [audioPath] });
  await flushMicrotasks(10);
  const chInBeforeResolve = allNodes(pane).find((n) => n.getAttribute?.('aria-label') === 'Kapitelbeginn');
  chInBeforeResolve.value = '0:08.500';
  chInBeforeResolve.dispatchEvent({ type: 'input' });
  await flushMicrotasks(20);
  assert.equal(audioChapters[0].start, 8500, 'Folge-Edit muss VOR Freigabe des unabhängigen entry bereits in der Engine angekommen sein');
  const entryCallsBeforeResolve = appRpcs.filter((r) => r.cmd === 'media' && r.args.method === 'entry').length;
  independentEntry.resolve();
  await openPending;
  await flushMicrotasks(30);
  const entryCallsAfterResolve = appRpcs.filter((r) => r.cmd === 'media' && r.args.method === 'entry').length;
  assert.ok(entryCallsAfterResolve > entryCallsBeforeResolve, 'scheduleDeferredRerender muss einen zusätzlichen entry-Aufruf auslösen');
  assert.equal(
    allNodes(pane).find((n) => n.getAttribute?.('aria-label') === 'Kapitelbeginn')?.value,
    '0:08.500',
    'Nach Freigabe des veralteten 7500-ms-Snapshot muss scheduleDeferredRerender 0:08.500 anzeigen'
  );

  // Variante E1: Echter Auswahlwechsel (leer -> audioPath, pathChanged=true!) mit eingefrorenem entry + anschließendem Revert:
  nextOpenSelection = [];
  await tauriListeners.get('open-files')?.({ payload: [audioPath] });
  await flushMicrotasks(15);
  entryDeferred = deferred();
  const preRevertStaleEntry = entryDeferred;
  nextOpenSelection = [audioPath];
  const openPreRevert = tauriListeners.get('open-files')?.({ payload: [audioPath] });
  await flushMicrotasks(10);
  assert.equal(entryDeferred, null, 'entryDeferred muss vor dem Revert tatsächlich konsumiert worden sein');
  await tauriListeners.get('menu-action')?.({ payload: 'revert' });
  await flushMicrotasks(25);
  assert.equal(
    allNodes(pane).find((n) => n.getAttribute?.('aria-label') === 'Kapitelbeginn')?.value,
    '0:00.500',
    'Revert muss auf 0:00.500 zurücksetzen'
  );
  // Jetzt trifft das VOR Revert per Auswahlwechsel gestartete entry mit dem alten 8500-ms-Snapshot ein -> muss verworfen werden!
  preRevertStaleEntry.resolve();
  await openPreRevert;
  await flushMicrotasks(25);
  assert.equal(
    allNodes(pane).find((n) => n.getAttribute?.('aria-label') === 'Kapitelbeginn')?.value,
    '0:00.500',
    'Veralteter Pre-Revert-entry-Reload nach Auswahlwechsel darf verworfene 0:08.500 nicht zurückbringen'
  );

  // Variante E2: Nach pathChanged (MediaInfo-Cache ist leer!) echte verzögerte MediaInfo-Anfrage im Technik-Tab + fehlgeschlagener Revert-Reload!
  infoDeferred = deferred();
  const lateInfoDuringErr = infoDeferred;
  findButton(pane, /^Technik$/)?.click();
  await flushMicrotasks(10);
  assert.equal(infoDeferred, null, 'infoDeferred muss tatsächlich von loadMediaInfo konsumiert worden sein');
  failNextEntry = true;
  await tauriListeners.get('menu-action')?.({ payload: 'revert' });
  await flushMicrotasks(25);
  lateInfoDuringErr.resolve({ sections: [] });
  await flushMicrotasks(15);
  const errBannerE2 = pane.querySelector('.notice-banner.is-danger');
  assert.ok(errBannerE2 && errBannerE2.textContent.includes('entry_temp_error'), 'E2 muss Fehlerbanner mit entry_temp_error erhalten');
  const retryLoadBtn = findButton(pane, /Erneut laden/i);
  assert.ok(retryLoadBtn, 'Fehlgeschlagener Reload nach Revert muss Erneut-laden-Button auch nach verspäteter MediaInfo-Antwort erhalten');
  retryLoadBtn.click();
  await flushMicrotasks(25);
  findButton(pane, /^Tags$/)?.click();
  await flushMicrotasks(15);
  assert.equal(
    allNodes(pane).find((n) => n.getAttribute?.('aria-label') === 'Kapitelbeginn')?.value,
    '0:00.500'
  );

  // Variante E3: Direkter Wechsel A -> B; bereits WÄHREND B noch lädt (entryDeferred), muss Editor A sofort verschwunden sein!
  entryDeferred = deferred();
  const holdSwitchB = entryDeferred;
  failNextEntry = true;
  nextOpenSelection = [audioPathB];
  const pendingSwitchB = tauriListeners.get('open-files')?.({ payload: [audioPathB] });
  await flushMicrotasks(10);
  assert.equal(entryDeferred, null, 'entryDeferred für B muss bereits gestartet sein');
  assert.equal(
    allNodes(pane).find((n) => n.getAttribute?.('aria-label') === 'Kapitelbeginn'),
    undefined,
    'Alter Editor A muss bereits vor Abschluss des Ladevorgangs von B entfernt worden sein'
  );
  holdSwitchB.resolve();
  await pendingSwitchB;
  await flushMicrotasks(25);
  const errBannerE3 = pane.querySelector('.notice-banner.is-danger');
  assert.ok(errBannerE3 && errBannerE3.textContent.includes('entry_temp_error'), 'E3 muss Fehlerbanner mit entry_temp_error anzeigen');
  assert.ok(findButton(pane, /Erneut laden/i), 'Bei fehlgeschlagenem Wechsel A -> B muss Erneut-laden-Button erscheinen');
  // Bei Videos ohne TagLib-Leser darf die NFO-Bearbeitung keine Audiofelder ändern.
  findButton(pane, /Erneut laden/i).click();
  await flushMicrotasks(25);
  const movieTitle = allNodes(pane).find((n) => n.value === 'Filmtitel');
  movieTitle.value = 'Neu';
  movieTitle.dispatchEvent({ type: 'input' });
  await flushMicrotasks(20);
  const movieEdit = appRpcs.filter((r) => r.cmd === 'media' && r.args.method === 'edit').at(-1);
  assert.equal(movieEdit.args.params.values.videoNFO.title, 'Neu');
  assert.equal(movieEdit.args.params.values.lyricsLanguage, '');

  // Zurück auf A für den abschließenden Close-Test
  nextOpenSelection = [audioPath];
  await tauriListeners.get('open-files')?.({ payload: [audioPath] });
  await flushMicrotasks(25);

  // Während close_window läuft sind Editor & Sidebar `inert`!
  closeDeferred = deferred();
  const pendingClose = closeDeferred;
  globalThis.document.getElementById('btn-win-close').click();
  await flushMicrotasks(10);
  assert.equal(pane.inert, true, 'Während close_window muss #detail-pane inert sein');
  assert.equal(pane.getAttribute('aria-busy'), 'true');
  assert.equal(globalThis.document.getElementById('sidebar').inert, true, 'Während close_window muss #sidebar inert sein');
  pendingClose.resolve({
    closed: false,
    state: makeEngineState({
      dirty: true,
      conflict: { title: 'Ungespeicherte Änderungen', message: 'Vor dem Schließen speichern?' },
    }),
  });
  await flushMicrotasks(20);
  assert.equal(pane.inert, false, 'Nach Abschluss von handleCloseRequest muss #detail-pane wieder freigegeben sein');
  assert.equal(pane.getAttribute('aria-busy'), null);
  assert.equal(globalThis.document.getElementById('sidebar').inert, false);
  const conflictDlg = body.querySelector('dialog');
  assert.ok(conflictDlg && conflictDlg.open && conflictDlg.dataset.conflict === 'true', 'close_window mit Konflikt muss Konfliktdialog öffnen');

  // P2 #6: Native menu-action wird bei offenem Dialog ignoriert!
  const beforeMenuRpcs = appRpcs.length;
  await tauriListeners.get('menu-action')?.({ payload: 'save' });
  assert.equal(appRpcs.length, beforeMenuRpcs, 'Native menu-action darf bei offenem Konfliktdialog nicht durchgreifen');

  findButton(conflictDlg, /Verwerfen/i).click();
  await flushMicrotasks(20);
  assert.ok(appRpcs.some((r) => r.cmd === 'media' && r.args.method === 'resolve' && r.args.params.dirty === 'discard'));
  assert.equal(closeCalls, 2, 'Nach Konfliktauflösung (discard) muss close_window erneut aufgerufen werden');
}

// 8. Statische Vertragsprüfungen
{
  const appSource = fs.readFileSync(path.join(frontendDir, 'app.js'), 'utf8');
  const cssSource = fs.readFileSync(path.join(frontendDir, 'styles.css'), 'utf8');
  assert.ok(cssSource.includes('[hidden]') && cssSource.includes('display: none !important'));
  assert.ok(appSource.includes('tools?.Calibre') || appSource.includes('tools.Calibre'));
  assert.ok(!appSource.includes('.split("/")'));
  assert.ok(!cssSource.includes('SF Pro') && !cssSource.includes('SF Compact'));
}

console.log('WINDOWS_FRONTEND_REVIEW_OK (all real Swift-JSON contracts, P1/P2 fixes, and live app.js E2E regressions passed)');
