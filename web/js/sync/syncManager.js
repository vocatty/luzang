// 可插拔多空間同步引擎：預設 Google Drive，支援 Apple iCloud、WebDAV (NAS/Nextcloud/pCloud)、Dropbox、OneDrive、自訂 REST 與本機離線

import { deduplicateLibrary } from "../dedup.js";

const GDRIVE_SCOPE = "https://www.googleapis.com/auth/drive.file";

export const STORAGE_LABELS = {
  google_drive: "Google Drive（預設）",
  icloud: "Apple iCloud",
  webdav: "WebDAV 自選雲盤",
  dropbox: "Dropbox",
  onedrive: "OneDrive",
  custom_rest: "自訂 REST 端點",
  local: "本機離線儲存",
};

function mergeLibraries(localBundle, remoteBundle) {
  const byId = new Map();
  for (const item of [...(remoteBundle.items || []), ...(localBundle.items || [])]) {
    const prev = byId.get(item.id);
    if (!prev || (item.updatedAt || "") > (prev.updatedAt || "")) {
      byId.set(item.id, item);
    }
  }
  const combined = Array.from(byId.values()).filter((x) => !x.deleted);
  // 跨裝置同步拉回時同步執行自動去重，確保同一店家／美食／伴手禮只留一份
  const { items: dedupedItems, removed } = deduplicateLibrary(combined);

  const colMap = new Map();
  for (const col of [...(remoteBundle.collections || []), ...(localBundle.collections || [])]) {
    if (col?.id) colMap.set(col.id, col);
  }
  const categories = Array.from(
    new Set([...(remoteBundle.categories || []), ...(localBundle.categories || [])])
  );

  return {
    bundle: {
      schemaVersion: 1,
      updatedAt: new Date().toISOString(),
      items: dedupedItems,
      collections: Array.from(colMap.values()),
      categories,
    },
    dedupRemovedCount: removed.length,
  };
}

class GoogleDriveSync {
  constructor(config) {
    this.config = config;
    this.accessToken = null;
  }

  async ensureToken() {
    if (this.accessToken) return this.accessToken;
    const clientId = (this.config.googleClientId || "").trim();
    if (!clientId) {
      throw new Error("請先在設定頁填入 Google OAuth Client ID（詳見 README 的免費申請步驟）。");
    }
    if (!window.google?.accounts?.oauth2) {
      throw new Error("目前無法載入 Google Identity Services（可能為離線環境），請連線網路後重試。");
    }
    return new Promise((resolve, reject) => {
      const tokenClient = window.google.accounts.oauth2.initTokenClient({
        client_id: clientId,
        scope: GDRIVE_SCOPE,
        callback: (resp) => {
          if (resp.error) {
            reject(new Error(`Google 授權失敗：${resp.error}`));
            return;
          }
          this.accessToken = resp.access_token;
          resolve(this.accessToken);
        },
      });
      tokenClient.requestAccessToken({ prompt: "" });
    });
  }

  async driveFetch(url, options = {}) {
    const token = await this.ensureToken();
    const res = await fetch(url, {
      ...options,
      headers: {
        Authorization: `Bearer ${token}`,
        ...(options.headers || {}),
      },
    });
    if (!res.ok) {
      const txt = await res.text();
      throw new Error(`Google Drive API 錯誤 (${res.status})：${txt.slice(0, 140)}`);
    }
    return res;
  }

  async ensureFolder(folderName) {
    const q = encodeURIComponent(
      `name='${folderName.replace(/'/g, "\\'")}' and mimeType='application/vnd.google-apps.folder' and trashed=false`
    );
    const listRes = await this.driveFetch(`https://www.googleapis.com/drive/v3/files?q=${q}&fields=files(id,name)`);
    const data = await listRes.json();
    if (data.files?.length) return data.files[0].id;

    const createRes = await this.driveFetch("https://www.googleapis.com/drive/v3/files", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        name: folderName,
        mimeType: "application/vnd.google-apps.folder",
      }),
    });
    const created = await createRes.json();
    return created.id;
  }

  async findFile(folderId, fileName) {
    const q = encodeURIComponent(`'${folderId}' in parents and name='${fileName}' and trashed=false`);
    const res = await this.driveFetch(`https://www.googleapis.com/drive/v3/files?q=${q}&fields=files(id,name,modifiedTime)`);
    const data = await res.json();
    return data.files?.[0] || null;
  }

  async sync(localBundle) {
    const folderName = (this.config.folderName || "Collist").trim();
    const folderId = await this.ensureFolder(folderName);
    const existing = await this.findFile(folderId, "library.json");

    let remoteBundle = { items: [], collections: [], categories: [] };
    if (existing) {
      const dl = await this.driveFetch(`https://www.googleapis.com/drive/v3/files/${existing.id}?alt=media`);
      remoteBundle = await dl.json();
    }

    const { bundle, dedupRemovedCount } = mergeLibraries(localBundle, remoteBundle);
    const jsonBlob = new Blob([JSON.stringify(bundle, null, 2)], { type: "application/json" });

    if (existing) {
      await this.driveFetch(`https://www.googleapis.com/upload/drive/v3/files/${existing.id}?uploadType=media`, {
        method: "PATCH",
        headers: { "Content-Type": "application/json" },
        body: jsonBlob,
      });
    } else {
      const form = new FormData();
      form.append(
        "metadata",
        new Blob([JSON.stringify({ name: "library.json", parents: [folderId] })], { type: "application/json" })
      );
      form.append("file", jsonBlob);
      await this.driveFetch("https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart", {
        method: "POST",
        body: form,
      });
    }

    return {
      bundle,
      dedupRemovedCount,
      message: `已同步至 Google Drive「${folderName}/library.json」`,
    };
  }
}

