// Eigenständiges, offen lizenziertes SVG-Icon-Set (MIT, Tag Explosion)
// Konsistente 1.5px-Strichführung in Semantik und Proportion an macOS angelehnt,
// ohne Apple-Schriften oder SF-Symbols-Exporte.

const SVG_NS = "http://www.w3.org/2000/svg";

const ICON_PATHS = {
  // Unified Toolbar
  sidebar: `<rect x="2.5" y="3.5" width="15" height="13" rx="2.2"/><line x1="7.5" y1="3.5" x2="7.5" y2="16.5"/><line x1="4.5" y1="7" x2="5.8" y2="7"/><line x1="4.5" y1="9.5" x2="5.8" y2="9.5"/><line x1="4.5" y1="12" x2="5.8" y2="12"/>`,
  folder: `<path d="M2.5 5.5A1.8 1.8 0 0 1 4.3 3.7h3.3l1.6 1.8h6.5a1.8 1.8 0 0 1 1.8 1.8v7.2a1.8 1.8 0 0 1-1.8 1.8H4.3a1.8 1.8 0 0 1-1.8-1.8V5.5Z"/>`,
  inspector: `<path d="M5 2.8h6.2L15 6.6v9.6a1.4 1.4 0 0 1-1.4 1.4H5.4A1.4 1.4 0 0 1 4 16.2V4.2A1.4 1.4 0 0 1 5.4 2.8Z"/><path d="M11 2.8v3.8h3.8"/><circle cx="9.2" cy="11.2" r="2.3"/><line x1="10.9" y1="12.9" x2="12.8" y2="14.8"/>`,
  edit: `<path d="M13.6 3.4a1.6 1.6 0 0 1 2.3 2.3l-8.4 8.4-3.3.9.9-3.3 8.5-8.3Z"/><line x1="11.8" y1="5.2" x2="14.1" y2="7.5"/>`,
  save: `<circle cx="10" cy="10" r="7.4" fill="currentColor" fill-opacity="0.16"/><path d="M6.8 10.2l2.2 2.2 4.3-4.6" stroke-width="1.75"/>`,
  saveActive: `<circle cx="10" cy="10" r="7.6" fill="currentColor" stroke="none"/><path d="M6.8 10.2l2.2 2.2 4.3-4.6" stroke="var(--toolbar-bg)" stroke-width="1.8"/>`,
  reload: `<path d="M15.8 10a5.8 5.8 0 1 1-1.6-4"/><polyline points="14.6 3.2 14.8 6.4 11.6 6.2"/>`,
  saveAll: `<circle cx="8.6" cy="10.4" r="5.9"/><path d="M6.2 10.5l1.7 1.7 3.2-3.4"/><path d="M11.8 4.4a5.9 5.9 0 0 1 4.2 8.4"/>`,
  checkSeal: `<path d="M10 2.4l1.9 1.1 2.2-.1 1 2 1.9 1.1-.1 2.2 1.1 1.9-1.1 1.9.1 2.2-1.9 1.1-1 2-2.2-.1L10 17.6l-1.9-1.1-2.2.1-1-2L3 13.5l.1-2.2L2 9.4l1.1-1.9L3 5.3l1.9-1.1 1-2 2.2.1L10 2.4Z"/><path d="M7.2 10.2l2 2 3.8-4"/>`,
  menu: `<line x1="3.5" y1="5.8" x2="16.5" y2="5.8"/><line x1="3.5" y1="10" x2="16.5" y2="10"/><line x1="3.5" y1="14.2" x2="16.5" y2="14.2"/>`,
  fileDoc: `<path d="M5.2 2.6h6L15 6.4v10a1.3 1.3 0 0 1-1.3 1.3H5.5a1.3 1.3 0 0 1-1.3-1.3V3.9a1.3 1.3 0 0 1 1.3-1.3Z"/><path d="M11.2 2.6v3.8H15"/>`,

  // Empty State (56px Tag-Kreis + 7 Format-Spalten)
  tagCircle: `<circle cx="12" cy="12" r="9.6" stroke-width="1.35"/><path d="M8 12.1V8.4a.8.8 0 0 1 .8-.8h3.7a.8.8 0 0 1 .56.23l3.6 3.6a1.1 1.1 0 0 1 0 1.56l-3.1 3.1a1.1 1.1 0 0 1-1.56 0l-3.77-3.77a.8.8 0 0 1-.23-.56Z" stroke-width="1.35"/><circle cx="10.4" cy="10.2" r="1" fill="currentColor" stroke="none"/>`,
  audio: `<path d="M8 14.8V5.2l7.5-1.7v9.6"/><circle cx="6.1" cy="15" r="2"/><circle cx="13.6" cy="13.3" r="2"/>`,
  image: `<rect x="2.8" y="4" width="14.4" height="12" rx="2"/><circle cx="7.2" cy="8" r="1.2" fill="currentColor" stroke="none"/><path d="M3.4 14l4.1-3.8 2.8 2.6 2.2-2 4.1 3.5"/>`,
  video: `<rect x="2.8" y="4" width="14.4" height="12" rx="1.8"/><line x1="6.4" y1="4" x2="6.4" y2="16"/><line x1="13.6" y1="4" x2="13.6" y2="16"/><line x1="2.8" y1="8" x2="6.4" y2="8"/><line x1="2.8" y1="12" x2="6.4" y2="12"/><line x1="13.6" y1="8" x2="17.2" y2="8"/><line x1="13.6" y1="12" x2="17.2" y2="12"/>`,
  ebook: `<path d="M3 5.2c1.8-.8 4.4-.8 7 .5 2.6-1.3 5.2-1.3 7-.5v9.8c-1.8-.8-4.4-.8-7 .5-2.6-1.3-5.2-1.3-7-.5V5.2Z"/><line x1="10" y1="5.7" x2="10" y2="15.5"/>`,
  document: `<rect x="4" y="2.8" width="12" height="14.4" rx="1.6"/><line x1="6.8" y1="6.8" x2="13.2" y2="6.8"/><line x1="6.8" y1="10" x2="13.2" y2="10"/><line x1="6.8" y1="13.2" x2="10.8" y2="13.2"/>`,
  playlist: `<line x1="3.2" y1="5.6" x2="11.4" y2="5.6"/><line x1="3.2" y1="9.2" x2="11.4" y2="9.2"/><line x1="3.2" y1="12.8" x2="8.8" y2="12.8"/><path d="M13.5 13.6V6.6l3.4-.8"/><circle cx="12.1" cy="14" r="1.5"/>`,
  invoice: `<path d="M5 2.8h6.2L15 6.6v9.6a1.4 1.4 0 0 1-1.4 1.4H5.4A1.4 1.4 0 0 1 4 16.2V4.2A1.4 1.4 0 0 1 5.4 2.8Z"/><line x1="6.8" y1="7.8" x2="10.4" y2="7.8"/><circle cx="10.5" cy="12" r="2.1"/><line x1="12.1" y1="13.6" x2="13.8" y2="15.2"/>`,

  // Editor & CoverWell
  coverPlaceholder: `<rect x="3" y="5.5" width="12.5" height="9.8" rx="1.7"/><path d="M5.5 5.5V4.4A1.4 1.4 0 0 1 6.9 3h8.7A1.4 1.4 0 0 1 17 4.4v7.7a1.4 1.4 0 0 1-1.4 1.4h-.2"/><circle cx="6.8" cy="8.8" r="1" fill="currentColor" stroke="none"/><path d="M3.6 13.6l3.2-3 2.4 2.1 1.9-1.7 3.8 3.2"/>`,
  coverBlocked: `<rect x="3" y="4.5" width="14" height="11" rx="1.8"/><line x1="4.5" y1="14.5" x2="15.5" y2="5.5"/>`,
  gear: `<path d="M8.6 2.6h2.8l.45 1.85a5.6 5.6 0 0 1 1.4.58l1.62-.98 1.98 1.98-.98 1.62c.24.44.44.91.58 1.4l1.85.45v2.8l-1.85.45a5.6 5.6 0 0 1-.58 1.4l.98 1.62-1.98 1.98-1.62-.98a5.6 5.6 0 0 1-1.4.58l-.45 1.85H8.6l-.45-1.85a5.6 5.6 0 0 1-1.4-.58l-1.62.98-1.98-1.98.98-1.62a5.6 5.6 0 0 1-.58-1.4L1.7 11.4V8.6l1.85-.45a5.6 5.6 0 0 1 .58-1.4l-.98-1.62 1.98-1.98 1.62.98a5.6 5.6 0 0 1 1.4-.58L8.6 2.6Z" stroke-width="1.35"/><circle cx="10" cy="10" r="2.4" stroke-width="1.35"/>`,
  filename: `<path d="M3.5 14.5L6.2 6h.6l2.7 8.5"/><line x1="4.4" y1="12" x2="8.6" y2="12"/><line x1="13.6" y1="5.2" x2="13.6" y2="14.8"/><line x1="11.8" y1="5.2" x2="15.4" y2="5.2"/><line x1="11.8" y1="14.8" x2="15.4" y2="14.8"/>`,
  globe: `<circle cx="10" cy="10" r="7.2"/><ellipse cx="10" cy="10" rx="3.2" ry="7.2"/><line x1="3.2" y1="7.8" x2="16.8" y2="7.8"/><line x1="3.2" y1="12.2" x2="16.8" y2="12.2"/>`,
  history: `<path d="M4.2 10a5.8 5.8 0 1 0 1.7-4.1L4.2 7.5"/><polyline points="4.2 4.3 4.2 7.5 7.4 7.5"/><polyline points="10 6.8 10 10.2 12.6 11.6"/>`,
  copyField: `<rect x="6.5" y="3.2" width="9.2" height="11.2" rx="1.4"/><path d="M4.3 6.2v9.2a1.4 1.4 0 0 0 1.4 1.4h7.4"/>`,
  chevronDown: `<polyline points="5.5 7.8 10 12.2 14.5 7.8"/>`,
  minusCircle: `<circle cx="10" cy="10" r="7.2" fill="currentColor" fill-opacity="0.18" stroke="none"/><line x1="6.4" y1="10" x2="13.6" y2="10" stroke="currentColor" stroke-width="1.75"/>`,
  plusCircle: `<circle cx="10" cy="10" r="7.2" fill="currentColor" fill-opacity="0.14" stroke="none"/><line x1="6.4" y1="10" x2="13.6" y2="10" stroke-width="1.65"/><line x1="10" y1="6.4" x2="10" y2="13.6" stroke-width="1.65"/>`,
  lock: `<rect x="4.5" y="9" width="11" height="7.5" rx="1.8"/><path d="M7 9V6.8a3 3 0 0 1 6 0V9"/>`,
  warning: `<path d="M10 3.2L17.4 16a1 1 0 0 1-.86 1.5H3.46A1 1 0 0 1 2.6 16L10 3.2Z"/><line x1="10" y1="8.2" x2="10" y2="11.8"/><circle cx="10" cy="14.4" r="0.85" fill="currentColor" stroke="none"/>`,
  info: `<circle cx="10" cy="10" r="7.2"/><line x1="10" y1="9.2" x2="10" y2="13.6"/><circle cx="10" cy="6.6" r="0.85" fill="currentColor" stroke="none"/>`,

  // Native Windows-11 Caption Icons (10x10 exakte Win11-Geometrie, 1px Stroke)
  winMinimize: `<line x1="5" y1="10" x2="15" y2="10" stroke-width="1.15"/>`,
  winMaximize: `<rect x="5.5" y="5.5" width="9" height="9" rx="0.5" stroke-width="1.15"/>`,
  winRestore: `<rect x="5" y="7" width="7.8" height="7.8" rx="0.4" stroke-width="1.1"/><path d="M7.2 7V5.2h7.6v7.6H13" stroke-width="1.1"/>`,
  winClose: `<line x1="5.5" y1="5.5" x2="14.5" y2="14.5" stroke-width="1.15"/><line x1="14.5" y1="5.5" x2="5.5" y2="14.5" stroke-width="1.15"/>`,
};

export function createIcon(name, { size = 16, viewBox, className = "" } = {}) {
  const vb = viewBox || (name === "tagCircle" ? "0 0 24 24" : "0 0 20 20");
  const svg = document.createElementNS(SVG_NS, "svg");
  svg.setAttribute("viewBox", vb);
  svg.setAttribute("width", String(size));
  svg.setAttribute("height", String(size));
  svg.setAttribute("fill", "none");
  svg.setAttribute("stroke", "currentColor");
  svg.setAttribute("stroke-width", "1.5");
  svg.setAttribute("stroke-linecap", "round");
  svg.setAttribute("stroke-linejoin", "round");
  svg.setAttribute("aria-hidden", "true");
  if (className) svg.setAttribute("class", className);
  svg.innerHTML = ICON_PATHS[name] || "";
  return svg;
}
