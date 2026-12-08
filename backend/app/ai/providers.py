"""可插拔多供應商 AI 結構化整理引擎（免 Key 規則基礎層 / Gemini / OpenAI / Claude / 自訂相容端點）。"""

from __future__ import annotations

import base64
import json
import os
import re
from typing import Any
from uuid import uuid4

import httpx

from app.dedup import deduplicate_subitems
from app.extractors.fetcher import ExtractedSource
from app.models import (
    AIConfig,
    DEFAULT_CATEGORIES,
    PlaceInfo,
    RecipeOrGuideInfo,
    SavedItem,
    SouvenirInfo,
    SubItem,
    utc_now_iso,
)

SYSTEM_PROMPT = """你是「旅藏（LuZang）」的專業內容整理與防失效封存編輯。
你的任務是將使用者收藏的社群貼文、YouTube 影片字幕、網頁文章或手機截圖，整理成「**即使原網址永久失效，讀者只看這張卡片也能完全看懂並直接出發使用**」的繁體中文結構化介紹卡片。

【嚴格規則】
1. 介面欄位說明與攻略介紹使用**台灣繁體中文**（例如：伴手禮、捷運／地鐵、刷卡、排隊、攻略）。
2. **保留商品與店家原名、不強制硬翻**：圖片／照片內的日文、韓文、英文品牌、店名、商品名、菜單品項請保留原本文字於 `originalName` 或 `title`（例如「銀座 篝（雞白湯拉麵）」、「NEWYORK PERFECT CHEESE 起司脆餅」），**不要強行直譯成容易失真的中文**，僅在需要時用繁體中文說明口味、特色或用途；同時原始封存照片會原樣保留供對照。
3. `detailedGuide` 必須寫得非常清楚、完整、有條理（分段＋條列重點），涵蓋「特色介紹、為什麼推薦、實際點餐／購買／遊玩重點與攻略」。
4. **嚴禁捏造事實**：地址、營業時間、價格、付款方式、限定季節等欄位，若來源未提及請填 `null`，不要憑空猜測。
5. `originalName` 請務必填寫原文店名／景點名／商品品牌名（如日文、韓文、英文），方便旅客現場核對包裝或招牌。
6. `category` 優先從以下 智慧中文主分類中挑選：`美食餐廳`、`旅遊景點`、`伴手禮購物`、`食譜料理`、`生活靈感`、`影音文章`、`其他`（必要時可延伸合適主分類）。
7. 特別注意擷取**付款方式（`paymentMethods`：現金／刷卡／電子支付）**與**適合季節／限定期間（`seasonalNote`）**。
8. **合輯偵測**：若內容同時推薦 2 個以上不同的店家、美食、景點或伴手禮（例如「東京必買 10 大伴手禮」「京都 5 間拉麵」），請在主卡片做完整總覽，並將每個獨立項目拆解填入 `subItems` 陣列，且自動去除同一合輯內重複提到的項目。
9. 只輸出合法的 JSON 物件，不要加 Markdown 圍欄以外的多餘說明文字。

【輸出 JSON 結構】
{
  "title": "精準吸睛的繁體中文標題",
  "originalName": "原文店名／景點名／商品品牌名（無則 null）",
  "category": "美食餐廳 | 旅遊景點 | 伴手禮購物 | 食譜料理 | 生活靈感 | 影音文章 | 其他",
  "subCategory": "細分類（如 拉麵、甜點、機場伴手禮、藥妝、神社、咖啡廳）",
  "country": "國家（繁體中文，無則 null）",
  "city": "城市（繁體中文，無則 null）",
  "area": "區域／商圈（如 銀座、祇園、新宿，無則 null）",
  "tags": ["標籤1", "標籤2"],
  "detailedGuide": "多段詳盡中文介紹與攻略（支援 Markdown 標題與條列）",
  "highlights": ["必點／必買／必看重點1", "重點2"],
  "warnings": ["避雷、排隊、訂位、只收現金或攜帶檢疫提醒"],
  "placeInfo": {
    "address": null,
    "nearestStation": null,
    "latitude": null,
    "longitude": null,
    "openingHours": null,
    "closedDays": null,
    "priceRange": null,
    "paymentMethods": null,
    "seasonalNote": null,
    "reservationTip": null,
    "ticketPrice": null,
    "recommendedDuration": null,
    "mustOrder": []
  },
  "souvenirInfo": {
    "brand": null,
    "whereToBuy": null,
    "priceAndTaxFree": null,
    "paymentMethods": null,
    "seasonalNote": null,
    "flavorOrSpecs": null,
    "shelfLifeAndCarryTip": null
  },
  "recipeOrGuideInfo": {
    "ingredients": [],
    "steps": [],
    "actionItems": []
  },
  "subItems": [
    {
      "title": "子項目中文名稱",
      "originalName": "原文名（無則 null）",
      "category": "美食餐廳 | 旅遊景點 | 伴手禮購物 | 其他",
      "summary": "清楚可獨立閱讀的介紹摘要",
      "location": "所在城市／地段／店址（無則 null）",
      "price": "參考價位（無則 null）",
      "paymentMethods": "付款方式（無則 null）",
      "seasonalNote": "限定季節／期間（無則 null）",
      "highlights": ["特色1", "特色2"]
    }
  ]
}
"""

