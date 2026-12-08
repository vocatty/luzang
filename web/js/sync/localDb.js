// IndexedDB 本地持久化快取（離線秒開＋圖片封存）與本機安全設定（API Key 永不上傳雲端）

const DB_NAME = "luzang_db_v1";
const DB_VERSION = 1;
const SETTINGS_KEY = "luzang_local_settings_v1";

function openDb() {
  return new Promise((resolve, reject) => {
    const req = indexedDB.open(DB_NAME, DB_VERSION);
    req.onupgradeneeded = () => {
      const db = req.result;
      if (!db.objectStoreNames.contains("items")) {
        db.createObjectStore("items", { keyPath: "id" });
      }
      if (!db.objectStoreNames.contains("meta")) {
        db.createObjectStore("meta", { keyPath: "key" });
      }
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}

export async function loadAllItems() {
  const db = await openDb();
  return new Promise((resolve, reject) => {
    const tx = db.transaction("items", "readonly");
    const req = tx.objectStore("items").getAll();
    req.onsuccess = () => {
      const items = (req.result || []).filter((x) => !x.deleted);
      items.sort((a, b) => (b.updatedAt || b.createdAt || "").localeCompare(a.updatedAt || a.createdAt || ""));
      resolve(items);
    };
    req.onerror = () => reject(req.error);
  });
}

export async function saveAllItems(items) {
  const db = await openDb();
  return new Promise((resolve, reject) => {
    const tx = db.transaction("items", "readwrite");
    const store = tx.objectStore("items");
    store.clear();
    for (const item of items) {
      store.put(item);
    }
    tx.oncomplete = () => resolve();
    tx.onerror = () => reject(tx.error);
  });
}

export async function loadMeta(key, fallback) {
  const db = await openDb();
  return new Promise((resolve, reject) => {
    const tx = db.transaction("meta", "readonly");
    const req = tx.objectStore("meta").get(key);
    req.onsuccess = () => resolve(req.result ? req.result.value : fallback);
    req.onerror = () => reject(req.error);
  });
}

export async function saveMeta(key, value) {
  const db = await openDb();
  return new Promise((resolve, reject) => {
    const tx = db.transaction("meta", "readwrite");
    tx.objectStore("meta").put({ key, value });
    tx.oncomplete = () => resolve();
    tx.onerror = () => reject(tx.error);
  });
}

export function getDefaultSettings() {
  return {
    theme: "light",
    backendUrl: "",
    storage: {
      provider: "google_drive", // 預設 Google Drive，可自由切換其他雲端空間
      folderName: "Collist",
      googleClientId: "",
      icloudContainerId: "",
      icloudApiToken: "",
      icloudEnvironment: "development",
      webdavUrl: "",
      webdavUsername: "",
      webdavPassword: "",
      dropboxToken: "",
      onedriveToken: "",
      customRestUrl: "",
      customRestToken: "",
    },
    ai: {
      provider: "free", // free | gemini | openai | claude | custom
      apiKey: "",
      model: "",
      baseUrl: "",
    },
  };
}

export function loadLocalSettings() {
  const defaults = getDefaultSettings();
  try {
    const raw = localStorage.getItem(SETTINGS_KEY);
    if (!raw) return defaults;
    const parsed = JSON.parse(raw);
    return {
      ...defaults,
      ...parsed,
      storage: { ...defaults.storage, ...(parsed.storage || {}) },
      ai: { ...defaults.ai, ...(parsed.ai || {}) },
    };
  } catch {
    return defaults;
  }
}

export function saveLocalSettings(settings) {
  localStorage.setItem(SETTINGS_KEY, JSON.stringify(settings));
}
