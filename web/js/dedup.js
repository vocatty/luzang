// 用戶端智慧去重與自動合併模組（與 backend/app/dedup.py 邏輯對齊，確保離線與同步時皆只留一份）

const TRACKING_PREFIXES = ["utm_", "fbclid", "igshid", "igsh", "si", "ref", "spm", "share_id", "s"];
const NOISE_TOKENS = [
  "必吃", "必買", "推薦", "攻略", "開箱", "心得", "排隊名店", "超人氣",
  "日本", "東京", "大阪", "京都", "北海道", "沖繩", "首爾", "台北", "本店", "總店", "分店",
];

export function normalizeUrl(url) {
  if (!url || !url.trim()) return null;
  try {
    const parsed = new URL(url.trim());
    let host = parsed.hostname.toLowerCase();
    if (host.startsWith("www.")) host = host.slice(4);
    if (host.startsWith("m.")) host = host.slice(2);
    const path = parsed.pathname.replace(/\/+$/, "");
    const kept = [];
    for (const [k, v] of parsed.searchParams.entries()) {
      const lk = k.toLowerCase();
      if (!TRACKING_PREFIXES.some((p) => lk.startsWith(p))) {
        kept.push([k, v]);
      }
    }
    kept.sort((a, b) => a[0].localeCompare(b[0]));
    const qs = new URLSearchParams(kept).toString();
    return `https://${host}${path}${qs ? `?${qs}` : ""}`;
  } catch {
    return url.trim().toLowerCase();
  }
}

export function normalizeEntityName(name) {
  if (!name) return "";
  return name
    .normalize("NFKC")
    .toLowerCase()
    .trim()
    .replace(/[\s\-_·•・‧'"`’‘「」『』【】\[\]()（）《》〈〉,.，。!！?？:：;；/|\\~～]+/g, "");
}

function coreEntityName(name) {
  let norm = normalizeEntityName(name);
  for (const token of NOISE_TOKENS) {
    norm = norm.split(token).join("");
  }
  return norm;
}

function entityKeys(item) {
  const keys = new Set();
  const candidates = [];
  for (const raw of [item.title, item.originalName]) {
    if (!raw) continue;
    candidates.push(raw);
    const lead = raw.split(/[｜|—\-:：]/)[0].trim();
    if (lead) candidates.push(lead);
    const noParen = raw.replace(/[（(][^）)]*[）)]/g, "").trim();
    if (noParen) candidates.push(noParen);
    for (const m of raw.matchAll(/[（(]([^）)]+)[）)]/g)) {
      if (m[1]?.trim()) candidates.push(m[1].trim());
    }
  }
  for (const cand of candidates) {
    const n = normalizeEntityName(cand);
    if (n.length >= 2) keys.add(n);
    const c = coreEntityName(cand);
    if (c.length >= 3) keys.add(c);
  }
  if (item.souvenirInfo?.brand && item.title) {
    const combo = normalizeEntityName(`${item.souvenirInfo.brand}${item.title}`);
    if (combo.length >= 3) keys.add(combo);
  }
  return keys;
}

function normalizedAddress(item) {
  return normalizeEntityName(item.placeInfo?.address || item.souvenirInfo?.whereToBuy || "");
}