CITY_COUNTRY_MAP: dict[str, str] = {
    "東京": "日本",
    "銀座": "日本",
    "新宿": "日本",
    "澀谷": "日本",
    "淺草": "日本",
    "上野": "日本",
    "京都": "日本",
    "大阪": "日本",
    "心齋橋": "日本",
    "道頓堀": "日本",
    "北海道": "日本",
    "札幌": "日本",
    "小樽": "日本",
    "函館": "日本",
    "沖繩": "日本",
    "那霸": "日本",
    "福岡": "日本",
    "名古屋": "日本",
    "神戶": "日本",
    "奈良": "日本",
    "橫濱": "日本",
    "輕井澤": "日本",
    "河口湖": "日本",
    "仙台": "日本",
    "廣島": "日本",
    "金澤": "日本",
    "首爾": "韓國",
    "釜山": "韓國",
    "濟州": "韓國",
    "明洞": "韓國",
    "弘大": "韓國",
    "聖水洞": "韓國",
    "台北": "台灣",
    "台中": "台灣",
    "台南": "台灣",
    "高雄": "台灣",
    "花蓮": "台灣",
    "宜蘭": "台灣",
    "曼谷": "泰國",
    "清邁": "泰國",
    "新加坡": "新加坡",
    "香港": "香港",
    "澳門": "澳門",
    "巴黎": "法國",
    "倫敦": "英國",
    "羅馬": "義大利",
    "米蘭": "義大利",
    "紐約": "美國",
    "洛杉磯": "美國",
    "舊金山": "美國",
    "雪梨": "澳洲",
    "墨爾本": "澳洲",
}

AREA_TO_CITY: dict[str, str] = {
    "銀座": "東京",
    "新宿": "東京",
    "澀谷": "東京",
    "淺草": "東京",
    "上野": "東京",
    "表參道": "東京",
    "原宿": "東京",
    "秋葉原": "東京",
    "池袋": "東京",
    "築地": "東京",
    "心齋橋": "大阪",
    "道頓堀": "大阪",
    "難波": "大阪",
    "梅田": "大阪",
    "祇園": "京都",
    "嵐山": "京都",
    "明洞": "首爾",
    "弘大": "首爾",
    "聖水洞": "首爾",
}

CATEGORY_KEYWORDS: dict[str, tuple[str, ...]] = {
    "伴手禮購物": (
        "伴手禮", "名產", "手信", "必買", "餅乾", "起司", "蛋糕", "禮盒", "藥妝",
        "免稅", "退稅", "機場買", "限定零食", "購物", "souvenir", "omiyage", "gift",
        "唐吉訶德", "機場限定", "百貨地下街", "保存期限", "冷藏",
    ),
    "美食餐廳": (
        "拉麵", "雞白湯", "燒肉", "壽司", "居酒屋", "咖啡廳", "甜點", "抹茶", "美食", "餐廳",
        "必吃", "排隊", "訂位", "早午餐", "和牛", "烏龍麵", "豚骨", "海鮮丼", "丼飯",
        "小吃", "夜市", "菜單", "必點", "食堂", "燒鳥", "串燒", "天婦羅", "鰻魚", "定食",
        "壽喜燒", "涮涮鍋", "麵包", "霜淇淋", "餐酒館", "營業時間", "ramen", "sushi", "cafe", "restaurant",
    ),
    "旅遊景點": (
        "景點", "行程", "自由行", "神社", "寺廟", "展望台", "美術館", "博物館", "樂園",
        "溫泉", "飯店", "住宿", "門票", "一日遊", "五天四夜", "賞櫻", "賞楓", "夜景",
        "交通", "周遊券", "travel", "itinerary", "hotel", "temple", "park",
    ),
    "食譜料理": (
        "食譜", "食材", "做法", "步驟", "調味", "氣炸鍋", "電鍋", "烘培", "烘焙",
        "煮法", "料理", "recipe", "ingredients", "tbsp", "克", "大匙",
    ),
    "生活靈感": (
        "收納", "穿搭", "居家", "佈置", "設計", "手作", "風格", "小物", "露營", "裝潢",
    ),
    "影音文章": (
        "教學", "評測", "開箱", "心得", "整理", "筆記", "工具", "書單", "電影", "影集",
    ),
}


