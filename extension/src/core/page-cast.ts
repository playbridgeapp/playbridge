/**
 * Validates data supplied by a page to window.playbridge.cast().  Page content
 * is untrusted, so only the small, JSON-shaped cast contract crosses into the
 * native messaging boundary.
 */

export type PageCastItem = {
  url: string;
  title?: string;
  contentType?: string;
  startPositionMs?: number;
  headers?: Record<string, string>;
  subtitles?: string[];
  subtitleResources?: SubtitleResource[];
  metadata?: Record<string, unknown>;
};

export type SubtitleResource = {
  url: string;
  headers?: Record<string, string>;
  label?: string;
  language?: string;
};

export type LinkedPageCastItem = PageCastItem & {
  id: string;
};

export type LinkedPageCastRequest = {
  items: LinkedPageCastItem[];
  startIndex: number;
  initialOrientation?: "auto" | "portrait" | "landscape";
  metadata?: Record<string, unknown>;
  preplay?: boolean;
  skipPreplay?: boolean;
  privateNetworkOrigins?: string[];
};

export type LinkedPageCastSupply = {
  requestId: string;
  items: LinkedPageCastItem[];
  endOfList: boolean;
  privateNetworkOrigins?: string[];
};

export type PageCastRequest = {
  items: PageCastItem[];
  startIndex: number;
  metadata?: Record<string, unknown>;
  preplay?: boolean;
  skipPreplay?: boolean;
  privateNetworkOrigins?: string[];
};

const MAX_ITEMS = 50;
const MAX_SUBTITLES = 16;
const MAX_PRIVATE_ORIGINS = 16;
const MAX_HEADERS = 16;
const MAX_HEADER_BYTES = 16 * 1024;
const MAX_METADATA_BYTES = 16 * 1024;
const MAX_METADATA_DEPTH = 8;
const MAX_METADATA_KEYS = 64;
export const MAX_PAGE_CAST_REQUEST_BYTES = 64 * 1024;
const MAX_ITEM_ID_LENGTH = 128;
const MAX_START_POSITION_MS = 604_800_000;
const ALLOWED_HEADERS = new Set([
  "authorization",
  "cookie",
  "referer",
  "origin",
  "user-agent",
  "accept",
  "accept-language",
]);

let rejection: string | undefined;

/** Records the first broken rule. Reasons never hold request values. */
function reject(reason: string): undefined {
  rejection ??= reason;
  return undefined;
}

/** Why `normalize(payload)` returned undefined, for the page's error message. */
export function pageCastRejectionReason(
  normalize: (payload: unknown) => unknown,
  payload: unknown,
): string | undefined {
  rejection = undefined;
  const accepted = normalize(payload) !== undefined;
  const reason = accepted ? undefined : rejection;
  rejection = undefined;
  return reason;
}

const WEBHOOK_REJECTED = "progressWebhook is not available to websites";
const PRIVATE_ORIGINS_RULE = "privateNetworkOrigins must be at most 16 bare http or https origins";
const SUBTITLE_COUNT_RULE = "subtitles exceed 16 per item";
const SUBTITLE_URL_RULE = "subtitle url must be an http or https URL";

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function isHttpUrl(value: unknown): value is string {
  if (typeof value !== "string" || value.length > 8_192) return false;
  try {
    const url = new URL(value);
    return (url.protocol === "http:" || url.protocol === "https:") &&
      !url.username && !url.password;
  } catch {
    return false;
  }
}

function privateNetworkOrigins(value: unknown): string[] | undefined {
  if (value === undefined) return undefined;
  if (!Array.isArray(value) || value.length > MAX_PRIVATE_ORIGINS) return reject(PRIVATE_ORIGINS_RULE);
  const normalized = new Set<string>();
  for (const entry of value) {
    if (typeof entry !== "string") return reject(PRIVATE_ORIGINS_RULE);
    try {
      const url = new URL(entry);
      if ((url.protocol !== "http:" && url.protocol !== "https:") ||
          url.username || url.password ||
          (url.pathname !== "/" && url.pathname !== "") || url.search || url.hash) return reject(PRIVATE_ORIGINS_RULE);
      const hostname = url.hostname.toLowerCase();
      if (hostname.includes("*") || hostname === "localhost" || hostname.endsWith(".localhost")) return reject(PRIVATE_ORIGINS_RULE);
      normalized.add(url.origin.toLowerCase());
    } catch {
      return reject(PRIVATE_ORIGINS_RULE);
    }
  }
  return [...normalized];
}

function optionalString(value: unknown): string | undefined {
  return typeof value === "string" && value.length <= 4_096 ? value : undefined;
}

function shortString(value: unknown, maxLength: number): string | undefined {
  return typeof value === "string" && value.length > 0 && value.length <= maxLength
    ? value
    : undefined;
}

