// 內建精緻旅遊／美食／伴手禮示範資料（離線也能呈現完整防失效封存卡片與原文對照）

function makeSvgCover(bg1, bg2, badge, origLabel, subLabel) {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="800" height="500" viewBox="0 0 800 500">
    <defs>
      <linearGradient id="g" x1="0" y1="0" x2="1" y2="1">
        <stop offset="0%" stop-color="${bg1}"/>
        <stop offset="100%" stop-color="${bg2}"/>
      </linearGradient>
    </defs>
    <rect width="800" height="500" fill="url(#g)"/>
    <circle cx="680" cy="95" r="140" fill="rgba(255,255,255,0.12)"/>
    <circle cx="110" cy="430" r="180" fill="rgba(255,255,255,0.09)"/>
    <text x="48" y="138" fill="rgba(255,255,255,0.85)" font-family="sans-serif" font-size="22" font-weight="700">${badge}</text>
    <text x="48" y="325" fill="#ffffff" font-family="sans-serif" font-size="42" font-weight="800">${origLabel}</text>
    <text x="48" y="395" fill="rgba(255,255,255,0.9)" font-family="sans-serif" font-size="24" font-weight="600">${subLabel}</text>
    <text x="48" y="455" fill="rgba(255,255,255,0.72)" font-family="sans-serif" font-size="16">原始封存圖片示範（保留原文不硬翻）</text>
  </svg>`;
  return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
}

export const DEFAULT_CATEGORIES = [
  "美食餐廳",
  "旅遊景點",
  "伴手禮購物",
  "食譜料理",
  "生活靈感",
  "影音文章",
  "其他",
];

export const CATEGORY_ICONS = {
  美食餐廳: "🍜",
  旅遊景點: "🗺️",
  伴手禮購物: "🛍️",
  食譜料理: "🍳",
  生活靈感: "🏡",
  影音文章: "🎬",
  其他: "📌",
};

export const DEMO_COLLECTIONS = [
  { id: "col-tokyo-2027", name: "2027 東京美食伴手禮行", icon: "🗼" },
  { id: "col-kyoto-autumn", name: "京都楓葉慢旅清單", icon: "🍁" },
];

export function createDemoItems() {
  const now = new Date().toISOString();
  return [
    {
      id: "demo-kagari-ginza",
      title: "銀座 篝 本店｜米其林推薦濃郁雞白湯拉麵",
      originalName: "銀座 篝 本店 (Ginza Kagari)",
      category: "美食餐廳",
      subCategory: "拉麵",
      country: "日本",
      city: "東京",
      area: "銀座",
      collectionIds: ["col-tokyo-2027"],
      tags: ["日本", "東京", "銀座", "雞白湯拉麵", "米其林推薦"],
      completeness: "complete",
      supplementReason: null,
      detailedGuide:
        "### 必吃亮點總覽\n位於東京銀座巷弄內的超人氣雞白湯拉麵名店，湯頭呈現如法式濃湯般的絲滑乳白色，雞骨鮮甜濃郁卻完全不油膩。\n\n### 點餐與享用攻略\n- **招牌必點**：鶏白湯 Soba（雞白湯拉麵）與季節限定的松露雞白湯 Soba。\n- **配料特色**：附當季彩蔬（筍、南瓜、蓮藕等）與鮮嫩低溫舒肥雞胸肉，桌上有有機玄米醋與炸洋蔥酥可中途變換口味。\n- **排隊建議**：建議在上午 10:30 開門前 30 分鐘抵達，避開正餐尖峰時段（常需排 45–60 分鐘）。",
      highlights: [
        "招牌 鶏白湯 Soba 濃郁絲滑像濃湯",
        "秋冬限定黑松露版本香氣極佳",
        "附炸洋蔥酥與薑末可中途變換風味",
      ],
      warnings: [
        "店內座位不多，尖峰時間需排隊 45 分鐘以上",
        "結帳以無現金支付為主（建議備妥刷卡或交通卡）",
      ],
      placeInfo: {
        address: "東京都中央区銀座6-4-12 1F",
        nearestStation: "東京 Metro 銀座站 C2 出口步行約 4 分鐘",
        latitude: 35.6713,
        longitude: 139.7615,
        openingHours: "11:00–21:30（L.O. 21:00）",
        closedDays: "不定休（建議出發前確認官方 IG）",
        priceRange: "¥1,300–¥2,200",
        paymentMethods: "信用卡、Suica／PASMO 等交通 IC 卡（請留意無現金結帳規範）",
        seasonalNote: "全年營業；秋冬季節限定「松露雞白湯」最受推崇",
        reservationTip: "現場排隊制，不接受預約；10:30 前到最省時",
        mustOrder: ["鶏白湯 Soba", "松露雞白湯 Soba（期間限定）", "奶油松露拌飯"],
      },
      souvenirInfo: null,
      recipeOrGuideInfo: null,
      subItems: [],
      fieldProvenance: {
        address: "verified_supplement",
        coordinates: "verified_supplement",
        openingHours: "original",
        paymentMethods: "original",
        seasonalNote: "original",
      },
      sourceUrl: "https://www.instagram.com/explore/tags/ginzakagari/",
      mergedSourceUrls: [],
      sourcePlatform: "instagram",
      sourceAuthor: "@tokyo_ramen_notes",
      rawArchiveText:
        "銀座 篝 本店 (Ginza Kagari)\n地址：東京都中央区銀座6-4-12\n必點：鶏白湯 Soba，秋冬有松露限定版本。座位少建議開門前去排隊，支援刷卡與交通卡。",
      archivedImages: [
        {
          id: "img-demo-1",
          fileName: "ginza_kagari.svg",
          mimeType: "image/svg+xml",
          dataUrl: makeSvgCover("#C85A32", "#8C3219", "🍜 東京・銀座", "銀座 篝 本店", "鶏白湯 Soba・排隊名店"),
          caption: "店家招牌封存示範（保留原文）",
        },
      ],
      aiProviderUsed: "demo-starter",
      parentItemId: null,
      createdAt: now,
      updatedAt: now,
      deleted: false,
    },
    {
      id: "demo-tokyo-souvenirs-video",
      title: "東京車站必買伴手禮 3 強合輯（含機場購買與退稅攻略）",
      originalName: "Tokyo Station Top Souvenirs",
      category: "伴手禮購物",
      subCategory: "伴手禮合輯",
      country: "日本",
      city: "東京",
      area: "東京車站",
      collectionIds: ["col-tokyo-2027"],
      tags: ["日本", "東京", "伴手禮", "合輯懶人包", "東京車站"],
      completeness: "complete",
      supplementReason: null,
      detailedGuide:
        "### 影片重點總覽\n整理東京車站丸之內南口與 Gransta 商場最熱銷的 3 款伴手禮，包含發售時段、保存期限、是否能手提上飛機，以及分店據點。\n\n### 採購動線建議\n- 早上 09:00 前先衝 **NEWYORK PERFECT CHEESE**（常在中午前完售）。\n- 接著到 Gransta 站內買 **PRESS BUTTER SAND** 季節限定口味與 **AUDREY** 草莓花束餅乾。\n- 若行李箱空間有限，部分款式可在羽田／成田機場免稅店最後補貨，且達標可直接免稅。",
      highlights: [
        "3 款皆為獨立包裝，非常適合帶回辦公室分送同事",
        "NEWYORK PERFECT CHEESE 建議上午 10:00 前購買",
        "下方子項目清單可勾選並一鍵獨立成單張伴手禮卡片",
      ],
      warnings: [
        "起司夾心類遇夏季高溫易微融，建議放手提行李或留意室溫保存",
        "熱門限定口味下午極易售罄",
      ],
      placeInfo: {
        address: "東京都千代田区丸の内1-9-1 JR 東京車站內南通路／Gransta",
        nearestStation: "JR 東京車站站內（部分需持車票或入場券）",
        latitude: 35.6812,
        longitude: 139.7671,
        openingHours: "08:00–22:00（依各專櫃不同）",
        paymentMethods: "信用卡、Suica、Apple Pay、現金皆可",
        seasonalNote: "春季草莓限定、秋季栗子限定口味最搶手",
      },
      souvenirInfo: {
        brand: "NEWYORK PERFECT CHEESE / PRESS BUTTER SAND / AUDREY",
        whereToBuy: "JR 東京車站南通路、羽田機場第一／二航廈、成田機場免稅店（部分款）",
        priceAndTaxFree: "¥1,080–¥2,592／盒；百貨專櫃滿 ¥5,500 可辦理退稅，機場免稅店直接免稅",
        paymentMethods: "刷卡、電子支付（Suica / QUICPay）、現金",
        seasonalNote: "全年販售＋季節限定包裝（春櫻／草莓、秋冬栗子）",
        flavorOrSpecs: "酥脆貓舌餅乾＋濃郁奶油起司／焦糖夾心，獨立小包裝好分送",
        shelfLifeAndCarryTip: "常溫保存約 10–30 天（依品牌不同），非液體可直接托運或手提上機",
      },
      recipeOrGuideInfo: null,
      subItems: [
        {
          id: "sub-nypc",
          title: "NEWYORK PERFECT CHEESE 起司脆餅",
          originalName: "NEWYORK PERFECT CHEESE",
          category: "伴手禮購物",
          summary: "薄脆貓舌餅包裹白巧克力與高濃郁切達起司條，東京車站南口最常排隊的人氣王，常溫可放約 30 天。",
          location: "JR 東京車站南通路／羽田機場",
          price: "8 入 ¥1,296／12 入 ¥1,944",
          paymentMethods: "信用卡、Suica、現金",
          seasonalNote: "全年販售（上午常售完）",
          highlights: ["獨立包裝", "鹹甜濃郁不膩"],
          latitude: 35.6812,
          longitude: 139.7671,
          checked: false,
          promotedItemId: null,
        },
        {
          id: "sub-pbs",
          title: "PRESS BUTTER SAND 焦糖奶油夾心餅",
          originalName: "PRESS BUTTER SAND",
          category: "伴手禮購物",
          summary: "雙層烤壓脆餅夾入生焦糖與鮮奶油，推薦東京車站現烤款及季節限定「甘王草莓」口味，保存期限約 7–10 天。",
          location: "JR 東京車站丸之內南口",
          price: "5 入 ¥1,107／9 入 ¥1,944",
          paymentMethods: "信用卡、交通卡、現金",
          seasonalNote: "春季限定甘王草莓、秋冬栗子口味",
          highlights: ["現場有熱呼呼現烤版", "質感灰橘禮盒"],
          latitude: 35.6806,
          longitude: 139.7662,
          checked: false,
          promotedItemId: null,
        },
        {
          id: "sub-audrey",
          title: "AUDREY 草莓花束脆餅 (Glacia)",
          originalName: "AUDREY グレイシア",
          category: "伴手禮購物",
          summary: "花束造型餅乾搭配乾燥草莓與鮮奶油餡，外觀超吸睛，很適合送禮；需留意餅乾較脆建議手提避免壓碎。",
          location: "東京車站 Gransta B1",
          price: "8 入 ¥1,296",
          paymentMethods: "信用卡、交通卡、現金",
          seasonalNote: "冬季／情人節限定鐵盒包裝",
          highlights: ["花束造型極高顏值", "易碎建議手提登機"],
          latitude: 35.6815,
          longitude: 139.7675,
          checked: false,
          promotedItemId: null,
        },
      ],
      fieldProvenance: {
        address: "original",
        coordinates: "verified_supplement",
        paymentMethods: "original",
        seasonalNote: "original",
      },
      sourceUrl: "https://www.youtube.com/watch?v=demoTokyoSouvenir",
      mergedSourceUrls: [],
      sourcePlatform: "youtube",
      sourceAuthor: "東京散步旅記",
      rawArchiveText:
        "【影片字幕備份】\n今天帶大家一次看東京車站必買 3 大伴手禮：\n1. NEWYORK PERFECT CHEESE 起司脆餅...\n2. PRESS BUTTER SAND 焦糖奶油夾心餅...\n3. AUDREY 草莓花束脆餅...",
      archivedImages: [
        {
          id: "img-demo-2",
          fileName: "tokyo_souvenirs.svg",
          mimeType: "image/svg+xml",
          dataUrl: makeSvgCover("#3B5D95", "#243A61", "🛍️ 合輯・3 項伴手禮", "NEWYORK PERFECT CHEESE", "東京車站必買伴手禮攻略"),
          caption: "YouTube 影片封存封面（保留原商品名）",
        },
      ],
      aiProviderUsed: "demo-starter",
      parentItemId: null,
      createdAt: now,
      updatedAt: now,
      deleted: false,
    },
    {
      id: "demo-kyoto-arashiyama",
      title: "京都嵐山・竹林小徑與 % ARABICA 河畔咖啡半日路線",
      originalName: "嵐山 竹林の小径 / % ARABICA Kyoto Arashiyama",
      category: "旅遊景點",
      subCategory: "自然散策",
      country: "日本",
      city: "京都",
      area: "嵐山",
      collectionIds: ["col-kyoto-autumn"],
      tags: ["日本", "京都", "嵐山", "賞楓", "咖啡散步"],
      completeness: "complete",
      supplementReason: null,
      detailedGuide:
        "### 順遊路線攻略\n想拍出空無一人的竹林小徑，建議搭乘早班 JR 山陰本線於 07:30 前抵達嵯峨嵐山站：\n1. 先從天龍寺北門進入 **竹林の小径** 拍晨光空景。\n2. 順路散步至桂川河畔的 **% ARABICA Kyoto Arashiyama**（09:00 開門，建議 08:45 排隊）點一杯 Kyoto Latte。\n3. 坐河畔石階欣賞渡月橋山景後，再往嵐山大街吃中村屋可樂餅與豆腐霜淇淋。",
      highlights: [
        "07:30 前竹林幾乎無觀光客，光線柔和最好拍",
        "% ARABICA 必點 Kyoto Latte（含煉乳微甜順口）",
      ],
      warnings: [
        "10:00 後渡月橋與竹林人潮極為擁擠",
        "楓葉季（11 月中下旬）建議提早預訂嵯峨野小火車車票",
      ],
      placeInfo: {
        address: "京都府京都市右京区嵯峨小倉山田淵山町",
        nearestStation: "JR 嵯峨嵐山站步行約 10 分鐘／嵐電嵐山站步行 5 分鐘",
        latitude: 35.0169,
        longitude: 135.6713,
        openingHours: "竹林 24 小時開放；% ARABICA 09:00–18:00",
        priceRange: "竹林免費；咖啡約 ¥550–¥700",
        paymentMethods: "% ARABICA 支援刷卡與電子支付；商店街部分老店只收現金",
        seasonalNote: "最推薦春季櫻花（3 月底–4 月初）與秋季賞楓（11 月中–12 月初）",
        ticketPrice: "竹林免費；天龍寺庭園 ¥500",
        recommendedDuration: "半日（約 3–4 小時）",
      },
      souvenirInfo: null,
      recipeOrGuideInfo: null,
      subItems: [],
      fieldProvenance: {
        address: "verified_supplement",
        coordinates: "verified_supplement",
        paymentMethods: "original",
        seasonalNote: "original",
      },
      sourceUrl: "https://www.threads.net/@kyoto_slow_walk/post/demo",
      mergedSourceUrls: [],
      sourcePlatform: "threads",
      sourceAuthor: "@kyoto_slow_walk",
      rawArchiveText:
        "嵐山竹林建議 7:30 前到才沒人，拍完去渡月橋旁的 % ARABICA 買 Kyoto Latte，商店街有些小吃只收現金記得帶日幣零錢。",
      archivedImages: [
        {
          id: "img-demo-3",
          fileName: "kyoto_arashiyama.svg",
          mimeType: "image/svg+xml",
          dataUrl: makeSvgCover("#2F7D63", "#1A4D3C", "🗺️ 京都・嵐山", "嵐山 竹林の小径", "% ARABICA 河畔晨間散步"),
          caption: "景點路線封面封存",
        },
      ],
      aiProviderUsed: "demo-starter",
      parentItemId: null,
      createdAt: now,
      updatedAt: now,
      deleted: false,
    },
    {
      id: "demo-ig-needs-supplement",
      title: "大阪黑門市場隱藏海鮮丼（IG 連結待補充）",
      originalName: null,
      category: "美食餐廳",
      subCategory: "海鮮丼",
      country: "日本",
      city: "大阪",
      area: "黑門市場",
      collectionIds: [],
      tags: ["日本", "大阪", "待補充"],
      completeness: "needs_supplement",
      supplementReason:
        "此 INSTAGRAM 連結受到登入牆限制，僅取得有限標題；請點進卡片補傳貼文截圖或貼上貼文內文，讓 AI 補全地址、價位與詳細介紹。",
      detailedGuide:
        "### 內容待補充\n原 Instagram 貼文因反爬蟲登入牆限制未能自動讀取全文。點擊下方「補傳截圖或文字」即可立即補齊完整防失效介紹！",
      highlights: ["已先保留原 IG 連結，補傳截圖後可永久離線保存"],
      warnings: [],
      placeInfo: null,
      souvenirInfo: null,
      recipeOrGuideInfo: null,
      subItems: [],
      fieldProvenance: {},
      sourceUrl: "https://www.instagram.com/reel/demoKuromon/",
      mergedSourceUrls: [],
      sourcePlatform: "instagram",
      sourceAuthor: "@osaka_eats_demo",
      rawArchiveText: null,
      archivedImages: [],
      aiProviderUsed: "free-local-rules",
      parentItemId: null,
      createdAt: now,
      updatedAt: now,
      deleted: false,
    },
  ];
}