def resolve_ai_config(req_config: AIConfig) -> AIConfig:
    """合併請求端設定與環境變數預設值（請求端 Key 優先且不落地保存）。"""
    provider = req_config.provider
    if provider == "free":
        env_default = os.getenv("LUZANG_DEFAULT_AI_PROVIDER", "free").strip().lower()
        if env_default in ("gemini", "openai", "claude", "custom"):
            provider = env_default  # type: ignore[assignment]

    api_key = req_config.apiKey
    model = req_config.model
    base_url = req_config.baseUrl

    if provider == "gemini":
        api_key = api_key or os.getenv("GEMINI_API_KEY")
        model = model or os.getenv("GEMINI_MODEL", "gemini-3.6-flash")
    elif provider == "openai":
        api_key = api_key or os.getenv("OPENAI_API_KEY")
        model = model or os.getenv("OPENAI_MODEL", "gpt-4o-mini")
    elif provider == "claude":
        api_key = api_key or os.getenv("ANTHROPIC_API_KEY")
        model = model or os.getenv("ANTHROPIC_MODEL", "claude-3-5-haiku-latest")
    elif provider == "custom":
        api_key = api_key or os.getenv("CUSTOM_AI_API_KEY")
        model = model or os.getenv("CUSTOM_AI_MODEL", "gpt-4o-mini")
        base_url = base_url or os.getenv("CUSTOM_AI_BASE_URL")

    # 若選了雲端供應商卻沒有 Key（且非自訂免 Key 本機端點），安全退回免費模式
    if provider in ("gemini", "openai", "claude") and not api_key:
        provider = "free"

    return AIConfig(provider=provider, apiKey=api_key, model=model, baseUrl=base_url)


def _extract_json_object(raw_text: str) -> dict[str, Any]:
    text = raw_text.strip()
    if text.startswith("```"):
        text = re.sub(r"^```(?:json)?\s*", "", text)
        text = re.sub(r"\s*```$", "", text)
    try:
        return json.loads(text)
    except Exception:
        start = text.find("{")
        end = text.rfind("}")
        if start != -1 and end != -1 and end > start:
            return json.loads(text[start : end + 1])
        raise ValueError("AI 回傳內容不是合法 JSON")


def _extract_regex_field(text: str, patterns: list[str]) -> str | None:
    for pat in patterns:
        m = re.search(pat, text, flags=re.IGNORECASE | re.MULTILINE)
        if m:
            val = m.group(1).strip(" ：:\t\r\n。")
            if val:
                return val[:180]
    return None


def _detect_location(text: str) -> tuple[str | None, str | None, str | None]:
    country = None
    city = None
    area = None
    for a, c in AREA_TO_CITY.items():
        if a in text:
            area = a
            city = c
            country = CITY_COUNTRY_MAP.get(c)
            break
    if not city:
        for c, co in CITY_COUNTRY_MAP.items():
            if c in text:
                city = AREA_TO_CITY.get(c, c)
                country = co
                break
    if not country:
        for co in ("日本", "韓國", "台灣", "泰國", "新加坡", "香港", "澳門", "法國", "英國", "義大利", "美國", "澳洲"):
            if co in text:
                country = co
                break
    return country, city, area


def _detect_category(text: str) -> str:
    scores: dict[str, int] = {cat: 0 for cat in DEFAULT_CATEGORIES}
    lower = text.lower()
    for cat, words in CATEGORY_KEYWORDS.items():
        for w in words:
            if w.lower() in lower:
                scores[cat] += 1
    best_cat, best_score = max(scores.items(), key=lambda kv: kv[1])
    return best_cat if best_score > 0 else "影音文章"