function replayHeaders(value: unknown): Record<string, string> | undefined {
  if (!isRecord(value)) return value === undefined ? undefined : reject("headers must be an object");
  const entries: Array<[string, string]> = [];
  const names = new Set<string>();
  let bytes = 0;
  for (const [rawName, rawValue] of Object.entries(value)) {
    const lowerName = rawName.toLowerCase();
    if (rawName !== rawName.trim() || !/^[!#$%&'*+.^_`|~0-9A-Za-z-]+$/.test(rawName)) {
      return reject("header name is invalid");
    }
    // Safe to echo: a token with no spaces or control characters, and never the value.
    if (!ALLOWED_HEADERS.has(lowerName)) return reject(`header name not allowed: ${lowerName.slice(0, 64)}`);
    if (names.has(lowerName)) return reject(`header name repeated: ${lowerName}`);
    if (typeof rawValue !== "string") return reject(`header ${lowerName} must be a string`);
    if (/[\u0000-\u001f\u007f]/.test(rawValue)) return reject(`header ${lowerName} contains control characters`);
    if ((lowerName === "origin" || lowerName === "referer") && !isHttpUrl(rawValue)) {
      return reject(`header ${lowerName} must be an http or https URL`);
    }
    names.add(lowerName);
    bytes += utf8Bytes(rawName) + utf8Bytes(rawValue);
    if (entries.length >= MAX_HEADERS) return reject("headers exceed 16 entries");
    if (bytes > MAX_HEADER_BYTES) return reject("headers exceed 16 KiB");
    entries.push([rawName, rawValue]);
  }
  return entries.length > 0 ? Object.fromEntries(entries) : undefined;
}

function subtitleResources(value: unknown): SubtitleResource[] | undefined {
  if (value === undefined) return undefined;
  if (!Array.isArray(value) || value.length > MAX_SUBTITLES) return reject(SUBTITLE_COUNT_RULE);
  const resources: SubtitleResource[] = [];
  for (const entry of value) {
    if (!isRecord(entry) || !isHttpUrl(entry.url)) return reject(SUBTITLE_URL_RULE);
    const headers = replayHeaders(entry.headers);
    if (
      entry.headers !== undefined &&
      (!isRecord(entry.headers) || (!headers && Object.keys(entry.headers).length > 0))
    ) return reject("headers must be an object of strings");
    const label = shortString(entry.label, 256);
    const language = shortString(entry.language, 64);
    if (entry.label !== undefined && !label) return reject("subtitle label must be 1 to 256 characters");
    if (entry.language !== undefined && !language) return reject("subtitle language must be 1 to 64 characters");
    resources.push({
      url: entry.url,
      ...(headers ? { headers } : {}),
      ...(label ? { label } : {}),
      ...(language ? { language } : {}),
    });
  }
  return resources;
}

function subtitleUrls(value: unknown): string[] | undefined {
  if (value === undefined) return undefined;
  if (!Array.isArray(value) || value.length > MAX_SUBTITLES) return reject(SUBTITLE_COUNT_RULE);
  const subtitles = value.map((entry) => isHttpUrl(entry) ? entry : undefined);
  if (subtitles.some((entry) => entry === undefined)) return reject(SUBTITLE_URL_RULE);
  return subtitles as string[];
}

function metadata(value: unknown): Record<string, unknown> | undefined {
  // Android's VisualMetadata decoder is the schema authority. Keep only plain
  // JSON objects here so pages cannot pass executable or prototype-backed data.
  if (!isRecord(value)) return undefined;
  try {
    if (!validMetadataShape(value, 0, { keys: 0 })) return undefined;
    const serialized = JSON.stringify(value);
    if (utf8Bytes(serialized) > MAX_METADATA_BYTES) return undefined;
    return JSON.parse(serialized) as Record<string, unknown>;
  } catch {
    return undefined;
  }
}

function utf8Bytes(value: string): number {
  return new TextEncoder().encode(value).byteLength;
}

function validMetadataShape(value: unknown, depth: number, count: { keys: number }): boolean {
  if (depth > MAX_METADATA_DEPTH) return false;
  if (value === null || typeof value === "boolean" || typeof value === "number") return true;
  if (typeof value === "string") return value.length <= 4_096;
  if (Array.isArray(value)) {
    if (value.length > MAX_METADATA_KEYS) return false;
    return value.every((entry) => validMetadataShape(entry, depth + 1, count));
  }
  if (!isRecord(value)) return false;
  for (const [key, entry] of Object.entries(value)) {
    count.keys += 1;
    if (count.keys > MAX_METADATA_KEYS || key.length > 256) return false;
    if (!validMetadataShape(entry, depth + 1, count)) return false;
  }
  return true;
}

/** Sender-only protocol fields are forbidden, even when null or otherwise ignored. */
export function pageCastHasSenderOnlyFields(value: unknown): boolean {
  if (Array.isArray(value)) return value.some(pageCastHasSenderOnlyFields);
  if (!isRecord(value)) return false;
  return Object.prototype.hasOwnProperty.call(value, "progressWebhook") ||
    (Array.isArray(value.items) && value.items.some(item =>
      isRecord(item) && Object.prototype.hasOwnProperty.call(item, "progressWebhook")));
}

function commonItem(value: Record<string, unknown>): PageCastItem | undefined {
  if (pageCastHasSenderOnlyFields(value)) return reject(WEBHOOK_REJECTED);
  if (!isHttpUrl(value.url)) return reject("item url must be an http or https URL");
  const headers = replayHeaders(value.headers);
  if (
    value.headers !== undefined &&
    (!isRecord(value.headers) || (!headers && Object.keys(value.headers).length > 0))
  ) return reject("headers must be an object of strings");
  const subtitles = subtitleUrls(value.subtitles);
  if (value.subtitles !== undefined && !subtitles) return undefined;
  const credentialedSubtitles = subtitleResources(value.subtitleResources);
  if (value.subtitleResources !== undefined && !credentialedSubtitles) return undefined;
  if ((subtitles?.length ?? 0) + (credentialedSubtitles?.length ?? 0) > MAX_SUBTITLES) {
    return reject(SUBTITLE_COUNT_RULE);
  }
  const visualMetadata = value.metadata === undefined ? undefined : metadata(value.metadata);
  if (value.metadata !== undefined && !visualMetadata) return reject("metadata is invalid or exceeds 16 KiB");
  const title = optionalString(value.title);
  const contentType = shortString(value.contentType, 256);
  const startPositionMs = value.startPositionMs;
  if (startPositionMs !== undefined &&
      (typeof startPositionMs !== "number" || !Number.isInteger(startPositionMs) ||
        startPositionMs < 0 || startPositionMs > MAX_START_POSITION_MS)) {
    return reject("startPositionMs must be a whole number from 0 to 604800000");
  }
  return {
    url: value.url,
    ...(title ? { title } : {}),
    ...(contentType ? { contentType } : {}),
    ...(startPositionMs !== undefined ? { startPositionMs } : {}),
    ...(headers ? { headers } : {}),
    ...(subtitles ? { subtitles } : {}),
    ...(credentialedSubtitles ? { subtitleResources: credentialedSubtitles } : {}),
    ...(visualMetadata ? { metadata: visualMetadata } : {}),
  };
}

function item(value: unknown): PageCastItem | undefined {
  return isRecord(value) ? commonItem(value) : reject("each item must be an object");
}

/** Normalizes the documented object, playlist, and bare-array page APIs. */
export function normalizePageCastPayload(payload: unknown): PageCastRequest | undefined {
  const source = Array.isArray(payload) ? { items: payload } : payload;
  if (!isRecord(source) || pageCastHasSenderOnlyFields(source)) return undefined;

  const values = Array.isArray(source.items) ? source.items : [source];
  if (values.length === 0 || values.length > MAX_ITEMS) return undefined;
  const items = values.map(item);
  if (items.some((entry) => entry === undefined)) return undefined;
  const typedItems = items as PageCastItem[];

  const requestedIndex =
    typeof source.startIndex === "number" && Number.isInteger(source.startIndex)
      ? source.startIndex
      : 0;
  const visualMetadata = source.metadata === undefined ? undefined : metadata(source.metadata);
  if (source.metadata !== undefined && !visualMetadata) return undefined;
  if (source.preplay !== undefined && typeof source.preplay !== "boolean") return undefined;
  if (source.skipPreplay !== undefined && typeof source.skipPreplay !== "boolean") return undefined;
  const privateOrigins = privateNetworkOrigins(source.privateNetworkOrigins);
  if (source.privateNetworkOrigins !== undefined && !privateOrigins) return undefined;
  return {
    items: typedItems,
    startIndex: Math.max(0, Math.min(requestedIndex, typedItems.length - 1)),
    ...(visualMetadata ? { metadata: visualMetadata } : {}),
    ...(source.preplay !== undefined ? { preplay: source.preplay } : {}),
    ...(source.skipPreplay !== undefined ? { skipPreplay: source.skipPreplay } : {}),
    ...(privateOrigins?.length ? { privateNetworkOrigins: privateOrigins } : {}),
  };
}

function linkedItem(value: unknown): LinkedPageCastItem | undefined {
  if (!isRecord(value)) return reject("each item must be an object");
  const id = shortString(value.id, MAX_ITEM_ID_LENGTH);
  if (!id) {
    return reject(typeof value.id === "string" && value.id
      ? "item id exceeds 128 characters" : "item id is required");
  }
  const common = commonItem(value);
  if (!common) return undefined;
  return {
    ...common,
    id,
  };
}

function linkedItems(value: unknown, allowEmpty = false): LinkedPageCastItem[] | undefined {
  if (!Array.isArray(value) || value.length > MAX_ITEMS || (!allowEmpty && value.length === 0)) {
    return reject("items must hold 1 to 50 items");
  }
  const items = value.map(linkedItem);
  if (items.some((entry) => entry === undefined)) return undefined;
  const typed = items as LinkedPageCastItem[];
  if (new Set(typed.map((entry) => entry.id)).size !== typed.length) return reject("item ids must be unique");
  return typed;
}

export function normalizeLinkedPageCastPayload(payload: unknown): LinkedPageCastRequest | undefined {
  if (!isRecord(payload)) return reject("request must be an object");
  if (pageCastHasSenderOnlyFields(payload)) return reject(WEBHOOK_REJECTED);
  const items = linkedItems(payload.items);
  if (!items) return undefined;
  const requestedIndex = typeof payload.startIndex === "number" && Number.isInteger(payload.startIndex)
    ? payload.startIndex
    : 0;
  if (requestedIndex < 0 || requestedIndex >= items.length) return reject("startIndex is outside items");
  const initialOrientation = payload.initialOrientation;
  if (initialOrientation !== undefined && initialOrientation !== "auto" && initialOrientation !== "portrait" && initialOrientation !== "landscape") {
    return reject("initialOrientation must be auto, portrait or landscape");
  }
  const visualMetadata = payload.metadata === undefined ? undefined : metadata(payload.metadata);
  if (payload.metadata !== undefined && !visualMetadata) return reject("metadata is invalid or exceeds 16 KiB");
  if (payload.preplay !== undefined && typeof payload.preplay !== "boolean") return reject("preplay must be a boolean");
  if (payload.skipPreplay !== undefined && typeof payload.skipPreplay !== "boolean") return reject("skipPreplay must be a boolean");
  const privateOrigins = privateNetworkOrigins(payload.privateNetworkOrigins);
  if (payload.privateNetworkOrigins !== undefined && !privateOrigins) return reject(PRIVATE_ORIGINS_RULE);
  return {
    items,
    startIndex: requestedIndex,
    ...(initialOrientation !== undefined ? { initialOrientation } : {}),
    ...(visualMetadata ? { metadata: visualMetadata } : {}),
    ...(payload.preplay !== undefined ? { preplay: payload.preplay } : {}),
    ...(payload.skipPreplay !== undefined ? { skipPreplay: payload.skipPreplay } : {}),
    ...(privateOrigins?.length ? { privateNetworkOrigins: privateOrigins } : {}),
  };
}

export function normalizeLinkedAppendPayload(payload: unknown): { items: LinkedPageCastItem[]; privateNetworkOrigins?: string[] } | undefined {
  if (!isRecord(payload)) return reject("request must be an object");
  if (pageCastHasSenderOnlyFields(payload)) return reject(WEBHOOK_REJECTED);
  const items = linkedItems(payload.items);
  const privateOrigins = privateNetworkOrigins(payload.privateNetworkOrigins);
  if (!items || (payload.privateNetworkOrigins !== undefined && !privateOrigins)) return undefined;
  return {
    items,
    ...(privateOrigins?.length ? { privateNetworkOrigins: privateOrigins } : {}),
  };
}

export function normalizeLinkedJumpPayload(payload: unknown): { index: number } | undefined {
  if (!isRecord(payload) || pageCastHasSenderOnlyFields(payload) || typeof payload.index !== "number" || !Number.isInteger(payload.index) || payload.index < 0) {
    return reject("jump index must be a whole number of 0 or more");
  }
  return { index: payload.index };
}

export function normalizeLinkedSupplyPayload(payload: unknown): LinkedPageCastSupply | undefined {
  if (!isRecord(payload)) return reject("request must be an object");
  if (pageCastHasSenderOnlyFields(payload)) return reject(WEBHOOK_REJECTED);
  const requestId = shortString(payload.requestId, 128);
  const endOfList = payload.endOfList === true;
  const items = linkedItems(payload.items, endOfList);
  const privateOrigins = privateNetworkOrigins(payload.privateNetworkOrigins);
  if (!requestId || !items || (items.length === 0 && !endOfList) ||
      (payload.privateNetworkOrigins !== undefined && !privateOrigins)) {
    return reject(!requestId ? "requestId must be 1 to 128 characters"
      : "items may be empty only with endOfList");
  }
  return {
    requestId,
    items,
    endOfList,
    ...(privateOrigins?.length ? { privateNetworkOrigins: privateOrigins } : {}),
  };
}

export function pageCastRequestWithinLimit(value: unknown): boolean {
  try {
    return utf8Bytes(JSON.stringify(value)) <= MAX_PAGE_CAST_REQUEST_BYTES;
  } catch {
    return false;
  }
}
