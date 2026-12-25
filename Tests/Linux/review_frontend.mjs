// Führt die produktiven Editor-Callbacks mit einem kleinen DOM-Double aus.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
const source = fs.readFileSync(new URL('../../Linux/frontend/app.js', import.meta.url), 'utf8');
class Element {
  constructor(tag) { this.tag = tag; this.children = []; this.events = {}; }
  append(...items) { this.children.push(...items); }
  replaceChildren(...items) { this.children = items; }
  addEventListener(name, fn) { this.events[name] = fn; }
  removeEventListener(name) { delete this.events[name]; }
  showModal() { this.open = true; }
  close() { this.open = false; }
  setAttribute(name, value) { this[name] = value; }
  removeAttribute(name) { delete this[name]; }
  querySelector() { return new Element('strong'); }
  focus() { this.focused = true; }
}
const elements = new Map();
const context = vm.createContext({
  Node: Element, structuredClone, console,
  document: { createElement: tag => new Element(tag), createTextNode: text => text },
});
function functionText(name) {
  const start = source.indexOf(`function ${name}(`);
  const end = source.indexOf('\n}', start) + 2;
  return source.slice(start, end);
}
for (const name of ['node', 'button', 'editValue']) vm.runInContext(functionText(name), context);
Object.assign(context, {
  t: text => text, label: text => text, showError: error => { throw error; },
  fieldGrid: () => new Element('grid'),
  $: id => { if (!elements.has(id)) elements.set(id, new Element(id)); return elements.get(id); },
});
function descendants(element) {
  return [element, ...(element.children || []).flatMap(child => typeof child === 'object' ? descendants(child) : [])];
}
let failures = 0;
for (const [key, expected] of [['chapters', [{ title: '', start: 0, end: 0 }]], ['syncedLyrics', [{ time: 0, text: '' }]]]) {
  try {
    let changed;
    const editor = context.editValue([], value => { changed = value; }, key);
    descendants(editor).find(e => e.tag === 'button' && e.children.includes('Hinzufügen')).events.click({});
    assert.deepEqual(JSON.parse(JSON.stringify(changed)), expected);
  } catch (error) { failures++; console.error(key, error.message); }
}
vm.runInContext('async ' + functionText('renderBatch'), context);
for (const [kind, fields, key, raw, expected] of [
  ['sidecar', {rating: '', title: '', genres: []}, 'rating', '7.50', '7.50'],
  ['sidecar', {rating: '8'}, 'rating', '', ''],
  ['sidecar', {genres: []}, 'genres', 'A; B', ['A', 'B']],
  ['ebook', {title: ''}, 'title', 'Test', 'Test'],
]) {
  try {
    const changes = {};
    Object.assign(context, {
      state: {selection: ['a', 'b'], entries: [{path:'a', kind}, {path:'b', kind}]},
      batchChanges: changes,
      request: async () => ({first: {kind, fields}, common: fields, mixed: [], supportedFields: Object.keys(fields), readOnly: false}),
      section: (_title, ...items) => items, rules() {}, filename() {}, check() {}, toolsMenu() {}, enqueue() {},
    });
    await context.renderBatch();
    const input = descendants(elements.get('editor')).find(e => e.tag === 'input' && e['aria-label'] === key);
    input.events.input({target: {value: raw}});
    assert.deepEqual(JSON.parse(JSON.stringify(changes[key])), expected);
  } catch (error) { failures++; console.error(kind, key, error.message); }
}
vm.runInContext('async ' + functionText('discardEdits'), context);
function deferred() {
  let resolve, reject;
  const promise = new Promise((onResolve, onReject) => { resolve = onResolve; reject = onReject; });
  return { promise, resolve, reject };
}
for (const reject of [false, true]) {
  const next = {selection: ['a']};
  const reply = deferred();
  const received = deferred();
  let rendered = false;
  Object.assign(context, {
    debounce: null, clearTimeout() {}, pending: true, batchChanges: {title: 'Entwurf'},
    state: {selection: ['a']}, modal: async () => true, enqueue: callback => callback(),
    request: method => { assert.equal(method, 'revert'); received.resolve(); return reply.promise; },
    updateState: value => assert.equal(value, next),
    renderSelection: () => { rendered = true; },
  });
  const started = context.discardEdits();
  await received.promise;
  const editor = context.$('editor');
  assert.equal(editor.inert, true);
  assert.equal(editor['aria-busy'], 'true');
  if (reject) {
    reply.reject(new Error('Worker offline'));
    await assert.rejects(started, /Worker offline/);
  } else {
    reply.resolve(next);
    await started;
  }
  assert.equal(editor.inert, false);
  assert.equal(editor['aria-busy'], undefined);
  assert.equal(context.pending, reject);
  assert.equal(context.batchChanges.title, reject ? 'Entwurf' : undefined);
  assert.equal(rendered, !reject);
}
{
  const editor = fs.readFileSync(new URL('../../Linux/frontend/rules.js', import.meta.url), 'utf8');
  vm.runInContext(editor.replace('export async function', 'async function'), context);
  const ready = deferred();
  const modalResult = deferred();
  let controls;
  let applied = false;
  const edit = context.editRules({
    node: context.node, button: context.button, t: value => value,
    modal: (_title, content, actions) => {
      controls = { content, apply: actions[1].control };
      ready.resolve();
      return modalResult.promise;
    },
    enqueue: action => action(), flush: async () => {}, editorContext: () => 'one',
    dismiss: () => modalResult.resolve(), act: async () => { applied = true; },
    request: async (method, params) => {
      if (method === 'rulesSchema') return { templates: [
        { id: 'a', title: 'a', document: { version: 1, rules: [], _comment: 'first' } },
        { id: 'b', title: 'b', document: { version: 1, rules: [], _comment: 'second' } },
      ] };
      assert.equal(method, 'rulesPreview');
      assert.equal(params.confirmable, true);
      return { token: 'preview-first', plans: [{ path: 'a.mp3', changes: [{ field: 'TITLE', old: 'old', new: 'first' }] }] };
    },
  });
  await ready.promise;
  const inspect = descendants(controls.content).find(e => e.tag === 'button' && e.children.includes('Vorschau'));
  const template = descendants(controls.content).find(e => e.tag === 'select' && e['aria-label'] === 'Vorlage');
  assert.equal(controls.apply.disabled, true);
  inspect.events.click({});
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(controls.apply.disabled, false);
  template.events.change({target: {value: 'b'}});
  assert.equal(controls.apply.disabled, true);
  assert.equal(descendants(controls.content).some(e => e.tag === 'table'), false);
  controls.apply.events.click({});
  modalResult.resolve();
  await edit;
  assert.equal(applied, false);
}
assert.equal(failures, 0);