def _extract_subitems_rule_based(text: str, default_category: str, default_city: str | None) -> list[SubItem]:
    """從編號清單（如 1. xxx / ① xxx / Top 1，支援多行與單行合輯）自動偵測合輯多筆推薦項目。"""
    pattern = re.compile(
        r"(?:^|\n)\s*(?:(?:\d{1,2})[\.、\)\]]|[①②③④⑤⑥⑦⑧⑨⑩]|Top\s*\d+|No\.?\s*\d+)\s*([^\n]{2,90})(?:\n([^\n]{0,240}))?",
        flags=re.IGNORECASE,
    )
    matches = list(pattern.finditer(text))
    pairs: list[tuple[str, str]] = []
    if len(matches) >= 2:
        for m in matches[:20]:
            pairs.append((m.group(1).strip(" ：:-"), (m.group(2) or "").strip()))
    else:
        inline_marker = re.compile(
            r"(?:^|[\s：:，,;；])(?<!\d)(?:(?:\d{1,2})[\.、\)]|[①②③④⑤⑥⑦⑧⑨⑩]|Top\s*\d+|No\.?\s*\d+)\s*",
            flags=re.IGNORECASE,
        )
        inline_matches = list(inline_marker.finditer(text))
        if len(inline_matches) < 2:
            return []
        for idx, m in enumerate(inline_matches[:20]):
            end_pos = inline_matches[idx + 1].start() if idx + 1 < len(inline_matches) else len(text)
            chunk = text[m.end() : end_pos].strip(" ：:-\r\n")
            if not chunk:
                continue
            lines = [ln.strip() for ln in chunk.splitlines() if ln.strip()]
            head = lines[0][:90] if lines else ""
            detail = " ".join(lines[1:])[:240] if len(lines) > 1 else ""
            pairs.append((head, detail))

    items: list[SubItem] = []
    for head, detail in pairs:
        if len(head) < 2:
            continue
        sub_text = f"{head} {detail}".strip()
        sub_cat = _detect_category(sub_text) if any(w in sub_text for ws in CATEGORY_KEYWORDS.values() for w in ws) else default_category
        price = _extract_regex_field(sub_text, [r"([¥￥$＄]\s*[\d,]+(?:\s*[~～-]\s*[¥￥$＄]?\s*[\d,]+)?)", r"(?:約|售價|價格|NT\$)\s*([^\s，,。)）]{2,20})"])
        pay = _extract_regex_field(sub_text, [r"(只收現金|僅收現金|可刷卡[^\s，,。)）;；]*|現金[^\s，,。)）;；]*|支援\s*(?:刷卡|Suica|ICOCA|PayPay|Apple Pay)[^，,。)）;；\n]*)"])
        season = _extract_regex_field(sub_text, [r"((?:春|夏|秋|冬|櫻花|楓葉|草莓|期間|季節|數量)限定[^，,。)）;；\n]*)"])
        items.append(
            SubItem(
                id=str(uuid4()),
                title=head[:60],
                category=sub_cat,
                summary=detail or f"摘錄自合輯推薦項目「{head}」，可一鍵轉存獨立卡片補齊地址與詳細資訊。",
                location=default_city,
                price=price,
                paymentMethods=pay,
                seasonalNote=season,
                highlights=[detail[:60]] if detail else [],
            )
        )
    return deduplicate_subitems(items)