class WebDavSync {
  constructor(config, backendUrl) {
    this.config = config;
    this.backendUrl = (backendUrl || "").replace(/\/+$/, "");
  }

  async proxy(method, url, body = null) {
    const res = await fetch(`${this.backendUrl}/api/storage/webdav`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        method,
        url,
        username: this.config.webdavUsername || "",
        password: this.config.webdavPassword || "",
        body,
      }),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || `WebDAV 代理錯誤 (${res.status})`);
    return data;
  }

  async sync(localBundle) {
    const base = (this.config.webdavUrl || "").trim().replace(/\/+$/, "");
    if (!base) throw new Error("請在設定頁填入 WebDAV 伺服器網址（如 https://nas.example/dav）。");
    const folder = (this.config.folderName || "Collist").trim();
    const folderUrl = `${base}/${folder}`;
    const fileUrl = `${folderUrl}/library.json`;

    await this.proxy("MKCOL", folderUrl);
    let remoteBundle = { items: [], collections: [], categories: [] };
    const getRes = await this.proxy("GET", fileUrl);
    if (getRes.status === 200 && getRes.text) {
      try {
        remoteBundle = JSON.parse(getRes.text);
      } catch {
        // 忽略損壞舊檔並以最新覆蓋
      }
    }

    const { bundle, dedupRemovedCount } = mergeLibraries(localBundle, remoteBundle);
    const putRes = await this.proxy("PUT", fileUrl, JSON.stringify(bundle, null, 2));
    if (!putRes.ok) throw new Error(`WebDAV 寫入失敗 (HTTP ${putRes.status})`);

    return {
      bundle,
      dedupRemovedCount,
      message: `已透過 WebDAV 同步至「${folder}/library.json」`,
    };
  }
}

class DropboxSync {
  constructor(config) {
    this.config = config;
  }

  async sync(localBundle) {
    const token = (this.config.dropboxToken || "").trim();
    if (!token) throw new Error("請在設定頁填入 Dropbox Access Token。");
    const folder = (this.config.folderName || "Collist").trim();
    const path = `/${folder}/library.json`;

    let remoteBundle = { items: [], collections: [], categories: [] };
    const dl = await fetch("https://content.dropboxapi.com/2/files/download", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`,
        "Dropbox-API-Arg": JSON.stringify({ path }),
      },
    });
    if (dl.ok) {
      remoteBundle = await dl.json();
    }

    const { bundle, dedupRemovedCount } = mergeLibraries(localBundle, remoteBundle);
    const up = await fetch("https://content.dropboxapi.com/2/files/upload", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`,
        "Content-Type": "application/octet-stream",
        "Dropbox-API-Arg": JSON.stringify({ path, mode: "overwrite", autorename: false, mute: true }),
      },
      body: JSON.stringify(bundle, null, 2),
    });
    if (!up.ok) throw new Error(`Dropbox 上傳失敗 (${up.status})`);

    return { bundle, dedupRemovedCount, message: `已同步至 Dropbox「${path}」` };
  }
}

class OneDriveSync {
  constructor(config) {
    this.config = config;
  }

