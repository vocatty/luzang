// 互動地圖檢視（Leaflet + OpenStreetMap 免信用卡圖磚，離線時自動顯示地點與一鍵導航清單）

let mapInstance = null;
let markerLayer = null;

function markerColor(category) {
  if (category === "美食餐廳") return "#D96B43";
  if (category === "旅遊景點") return "#2F7D63";
  if (category === "伴手禮購物") return "#44659C";
  return "#7A6F66";
}

export function buildNavigationUrls(item) {
  const lat = item.placeInfo?.latitude;
  const lng = item.placeInfo?.longitude;
  const query = encodeURIComponent(
    item.placeInfo?.address || item.originalName || item.title
  );
  const googleUrl =
    lat != null && lng != null
      ? `https://www.google.com/maps/search/?api=1&query=${lat},${lng}`
      : `https://www.google.com/maps/search/?api=1&query=${query}`;
  const appleUrl =
    lat != null && lng != null
      ? `https://maps.apple.com/?ll=${lat},${lng}&q=${encodeURIComponent(item.originalName || item.title)}`
      : `https://maps.apple.com/?q=${query}`;
  return { googleUrl, appleUrl };
}

export function renderMapView(items, onOpenDetail) {
  const mapEl = document.getElementById("mapCanvas");
  const sideEl = document.getElementById("mapOfflineCards");
  const countEl = document.getElementById("mapCountText");

  const mappable = items.filter(
    (it) => it.placeInfo?.latitude != null && it.placeInfo?.longitude != null
  );
  const addressOnly = items.filter(
    (it) =>
      (it.placeInfo?.latitude == null || it.placeInfo?.longitude == null) &&
      (it.placeInfo?.address || it.souvenirInfo?.whereToBuy)
  );

  countEl.textContent = `地圖上共標記 ${mappable.length} 處座標地點（另有 ${addressOnly.length} 筆僅有地址，亦可一鍵導航）`;

  // 側邊地點清單（方便點選與直接開 Google Maps / Apple Maps）
  const combinedList = [...mappable, ...addressOnly];
  if (!combinedList.length) {
    sideEl.innerHTML = `<div class="map-mini-card"><div class="muted-text">目前篩選結果尚無包含地址或座標的收藏項目。</div></div>`;
  } else {
    sideEl.innerHTML = combinedList
      .map((it) => {
        const { googleUrl, appleUrl } = buildNavigationUrls(it);
        const addr = it.placeInfo?.address || it.souvenirInfo?.whereToBuy || "已附座標";
        return `
          <div class="map-mini-card">
            <div style="display:flex;justify-content:space-between;gap:8px;align-items:center;">
              <span class="meta-tag">${it.category}</span>
              <span class="muted-text small">${[it.country, it.city].filter(Boolean).join(" · ")}</span>
            </div>
            <h4>${escapeHtml(it.title)}</h4>
            ${it.originalName ? `<div class="card-original-name">${escapeHtml(it.originalName)}</div>` : ""}
            <div class="muted-text small">📍 ${escapeHtml(addr)}</div>
            <div class="nav-links-row">
              <a class="nav-btn-link" href="${googleUrl}" target="_blank" rel="noopener">Google Maps 導航</a>
              <a class="nav-btn-link apple" href="${appleUrl}" target="_blank" rel="noopener">Apple Maps</a>
              <button class="tiny-link-btn" data-open-item="${it.id}">查看攻略 →</button>
            </div>
          </div>
        `;
      })
      .join("");
    sideEl.querySelectorAll("[data-open-item]").forEach((btn) => {
      btn.addEventListener("click", () => onOpenDetail(btn.dataset.openItem));
    });
  }

  // 若 Leaflet 成功載入則繪製互動地圖
  if (typeof window.L === "undefined") {
    mapEl.innerHTML = `
      <div style="height:100%;display:grid;place-items:center;padding:32px;text-align:center;">
        <div>
          <div style="font-size:36px;margin-bottom:8px;">🗺️</div>
          <strong>離線地圖圖磚暫未載入</strong>
          <p class="muted-text">右側清單仍保留所有地點座標與一鍵 Google Maps／Apple Maps 導航按鈕。</p>
        </div>
      </div>`;
    return;
  }

  if (!mapInstance) {
    mapInstance = window.L.map(mapEl).setView([35.6762, 139.6503], 11);
    window.L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
      attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors',
      maxZoom: 19,
    }).addTo(mapInstance);
    markerLayer = window.L.layerGroup().addTo(mapInstance);
  } else {
    markerLayer.clearLayers();
  }

  setTimeout(() => mapInstance.invalidateSize(), 60);

  if (!mappable.length) return;

  const bounds = [];
  for (const it of mappable) {
    const lat = Number(it.placeInfo.latitude);
    const lng = Number(it.placeInfo.longitude);
    bounds.push([lat, lng]);
    const color = markerColor(it.category);
    const { googleUrl, appleUrl } = buildNavigationUrls(it);

    const marker = window.L.circleMarker([lat, lng], {
      radius: 10,
      fillColor: color,
      color: "#ffffff",
      weight: 3,
      opacity: 1,
      fillOpacity: 0.92,
    }).addTo(markerLayer);

    const popupHtml = `
      <div style="font-family:sans-serif;min-width:210px;">
        <div style="font-size:11px;font-weight:700;color:${color};margin-bottom:2px;">${escapeHtml(it.category)}</div>
        <div style="font-weight:800;font-size:14px;margin-bottom:3px;">${escapeHtml(it.title)}</div>
        ${it.originalName ? `<div style="font-size:12px;color:#666;margin-bottom:4px;">${escapeHtml(it.originalName)}</div>` : ""}
        ${it.placeInfo.paymentMethods ? `<div style="font-size:11.5px;margin-bottom:4px;">💳 ${escapeHtml(it.placeInfo.paymentMethods)}</div>` : ""}
        <div style="display:flex;gap:8px;margin-top:8px;flex-wrap:wrap;">
          <a href="${googleUrl}" target="_blank" rel="noopener" style="color:#D96B43;font-weight:700;text-decoration:none;">Google 導航</a>
          <a href="${appleUrl}" target="_blank" rel="noopener" style="color:#44659C;font-weight:700;text-decoration:none;">Apple Maps</a>
        </div>
      </div>
    `;
    marker.bindPopup(popupHtml);
    marker.on("dblclick", () => onOpenDetail(it.id));
  }

  if (bounds.length === 1) {
    mapInstance.setView(bounds[0], 15);
  } else if (bounds.length > 1) {
    mapInstance.fitBounds(bounds, { padding: [36, 36] });
  }
}

function escapeHtml(str) {
  return String(str || "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}