def run_free_rule_organizer(
    source: ExtractedSource,
    pasted_text: str | None = None,
    user_notes: str | None = None,
    collection_ids: list[str] | None = None,
) -> SavedItem:
    """免 API Key 的免費結構化整理引擎（不依賴付費模型即可穩定分類與封存）。"""
    combined = source.combined_text(pasted_text=pasted_text, user_notes=user_notes)
    category = _detect_category(combined or (source.title or ""))
    country, city, area = _detect_location(combined)

    # 標題決定
    title = source.title
    if not title and pasted_text:
        first_line = next((ln.strip() for ln in pasted_text.splitlines() if ln.strip()), "")
        title = first_line[:60] if first_line else None
    if not title:
        title = "手機截圖收藏（待補標題）" if source.archived_images else (source.url or "未命名收藏")

    # 萃取原文名稱（僅限包含英文字母、日文假名或韓文諺文的括號內容，避免誤抓「只收現金」等中文備註）
    original_name = None
    for orig_match in re.finditer(r"[（(]([^()（）\n]{2,45})[)）]", title + "\n" + combined[:400]):
        candidate = orig_match.group(1).strip()
        if re.search(r"[A-Za-z\u3040-\u30ff\uac00-\ud7af]", candidate) and not candidate.lower().startswith("http"):
            original_name = candidate
            break

    address = _extract_regex_field(combined, [r"(?:地址|住所|地點|Address)[：:]\s*([^\n]+)"])
    station = _extract_regex_field(combined, [r"(?:交通|最近車站|車站|地鐵|捷運)[：:]\s*([^\n]+)"])
    hours = _extract_regex_field(combined, [r"(?:營業時間|營業|開放時間|時間)[：:]\s*([^\n]+)"])
    closed = _extract_regex_field(combined, [r"(?:公休日|公休|休館日|定休日)[：:]\s*([^\n]+)"])
    price = _extract_regex_field(
        combined,
        [
            r"(?:價位|價格|售價|費用|門票|人均|預算)[：:]\s*([^\n]+)",
            r"([¥￥]\s*[\d,]+(?:\s*[~～-]\s*[¥￥]?\s*[\d,]+)?)",
        ],
    )
    payment = _extract_regex_field(
        combined,
        [
            r"(?:付款方式|支付方式|付款|結帳)[：:]\s*([^\n]+)",
            r"((?:只收現金|僅收現金|現金為主|可刷卡|支援刷卡|可刷\s*Suica|接受\s*Apple Pay|支援電子支付)[^\n，,。)）;；]*)",
        ],
    )
    seasonal = _extract_regex_field(
        combined,
        [
            r"(?:適合季節|限定期間|季節限定|期間限定|最佳季節)[：:]\s*([^\n]+)",
            r"((?:春季|夏季|秋季|冬季|櫻花季|賞楓季|期間|季節|限量)限定[^\n，,。]*)",
        ],
    )
    reservation = _extract_regex_field(combined, [r"(?:訂位|預約|排隊)[：:]\s*([^\n]+)"])
    where_to_buy = _extract_regex_field(combined, [r"(?:購買地點|哪裡買|販售地點|分店|機場)[：:]\s*([^\n]+)"])
    shelf_life = _extract_regex_field(combined, [r"(?:保存期限|賞味期限|保存方式|攜帶注意)[：:]\s*([^\n]+)"])

    sub_items = _extract_subitems_rule_based(combined, category, city)

    # 萃取重點條列
    highlights: list[str] = []
    for line in combined.splitlines():
        s = line.strip()
        if s.startswith(("-", "•", "・", "★", "☆", "✅", "👉", "🔥")) and len(s) > 4:
            highlights.append(s.lstrip("-•・★☆✅👉🔥 ").strip()[:100])
    if not highlights and combined:
        sentences = [s.strip() for s in re.split(r"[。！？\n]+", combined) if len(s.strip()) >= 12]
        highlights = sentences[:4]

    warnings: list[str] = []
    for kw in ("只收現金", "僅收現金", "排隊", "預約", "公休", "冷藏", "液體", "肉類", "檢疫", "提早售完", "限量"):
        for line in combined.splitlines():
            if kw in line and len(line.strip()) <= 140:
                warnings.append(line.strip())
                break
    warnings = list(dict.fromkeys(warnings))[:5]

    # 組合可獨立閱讀的防失效詳盡中文介紹
    guide_sections: list[str] = [f"### 重點總覽\n**{title}**"]
    meta_bits = [b for b in (country, city, area, category) if b]
    if meta_bits:
        guide_sections.append("分類與地區：" + " · ".join(meta_bits))
    if sub_items:
        guide_sections.append(
            f"### 合輯收錄項目（共 {len(sub_items)} 項）\n"
            + "\n".join(f"- **{s.title}**：{s.summary}" for s in sub_items[:12])
        )
    if combined:
        clean_excerpt = combined[:2400]
        guide_sections.append(f"### 完整內容整理與防失效紀錄\n{clean_excerpt}")
    else:
        guide_sections.append(
            "### 內容待補充\n目前尚未擷取到足夠內文（可能受社群登入牆限制，或僅上傳截圖且未啟用視覺 AI 模型）。"
            "請點擊「補件／重新整理」貼上貼文文字，或於設定頁填入免費 Gemini／ChatGPT／Claude API Key（或於 iPhone 端啟用本機 Vision OCR）。"
        )

    provenance: dict[str, Any] = {}
    for k, v in (
        ("address", address),
        ("openingHours", hours),
        ("priceRange", price),
        ("paymentMethods", payment),
        ("seasonalNote", seasonal),
    ):
        if v:
            provenance[k] = "original"

    place_info = None
    souvenir_info = None
    recipe_info = None
    if category in ("美食餐廳", "旅遊景點"):
        place_info = PlaceInfo(
            address=address,
            nearestStation=station,
            openingHours=hours,
            closedDays=closed,
            priceRange=price,
            paymentMethods=payment,
            seasonalNote=seasonal,
            reservationTip=reservation,
            mustOrder=highlights[:4] if category == "美食餐廳" else [],
        )
    elif category == "伴手禮購物":
        souvenir_info = SouvenirInfo(
            brand=original_name,
            whereToBuy=where_to_buy or address,
            priceAndTaxFree=price,
            paymentMethods=payment,
            seasonalNote=seasonal,
            flavorOrSpecs="；".join(highlights[:3]) if highlights else None,
            shelfLifeAndCarryTip=shelf_life,
        )
        if address:
            place_info = PlaceInfo(address=address, openingHours=hours, paymentMethods=payment, seasonalNote=seasonal)
    else:
        recipe_info = RecipeOrGuideInfo(actionItems=highlights[:5])

    completeness = "needs_supplement" if source.scrape_incomplete else "complete"
    supplement_reason = source.supplement_reason
    # 若只有上傳截圖卻沒有任何文字（且使用免費規則引擎無法看圖 OCR），標記待補充提醒
    if source.archived_images and len(combined) < 25:
        completeness = "needs_supplement"
        supplement_reason = (
            "已安全封存你的截圖！目前電腦端為免 API Key 模式無法直接看圖辨識，"
            "建議於 iPhone 端用內建免費 Vision OCR 自動辨識，或於設定填入 Gemini／ChatGPT／Claude API Key 讓 AI 直接讀圖整理。"
        )

    tags = [t for t in (country, city, area, category) if t]
    if sub_items:
        tags.append("合輯懶人包")

    now = utc_now_iso()
    return SavedItem(
        title=title,
        originalName=original_name,
        category=category,
        country=country,
        city=city,
        area=area,
        collectionIds=list(collection_ids or []),
        tags=list(dict.fromkeys(tags)),
        completeness=completeness,
        supplementReason=supplement_reason,
        detailedGuide="\n\n".join(guide_sections),
        highlights=highlights[:6],
        warnings=warnings,
        placeInfo=place_info,
        souvenirInfo=souvenir_info,
        recipeOrGuideInfo=recipe_info,
        subItems=sub_items,
        fieldProvenance=provenance,
        sourceUrl=source.url,
        sourcePlatform=source.platform,
        sourceAuthor=source.author,
        rawArchiveText=combined or None,
        archivedImages=source.archived_images,
        aiProviderUsed="free-local-rules",
        createdAt=now,
        updatedAt=now,
    )


