// 旅藏（LuZang）Web 主控制器

import { ingestContent, lookupGeocode, promoteSubItem, supplementItem } from "./api.js";
import { deduplicateLibrary, insertOrDeduplicate } from "./dedup.js";
import { buildNavigationUrls, renderMapView } from "./mapView.js";
import {
  CATEGORY_ICONS,
  createDemoItems,
  DEFAULT_CATEGORIES,
  DEMO_COLLECTIONS,
} from "./sampleData.js";
import {
  loadAllItems,
  loadLocalSettings,
  loadMeta,
  saveAllItems,
  saveLocalSettings,
  saveMeta,
} from "./sync/localDb.js";
import { runCloudSync, STORAGE_LABELS } from "./sync/syncManager.js";

const state = {
  items: [],
  collections: [],
  categories: [...DEFAULT_CATEGORIES],
  settings: loadLocalSettings(),
  viewMode: "grid", // grid | list | map
  filter: { type: "all", value: null, cityChip: null, query: "" },
  ingestImages: [],
  activeDetailId: null,
  detailEditMode: false,
  syncConnected: false,
};

function esc(str) {
  return String(str ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

function showToast(message, variant = "") {
  const stack = document.getElementById("toastStack");
  const el = document.createElement("div");
  el.className = `toast ${variant}`;
  el.textContent = message;
  stack.appendChild(el);
  setTimeout(() => {
    el.style.opacity = "0";
    setTimeout(() => el.remove(), 220);
  }, 3600);
}

function openModal(id) {
  document.getElementById(id).classList.remove("hidden");
}

function closeModal(id) {
  document.getElementById(id).classList.add("hidden");
}

async function persistState() {
  await saveAllItems(state.items);
  await saveMeta("collections", state.collections);
  await saveMeta("categories", state.categories);
}

function applyTheme(theme) {
  document.documentElement.setAttribute("data-theme", theme);
  const btn = document.getElementById("themeToggleBtn");
  if (btn) btn.textContent = theme === "dark" ? "☀️" : "🌙";
}

function updateSyncPill(statusText = null, dotState = null) {
  const label = document.getElementById("syncStatusLabel");
  const dot = document.getElementById("syncDot");
  const prov = state.settings.storage?.provider || "google_drive";
  const baseName = STORAGE_LABELS[prov] || prov;
  if (label) {
    label.textContent = statusText || (state.syncConnected ? `${baseName}（已同步）` : `${baseName}`);
  }
  if (dot) {
    dot.className = "sync-dot" + (dotState ? ` ${dotState}` : state.syncConnected ? " connected" : "");
  }
}

function getFilteredItems() {
  const { type, value, cityChip, query } = state.filter;
  const q = (query || "").trim().toLowerCase();

  return state.items.filter((it) => {
    if (it.deleted) return false;
    if (type === "needs_supplement" && it.completeness !== "needs_supplement") return false;
    if (type === "compilation" && !(it.subItems && it.subItems.length > 0)) return false;
    if (type === "category" && it.category !== value) return false;
    if (type === "country" && it.country !== value) return false;
    if (type === "city" && it.city !== value) return false;
    if (type === "collection" && !(it.collectionIds || []).includes(value)) return false;
    if (cityChip && it.city !== cityChip) return false;

    if (q) {
      const haystack = [
        it.title,
        it.originalName,
        it.category,
        it.subCategory,
        it.country,
        it.city,
        it.area,
        it.detailedGuide,
        it.rawArchiveText,
        ...(it.tags || []),
        ...(it.highlights || []),
        ...(it.warnings || []),
        it.placeInfo?.address,
        it.placeInfo?.paymentMethods,
        it.placeInfo?.seasonalNote,
        it.souvenirInfo?.brand,
        it.souvenirInfo?.whereToBuy,
        it.souvenirInfo?.paymentMethods,
        it.souvenirInfo?.seasonalNote,
        ...(it.subItems || []).map((s) => `${s.title} ${s.originalName || ""} ${s.summary}`),
      ]
        .filter(Boolean)
        .join(" ")
        .toLowerCase();
      if (!haystack.includes(q)) return false;
    }
    return true;
  });
}

function renderSidebar() {
  const activeItems = state.items.filter((x) => !x.deleted);
  document.getElementById("countAll").textContent = activeItems.length;
  document.getElementById("countSupplement").textContent = activeItems.filter(
    (x) => x.completeness === "needs_supplement"
  ).length;
  document.getElementById("countCompilation").textContent = activeItems.filter(
    (x) => x.subItems && x.subItems.length > 0
  ).length;

  // 確保所有卡片出現過的分類都列在側欄
  const allCats = Array.from(new Set([...state.categories, ...activeItems.map((x) => x.category)]));
  const catListEl = document.getElementById("categoryNavList");
  catListEl.innerHTML = allCats
    .map((cat) => {
      const cnt = activeItems.filter((x) => x.category === cat).length;
      const active = state.filter.type === "category" && state.filter.value === cat ? "active" : "";
      const icon = CATEGORY_ICONS[cat] || "🏷️";
      return `<button class="nav-item ${active}" data-filter-type="category" data-filter-val="${esc(cat)}">
        <span>${icon} ${esc(cat)}</span>
        <span class="badge-count">${cnt}</span>
      </button>`;
    })
    .join("");

  // 國家與城市層級
  const countryMap = new Map();
  for (const it of activeItems) {
    if (!it.country) continue;
    if (!countryMap.has(it.country)) countryMap.set(it.country, new Map());
    const cityMap = countryMap.get(it.country);
    if (it.city) {
      cityMap.set(it.city, (cityMap.get(it.city) || 0) + 1);
    }
  }
  const locListEl = document.getElementById("locationNavList");
  if (!countryMap.size) {
    locListEl.innerHTML = `<div class="muted-text small" style="padding:4px 10px;">收藏旅遊景點或美食後將自動出現</div>`;
  } else {
    let html = "";
    for (const [country, cityMap] of countryMap.entries()) {
      const total = activeItems.filter((x) => x.country === country).length;
      const isCoActive = state.filter.type === "country" && state.filter.value === country ? "active" : "";
      html += `<button class="nav-item ${isCoActive}" data-filter-type="country" data-filter-val="${esc(country)}">
        <span>🌏 ${esc(country)}</span>
        <span class="badge-count">${total}</span>
      </button>`;
      for (const [city, cnt] of cityMap.entries()) {
        const isCityActive = state.filter.type === "city" && state.filter.value === city ? "active" : "";
        html += `<button class="nav-item ${isCityActive}" style="padding-left:24px;font-size:13px;" data-filter-type="city" data-filter-val="${esc(city)}">
          <span>└ ${esc(city)}</span>
          <span class="badge-count">${cnt}</span>
        </button>`;
      }
    }
    locListEl.innerHTML = html;
  }

  // 自訂行程資料夾
  const colEl = document.getElementById("collectionNavList");
  if (!state.collections.length) {
    colEl.innerHTML = `<div class="muted-text small" style="padding:4px 10px;">尚未建立行程資料夾</div>`;
  } else {
    colEl.innerHTML = state.collections
      .map((col) => {
        const cnt = activeItems.filter((x) => (x.collectionIds || []).includes(col.id)).length;
        const active = state.filter.type === "collection" && state.filter.value === col.id ? "active" : "";
        return `<button class="nav-item ${active}" data-filter-type="collection" data-filter-val="${esc(col.id)}">
          <span>${esc(col.icon || "📁")} ${esc(col.name)}</span>
          <span class="badge-count">${cnt}</span>
        </button>`;
      })
      .join("");
  }

  // 同步更新快速檢視高亮
  document.querySelectorAll(".sidebar .nav-item").forEach((btn) => {
    const t = btn.dataset.filterType;
    const v = btn.dataset.filterVal || null;
    if (["all", "needs_supplement", "compilation"].includes(t)) {
      btn.classList.toggle("active", state.filter.type === t);
    }
    btn.onclick = () => {
      state.filter.type = t;
      state.filter.value = v;
      state.filter.cityChip = null;
      document.getElementById("sidebar").classList.remove("open");
      renderAll();
    };
  });

  // 更新新增收藏彈窗內的行程下拉選單
  const colSelect = document.getElementById("ingestCollection");
  if (colSelect) {
    colSelect.innerHTML =
      `<option value="">不指定（僅依 AI 自動分類）</option>` +
      state.collections.map((c) => `<option value="${esc(c.id)}">${esc(c.icon || "📁")} ${esc(c.name)}</option>`).join("");
  }
}

function renderBannerAndChips(filtered) {
  const titleEl = document.getElementById("currentViewTitle");
  const metaEl = document.getElementById("currentViewMeta");
  const { type, value } = state.filter;

  if (type === "all") titleEl.textContent = "全部收藏";
  else if (type === "needs_supplement") titleEl.textContent = "待補充資料（防反爬蟲補件）";
  else if (type === "compilation") titleEl.textContent = "合輯懶人包（含多筆子項目）";
  else if (type === "collection") {
    const col = state.collections.find((c) => c.id === value);
    titleEl.textContent = col ? `${col.icon || "📁"} ${col.name}` : "行程資料夾";
  } else {
    titleEl.textContent = value || "收藏清單";
  }
  metaEl.textContent = `共 ${filtered.length} 筆防失效封存卡片`;

  // 城市快捷篩選 Chips
  const cities = Array.from(new Set(state.items.map((x) => x.city).filter(Boolean)));
  const chipsEl = document.getElementById("quickCityChips");
  if (cities.length > 1 && type !== "city") {
    chipsEl.innerHTML =
      `<button class="chip ${!state.filter.cityChip ? "active" : ""}" data-city-chip="">全部城市</button>` +
      cities
        .slice(0, 8)
        .map(
          (c) =>
            `<button class="chip ${state.filter.cityChip === c ? "active" : ""}" data-city-chip="${esc(c)}">${esc(c)}</button>`
        )
        .join("");
    chipsEl.querySelectorAll("[data-city-chip]").forEach((btn) => {
      btn.onclick = () => {
        state.filter.cityChip = btn.dataset.cityChip || null;
        renderAll();
      };
    });
  } else {
    chipsEl.innerHTML = "";
  }
}

function renderItems(filtered) {
  const container = document.getElementById("itemsContainer");
  const mapSection = document.getElementById("mapSection");

  if (state.viewMode === "map") {
    container.classList.add("hidden");
    mapSection.classList.remove("hidden");
    renderMapView(filtered, (id) => openDetailModal(id));
    return;
  }

  mapSection.classList.add("hidden");
  container.classList.remove("hidden");
  container.className = state.viewMode === "list" ? "cards-list" : "cards-masonry";

  if (!filtered.length) {
    container.innerHTML = `
      <div class="empty-state">
        <div style="font-size:40px;margin-bottom:8px;">🧳</div>
        <h3>這裡還沒有收藏卡片</h3>
        <p class="muted-text">點選左上角「＋ 新增收藏」，或直接按 Ctrl+V / Cmd+V 貼上網址或截圖，系統會自動分類並去重！</p>
      </div>`;
    return;
  }

  container.innerHTML = filtered
    .map((it) => {
      const cover = it.archivedImages?.[0]?.dataUrl;
      const icon = CATEGORY_ICONS[it.category] || "📌";
      const pay = it.placeInfo?.paymentMethods || it.souvenirInfo?.paymentMethods;
      const season = it.placeInfo?.seasonalNote || it.souvenirInfo?.seasonalNote;
      const loc = [it.country, it.city, it.area].filter(Boolean).join(" · ");
      const plainSummary = (it.detailedGuide || "").replace(/[#*>`\-]+/g, " ").replace(/\s+/g, " ").trim();

      return `
        <article class="item-card" data-item-id="${esc(it.id)}">
          <div class="card-cover-wrap">
            ${
              cover
                ? `<img class="card-cover" src="${cover}" alt="${esc(it.originalName || it.title)}" loading="lazy" />`
                : `<div class="card-cover-placeholder">${icon}</div>`
            }
            <div class="card-badges-overlay">
              <span class="pill pill-cat">${icon} ${esc(it.category)}</span>
              <div style="display:flex;gap:4px;flex-wrap:wrap;justify-content:flex-end;">
                ${it.completeness === "needs_supplement" ? `<span class="pill pill-warn">待補充</span>` : ""}
                ${it.subItems?.length ? `<span class="pill pill-sub">合輯 ${it.subItems.length} 項</span>` : ""}
              </div>
            </div>
          </div>
          <div class="card-body">
            <h3 class="card-title">${esc(it.title)}</h3>
            ${it.originalName ? `<div class="card-original-name">${esc(it.originalName)}</div>` : ""}
            <p class="card-summary">${esc(plainSummary)}</p>
            <div class="card-meta-tags">
              ${loc ? `<span class="meta-tag loc">📍 ${esc(loc)}</span>` : ""}
              ${pay ? `<span class="meta-tag pay">💳 ${esc(pay.slice(0, 18))}</span>` : ""}
              ${season ? `<span class="meta-tag season">🗓️ ${esc(season.slice(0, 18))}</span>` : ""}
              ${it.mergedSourceUrls?.length ? `<span class="meta-tag">🔗 已合併 ${it.mergedSourceUrls.length + 1} 來源</span>` : ""}
            </div>
          </div>
        </article>
      `;
    })
    .join("");

  container.querySelectorAll(".item-card").forEach((card) => {
    card.addEventListener("click", () => openDetailModal(card.dataset.itemId));
  });
}

function renderAll() {
  renderSidebar();
  const filtered = getFilteredItems();
  renderBannerAndChips(filtered);
  renderItems(filtered);
  updateSyncPill();
}

// =========================================================================
// 卡片詳情檢視 / 手動編輯 / 補件 / 合輯子項目一鍵拆分
// =========================================================================

function renderInlineMarkdown(escapedText) {
  return escapedText
    .replace(/`([^`\n]+)`/g, "<code>$1</code>")
    .replace(/\*\*([^*\n]+)\*\*/g, "<strong>$1</strong>")
    .replace(/(^|[^*])\*([^*\n]+)\*/g, "$1<em>$2</em>");
}

function renderMarkdown(md) {
  if (!md) return "";
  const lines = String(md).replace(/\r\n/g, "\n").split("\n");
  const out = [];
  let listTag = null;
  let para = [];

  const flushPara = () => {
    if (!para.length) return;
    out.push(`<p>${para.join("<br />")}</p>`);
    para = [];
  };
  const closeList = () => {
    if (!listTag) return;
    out.push(`</${listTag}>`);
    listTag = null;
  };

  for (const rawLine of lines) {
    const trimmed = rawLine.trim();
    if (!trimmed) {
      flushPara();
      closeList();
      continue;
    }
    if (/^(-{3,}|\*{3,})$/.test(trimmed)) {
      flushPara();
      closeList();
      out.push("<hr />");
      continue;
    }
    const headingMatch = trimmed.match(/^(#{1,4})\s+(.+)$/);
    if (headingMatch) {
      flushPara();
      closeList();
      const level = Math.min(4, Math.max(2, headingMatch[1].length));
      out.push(`<h${level}>${renderInlineMarkdown(esc(headingMatch[2]))}</h${level}>`);
      continue;
    }
    const ulMatch = trimmed.match(/^[-*•・]\s+(.+)$/);
    if (ulMatch) {
      flushPara();
      if (listTag !== "ul") {
        closeList();
        listTag = "ul";
        out.push("<ul>");
      }
      out.push(`<li>${renderInlineMarkdown(esc(ulMatch[1]))}</li>`);
      continue;
    }
    const olMatch = trimmed.match(/^\d+\.\s+(.+)$/);
    if (olMatch) {
      flushPara();
      if (listTag !== "ol") {
        closeList();
        listTag = "ol";
        out.push("<ol>");
      }
      out.push(`<li>${renderInlineMarkdown(esc(olMatch[1]))}</li>`);
      continue;
    }
    closeList();
    para.push(renderInlineMarkdown(esc(trimmed)));
  }

  flushPara();
  closeList();
  return out.join("");
}

function provenanceBadge(item, fieldKey) {
  const p = item.fieldProvenance?.[fieldKey];
  if (p === "verified_supplement") return `<span class="prov-tag verified">地圖查證補充</span>`;
  if (p === "user_edited") return `<span class="prov-tag">手動編輯</span>`;
  if (p === "original") return `<span class="prov-tag">原文整理</span>`;
  return "";
}

function openDetailModal(itemId, editMode = false) {
  const item = state.items.find((x) => x.id === itemId);
  if (!item) return;
  state.activeDetailId = itemId;
  state.detailEditMode = editMode;
  renderDetailModal(item);
  openModal("detailModal");
}

function renderDetailModal(item) {
  const host = document.getElementById("detailModalContent");
  if (state.detailEditMode) {
    renderDetailEditor(host, item);
    return;
  }

  const { googleUrl, appleUrl } = buildNavigationUrls(item);
  const p = item.placeInfo || {};
  const s = item.souvenirInfo || {};
  const r = item.recipeOrGuideInfo || {};

  const tiles = [];
  const addTile = (label, val, provKey = null) => {
    if (!val || (Array.isArray(val) && !val.length)) return;
    const textVal = Array.isArray(val) ? val.join("、") : val;
    tiles.push(`
      <div class="info-tile">
        <div class="info-tile-label"><span>${label}</span>${provKey ? provenanceBadge(item, provKey) : ""}</div>
        <div class="info-tile-val">${esc(textVal)}</div>
      </div>
    `);
  };

  addTile("📍 詳細地址", p.address, "address");
  addTile("🚉 交通／最近車站", p.nearestStation);
  addTile("⏰ 營業時間／開放時間", p.openingHours, "openingHours");
  addTile("🚫 公休日", p.closedDays);
  addTile("💴 預估價位／門票", p.priceRange || p.ticketPrice || s.priceAndTaxFree, "priceRange");
  addTile("💳 付款方式", p.paymentMethods || s.paymentMethods, "paymentMethods");
  addTile("🗓️ 適合季節／限定期間", p.seasonalNote || s.seasonalNote, "seasonalNote");
  addTile("📌 訂位／排隊提醒", p.reservationTip);
  addTile("⏱️ 建議停留時間", p.recommendedDuration);
  addTile("🍽️ 必點招牌", p.mustOrder);
  addTile("🏷️ 品牌／商品原名", s.brand);
  addTile("🛒 購買地點（市區／機場）", s.whereToBuy);
  addTile("✨ 口感與規格特色", s.flavorOrSpecs);
  addTile("🧳 保存期限與攜帶注意", s.shelfLifeAndCarryTip);

  const hasAddressOrCoord = Boolean(p.address || p.latitude != null || s.whereToBuy);

  host.innerHTML = `
    <div class="modal-header">
      <div style="min-width:0;">
        <div style="display:flex;gap:6px;flex-wrap:wrap;align-items:center;margin-bottom:6px;">
          <span class="meta-tag">${CATEGORY_ICONS[item.category] || "📌"} ${esc(item.category)}</span>
          ${item.country || item.city ? `<span class="meta-tag loc">📍 ${esc([item.country, item.city, item.area].filter(Boolean).join(" · "))}</span>` : ""}
          ${item.completeness === "needs_supplement" ? `<span class="pill pill-warn">待補充資料</span>` : `<span class="prov-tag">防失效已封存</span>`}
          ${item.aiProviderUsed ? `<span class="muted-text small">引擎：${esc(item.aiProviderUsed)}</span>` : ""}
        </div>
        <h2>${esc(item.title)}</h2>
        ${
          item.originalName
            ? `<div style="display:flex;align-items:center;gap:8px;margin-top:4px;flex-wrap:wrap;">
                <span class="card-original-name" style="font-size:14px;margin:0;">原文名稱：${esc(item.originalName)}</span>
                <button type="button" class="tiny-link-btn" id="copyOrigNameBtn">📋 複製原文</button>
              </div>`
            : ""
        }
      </div>
      <div style="display:flex;gap:6px;flex-shrink:0;">
        <button class="btn-soft" id="enterEditBtn">✏️ 編輯</button>
        <button class="icon-btn" id="closeDetailBtn">✕</button>
      </div>
    </div>

    <div class="modal-body">
      ${
        item.archivedImages?.length
          ? `<div>
              <div class="muted-text small" style="margin-bottom:6px;">📷 封存原圖（完整保留原照片與原字，不強制改圖翻譯，原網址失效也不破圖）</div>
              <div class="detail-gallery">
                ${item.archivedImages
                  .map(
                    (img) => `<div class="detail-photo-card">
                      <img src="${img.dataUrl}" alt="${esc(img.caption || item.originalName || item.title)}" />
                      <div class="detail-photo-caption">${esc(img.caption || img.fileName)}</div>
                    </div>`
                  )
                  .join("")}
              </div>
            </div>`
          : ""
      }

      ${
        item.completeness === "needs_supplement"
          ? `<div class="supplement-callout">
              <div><strong>📝 此卡片目前標記為「待補充」</strong></div>
              <div class="small">${esc(item.supplementReason || "原連結受限未能取得完整內容，可補貼文字或截圖讓 AI 重新補全介紹。")}</div>
              <textarea id="supplementTextInput" rows="3" placeholder="貼上貼文說明、店名、地址、價位或心得..."></textarea>
              <div style="display:flex;gap:8px;align-items:center;flex-wrap:wrap;">
                <label class="btn-soft file-btn">📷 補傳截圖（可多選）<input type="file" id="supplementFileInput" accept="image/*" multiple hidden /></label>
                <span id="supplementFileCount" class="muted-text small">未選取新圖片</span>
                <button type="button" class="btn-primary" id="runSupplementBtn">✨ 立即補件並重新整理</button>
              </div>
            </div>`
          : ""
      }

      ${
        hasAddressOrCoord
          ? `<div style="display:flex;gap:8px;flex-wrap:wrap;align-items:center;">
              <a class="btn-primary" style="text-decoration:none;" href="${googleUrl}" target="_blank" rel="noopener">🧭 Google Maps 導航</a>
              <a class="btn-soft" style="text-decoration:none;" href="${appleUrl}" target="_blank" rel="noopener">🗺️ Apple Maps 導航</a>
              ${
                p.latitude == null
                  ? `<button type="button" class="btn-soft" id="manualGeocodeBtn">📍 免費查證地圖座標</button>`
                  : `<span class="muted-text small">座標：${Number(p.latitude).toFixed(4)}, ${Number(p.longitude).toFixed(4)}</span>`
              }
            </div>`
          : ""
      }

      ${tiles.length ? `<div class="structured-grid">${tiles.join("")}</div>` : ""}

      <div>
        <h3 style="margin:0 0 8px;font-size:15.5px;">📖 完整詳盡中文介紹（防失效獨立閱讀版）</h3>
        <div class="guide-article">${renderMarkdown(item.detailedGuide)}</div>
      </div>

      ${
        item.highlights?.length || item.warnings?.length
          ? `<div class="two-col">
              ${
                item.highlights?.length
                  ? `<div class="info-tile">
                      <div class="info-tile-label">✨ 核心亮點／必點必買</div>
                      <ul style="margin:6px 0 0;padding-left:18px;font-size:13.5px;">
                        ${item.highlights.map((h) => `<li>${esc(h)}</li>`).join("")}
                      </ul>
                    </div>`
                  : ""
              }
              ${
                item.warnings?.length
                  ? `<div class="info-tile" style="border-color:var(--amber);">
                      <div class="info-tile-label" style="color:var(--amber);">⚠️ 注意事項與避雷提醒</div>
                      <ul style="margin:6px 0 0;padding-left:18px;font-size:13.5px;">
                        ${item.warnings.map((w) => `<li>${esc(w)}</li>`).join("")}
                      </ul>
                    </div>`
                  : ""
              }
            </div>`
          : ""
      }

      ${
        r.ingredients?.length || r.steps?.length || r.actionItems?.length
          ? `<div class="info-tile">
              <div class="info-tile-label">📋 步驟／清單整理</div>
              ${r.ingredients?.length ? `<p class="small"><strong>食材：</strong>${esc(r.ingredients.join("、"))}</p>` : ""}
              ${r.steps?.length ? `<ol style="padding-left:18px;font-size:13.5px;">${r.steps.map((st) => `<li>${esc(st)}</li>`).join("")}</ol>` : ""}
              ${r.actionItems?.length ? `<ul style="padding-left:18px;font-size:13.5px;">${r.actionItems.map((ac) => `<li>${esc(ac)}</li>`).join("")}</ul>` : ""}
            </div>`
          : ""
      }

      ${
        item.subItems?.length
          ? `<div class="subitems-box">
              <h3 style="margin:0;font-size:15.5px;">📚 合輯拆解子項目（共 ${item.subItems.length} 項・可勾選或一鍵獨立成卡片）</h3>
              ${item.subItems
                .map(
                  (sub) => `<div class="subitem-row">
                    <div class="subitem-main">
                      <input type="checkbox" data-toggle-sub="${esc(sub.id)}" ${sub.checked ? "checked" : ""} style="margin-top:4px;" />
                      <div>
                        <div class="subitem-title ${sub.checked ? "checked" : ""}">
                          ${esc(sub.title)}
                          ${sub.originalName ? `<span class="muted-text small" style="margin-left:6px;">${esc(sub.originalName)}</span>` : ""}
                        </div>
                        <div class="muted-text small" style="margin-top:3px;">${esc(sub.summary)}</div>
                        <div class="card-meta-tags" style="margin-top:6px;">
                          <span class="meta-tag">${esc(sub.category)}</span>
                          ${sub.location ? `<span class="meta-tag loc">📍 ${esc(sub.location)}</span>` : ""}
                          ${sub.price ? `<span class="meta-tag">💴 ${esc(sub.price)}</span>` : ""}
                          ${sub.paymentMethods ? `<span class="meta-tag pay">💳 ${esc(sub.paymentMethods)}</span>` : ""}
                          ${sub.seasonalNote ? `<span class="meta-tag season">🗓️ ${esc(sub.seasonalNote)}</span>` : ""}
                        </div>
                      </div>
                    </div>
                    <button type="button" class="btn-soft" data-promote-sub="${esc(sub.id)}">
                      ${sub.promotedItemId ? "↗️ 開啟獨立卡片" : "✨ 獨立成卡片"}
                    </button>
                  </div>`
                )
                .join("")}
            </div>`
          : ""
      }

      ${
        item.rawArchiveText
          ? `<details class="raw-details">
              <summary>🗄️ 展開原始貼文內文／YouTube 字幕備份（原網址掛掉也能回頭查證）</summary>
              <div class="raw-archive-pre">${esc(item.rawArchiveText)}</div>
            </details>`
          : ""
      }

      ${
        item.sourceUrl || item.mergedSourceUrls?.length
          ? `<div class="info-tile">
              <div class="info-tile-label">🔗 原始來源參考連結</div>
              <div style="display:flex;flex-direction:column;gap:4px;font-size:13px;">
                ${item.sourceUrl ? `<a href="${esc(item.sourceUrl)}" target="_blank" rel="noopener" style="color:var(--accent);word-break:break-all;">${esc(item.sourceUrl)}</a>` : ""}
                ${(item.mergedSourceUrls || [])
                  .map(
                    (u) => `<a href="${esc(u)}" target="_blank" rel="noopener" style="color:var(--indigo);word-break:break-all;">（已去重合併）${esc(u)}</a>`
                  )
                  .join("")}
              </div>
            </div>`
          : ""
      }
    </div>

    <div class="modal-footer" style="justify-content:space-between;">
      <button type="button" class="btn-danger-soft" id="deleteDetailBtn">🗑️ 刪除此卡片</button>
      <button type="button" class="btn-soft" id="footerCloseDetailBtn">關閉</button>
    </div>
  `;

  host.querySelector("#closeDetailBtn").onclick = () => closeModal("detailModal");
  host.querySelector("#footerCloseDetailBtn").onclick = () => closeModal("detailModal");
  host.querySelector("#enterEditBtn").onclick = () => {
    state.detailEditMode = true;
    renderDetailModal(item);
  };
  host.querySelector("#deleteDetailBtn").onclick = async () => {
    if (!confirm(`確定要刪除「${item.title}」嗎？`)) return;
    state.items = state.items.filter((x) => x.id !== item.id);
    await persistState();
    closeModal("detailModal");
    renderAll();
    showToast("已刪除收藏卡片");
  };

  const copyOrigBtn = host.querySelector("#copyOrigNameBtn");
  if (copyOrigBtn) {
    copyOrigBtn.onclick = async () => {
      try {
        await navigator.clipboard.writeText(item.originalName);
        showToast(`已複製原文名稱：${item.originalName}`, "sage");
      } catch {
        showToast("無法存取剪貼簿，請手動選取複製");
      }
    };
  }

  const geoBtn = host.querySelector("#manualGeocodeBtn");
  if (geoBtn) {
    geoBtn.onclick = async () => {
      geoBtn.disabled = true;
      geoBtn.textContent = "查詢中...";
      try {
        const res = await lookupGeocode(
          state.settings,
          item.placeInfo?.address || item.originalName || item.title,
          item.city,
          item.country
        );
        if (res.found && res.result) {
          item.placeInfo = { ...(item.placeInfo || {}), latitude: res.result.latitude, longitude: res.result.longitude };
          if (!item.placeInfo.address) item.placeInfo.address = res.result.address;
          item.fieldProvenance = { ...(item.fieldProvenance || {}), coordinates: "verified_supplement" };
          item.updatedAt = new Date().toISOString();
          await persistState();
          renderDetailModal(item);
          renderAll();
          showToast("已免費查證並補上地圖座標！", "sage");
        } else {
          showToast("OpenStreetMap 暫查無精確座標，建議手動補充更完整地址");
        }
      } catch (err) {
        showToast(err.message);
      } finally {
        geoBtn.disabled = false;
      }
    };
  }

  // 合輯子項目勾選與一鍵獨立成卡片
  host.querySelectorAll("[data-toggle-sub]").forEach((cb) => {
    cb.onchange = async () => {
      const sub = item.subItems.find((s) => s.id === cb.dataset.toggleSub);
      if (!sub) return;
      sub.checked = cb.checked;
      item.updatedAt = new Date().toISOString();
      await persistState();
      renderDetailModal(item);
    };
  });

  host.querySelectorAll("[data-promote-sub]").forEach((btn) => {
    btn.onclick = async () => {
      const subId = btn.dataset.promoteSub;
      const sub = item.subItems.find((s) => s.id === subId);
      if (!sub) return;
      if (sub.promotedItemId && state.items.some((x) => x.id === sub.promotedItemId)) {
        openDetailModal(sub.promotedItemId);
        return;
      }
      btn.disabled = true;
      btn.textContent = "轉換中...";
      try {
        const promoted = await promoteSubItem(state.settings, item, subId);
        const res = insertOrDeduplicate(state.items, promoted);
        state.items = res.items;
        sub.promotedItemId = res.mergedInto.id;
        item.updatedAt = new Date().toISOString();
        await persistState();
        renderAll();
        if (res.wasDuplicate) {
          showToast(`偵測到已收藏過「${res.mergedInto.title}」（${res.reason}），已自動合併保留一份！`, "accent");
        } else {
          showToast(`已將「${promoted.title}」獨立成專屬卡片！`, "sage");
        }
        renderDetailModal(item);
      } catch (err) {
        showToast(`獨立卡片失敗：${err.message}`);
        btn.disabled = false;
        btn.textContent = "✨ 獨立成卡片";
      }
    };
  });

  // 待補充補件事件
  const supFileInput = host.querySelector("#supplementFileInput");
  let pendingSupImages = [];
  if (supFileInput) {
    supFileInput.onchange = async () => {
      pendingSupImages = await readFilesAsImageInputs(supFileInput.files);
      host.querySelector("#supplementFileCount").textContent = `已選取 ${pendingSupImages.length} 張新截圖`;
    };
  }
  const runSupBtn = host.querySelector("#runSupplementBtn");
  if (runSupBtn) {
    runSupBtn.onclick = async () => {
      const addText = host.querySelector("#supplementTextInput").value.trim();
      if (!addText && !pendingSupImages.length) {
        showToast("請至少輸入補充文字或上傳截圖");
        return;
      }
      runSupBtn.disabled = true;
      runSupBtn.textContent = "AI 補件整理中...";
      try {
        const res = await supplementItem(state.settings, item, addText, pendingSupImages);
        const idx = state.items.findIndex((x) => x.id === item.id);
        if (idx !== -1) state.items[idx] = res.item;
        // 補件取得正確店名後同步觸發去重，避免與既有卡片撞名重複
        const dedup = deduplicateLibrary(state.items);
        state.items = dedup.items;
        await persistState();
        renderAll();
        const stillThere = state.items.find((x) => x.id === res.item.id) || state.items[0];
        if (dedup.removed.length) {
          showToast(`補件完成！同時偵測到重複收藏並已自動合併只留一份。`, "accent");
        } else {
          showToast("補件成功！防失效詳盡介紹已補齊。", "sage");
        }
        if (stillThere) renderDetailModal(stillThere);
      } catch (err) {
        showToast(`補件失敗：${err.message}`);
        runSupBtn.disabled = false;
        runSupBtn.textContent = "✨ 立即補件並重新整理";
      }
    };
  }
}

function renderDetailEditor(host, item) {
  const p = item.placeInfo || {};
  const s = item.souvenirInfo || {};
  const prevAddr = (p.address || s.whereToBuy || "").trim();
  const prevHours = (p.openingHours || "").trim();
  const prevPay = (p.paymentMethods || s.paymentMethods || "").trim();
  const prevSeason = (p.seasonalNote || s.seasonalNote || "").trim();
  const prevPrice = (p.priceRange || s.priceAndTaxFree || "").trim();
  const catOptions = Array.from(new Set([...state.categories, item.category]))
    .map((c) => `<option value="${esc(c)}" ${c === item.category ? "selected" : ""}>${esc(c)}</option>`)
    .join("");
  const colChecks = state.collections
    .map(
      (c) => `<label class="checkbox-row" style="padding:0;">
        <input type="checkbox" name="editCols" value="${esc(c.id)}" ${(item.collectionIds || []).includes(c.id) ? "checked" : ""} />
        <span>${esc(c.icon || "📁")} ${esc(c.name)}</span>
      </label>`
    )
    .join("");

  host.innerHTML = `
    <div class="modal-header">
      <h2>✏️ 手動編輯卡片內容</h2>
      <button class="icon-btn" id="cancelEditTopBtn">✕</button>
    </div>
    <form id="detailEditForm" class="modal-body">
      <div class="two-col">
        <div class="field-group">
          <label>繁體中文標題</label>
          <input type="text" name="title" value="${esc(item.title)}" required />
        </div>
        <div class="field-group">
          <label>原文店名／商品原名（保留原字不硬翻）</label>
          <input type="text" name="originalName" value="${esc(item.originalName || "")}" />
        </div>
      </div>
      <div class="two-col">
        <div class="field-group">
          <label>主分類</label>
          <select name="category">${catOptions}</select>
        </div>
        <div class="field-group">
          <label>國家 / 城市 / 商圈（以逗號分隔）</label>
          <input type="text" name="geoTriplet" value="${esc([item.country, item.city, item.area].filter(Boolean).join(", "))}" placeholder="日本, 東京, 銀座" />
        </div>
      </div>
      <div class="two-col">
        <div class="field-group">
          <label>詳細地址 / 購買地點</label>
          <input type="text" name="address" value="${esc(p.address || s.whereToBuy || "")}" />
        </div>
        <div class="field-group">
          <label>營業時間 / 開放時間</label>
          <input type="text" name="openingHours" value="${esc(p.openingHours || "")}" />
        </div>
      </div>
      <div class="two-col">
        <div class="field-group">
          <label>付款方式（現金／刷卡／電子支付）</label>
          <input type="text" name="paymentMethods" value="${esc(p.paymentMethods || s.paymentMethods || "")}" />
        </div>
        <div class="field-group">
          <label>適合季節／限定期間</label>
          <input type="text" name="seasonalNote" value="${esc(p.seasonalNote || s.seasonalNote || "")}" />
        </div>
      </div>
      <div class="two-col">
        <div class="field-group">
          <label>預估價位 / 退稅資訊</label>
          <input type="text" name="priceRange" value="${esc(p.priceRange || s.priceAndTaxFree || "")}" />
        </div>
        <div class="field-group">
          <label>保存期限與攜帶注意 / 訂位排隊提醒</label>
          <input type="text" name="extraTip" value="${esc(s.shelfLifeAndCarryTip || p.reservationTip || "")}" />
        </div>
      </div>
      ${colChecks ? `<div class="field-group"><label>所屬行程資料夾</label><div style="display:flex;gap:14px;flex-wrap:wrap;">${colChecks}</div></div>` : ""}
      <div class="field-group">
        <label>完整詳盡中文介紹（防失效長文）</label>
        <textarea name="detailedGuide" rows="8">${esc(item.detailedGuide)}</textarea>
      </div>
      <div class="field-group">
        <label>核心亮點（一行一項）</label>
        <textarea name="highlights" rows="3">${esc((item.highlights || []).join("\n"))}</textarea>
      </div>
      <div class="field-group">
        <label>注意事項／避雷提醒（一行一項）</label>
        <textarea name="warnings" rows="2">${esc((item.warnings || []).join("\n"))}</textarea>
      </div>
      <div class="modal-footer">
        <button type="button" class="btn-soft" id="cancelEditBtn">取消</button>
        <button type="submit" class="btn-primary">💾 儲存修改</button>
      </div>
    </form>
  `;

  const cancel = () => {
    state.detailEditMode = false;
    renderDetailModal(item);
  };
  host.querySelector("#cancelEditTopBtn").onclick = cancel;
  host.querySelector("#cancelEditBtn").onclick = cancel;
  host.querySelector("#detailEditForm").onsubmit = async (e) => {
    e.preventDefault();
    const fd = new FormData(e.target);
    item.title = fd.get("title").trim() || item.title;
    item.originalName = fd.get("originalName").trim() || null;
    item.category = fd.get("category");
    const geoParts = fd.get("geoTriplet").split(/[,，]/).map((x) => x.trim()).filter(Boolean);
    item.country = geoParts[0] || null;
    item.city = geoParts[1] || null;
    item.area = geoParts[2] || null;
    item.collectionIds = fd.getAll("editCols");
    item.detailedGuide = fd.get("detailedGuide").trim();
    item.highlights = fd.get("highlights").split("\n").map((x) => x.trim()).filter(Boolean);
    item.warnings = fd.get("warnings").split("\n").map((x) => x.trim()).filter(Boolean);

    const addr = fd.get("address").trim() || null;
    const hours = fd.get("openingHours").trim() || null;
    const pay = fd.get("paymentMethods").trim() || null;
    const season = fd.get("seasonalNote").trim() || null;
    const price = fd.get("priceRange").trim() || null;
    const tip = fd.get("extraTip").trim() || null;

    if (item.category === "伴手禮購物") {
      item.souvenirInfo = {
        ...(item.souvenirInfo || {}),
        whereToBuy: addr,
        paymentMethods: pay,
        seasonalNote: season,
        priceAndTaxFree: price,
        shelfLifeAndCarryTip: tip,
      };
      if (addr) {
        item.placeInfo = { ...(item.placeInfo || {}), address: addr, openingHours: hours, paymentMethods: pay, seasonalNote: season };
      }
    } else {
      item.placeInfo = {
        ...(item.placeInfo || {}),
        address: addr,
        openingHours: hours,
        paymentMethods: pay,
        seasonalNote: season,
        priceRange: price,
        reservationTip: tip,
      };
    }

    const nextProv = { ...(item.fieldProvenance || {}) };
    const updateProv = (key, prevVal, nextVal) => {
      const nextStr = (nextVal || "").trim();
      if (nextStr !== prevVal) {
        if (nextStr) {
          nextProv[key] = "user_edited";
        } else {
          delete nextProv[key];
        }
      }
    };
    updateProv("address", prevAddr, addr);
    updateProv("openingHours", prevHours, hours);
    updateProv("paymentMethods", prevPay, pay);
    updateProv("seasonalNote", prevSeason, season);
    updateProv("priceRange", prevPrice, price);
    item.fieldProvenance = nextProv;
    item.completeness = "complete";
    item.supplementReason = null;
    item.updatedAt = new Date().toISOString();

    await persistState();
    state.detailEditMode = false;
    renderAll();
    renderDetailModal(item);
    showToast("卡片內容已儲存！", "sage");
  };
}

// =========================================================================
// 新增收藏（網址／剪貼簿貼上／多圖截圖上傳／從媒體分享 URL 進入）
// =========================================================================

async function readFilesAsImageInputs(fileList) {
  const results = [];
  for (const file of Array.from(fileList || [])) {
    if (!file.type.startsWith("image/")) continue;
    const dataUrl = await new Promise((resolve) => {
      const reader = new FileReader();
      reader.onload = () => resolve(reader.result);
      reader.readAsDataURL(file);
    });
    results.push({ fileName: file.name || "screenshot.jpg", mimeType: file.type || "image/jpeg", dataUrl });
  }
  return results;
}

function renderIngestPreviews() {
  const grid = document.getElementById("ingestPreviewGrid");
  grid.innerHTML = state.ingestImages
    .map(
      (img, idx) => `<div class="preview-thumb">
        <img src="${img.dataUrl}" alt="${esc(img.fileName)}" />
        <button type="button" data-remove-img="${idx}" title="移除圖片">✕</button>
      </div>`
    )
    .join("");
  grid.querySelectorAll("[data-remove-img]").forEach((btn) => {
    btn.onclick = () => {
      state.ingestImages.splice(Number(btn.dataset.removeImg), 1);
      renderIngestPreviews();
    };
  });
}

function openIngestModal(prefill = {}) {
  if (prefill.url) document.getElementById("ingestUrl").value = prefill.url;
  if (prefill.text) document.getElementById("ingestText").value = prefill.text;
  if (prefill.images?.length) {
    state.ingestImages.push(...prefill.images);
    renderIngestPreviews();
  }
  openModal("ingestModal");
}

function setupIngestModal() {
  const dropzone = document.getElementById("ingestDropzone");
  const fileInput = document.getElementById("ingestFiles");

  dropzone.onclick = () => fileInput.click();
  fileInput.onchange = async () => {
    const imgs = await readFilesAsImageInputs(fileInput.files);
    state.ingestImages.push(...imgs);
    renderIngestPreviews();
    fileInput.value = "";
  };

  dropzone.ondragover = (e) => {
    e.preventDefault();
    dropzone.classList.add("dragover");
  };
  dropzone.ondragleave = () => dropzone.classList.remove("dragover");
  dropzone.ondrop = async (e) => {
    e.preventDefault();
    dropzone.classList.remove("dragover");
    const imgs = await readFilesAsImageInputs(e.dataTransfer.files);
    state.ingestImages.push(...imgs);
    renderIngestPreviews();
  };

  document.getElementById("pasteUrlBtn").onclick = async () => {
    try {
      const txt = await navigator.clipboard.readText();
      if (txt && txt.trim().startsWith("http")) {
        document.getElementById("ingestUrl").value = txt.trim();
        showToast("已貼上剪貼簿網址", "sage");
      } else if (txt && txt.trim()) {
        document.getElementById("ingestText").value = txt.trim();
        showToast("剪貼簿為文字內容，已貼到內文欄", "sage");
      } else {
        showToast("剪貼簿目前沒有文字內容");
      }
    } catch {
      showToast("瀏覽器未授權讀取剪貼簿，請直接按 Ctrl+V / Cmd+V 貼上");
    }
  };

  document.getElementById("ingestForm").onsubmit = async (e) => {
    e.preventDefault();
    const url = document.getElementById("ingestUrl").value.trim() || null;
    const pastedText = document.getElementById("ingestText").value.trim() || null;
    const colId = document.getElementById("ingestCollection").value;
    const enableGeocode = document.getElementById("ingestGeocode").checked;

    if (!url && !pastedText && !state.ingestImages.length) {
      showToast("請至少輸入網址、貼上文字或上傳截圖圖片！");
      return;
    }

    const submitBtn = document.getElementById("ingestSubmitBtn");
    submitBtn.disabled = true;
    submitBtn.textContent = "✨ 抓取與 AI 分類封存中...";

    try {
      const res = await ingestContent(state.settings, {
        url,
        pastedText,
        images: state.ingestImages,
        collectionIds: colId ? [colId] : [],
        enableGeocode,
      });

      const dedupRes = insertOrDeduplicate(state.items, res.item);
      state.items = dedupRes.items;
      await persistState();

      // 重置表單
      e.target.reset();
      state.ingestImages = [];
      renderIngestPreviews();
      closeModal("ingestModal");
      renderAll();

      if (dedupRes.wasDuplicate) {
        showToast(
          `偵測到重複收藏「${dedupRes.mergedInto.title}」（${dedupRes.reason}），已自動合併細節並刪除重複項，僅保留一份！`,
          "accent"
        );
      } else if (res.warning) {
        showToast(res.warning, "accent");
      } else {
        showToast(`已分類至「${res.item.category}」並完成防失效封存！`, "sage");
      }
      openDetailModal(dedupRes.mergedInto.id);
    } catch (err) {
      showToast(`新增失敗：${err.message}`);
    } finally {
      submitBtn.disabled = false;
      submitBtn.textContent = "✨ AI 自動分類並封存";
    }
  };
}

// =========================================================================
// 設定彈窗（多雲端空間切換 + 多供應商 AI Key + 電腦一鍵收藏書籤）
// =========================================================================

function renderStorageFields(provider) {
  const st = state.settings.storage;
  const host = document.getElementById("storageProviderFields");

  if (provider === "google_drive") {
    host.innerHTML = `
      <div class="two-col">
        <div class="field-group">
          <label>Google OAuth Client ID（Web 應用程式）</label>
          <input type="text" id="cfgGoogleClientId" value="${esc(st.googleClientId)}" placeholder="xxxx.apps.googleusercontent.com" />
        </div>
        <div class="field-group">
          <label>Google Drive 專屬同步資料夾名稱</label>
          <input type="text" id="cfgFolderName" value="${esc(st.folderName || "Collist")}" />
        </div>
      </div>
      <div class="muted-text small">預設方案：會在你的 Google Drive 建立專屬資料夾儲存 library.json 與封存圖片，iOS 與電腦自動互通。</div>
    `;
  } else if (provider === "icloud") {
    host.innerHTML = `
      <div class="two-col">
        <div class="field-group">
          <label>CloudKit Container ID</label>
          <input type="text" id="cfgIcloudContainer" value="${esc(st.icloudContainerId)}" placeholder="iCloud.com.yourname.luzang" />
        </div>
        <div class="field-group">
          <label>CloudKit Web API Token</label>
          <input type="password" id="cfgIcloudToken" value="${esc(st.icloudApiToken)}" placeholder="填入 Apple CloudKit Dashboard Token" />
        </div>
      </div>
      <div class="muted-text small">註：iPhone 原生 App 可直接使用 iCloud Drive 免填 Token；電腦瀏覽器透過 CloudKit JS 同步需 Apple 開發者帳號配置。</div>
    `;
  } else if (provider === "webdav") {
    host.innerHTML = `
      <div class="two-col">
        <div class="field-group">
          <label>WebDAV 伺服器網址（NAS / Nextcloud / pCloud / Koofr）</label>
          <input type="url" id="cfgWebdavUrl" value="${esc(st.webdavUrl)}" placeholder="https://my-nas.example/dav" />
        </div>
        <div class="field-group">
          <label>同步資料夾名稱</label>
          <input type="text" id="cfgFolderName" value="${esc(st.folderName || "Collist")}" />
        </div>
      </div>
      <div class="two-col">
        <div class="field-group">
          <label>帳號</label>
          <input type="text" id="cfgWebdavUser" value="${esc(st.webdavUsername)}" />
        </div>
        <div class="field-group">
          <label>密碼／應用程式專用密碼</label>
          <input type="password" id="cfgWebdavPass" value="${esc(st.webdavPassword)}" />
        </div>
      </div>
    `;
  } else if (provider === "dropbox") {
    host.innerHTML = `
      <div class="two-col">
        <div class="field-group">
          <label>Dropbox Access Token</label>
          <input type="password" id="cfgDropboxToken" value="${esc(st.dropboxToken)}" placeholder="sl.xxxx..." />
        </div>
        <div class="field-group">
          <label>Dropbox 資料夾名稱</label>
          <input type="text" id="cfgFolderName" value="${esc(st.folderName || "Collist")}" />
        </div>
      </div>
    `;
  } else if (provider === "onedrive") {
    host.innerHTML = `
      <div class="two-col">
        <div class="field-group">
          <label>Microsoft Graph Access Token</label>
          <input type="password" id="cfgOnedriveToken" value="${esc(st.onedriveToken)}" placeholder="eyJ0eXAi..." />
        </div>
        <div class="field-group">
          <label>OneDrive 資料夾名稱</label>
          <input type="text" id="cfgFolderName" value="${esc(st.folderName || "Collist")}" />
        </div>
      </div>
    `;
  } else if (provider === "custom_rest") {
    host.innerHTML = `
      <div class="two-col">
        <div class="field-group">
          <label>自訂儲存端點 URL（支援 GET / PUT JSON）</label>
          <input type="url" id="cfgCustomRestUrl" value="${esc(st.customRestUrl)}" placeholder="https://storage.example/luzang-library.json" />
        </div>
        <div class="field-group">
          <label>Bearer Token（可選）</label>
          <input type="password" id="cfgCustomRestToken" value="${esc(st.customRestToken)}" />
        </div>
      </div>
    `;
  } else {
    host.innerHTML = `<div class="muted-text small">資料只保存在本機瀏覽器 IndexedDB，可隨時使用下方「匯出／匯入 JSON 備份」跨機搬移。</div>`;
  }
}

function renderAiFields(provider) {
  const ai = state.settings.ai;
  const host = document.getElementById("aiProviderFields");

  if (provider === "free") {
    host.innerHTML = `<div class="muted-text small">免設定任何 API Key！電腦端使用免費結構化整理＋OpenStreetMap 地點查證；iPhone 原生 App 自動呼叫本機免費 Apple Foundation Models＋Vision OCR＋MapKit。</div>`;
    return;
  }

  const defaultModels = {
    gemini: "gemini-3.6-flash",
    openai: "gpt-4o-mini",
    claude: "claude-3-5-haiku-latest",
    custom: "llama3.2-vision",
  };
  const keyPlaceholders = {
    gemini: "AIza...（Google AI Studio 免卡申請）",
    openai: "sk-...（OpenAI Platform）",
    claude: "sk-ant-...（Anthropic Console）",
    custom: "本機 Ollama 可留空，OpenRouter／Groq 填 Key",
  };

  host.innerHTML = `
    <div class="two-col">
      <div class="field-group">
        <label>API Key（僅存於本機，絕不上傳雲端）</label>
        <input type="password" id="cfgAiKey" value="${esc(ai.apiKey)}" placeholder="${keyPlaceholders[provider]}" />
      </div>
      <div class="field-group">
        <label>模型名稱（可自由指定最新版型號）</label>
        <input type="text" id="cfgAiModel" value="${esc(ai.model || defaultModels[provider])}" placeholder="${defaultModels[provider]}" />
      </div>
    </div>
    ${
      provider === "custom"
        ? `<div class="field-group">
            <label>OpenAI 相容端點 Base URL</label>
            <input type="url" id="cfgAiBaseUrl" value="${esc(ai.baseUrl)}" placeholder="http://localhost:11434/v1 或 https://openrouter.ai/api/v1" />
          </div>`
        : ""
    }
  `;
}

function collectSettingsFromModal() {
  const st = { ...state.settings.storage };
  st.provider = document.getElementById("storageProviderSelect").value;
  const val = (id) => document.getElementById(id)?.value?.trim() ?? null;
  if (val("cfgFolderName") !== null) st.folderName = val("cfgFolderName") || "Collist";
  if (val("cfgGoogleClientId") !== null) st.googleClientId = val("cfgGoogleClientId");
  if (val("cfgIcloudContainer") !== null) st.icloudContainerId = val("cfgIcloudContainer");
  if (val("cfgIcloudToken") !== null) st.icloudApiToken = val("cfgIcloudToken");
  if (val("cfgWebdavUrl") !== null) st.webdavUrl = val("cfgWebdavUrl");
  if (val("cfgWebdavUser") !== null) st.webdavUsername = val("cfgWebdavUser");
  if (val("cfgWebdavPass") !== null) st.webdavPassword = val("cfgWebdavPass");
  if (val("cfgDropboxToken") !== null) st.dropboxToken = val("cfgDropboxToken");
  if (val("cfgOnedriveToken") !== null) st.onedriveToken = val("cfgOnedriveToken");
  if (val("cfgCustomRestUrl") !== null) st.customRestUrl = val("cfgCustomRestUrl");
  if (val("cfgCustomRestToken") !== null) st.customRestToken = val("cfgCustomRestToken");

  const ai = { ...state.settings.ai };
  ai.provider = document.getElementById("aiProviderSelect").value;
  if (val("cfgAiKey") !== null) ai.apiKey = val("cfgAiKey");
  if (val("cfgAiModel") !== null) ai.model = val("cfgAiModel");
  if (val("cfgAiBaseUrl") !== null) ai.baseUrl = val("cfgAiBaseUrl");

  state.settings = {
    ...state.settings,
    backendUrl: document.getElementById("backendUrlInput").value.trim(),
    storage: st,
    ai,
  };
  saveLocalSettings(state.settings);
}

function openSettingsModal() {
  const sp = document.getElementById("storageProviderSelect");
  const ap = document.getElementById("aiProviderSelect");
  sp.value = state.settings.storage.provider || "google_drive";
  ap.value = state.settings.ai.provider || "free";
  document.getElementById("backendUrlInput").value = state.settings.backendUrl || "";
  const bm = document.getElementById("bookmarkletLink");
  if (bm) {
    const origin = window.location.origin;
    bm.href = `javascript:(function(){var u=encodeURIComponent(location.href);var t=encodeURIComponent(window.getSelection?String(window.getSelection()):'');window.open('${origin}/?shareUrl='+u+'&shareText='+t,'_blank');})();`;
  }
  renderStorageFields(sp.value);
  renderAiFields(ap.value);
  openModal("settingsModal");
}

async function performSync() {
  updateSyncPill("同步中...", "syncing");
  try {
    const localBundle = {
      schemaVersion: 1,
      updatedAt: new Date().toISOString(),
      items: state.items,
      collections: state.collections,
      categories: state.categories,
    };
    const res = await runCloudSync(state.settings, localBundle);
    state.items = res.bundle.items;
    state.collections = res.bundle.collections;
    state.categories = res.bundle.categories.length ? res.bundle.categories : [...DEFAULT_CATEGORIES];
    await persistState();
    state.syncConnected = true;
    renderAll();
    const extra = res.dedupRemovedCount ? `（並自動去重刪除 ${res.dedupRemovedCount} 筆重複項目）` : "";
    showToast(`${res.message}${extra}`, "sage");
  } catch (err) {
    state.syncConnected = false;
    updateSyncPill();
    showToast(err.message, "accent");
  }
}

function setupGlobalEvents() {
  document.querySelectorAll("[data-close-modal]").forEach((btn) => {
    btn.onclick = () => closeModal(btn.dataset.closeModal);
  });

  document.querySelectorAll(".modal-backdrop").forEach((bd) => {
    bd.addEventListener("click", (e) => {
      if (e.target === bd) bd.classList.add("hidden");
    });
  });

  document.getElementById("openIngestBtn").onclick = () => openIngestModal();
  document.getElementById("openSettingsBtn").onclick = () => openSettingsModal();
  document.getElementById("syncStatusPill").onclick = () => openSettingsModal();

  document.getElementById("openSidebarBtn").onclick = () =>
    document.getElementById("sidebar").classList.add("open");
  document.getElementById("closeSidebarBtn").onclick = () =>
    document.getElementById("sidebar").classList.remove("open");

  document.getElementById("themeToggleBtn").onclick = () => {
    state.settings.theme = state.settings.theme === "dark" ? "light" : "dark";
    saveLocalSettings(state.settings);
    applyTheme(state.settings.theme);
  };

  document.getElementById("searchInput").addEventListener("input", (e) => {
    state.filter.query = e.target.value;
    renderAll();
  });

  document.querySelectorAll("[data-view]").forEach((btn) => {
    btn.onclick = () => {
      state.viewMode = btn.dataset.view;
      document.querySelectorAll("[data-view]").forEach((b) => b.classList.toggle("active", b === btn));
      renderAll();
    };
  });

  // 一鍵全庫掃描自動去重
  document.getElementById("dedupNowBtn").onclick = async () => {
    const res = deduplicateLibrary(state.items);
    if (!res.removed.length) {
      showToast("太棒了！目前收藏庫沒有重複的店家、美食或商品。", "sage");
      return;
    }
    state.items = res.items;
    await persistState();
    renderAll();
    showToast(`已完成自動去重：合併並刪除 ${res.removed.length} 筆重複項目，僅保留一份！`, "accent");
  };

  document.getElementById("syncNowBtn").onclick = () => performSync();

  // 新增自訂行程資料夾與分類
  document.getElementById("addCollectionBtn").onclick = async () => {
    const name = prompt("請輸入新行程資料夾名稱（例如：2027 北海道賞雪行）：");
    if (!name || !name.trim()) return;
    state.collections.push({ id: `col-${Date.now()}`, name: name.trim(), icon: "🧳" });
    await persistState();
    renderAll();
    showToast(`已建立行程資料夾「${name.trim()}」`, "sage");
  };

  document.getElementById("addCategoryBtn").onclick = async () => {
    const name = prompt("請輸入新主分類名稱（例如：住宿飯店、藥妝必買）：");
    if (!name || !name.trim()) return;
    if (!state.categories.includes(name.trim())) {
      state.categories.push(name.trim());
      await persistState();
      renderAll();
      showToast(`已新增分類「${name.trim()}」`, "sage");
    }
  };

  // 設定彈窗內互動
  document.getElementById("storageProviderSelect").onchange = (e) => renderStorageFields(e.target.value);
  document.getElementById("aiProviderSelect").onchange = (e) => renderAiFields(e.target.value);
  document.getElementById("saveSettingsBtn").onclick = () => {
    collectSettingsFromModal();
    updateSyncPill();
    closeModal("settingsModal");
    showToast("設定已儲存於本機！", "sage");
  };
  document.getElementById("connectSyncBtn").onclick = async () => {
    collectSettingsFromModal();
    await performSync();
  };

  // 匯出／匯入完整 JSON 備份
  document.getElementById("exportJsonBtn").onclick = () => {
    const bundle = {
      schemaVersion: 1,
      exportedAt: new Date().toISOString(),
      items: state.items,
      collections: state.collections,
      categories: state.categories,
    };
    const blob = new Blob([JSON.stringify(bundle, null, 2)], { type: "application/json" });
    const a = document.createElement("a");
    a.href = URL.createObjectURL(blob);
    a.download = `luzang-backup-${new Date().toISOString().slice(0, 10)}.json`;
    a.click();
    showToast("已匯出完整防失效 JSON 備份（含封存圖片與字幕）", "sage");
  };

  document.getElementById("importJsonInput").onchange = async (e) => {
    const file = e.target.files?.[0];
    if (!file) return;
    try {
      const parsed = JSON.parse(await file.text());
      const merged = [...(parsed.items || []), ...state.items];
      const { items: deduped, removed } = deduplicateLibrary(merged);
      state.items = deduped;
      if (parsed.collections?.length) {
        const map = new Map([...state.collections, ...parsed.collections].map((c) => [c.id, c]));
        state.collections = Array.from(map.values());
      }
      if (parsed.categories?.length) {
        state.categories = Array.from(new Set([...state.categories, ...parsed.categories]));
      }
      await persistState();
      renderAll();
      showToast(`匯入完成！共 ${deduped.length} 筆卡片（自動去除 ${removed.length} 筆重複）。`, "sage");
    } catch {
      showToast("備份檔格式錯誤，無法匯入");
    }
    e.target.value = "";
  };

  document.getElementById("restoreDemoBtn").onclick = async () => {
    const demos = createDemoItems();
    const { items } = deduplicateLibrary([...state.items, ...demos]);
    state.items = items;
    if (!state.collections.length) state.collections = [...DEMO_COLLECTIONS];
    await persistState();
    renderAll();
    closeModal("settingsModal");
    showToast("已載入日本旅遊示範卡片！", "sage");
  };

  document.getElementById("clearAllBtn").onclick = async () => {
    if (!confirm("確定清空目前瀏覽器本機的所有收藏卡片？（不影響已同步於雲端的檔案）")) return;
    state.items = [];
    await persistState();
    renderAll();
    closeModal("settingsModal");
    showToast("已清空本機卡片");
  };

  // 全域 Ctrl+V / Cmd+V 快速收藏（支援直接貼上網址或截圖圖片，流暢零阻力收藏體驗！）
  window.addEventListener("paste", async (e) => {
    const tag = (document.activeElement?.tagName || "").toLowerCase();
    if (tag === "input" || tag === "textarea") return;
    const files = Array.from(e.clipboardData?.files || []).filter((f) => f.type.startsWith("image/"));
    if (files.length) {
      const imgs = await readFilesAsImageInputs(files);
      openIngestModal({ images: imgs });
      showToast("已從剪貼簿載入截圖，按一下即可 AI 分類封存！", "sage");
      return;
    }
    const text = e.clipboardData?.getData("text")?.trim();
    if (text && text.startsWith("http")) {
      openIngestModal({ url: text });
      showToast("已偵測剪貼簿網址並填入新增視窗！", "sage");
    }
  });
}

async function bootstrap() {
  applyTheme(state.settings.theme || "light");

  const seeded = await loadMeta("seeded_v1", false);
  const savedItems = await loadAllItems();
  const savedCols = await loadMeta("collections", null);
  const savedCats = await loadMeta("categories", null);

  if (!seeded && savedItems.length === 0) {
    state.items = createDemoItems();
    state.collections = [...DEMO_COLLECTIONS];
    state.categories = [...DEFAULT_CATEGORIES];
    await persistState();
    await saveMeta("seeded_v1", true);
  } else {
    state.items = savedItems;
    state.collections = savedCols || [];
    state.categories = savedCats?.length ? savedCats : [...DEFAULT_CATEGORIES];
  }

  setupIngestModal();
  setupGlobalEvents();
  renderAll();

  // 檢查是否由瀏覽器書籤工具或分享連結帶入（/?shareUrl=...&shareText=...）
  const params = new URLSearchParams(window.location.search);
  const shareUrl = params.get("shareUrl") || params.get("url");
  const shareText = params.get("shareText") || params.get("text");
  if (shareUrl || shareText) {
    openIngestModal({ url: shareUrl || "", text: shareText || "" });
    window.history.replaceState({}, "", window.location.pathname);
  }
}

bootstrap();