  async sync(localBundle) {
    const token = (this.config.onedriveToken || "").trim();
    if (!token) throw new Error("請在設定頁填入 OneDrive Graph Access Token。");
    const folder = (this.config.folderName || "Collist").trim();
    const endpoint = `https://graph.microsoft.com/v1.0/me/drive/root:/${encodeURIComponent(folder)}/library.json:/content`;

    let remoteBundle = { items: [], collections: [], categories: [] };
    const dl = await fetch(endpoint, { headers: { Authorization: `Bearer ${token}` } });
    if (dl.ok) {
      remoteBundle = await dl.json();
    }

    const { bundle, dedupRemovedCount } = mergeLibraries(localBundle, remoteBundle);
    const up = await fetch(endpoint, {
      method: "PUT",
      headers: {
        Authorization: `Bearer ${token}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(bundle, null, 2),
    });
    if (!up.ok) throw new Error(`OneDrive 寫入失敗 (${up.status})`);

    return { bundle, dedupRemovedCount, message: `已同步至 OneDrive「/${folder}/library.json」` };
  }
}

class CustomRestSync {
  constructor(config) {
    this.config = config;
  }

  async sync(localBundle) {
    const url = (this.config.customRestUrl || "").trim();
    if (!url) throw new Error("請在設定頁填入自訂儲存端點 URL。");
    const headers = { "Content-Type": "application/json" };
    if (this.config.customRestToken) {
      headers.Authorization = `Bearer ${this.config.customRestToken.trim()}`;
    }

    let remoteBundle = { items: [], collections: [], categories: [] };
    const getRes = await fetch(url, { headers });
    if (getRes.ok) {
      try {
        remoteBundle = await getRes.json();
      } catch {
        // 初次同步可能為空
      }
    }

    const { bundle, dedupRemovedCount } = mergeLibraries(localBundle, remoteBundle);
    const putRes = await fetch(url, { method: "PUT", headers, body: JSON.stringify(bundle) });
    if (!putRes.ok) throw new Error(`自訂儲存端點寫入失敗 (${putRes.status})`);

    return { bundle, dedupRemovedCount, message: "已同步至自訂雲端空間" };
  }
}

class ICloudWebSync {
  constructor(config) {
    this.config = config;
  }

  async sync(localBundle) {
    const containerId = (this.config.icloudContainerId || "").trim();
    const apiToken = (this.config.icloudApiToken || "").trim();
    if (!containerId || !apiToken) {
      throw new Error(
        "Apple iCloud Web 同步需填入 CloudKit Container ID 與 API Token（iPhone 原生 App 可直接使用 iCloud Drive，Mac 亦可直接開啟本機 iCloud Drive 中的 Collist 資料夾匯入／匯出）。"
      );
    }
    const env = this.config.icloudEnvironment || "development";
    const base = `https://api.apple-cloudkit.com/database/1/${encodeURIComponent(containerId)}/${env}/private`;
    const queryRes = await fetch(`${base}/records/lookup?ckAPIToken=${encodeURIComponent(apiToken)}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ records: [{ recordName: "luzang_library_v1" }] }),
    });
    if (!queryRes.ok) {
      throw new Error(`CloudKit 驗證或讀取失敗 (${queryRes.status})，請確認 iCloud 登入與 Token。`);
    }
    const data = await queryRes.json();
    let remoteBundle = { items: [], collections: [], categories: [] };
    const payloadStr = data.records?.[0]?.fields?.payload?.value;
    if (payloadStr) {
      remoteBundle = JSON.parse(payloadStr);
    }
    const { bundle, dedupRemovedCount } = mergeLibraries(localBundle, remoteBundle);
    const saveRes = await fetch(`${base}/records/modify?ckAPIToken=${encodeURIComponent(apiToken)}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        operations: [
          {
            operationType: "forceUpdate",
            record: {
              recordType: "LuZangLibrary",
              recordName: "luzang_library_v1",
              fields: { payload: { value: JSON.stringify(bundle) } },
            },
          },
        ],
      }),
    });
    if (!saveRes.ok) throw new Error(`CloudKit 寫入失敗 (${saveRes.status})`);
    return { bundle, dedupRemovedCount, message: "已同步至 Apple iCloud（CloudKit）" };
  }
}

export async function runCloudSync(settings, localBundle) {
  const provider = settings.storage?.provider || "google_drive";
  if (provider === "local") {
    const { items, removed } = deduplicateLibrary(localBundle.items || []);
    return {
      bundle: { ...localBundle, items, updatedAt: new Date().toISOString() },
      dedupRemovedCount: removed.length,
      message: "目前為本機離線模式，資料已安全保存於本機 IndexedDB",
    };
  }
  if (provider === "google_drive") {
    return new GoogleDriveSync(settings.storage).sync(localBundle);
  }
  if (provider === "icloud") {
    return new ICloudWebSync(settings.storage).sync(localBundle);
  }
  if (provider === "webdav") {
    return new WebDavSync(settings.storage, settings.backendUrl).sync(localBundle);
  }
  if (provider === "dropbox") {
    return new DropboxSync(settings.storage).sync(localBundle);
  }
  if (provider === "onedrive") {
    return new OneDriveSync(settings.storage).sync(localBundle);
  }
  if (provider === "custom_rest") {
    return new CustomRestSync(settings.storage).sync(localBundle);
  }
  throw new Error(`不支援的儲存空間：${provider}`);
}
