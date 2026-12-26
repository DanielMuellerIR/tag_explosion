// Gemeinsame sichere DOM- und Formatierungs-Hilfen für Windows/frontend/.

export function el(tag, attrs = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(attrs || {})) {
    if (value == null || value === false) continue;
    if (key === "class" || key === "className") {
      node.className = String(value);
    } else if (key === "text") {
      node.textContent = String(value);
    } else if (key.startsWith("on") && typeof value === "function") {
      node.addEventListener(key.slice(2).toLowerCase(), value);
    } else if (key === "checked" || key === "disabled" || key === "selected" || key === "hidden" || key === "open") {
      node[key] = Boolean(value);
    } else if (key === "value") {
      node.value = String(value);
    } else {
      node.setAttribute(key, value === true ? "" : String(value));
    }
  }
  const appendChild = (child) => {
    if (child == null || child === false) return;
    if (Array.isArray(child)) {
      for (const item of child) appendChild(item);
    } else if (child instanceof Node) {
      node.appendChild(child);
    } else {
      node.appendChild(document.createTextNode(String(child)));
    }
  };
  for (const child of children) appendChild(child);
  return node;
}

export function groupBox(titleText, ...content) {
  const section = el("section", { class: "group-section" });
  if (titleText) {
    section.appendChild(el("div", { class: "group-title" }, titleText));
  }
  const box = el("div", { class: "group-box" }, ...content);
  section.appendChild(box);
  return section;
}

export function pathBaseName(path) {
  if (!path) return "";
  const normalized = String(path).replace(/\\/g, "/");
  const idx = normalized.lastIndexOf("/");
  return idx >= 0 ? normalized.slice(idx + 1) : normalized;
}

export function pathDirName(path) {
  if (!path) return "";
  const str = String(path);
  const lastSlash = Math.max(str.lastIndexOf("\\"), str.lastIndexOf("/"));
  const dir = lastSlash > 0 ? str.slice(0, lastSlash) : str;
  if (/^[A-Za-z]:[\\/]/.test(dir) || dir.startsWith("\\\\")) {
    return dir.replace(/\//g, "\\");
  }
  return dir;
}

export function splitCommaList(text) {
  return String(text || "")
    .split(",")
    .map((part) => part.trim())
    .filter(Boolean);
}

export function joinCommaList(list) {
  return Array.isArray(list) ? list.join(", ") : "";
}

export function formatBytes(bytes) {
  const value = Number(bytes);
  if (!Number.isFinite(value) || value < 0) return "";
  if (value < 1024) return `${value} B`;
  if (value < 1024 * 1024) return `${(value / 1024).toFixed(1)} KB`;
  if (value < 1024 * 1024 * 1024) return `${(value / (1024 * 1024)).toFixed(1)} MB`;
  return `${(value / (1024 * 1024 * 1024)).toFixed(2)} GB`;
}

export function formatDurationMs(ms) {
  const totalSec = Math.max(0, Math.floor((Number(ms) || 0) / 1000));
  const hours = Math.floor(totalSec / 3600);
  const mins = Math.floor((totalSec % 3600) / 60);
  const secs = totalSec % 60;
  if (hours > 0) {
    return `${hours}:${String(mins).padStart(2, "0")}:${String(secs).padStart(2, "0")}`;
  }
  return `${mins}:${String(secs).padStart(2, "0")}`;
}

export function parseDurationToMs(text) {
  const raw = String(text || "").trim();
  if (!raw) return null;
  const segments = raw.split(":");
  if (segments.length > 3 || segments.some((s) => s.trim() === "")) return null;
  const parts = [];
  for (let i = 0; i < segments.length; i++) {
    const seg = segments[i].trim();
    const isLast = i === segments.length - 1;
    const valid = isLast ? /^\d+(?:[.,]\d+)?$/.test(seg) : /^\d+$/.test(seg);
    if (!valid) return null;
    const num = Number(seg.replace(",", "."));
    if (!Number.isFinite(num) || num < 0) return null;
    parts.push(num);
  }
  if (parts.length === 1) return Math.round(parts[0] * 1000);
  if (parts.length === 2) return Math.round((parts[0] * 60 + parts[1]) * 1000);
  return Math.round((parts[0] * 3600 + parts[1] * 60 + parts[2]) * 1000);
}

export function formatDateISO(raw) {
  if (!raw) return "";
  // Swift Codable Date kann ISO-String oder Unix/Reference-Timestamp sein.
  if (typeof raw === "number") {
    // Swift JSONEncoder Default (seconds since 2001-01-01) vs Unix ms
    const ms = raw > 1e11 ? raw : (raw + 978307200) * 1000;
    const d = new Date(ms);
    if (!Number.isNaN(d.getTime())) return d.toLocaleString();
  }
  const d = new Date(raw);
  return Number.isNaN(d.getTime()) ? String(raw) : d.toLocaleString();
}

const SAFE_RASTER_MIME = /^image\/(?:png|jpeg|gif|webp|bmp|avif)$/i;
const SAFE_BASE64 = /^[A-Za-z0-9+/]+={0,2}$/;

export function safeImageDataUrl(mimeType, base64Data) {
  const mime = String(mimeType || "").trim().toLowerCase();
  const data = String(base64Data || "").replace(/\s+/g, "");
  if (!SAFE_RASTER_MIME.test(mime) || !data || !SAFE_BASE64.test(data)) {
    return null;
  }
  return `data:${mime};base64,${data}`;
}

let idCounter = 0;
export function uniqueId(prefix = "tx") {
  idCounter += 1;
  return `${prefix}-${idCounter}`;
}