def _split_data_url(data_url: str) -> tuple[str, str]:
    if "," in data_url and data_url.startswith("data:"):
        header, b64 = data_url.split(",", 1)
        mime = header.split(";")[0].replace("data:", "") or "image/jpeg"
        return mime, b64
    return "image/jpeg", base64.b64encode(data_url.encode("utf-8")).decode("ascii")


async def _call_gemini(config: AIConfig, prompt: str, images_data_urls: list[str]) -> dict[str, Any]:
    model = config.model or "gemini-3.6-flash"
    endpoint = f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
    parts: list[dict[str, Any]] = [{"text": prompt}]
    for data_url in images_data_urls[:4]:
        mime, b64 = _split_data_url(data_url)
        parts.append({"inlineData": {"mimeType": mime, "data": b64}})

    # 注意：遵循 Gemini 3.6+ 規範，不傳送已棄用的 temperature / top_p / top_k 參數
    payload: dict[str, Any] = {
        "systemInstruction": {"parts": [{"text": SYSTEM_PROMPT}]},
        "contents": [{"role": "user", "parts": parts}],
        "generationConfig": {"responseMimeType": "application/json"},
    }
    async with httpx.AsyncClient(timeout=45.0) as client:
        resp = await client.post(
            endpoint,
            headers={"x-goog-api-key": config.apiKey or "", "Content-Type": "application/json"},
            json=payload,
        )
        resp.raise_for_status()
        data = resp.json()
        text = data["candidates"][0]["content"]["parts"][0]["text"]
        return _extract_json_object(text)