for (const name of ['act', 'refresh', 'applyCloseResult', 'close']) {
  vm.runInContext('async ' + functionText(name), context);
}
vm.runInContext(functionText('updateState'), context);
{
  const initial = { entries: [], selection: [], total: 0, revision: 1 };
  const parsed = { ...initial, revision: 2, dirty: true };
  const validate = { issues: [] };
  let refreshes = 0;
  Object.assign(context, {
    state: initial, operations: 0, batchChanges: {}, pending: false, emptyStatus: '',
    flush: async () => {}, decisions: async () => {}, status() {}, renderFileList() {},
    renderSelection: async () => {},
    request: async method => {
      if (method === 'state') { refreshes++; return initial; }
      if (method === 'parseFilename') return { applied: 1, state: parsed };
      assert.equal(method, 'validate');
      return validate;
    },
  });
  context.document.body = { classList: { add() {} } };
  assert.equal(await context.act('validate', {}, false), validate);
  assert.equal(refreshes, 1);
  assert.equal(context.$('cancel').hidden, true);
  await context.act('parseFilename');
  assert.equal(context.state, parsed);
  assert.equal(refreshes, 1);
  assert.equal(context.$('cancel').hidden, true);
}
for (const confirmed of [false, true]) {
  const clean = { entries: [], selection: [], total: 0, revision: 2 };
  let calls = 0;
  Object.assign(context, {
    closingDecision: false, technicalLoading: false, operations: 0,
    scheduleAutomaticUpdate() {},
    decisions: async () => { context.state = clean; },
    modal: async title => { assert.equal(title, 'Änderungen verwerfen?'); return confirmed; },
    invoke: async (method, params) => {
      assert.equal(method, 'close_window');
      calls++;
      if (calls === 1) return { closed: false, state: { ...clean, dirty: true } };
      if (calls === 2) return { closed: false, recovery: true };
      assert.equal(params.discard, true);
      return { closed: true };
    },
  });
  await context.close();
  assert.equal(calls, confirmed ? 3 : 2);
  assert.equal(context.state, clean);
  assert.equal(context.closingDecision, false);
}
{
  const callbacks = [];
  const scheduled = () => { for (const callback of callbacks.splice(0)) callback(); };
  const preference = new Map();
  const check = deferred();
  Object.assign(context, {
    currentModal: null, pendingAutomaticUpdate: null, manualUpdateInProgress: false,
    closingDecision: false, savingSettings: false, decisionsInProgress: false, state: {},
    localStorage: { getItem: key => preference.get(key) },
    setTimeout: callback => callbacks.push(callback),
    invoke: method => { assert.equal(method, 'check_update'); return check.promise; },
  });
  for (const name of ['errorMessage', 'dismissDialog', 'modal', 'scheduleAutomaticUpdate', 'dialogPending', 'showPendingAutomaticUpdate'])
    vm.runInContext(functionText(name), context);
  for (const name of ['updates', 'offerUpdate', 'decisions'])
    vm.runInContext('async ' + functionText(name), context);
  const dialog = context.$('dialog');
  const title = () => context.$('dialog-title').textContent;
  const automatic = context.updates(true);
  const settings = context.modal('Einstellungen', 'Entwurf');
  check.resolve({ available: true, version: '0.55.0' });
  await automatic;
  assert.equal(title(), 'Einstellungen');
  context.$('dialog-actions').children[0].events.click({});
  assert.equal(await settings, 0);
  const next = context.modal('Folgedialog', 'Entscheidung');
  scheduled();
  assert.equal(title(), 'Folgedialog');
  context.dismissDialog();
  await next;
  scheduled();
  assert.equal(dialog.open, true);
  assert.equal(title(), 'Update verfügbar');
  context.dismissDialog();
  scheduled();
  assert.equal(dialog.open, false);

  const cleared = deferred();
  context.state = { alert: 'Hinweistext' };
  context.request = method => { assert.equal(method, 'clearAlert'); return cleared.promise; };
  context.updateState = value => { context.state = value; };
  const decision = context.decisions();
  await context.updates(true);
  assert.equal(dialog.open, false);
  cleared.resolve({});
  await new Promise(setImmediate);
  assert.equal(title(), 'Hinweis');
  context.dismissDialog();
  await decision;
  scheduled();
  assert.equal(title(), 'Update verfügbar');
  context.dismissDialog();

  const installed = deferred();
  const installing = deferred();
  Object.assign(context, {
    enqueue: callback => callback(), flush: async () => {}, status() {},
    invoke: method => {
      if (method === 'check_update') return check.promise;
      assert.equal(method, 'install_update');
      installing.resolve();
      return installed.promise;
    },
  });
  const manual = context.updates();
  await new Promise(setImmediate);
  context.$('dialog-actions').children[1].events.click({});
  await installing.promise;
  const duringDownload = context.modal('Einstellungen', 'Entwurf');
  installed.resolve();
  await manual;
  assert.equal(title(), 'Einstellungen');
  assert.equal(dialog.open, true);
  context.dismissDialog();
  await duringDownload;

  const disabling = context.modal('Einstellungen', 'Automatische Updates abschalten');
  await context.updates(true);
  context.savingSettings = true;
  context.dismissDialog();
  await disabling;
  scheduled();
  assert.equal(dialog.open, false);
  assert.equal(context.pendingAutomaticUpdate.version, '0.55.0');
  preference.set('automaticUpdates', 'false');
  context.savingSettings = false;
  context.scheduleAutomaticUpdate();
  scheduled();
  assert.equal(dialog.open, false);
  assert.equal(context.pendingAutomaticUpdate, null);
}
{
  const editor = context.$('editor');
  const panel = new Element('panel');
  let openedPath;
  let closed = false;
  const draft = { path: 'file', title: 'Entwurf' };
  const editorContent = new Element('section');
  editor.replaceChildren(editorContent);
  editor.scrollTop = 42;
  Object.assign(context, {
    inspectedPath: null, inspectorPanel: panel, draft, pending: true,
    inspector: { open: async path => { openedPath = path; }, close: () => { closed = true; } },
  });
  for (const name of ['showInspector', 'hideInspector', 'updateInspectorTabs'])
    vm.runInContext(functionText(name), context);
  await context.showInspector('file');
  assert.equal(openedPath, 'file');
  assert.equal(panel.hidden, false);
  assert.equal(editor.hidden, true);
  editor.scrollTop = 0;
  context.hideInspector();
  assert.equal(closed, true);
  assert.equal(panel.hidden, true);
  assert.equal(editor.hidden, false);
  assert.equal(editor.scrollTop, 42);
  assert.equal(editor.children[0], editorContent);
  assert.equal(context.draft, draft);
  assert.equal(context.pending, true);
}
{
  const inspectorSource = fs.readFileSync(new URL('../../Linux/frontend/inspector.js', import.meta.url), 'utf8');
  vm.runInContext(inspectorSource.replace('export function', 'function'), context);

  const firstPage = { tableID: 'rows', offset: 0, limit: 1, totalRows: 2, rows: [['<script>']], hasMore: true };
  const doc = {
    formatDisplayName: 'Archiv', formatID: 'archive', isTruncated: false, warnings: [],
    sections: [{ title: 'Gruppe', isCollapsible: true, fields: [{ label: 'Feld', value: '<b>Text</b>' }] }],
    tables: [{ id: 'rows', title: 'Tabelle', columns: ['Wert'], firstPage }],
    textPreviews: [{ title: 'Text', text: '<img src=x>', isCollapsible: true }],
    embeddedItems: [
      { memberID: 'nested', displayName: 'nested.zip', canDrillDown: true },
      { memberID: 'other', displayName: 'other.bin', canDrillDown: false, byteSize: 0 },
    ],
  };
  const root = { handle: 'root', displayName: 'root.zip', document: doc };
  const child = { handle: 'child', displayName: 'nested.zip', hasPreview: true,
    document: { ...doc, sections: [], tables: [], textPreviews: [], embeddedItems: [] } };
  const panel = new Element('panel');
  const pages = [];
  const closed = [];
  let valid = true;
  let image = { mimeType: 'image/svg+xml', data: 'PHN2Zy8+' };
  let delayed;
  const inspector = context.createInspector({
    panel, node: context.node, button: context.button, t: text => text,
    request: async (method, params) => {
      switch (method) {
        case 'inspectorOpen': return params.path === 'slow' ? delayed.promise : root;
        case 'inspectorCurrent': return valid;
        case 'inspectorClose': closed.push(params.handle); return;
        case 'inspectorChild':
          assert.equal(params.memberID, 'nested');
          return child;
        case 'inspectorPage':
          pages.push([params.offset, params.filter]);
          return { ...firstPage, offset: params.offset, rows: [['Treffer']], hasMore: false };
        case 'inspectorPreview': return image;
        default: throw new Error(method);
      }
    },
  });
  const control = caption => descendants(panel).find(e => e.tag === 'button' && e.children.includes(caption));
  const tick = () => new Promise(resolve => setImmediate(resolve));
  await inspector.open('root');
  const parent = panel.children[0];
  const parentNodes = descendants(parent);
  assert.ok(parentNodes.find(e => e.tag === 'td' && e.children.includes('<script>')));
  assert.ok(parentNodes.find(e => e.tag === 'pre' && e.children.includes('<img src=x>')));
  assert.equal(parentNodes.filter(e => e.tag === 'details').length, 2);
  assert.equal(parentNodes.filter(e => e.tag === 'button' && e.children.includes('Öffnen')).length, 1);
  control('Nächste Seite').events.click({});
  await tick();
  assert.deepEqual(pages, [[1, '']]);
  assert.ok(descendants(parent).find(e => e.tag === 'td' && e.children.includes('Treffer')));
  const search = parentNodes.find(e => e.tag === 'input');
  search.value = 'Treffer';
  parentNodes.find(e => e.tag === 'form').events.submit({ preventDefault() {} });
  await tick();
  assert.deepEqual(pages, [[1, ''], [0, 'Treffer']]);
  panel.scrollTop = 320;
  const memberControl = control('Öffnen');
  memberControl.events.click({});
  await tick();
  assert.notEqual(panel.children[0], parent);
  assert.equal(panel.scrollTop, 0);
  control('Bildvorschau laden').events.click({});
  await tick();
  assert.ok(!descendants(panel).some(e => e.tag === 'img'));
  image = { mimeType: 'image/png', data: 'AAAA' };
  control('Bildvorschau laden').events.click({});
  await tick();
  assert.equal(descendants(panel).find(e => e.tag === 'img').src, 'data:image/png;base64,AAAA');
  control('root.zip').events.click({});
  await tick();
  assert.equal(panel.children[0], parent);
  assert.equal(panel.scrollTop, 320);
  assert.equal(memberControl.focused, true);
  assert.equal(search.value, 'Treffer');
  assert.deepEqual(closed, ['child']);
  valid = false;
  await inspector.verify();
  assert.ok(control('Erneut öffnen'));
  control('Erneut öffnen').events.click({});
  await tick();
  assert.ok(control('Nächste Seite'));
  delayed = deferred();
  const slow = inspector.open('slow');
  inspector.close();
  delayed.resolve({ ...root, handle: 'late' });
  await slow;
  assert.equal(panel.children.length, 0);
  assert.deepEqual(closed, ['child', 'root', 'root', 'late']);
}
{
  class PreviewElement extends Element {
    constructor(tag) {
      super(tag);
      const properties = new Map();
      this.style = { properties, setProperty: (name, value) => properties.set(name, value) };
    }
    set innerHTML(_) { throw new Error('Markup-Senke'); }
    set outerHTML(_) { throw new Error('Markup-Senke'); }
    set src(_) { throw new Error('Quell-Senke'); }
    set href(_) { throw new Error('Link-Senke'); }
  }

  const createElement = context.document.createElement;
  context.document.createElement = tag => new PreviewElement(tag);
  const panel = new Element('panel');
  const doc = { formatID: 'fourDWritePro', formatDisplayName: '4D Write Pro', warnings: [],
    sections: [], tables: [], textPreviews: [], embeddedItems: [] };
  const frame = { handle: 'doc-1', document: doc, displayName: 'probe.4wp', hasPagePreview: true };
  const requests = [];
  let reply = deferred();
  let current = true;
  const inspector = context.createInspector({
    panel, node: context.node, button: context.button, t: text => text,
    request: async (method, params) => {
      switch (method) {
        case 'inspectorOpen': return { ...frame, hasPagePreview: params.path !== 'unsupported' };
        case 'inspectorClose': return;
        case 'inspectorCurrent': return current;
        case 'inspectorPagePreview': requests.push({ ...params }); return reply.promise;
        default: throw new Error(method);
      }
    },
  });
  const locate = predicate => descendants(panel).find(predicate);
  const byID = id => locate(element => element.id === id);
  const tick = () => new Promise(resolve => setImmediate(resolve));
  await inspector.open('unsupported');
  assert.equal(locate(element => element.role === 'tab'), undefined);
  await inspector.open('doc');
  const detailsTab = byID('inspector-details-tab');
  const pagesTab = byID('inspector-pages-tab');
  const details = byID(detailsTab['aria-controls']);
  const pages = byID(pagesTab['aria-controls']);
  assert.equal(detailsTab['aria-selected'], 'true');
  assert.equal(pagesTab['aria-selected'], 'false');
  assert.equal(pages.hidden, true);
  locate(element => element.role === 'tablist').events.keydown({
    target: detailsTab, key: 'End', preventDefault() {},
  });
  assert.equal(pagesTab.focused, true);
  assert.deepEqual(requests, []);
  panel.scrollTop = 90;
  pagesTab.events.click({});
  await tick();
  assert.equal(details.hidden, true);
  assert.equal(pages.hidden, false);
  assert.equal(pagesTab['aria-selected'], 'true');
  assert.equal(panel.scrollTop, 0);
  assert.equal(locate(element => element.className === 'inspector-page-result')['aria-busy'], 'true');
  assert.deepEqual(requests, [{ handle: 'doc-1' }]);

  const malicious = '<img src="https://example.invalid/x" onerror="x()"><script>x()</script>';
  reply.resolve({ isTruncated: true, pages: [{
    width: 'url(javascript:bad)', height: 842, margins: { top: Infinity, left: 36 },
    header: malicious, footer: malicious, blocks: [
      { kind: 'heading', text: malicious, href: 'javascript:bad' },
      { kind: 'paragraph', text: malicious },
      { kind: 'table', rows: [[malicious]] },
      { kind: 'iframe', text: 'Do not render this kind' },
    ],
  }] });
  await tick();
  const paper = locate(element => element.tag === 'article');
  assert.ok(paper);
  assert.equal(locate(element => element.className === 'inspector-page-result')['aria-busy'], 'false');
  assert.ok(locate(element => element.children.includes('Die Vorschau ist gekürzt.')));
  assert.ok(locate(element => element.children.includes('Vereinfachte Vorschau ohne Druck- oder Layoutgarantie.')));
  const paperNodes = descendants(paper);
  assert.equal(paperNodes.filter(element => element.children.includes(malicious)).length, 5);
  assert.ok(paperNodes.every(element => ['article', 'div', 'p', 'h2', 'table', 'tbody', 'tr', 'td'].includes(element.tag)));
  for (const element of paperNodes) {
    for (const key of ['src', 'href', 'innerHTML', 'outerHTML', 'srcdoc']) assert.equal(Object.hasOwn(element, key), false);
    assert.deepEqual(Object.keys(element.events), []);
  }
  assert.equal(paper.style.properties.size, 5);
  for (const value of paper.style.properties.values()) assert.match(value, /^\d+(?:\.\d+)?%?$/);

  panel.scrollTop = 220;
  detailsTab.events.click({});
  assert.equal(pages.hidden, true);
  assert.equal(panel.scrollTop, 90);
  pagesTab.events.click({});
  await tick();
  assert.equal(panel.scrollTop, 220);
  assert.equal(locate(element => element.tag === 'article'), paper);
  assert.deepEqual(requests, [{ handle: 'doc-1' }]);

  reply = deferred();
  await inspector.open('doc');
  byID('inspector-pages-tab').events.click({});
  await tick();
  reply.resolve(null);
  await tick();
  assert.ok(locate(element => element.children.includes('Die Seitenvorschau ist nicht verfügbar.')));
  assert.equal(requests.length, 2);

  reply = deferred();
  await inspector.open('doc');
  byID('inspector-pages-tab').events.click({});
  await tick();
  current = false;
  reply.resolve({ pages: [{ width: 595, height: 842, blocks: [] }] });
  await tick();
  assert.ok(locate(element => element.children.includes('Erneut öffnen')));
  assert.equal(locate(element => element.tag === 'article'), undefined);
  assert.equal(requests.length, 3);
  context.document.createElement = createElement;
}
{
  vm.runInContext('async ' + functionText('selectEntry'), context);
  const entries = [{ path: 'a' }, { path: 'c' }, { path: 'd' }];
  const selected = [];
  const setState = next => { context.state = next; };
  Object.assign(context, {
    technicalLoading: false, lastSelected: 'hidden', state: { entries, selection: ['hidden'] },
    flush: async () => {}, updateState: setState, renderSelection: async () => {},
    request: async (method, { paths }) => {
      assert.equal(method, 'select');
      selected.push([...paths]);
      return { entries, selection: paths };
    },
  });
  await context.selectEntry('c', { shiftKey: true });
  await context.selectEntry('d', { shiftKey: true });
  assert.deepEqual(selected, [['c'], ['c', 'd']]);

  Object.assign(context, { pending: false, batchChanges: {}, operations: 0,
    renderFileList() {}, status() {} });
  vm.runInContext(functionText('updateState'), context);
  context.updateState({ entries, selection: ['hidden'], selectionDirty: true, total: 4 });
  assert.equal(context.$('save').disabled, false);
  context.updateState({ entries, selection: ['hidden'], selectionNeedsSaveReadBack: true, total: 4 });
  assert.equal(context.$('save').disabled, false);
  assert.equal(context.$('save').textContent, 'Neu einlesen');
}
{
  // Review-Regressionen: savingSettings in dialogPending, manuelles Update bei offenem Dialog,
  // Inline-Fehler im Einstellungsmodal (error-message + Leeren) und cancel(info) bei Pfadwechsel.
  const callbacks = [];
  const scheduled = () => { for (const callback of callbacks.splice(0)) callback(); };
  const statuses = [];
  const preference = new Map([['automaticUpdates', 'false']]);
  let checkReply = deferred();
  const installReply = deferred();
  const installing = deferred();
  Object.assign(context, {
    currentModal: null, pendingAutomaticUpdate: null, manualUpdateInProgress: false,
    closingDecision: false, savingSettings: false, decisionsInProgress: false, state: {},
    localStorage: { getItem: key => preference.get(key), setItem: (k, v) => preference.set(k, v) },
    setTimeout: callback => callbacks.push(callback),
    status: text => statuses.push(text),
    enqueue: callback => callback(),
    flush: async () => {},
    invoke: method => {
      if (method === 'check_update') return checkReply.promise;
      if (method === 'install_update') { installing.resolve(); return installReply.promise; }
      throw new Error(`unexpected invoke ${method}`);
    },
  });
  for (const name of ['errorMessage', 'dismissDialog', 'modal', 'scheduleAutomaticUpdate', 'dialogPending', 'showPendingAutomaticUpdate'])
    vm.runInContext(functionText(name), context);
  for (const name of ['updates', 'offerUpdate'])
    vm.runInContext('async ' + functionText(name), context);

  // 1) install_update endet während savingSettings === true -> Status statt Modal.
  const offer = context.offerUpdate({ available: true, version: '0.55.1', notes: 'Neu' });
  await new Promise(setImmediate);
  context.$('dialog-actions').children[1].events.click({});
  await installing.promise;
  context.savingSettings = true;
  assert.equal(Boolean(context.dialogPending()), true);
  installReply.resolve();
  await offer;
  assert.equal(context.$('dialog').open, false);
  assert.ok(statuses.at(-1).includes('nächsten regulären Start'));
  context.savingSettings = false;

  // 2) Manuelle Prüfung während ein anderer Dialog aufgeht: Dialog bleibt stehen, Update folgt danach (trotz automaticUpdates=false).
  checkReply = deferred();
  const manualCheck = context.updates(false);
  const conflict = context.modal('Konflikt', 'Entscheidung');
  checkReply.resolve({ available: true, version: '0.55.2', notes: 'Fix' });
  await manualCheck;
  assert.equal(context.$('dialog-title').textContent, 'Konflikt');
  context.dismissDialog();
  await conflict;
  scheduled();
  assert.equal(context.$('dialog').open, true);
  assert.equal(context.$('dialog-title').textContent, 'Update verfügbar');
  context.dismissDialog();
  scheduled();

  // 2b) Scheiternde manuelle Prüfung bei offenem Dialog wirft nicht in showError/modal.
  checkReply = deferred();
  const failedManual = context.updates(false);
  const openDecision = context.modal('Entscheidung', 'Wichtig');
  checkReply.reject(new Error('Update-Server nicht erreichbar'));
  await failedManual;
  assert.equal(context.$('dialog-title').textContent, 'Entscheidung');
  assert.equal(statuses.at(-1), 'Update-Server nicht erreichbar');
  context.dismissDialog();
  await openDecision;

  // 3) settings(): Inline-Fehler bei Auswählen/Schlüsselbund/Update-Check + cancel(info) bei Pfadwechsel.
  const calls = [];
  let chooseShouldFail = true;
  let credentialShouldFail = true;
  Object.assign(context, {
    activeTab: 'info', inspectedPath: null, technicalLoading: true,
    preferences: { mediaInfoExecutablePath: '', trashBackupBeforeSave: true, autoBackupBeforeBatchSave: true,
      writeImageSidecar: false, writeID3v23: false, onlineServicesAllowed: false, privacyAcknowledged: false },
    applyTheme() {},
    readonly: () => context.node('div'),
    renderSelection: async () => { calls.push(['renderSelection']); },
    choose: async kind => {
      assert.equal(kind, 'tool');
      if (chooseShouldFail) throw new Error('Dateidialog fehlgeschlagen');
      return ['/opt/mediainfo'];
    },
    invoke: async method => {
      if (method === 'save_credential') {
        if (credentialShouldFail) throw new Error('Schlüsselbund gesperrt');
        return;
      }
      if (method === 'check_update') return { available: false };
      throw new Error(`unexpected invoke ${method}`);
    },
    request: async (method, params) => {
      calls.push([method, params]);
      if (method === 'tools') return { mediainfo: true };
      if (method === 'preferences') return { ...context.preferences, ...(params?.values || {}) };
      if (method === 'cancel') return {};
      throw new Error(`unexpected request ${method}`);
    },
  });
  for (const name of ['errorMessage', 'node', 'button']) vm.runInContext(functionText(name), context);
  vm.runInContext('async ' + functionText('settings'), context);
  const settingsDone = context.settings();
  await new Promise(setImmediate);
  await new Promise(setImmediate);
  assert.equal(context.$('dialog-title').textContent, 'Einstellungen');
  const content = context.$('dialog-content');
  const all = descendants(content);
  const alertNodes = all.filter(el => el.role === 'alert');
  const errorNode = alertNodes[0];
  const credentialErrorNode = alertNodes[1];
  assert.equal(errorNode.className, 'error-message');
  assert.equal(errorNode.hidden, true);
  assert.equal(credentialErrorNode.className, 'error-message');
  assert.equal(credentialErrorNode.hidden, true);
  const buttons = all.filter(el => el.tag === 'button');
  const chooseButton = buttons.find(el => el.children.includes('Auswählen …'));
  const credButton = buttons.find(el => el.children.includes('Im Schlüsselbund speichern'));
  const updateButton = buttons.find(el => el.children.includes('Nach Updates suchen …'));
  const pathInput = all.find(el => el.id === 'media-info-path');

  // Fehler in "Auswählen …" bleibt inline und schließt Einstellungen nicht.
  chooseButton.events.click({});
  await new Promise(setImmediate);
  assert.equal(context.$('dialog-title').textContent, 'Einstellungen');
  assert.equal(errorNode.hidden, false);
  assert.equal(errorNode.textContent, 'Dateidialog fehlgeschlagen');

  // Eingabe im Pfadfeld leert saveError.
  pathInput.events.input({});
  assert.equal(errorNode.hidden, true);

  // Fehler im Schlüsselbund erscheint direkt am Schlüsselbund-Abschnitt.
  credButton.events.click({});
  await new Promise(setImmediate);
  assert.equal(context.$('dialog-title').textContent, 'Einstellungen');
  assert.equal(credentialErrorNode.hidden, false);
  assert.equal(credentialErrorNode.textContent, 'Schlüsselbund gesperrt');

  // Erfolgreiche Dateiauswahl setzt Pfad und leert saveError.
  chooseShouldFail = false;
  chooseButton.events.click({});
  await new Promise(setImmediate);
  assert.equal(pathInput.value, '/opt/mediainfo');
  assert.equal(errorNode.hidden, true);

  // Update-Check im Einstellungsmodal bleibt inline.
  updateButton.events.click({});
  await new Promise(setImmediate);
  assert.equal(context.$('dialog-title').textContent, 'Einstellungen');
  const statusNode = all.find(el => el.role === 'status');
  assert.equal(statusNode.hidden, false);
  assert.equal(statusNode.textContent, 'Diese Version ist aktuell.');

  // Speichern mit geändertem MediaInfo-Pfad bricht laufendes info vor renderSelection ab.
  context.$('dialog-actions').children[1].events.click({});
  await settingsDone;
  const cancelIdx = calls.findIndex(([m, p]) => m === 'cancel' && p?.operation === 'info');
  const renderIdx = calls.findIndex(([m]) => m === 'renderSelection');
  assert.ok(cancelIdx >= 0 && renderIdx > cancelIdx, JSON.stringify(calls));
}
console.log('Frontend-Regressionen bestanden');