export function isDuplicateItem(a, b) {
  if (!a || !b || a.id === b.id || a.deleted || b.deleted) return { duplicate: false, reason: null };

  // 合輯總覽與由該合輯獨立出的子卡片絕不互相合併；合輯總覽亦不與單筆店家誤合併
  if (a.parentItemId === b.id || b.parentItemId === a.id) {
    return { duplicate: false, reason: null };
  }
  if (Boolean(a.subItems?.length) !== Boolean(b.subItems?.length)) {
    return { duplicate: false, reason: null };
  }

  // 1. 來源網址正規化相同（拆自同一合輯的不同子項目不單憑來源網址判重複）
  const sameParentSiblings = Boolean(a.parentItemId && a.parentItemId === b.parentItemId);
  if (!sameParentSiblings) {
    const urlsA = new Set([a.sourceUrl, ...(a.mergedSourceUrls || [])].map(normalizeUrl).filter(Boolean));
    const urlsB = new Set([b.sourceUrl, ...(b.mergedSourceUrls || [])].map(normalizeUrl).filter(Boolean));
    for (const u of urlsA) {
      if (urlsB.has(u)) return { duplicate: true, reason: "相同來源網址" };
    }
  }

  const sameCity = Boolean(a.city && b.city && normalizeEntityName(a.city) === normalizeEntityName(b.city));
  const sameCat = a.category === b.category;

  // 2. 原文名稱匹配
  const origA = normalizeEntityName(a.originalName);
  const origB = normalizeEntityName(b.originalName);
  if (origA.length >= 3 && origB.length >= 3 && (origA === origB || origA.includes(origB) || origB.includes(origA))) {
    if (!a.city || !b.city || sameCity) {
      return { duplicate: true, reason: "相同原文店名／品名" };
    }
  }

  // 3. 標題／實體主名精準交集或同城同類包含匹配
  const keysA = entityKeys(a);
  const keysB = entityKeys(b);
  for (const k of keysA) {
    if (keysB.has(k) && (sameCity || sameCat || (!a.city && !b.city))) {
      return { duplicate: true, reason: "相同店家／美食／商品名稱" };
    }
  }
  if (sameCity && sameCat) {
    for (const ka of keysA) {
      if (ka.length < 3) continue;
      for (const kb of keysB) {
        if (kb.length < 3) continue;
        if (ka.includes(kb) || kb.includes(ka)) {
          return { duplicate: true, reason: "相同店家／美食／商品名稱" };
        }
      }
    }
  }

  // 4. 同分類且地址高度一致
  const addrA = normalizedAddress(a);
  const addrB = normalizedAddress(b);
  if (sameCat && addrA.length >= 8 && addrB.length >= 8 && (addrA.includes(addrB) || addrB.includes(addrA))) {
    return { duplicate: true, reason: "相同地址與分類" };
  }

  // 5. 座標極近且店名包含
  if (
    a.placeInfo?.latitude != null &&
    b.placeInfo?.latitude != null &&
    Math.abs(a.placeInfo.latitude - b.placeInfo.latitude) < 0.0005 &&
    Math.abs(a.placeInfo.longitude - b.placeInfo.longitude) < 0.0005
  ) {
    const na = normalizeEntityName(a.title);
    const nb = normalizeEntityName(b.title);
    if (na && nb && (na.includes(nb) || nb.includes(na))) {
      return { duplicate: true, reason: "相同座標與店名" };
    }
  }

  return { duplicate: false, reason: null };
}

function dedupStrList(a = [], b = []) {
  const out = [];
  const seen = new Set();
  for (const v of [...a, ...b]) {
    const clean = String(v || "").trim();
    const key = normalizeEntityName(clean);
    if (clean && !seen.has(key)) {
      seen.add(key);
      out.push(clean);
    }
  }
  return out;
}

function mergeObjFields(base, incoming, arrayKeys = []) {
  if (!base && !incoming) return null;
  if (!base) return structuredClone(incoming);
  if (!incoming) return structuredClone(base);
  const out = structuredClone(base);
  for (const [k, v] of Object.entries(incoming)) {
    if (arrayKeys.includes(k)) {
      out[k] = dedupStrList(out[k] || [], v || []);
    } else if ((out[k] === null || out[k] === undefined || out[k] === "") && v !== null && v !== undefined && v !== "") {
      out[k] = v;
    }
  }
  return out;
}

export function deduplicateSubItems(subItems = []) {
  const out = [];
  const seen = new Set();
  for (const s of subItems) {
    const key = normalizeEntityName(s.originalName || s.title) || normalizeEntityName(s.title);
    if (key && seen.has(key)) continue;
    if (key) seen.add(key);
    out.push(s);
  }
  return out;
}