async def _call_openai_compatible(config: AIConfig, prompt: str, images_data_urls: list[str]) -> dict[str, Any]:
    base = (config.baseUrl or "https://api.openai.com/v1").rstrip("/")
    endpoint = f"{base}/chat/completions"
    model = config.model or "gpt-4o-mini"

    user_content: list[dict[str, Any]] = [{"type": "text", "text": prompt}]
    for data_url in images_data_urls[:4]:
        user_content.append({"type": "image_url", "image_url": {"url": data_url}})

    headers = {"Content-Type": "application/json"}
    if config.apiKey:
        headers["Authorization"] = f"Bearer {config.apiKey}"

    payload: dict[str, Any] = {
        "model": model,
        "messages": [
            {"role": "system", "content": SYSTEM_PROMPT},
            {"role": "user", "content": user_content},
        ],
        "response_format": {"type": "json_object"},
    }
    async with httpx.AsyncClient(timeout=45.0) as client:
        resp = await client.post(endpoint, headers=headers, json=payload)
        resp.raise_for_status()
        data = resp.json()
        text = data["choices"][0]["message"]["content"]
        return _extract_json_object(text)


async def _call_claude(config: AIConfig, prompt: str, images_data_urls: list[str]) -> dict[str, Any]:
    endpoint = "https://api.anthropic.com/v1/messages"
    model = config.model or "claude-3-5-haiku-latest"

    content_blocks: list[dict[str, Any]] = []
    for data_url in images_data_urls[:4]:
        mime, b64 = _split_data_url(data_url)
        content_blocks.append(
            {
                "type": "image",
                "source": {"type": "base64", "media_type": mime, "data": b64},
            }
        )
    content_blocks.append({"type": "text", "text": prompt})

    payload = {
        "model": model,
        "max_tokens": 4096,
        "system": SYSTEM_PROMPT,
        "messages": [{"role": "user", "content": content_blocks}],
    }
    async with httpx.AsyncClient(timeout=45.0) as client:
        resp = await client.post(
            endpoint,
            headers={
                "x-api-key": config.apiKey or "",
                "anthropic-version": "2023-06-01",
                "Content-Type": "application/json",
            },
            json=payload,
        )
        resp.raise_for_status()
        data = resp.json()
        text_parts = [blk.get("text", "") for blk in data.get("content", []) if blk.get("type") == "text"]
        return _extract_json_object("\n".join(text_parts))


