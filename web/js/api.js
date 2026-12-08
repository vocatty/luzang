// 無狀態後端解析服務呼叫層（所有 API Key 僅於單次請求中傳送，不落地儲存）

function apiBase(settings) {
  return (settings?.backendUrl || "").trim().replace(/\/+$/, "");
}

export async function ingestContent(settings, payload) {
  const res = await fetch(`${apiBase(settings)}/api/ingest`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      ...payload,
      aiConfig: settings?.ai || { provider: "free" },
    }),
  });
  const data = await res.json();
  if (!res.ok) throw new Error(data.error || `解析服務錯誤 (${res.status})`);
  return data;
}

export async function supplementItem(settings, existingItem, additionalText, additionalImages) {
  const res = await fetch(`${apiBase(settings)}/api/supplement`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      existingItem,
      additionalText,
      additionalImages,
      aiConfig: settings?.ai || { provider: "free" },
      enableGeocode: true,
    }),
  });
  const data = await res.json();
  if (!res.ok) throw new Error(data.error || `補件更新失敗 (${res.status})`);
  return data;
}

export async function promoteSubItem(settings, parentItem, subItemId) {
  const res = await fetch(`${apiBase(settings)}/api/promote-subitem`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      parentItem,
      subItemId,
      enableGeocode: true,
    }),
  });
  const data = await res.json();
  if (!res.ok) throw new Error(data.error || `拆分卡片失敗 (${res.status})`);
  return data.item;
}

export async function lookupGeocode(settings, query, city, country) {
  const res = await fetch(`${apiBase(settings)}/api/geocode`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ query, city, country }),
  });
  const data = await res.json();
  if (!res.ok) throw new Error(data.error || "地理查證失敗");
  return data;
}