export function mergeDuplicateItems(kept, duplicate) {
  const merged = structuredClone(kept);
  for (const f of ["originalName", "subCategory", "country", "city", "area", "sourceAuthor"]) {
    if (!merged[f] && duplicate[f]) merged[f] = duplicate[f];
  }
  if (merged.completeness === "needs_supplement" && duplicate.completeness === "complete") {
    merged.completeness = "complete";
    merged.supplementReason = null;
  }

  const g1 = (merged.detailedGuide || "").trim();
  const g2 = (duplicate.detailedGuide || "").trim();
  if (g2.length > g1.length + 40) {
    merged.detailedGuide = g2;
  } else if (g2 && !normalizeEntityName(g1).includes(normalizeEntityName(g2.slice(0, 60)))) {
    merged.detailedGuide = g1 ? `${g1}\n\n---\n### 合併補充紀錄\n${g2}` : g2;
  }

  merged.highlights = dedupStrList(merged.highlights, duplicate.highlights);
  merged.warnings = dedupStrList(merged.warnings, duplicate.warnings);
  merged.tags = dedupStrList(merged.tags, duplicate.tags);
  merged.collectionIds = Array.from(new Set([...(merged.collectionIds || []), ...(duplicate.collectionIds || [])]));
  merged.placeInfo = mergeObjFields(merged.placeInfo, duplicate.placeInfo, ["mustOrder"]);
  merged.souvenirInfo = mergeObjFields(merged.souvenirInfo, duplicate.souvenirInfo);
  merged.recipeOrGuideInfo = mergeObjFields(merged.recipeOrGuideInfo, duplicate.recipeOrGuideInfo, [
    "ingredients",
    "steps",
    "actionItems",
  ]);
  merged.subItems = deduplicateSubItems([...(merged.subItems || []), ...(duplicate.subItems || [])]);

  const seenUrls = new Set();
  const primaryNorm = normalizeUrl(merged.sourceUrl);
  if (primaryNorm) seenUrls.add(primaryNorm);
  const mergedUrls = [];
  for (const u of [...(merged.mergedSourceUrls || []), duplicate.sourceUrl, ...(duplicate.mergedSourceUrls || [])]) {
    const nu = normalizeUrl(u);
    if (u && nu && !seenUrls.has(nu)) {
      seenUrls.add(nu);
      mergedUrls.push(u);
    }
  }
  merged.mergedSourceUrls = mergedUrls;

  const r1 = (merged.rawArchiveText || "").trim();
  const r2 = (duplicate.rawArchiveText || "").trim();
  if (r2 && !r1.includes(r2)) {
    merged.rawArchiveText = r1 ? `${r1}\n\n---\n${r2}` : r2;
  }

  const seenImgs = new Set();
  const imgs = [];
  for (const img of [...(merged.archivedImages || []), ...(duplicate.archivedImages || [])]) {
    const sig = (img.dataUrl || "").slice(0, 120) || img.fileName;
    if (!seenImgs.has(sig)) {
      seenImgs.add(sig);
      imgs.push(img);
    }
  }
  merged.archivedImages = imgs.slice(0, 8);
  merged.fieldProvenance = { ...(duplicate.fieldProvenance || {}), ...(merged.fieldProvenance || {}) };
  merged.updatedAt = new Date().toISOString();
  return merged;
}

export function insertOrDeduplicate(existingItems, incomingItem) {
  for (let i = 0; i < existingItems.length; i++) {
    const { duplicate, reason } = isDuplicateItem(existingItems[i], incomingItem);
    if (duplicate) {
      const merged = mergeDuplicateItems(existingItems[i], incomingItem);
      const next = [...existingItems];
      next[i] = merged;
      return { items: next, mergedInto: merged, wasDuplicate: true, reason };
    }
  }
  const cleanIncoming = { ...incomingItem, subItems: deduplicateSubItems(incomingItem.subItems || []) };
  return { items: [cleanIncoming, ...existingItems], mergedInto: cleanIncoming, wasDuplicate: false, reason: null };
}

export function deduplicateLibrary(items) {
  const kept = [];
  const removed = [];
  for (const candidate of items) {
    if (candidate.deleted) continue;
    let matchedIdx = -1;
    let matchedReason = null;
    for (let i = 0; i < kept.length; i++) {
      const { duplicate, reason } = isDuplicateItem(kept[i], candidate);
      if (duplicate) {
        matchedIdx = i;
        matchedReason = reason;
        break;
      }
    }
    if (matchedIdx !== -1) {
      kept[matchedIdx] = mergeDuplicateItems(kept[matchedIdx], candidate);
      removed.push({ id: candidate.id, title: candidate.title, keptTitle: kept[matchedIdx].title, reason: matchedReason });
    } else {
      kept.push({ ...candidate, subItems: deduplicateSubItems(candidate.subItems || []) });
    }
  }
  return { items: kept, removed };
}