def _build_item_from_llm_json(
    parsed: dict[str, Any],
    source: ExtractedSource,
    combined_raw: str,
    collection_ids: list[str] | None,
    provider_label: str,
) -> SavedItem:
    place_raw = parsed.get("placeInfo")
    place_info = PlaceInfo(**place_raw) if isinstance(place_raw, dict) and any(place_raw.values()) else None

    souvenir_raw = parsed.get("souvenirInfo")
    souvenir_info = SouvenirInfo(**souvenir_raw) if isinstance(souvenir_raw, dict) and any(souvenir_raw.values()) else None

    recipe_raw = parsed.get("recipeOrGuideInfo")
    recipe_info = RecipeOrGuideInfo(**recipe_raw) if isinstance(recipe_raw, dict) and any(recipe_raw.values()) else None

    sub_items: list[SubItem] = []
    for raw_sub in parsed.get("subItems") or []:
        if isinstance(raw_sub, dict) and raw_sub.get("title"):
            sub_items.append(
                SubItem(
                    title=str(raw_sub["title"]),
                    originalName=raw_sub.get("originalName"),
                    category=str(raw_sub.get("category") or parsed.get("category") or "美食餐廳"),
                    summary=str(raw_sub.get("summary") or raw_sub["title"]),
                    location=raw_sub.get("location"),
                    price=raw_sub.get("price"),
                    paymentMethods=raw_sub.get("paymentMethods"),
                    seasonalNote=raw_sub.get("seasonalNote"),
                    highlights=list(raw_sub.get("highlights") or []),
                )
            )
    sub_items = deduplicate_subitems(sub_items)

    provenance: dict[str, Any] = {}
    if place_info:
        for f in ("address", "openingHours", "priceRange", "paymentMethods", "seasonalNote"):
            if getattr(place_info, f):
                provenance[f] = "original"
    if souvenir_info:
        for f in ("whereToBuy", "priceAndTaxFree", "paymentMethods", "seasonalNote"):
            if getattr(souvenir_info, f):
                provenance[f] = "original"

    has_enough = bool((parsed.get("detailedGuide") or "").strip()) and (
        not source.scrape_incomplete or bool(source.archived_images) or len(combined_raw) >= 30
    )

    now = utc_now_iso()
    return SavedItem(
        title=str(parsed.get("title") or source.title or "未命名收藏"),
        originalName=parsed.get("originalName"),
        category=str(parsed.get("category") or "其他"),
        subCategory=parsed.get("subCategory"),
        country=parsed.get("country"),
        city=parsed.get("city"),
        area=parsed.get("area"),
        collectionIds=list(collection_ids or []),
        tags=list(parsed.get("tags") or []),
        completeness="complete" if has_enough else "needs_supplement",
        supplementReason=None if has_enough else source.supplement_reason,
        detailedGuide=str(parsed.get("detailedGuide") or combined_raw or "尚未取得介紹內容。"),
        highlights=list(parsed.get("highlights") or []),
        warnings=list(parsed.get("warnings") or []),
        placeInfo=place_info,
        souvenirInfo=souvenir_info,
        recipeOrGuideInfo=recipe_info,
        subItems=sub_items,
        fieldProvenance=provenance,
        sourceUrl=source.url,
        sourcePlatform=source.platform,
        sourceAuthor=source.author,
        rawArchiveText=combined_raw or None,
        archivedImages=source.archived_images,
        aiProviderUsed=provider_label,
        createdAt=now,
        updatedAt=now,
    )


async def organize_with_ai(
    source: ExtractedSource,
    ai_config: AIConfig,
    pasted_text: str | None = None,
    user_notes: str | None = None,
    collection_ids: list[str] | None = None,
) -> tuple[SavedItem, str | None]:
    """依據選擇的供應商執行 AI 分類與詳盡介紹整理；雲端失敗時安全降級至免費規則層並回傳提示訊息。"""
    resolved = resolve_ai_config(ai_config)
    combined = source.combined_text(pasted_text=pasted_text, user_notes=user_notes)

    if resolved.provider == "free":
        return run_free_rule_organizer(source, pasted_text, user_notes, collection_ids), None

    image_urls = [img.dataUrl for img in source.archived_images if img.dataUrl]
    user_prompt = (
        f"來源平台：{source.platform}\n"
        f"來源網址：{source.url or '無（截圖或手動輸入）'}\n"
        f"附加截圖數量：{len(image_urls)}\n\n"
        f"請根據以下原始素材（以及附上的截圖圖片，若有）產出極度詳盡、原網址失效也能完全看懂的繁體中文結構化 JSON：\n\n"
        f"{combined or '（無文字素材，請直接辨識附上之圖片內容並詳盡整理）'}"
    )

    try:
        if resolved.provider == "gemini":
            parsed = await _call_gemini(resolved, user_prompt, image_urls)
            label = f"gemini:{resolved.model}"
        elif resolved.provider in ("openai", "custom"):
            parsed = await _call_openai_compatible(resolved, user_prompt, image_urls)
            label = f"{resolved.provider}:{resolved.model}"
        elif resolved.provider == "claude":
            parsed = await _call_claude(resolved, user_prompt, image_urls)
            label = f"claude:{resolved.model}"
        else:
            return run_free_rule_organizer(source, pasted_text, user_notes, collection_ids), None

        item = _build_item_from_llm_json(parsed, source, combined, collection_ids, label)
        return item, None
    except Exception as exc:
        fallback = run_free_rule_organizer(source, pasted_text, user_notes, collection_ids)
        warning = f"雲端 AI（{resolved.provider}）呼叫失敗（{type(exc).__name__}），已自動改用免費本地整理模式完成初步歸檔。"
        return fallback, warning
