"""智慧重複偵測與自動合併去重引擎（店家、美食、伴手禮、景點、網址）。"""

from __future__ import annotations

import re
import unicodedata
from dataclasses import dataclass
from urllib.parse import parse_qsl, urlencode, urlparse, urlunparse

from app.models import PlaceInfo, RecipeOrGuideInfo, SavedItem, SouvenirInfo, SubItem, utc_now_iso

TRACKING_QUERY_PREFIXES = ("utm_", "fbclid", "igshid", "igsh", "si", "ref", "spm", "share_id", "s")

NOISE_TITLE_TOKENS = (
    "必吃",
    "必買",
    "推薦",
    "攻略",
    "開箱",
    "心得",
    "排隊名店",
    "超人氣",
    "日本",
    "東京",
    "大阪",
    "京都",
    "北海道",
    "沖繩",
    "首爾",
    "台北",
    "本店",
    "總店",
    "分店",
)


def normalize_url(url: str | None) -> str | None:
    if not url or not url.strip():
        return None
    try:
        parsed = urlparse(url.strip())
        host = (parsed.hostname or "").lower()
        if host.startswith("www."):
            host = host[4:]
        if host.startswith("m."):
            host = host[2:]
        path = parsed.path.rstrip("/")
        clean_params = [
            (k, v)
            for k, v in parse_qsl(parsed.query, keep_blank_values=False)
            if not any(k.lower().startswith(prefix) for prefix in TRACKING_QUERY_PREFIXES)
        ]
        clean_query = urlencode(sorted(clean_params))
        return urlunparse(("https", host, path, "", clean_query, ""))
    except Exception:
        return url.strip().lower()


def normalize_entity_name(name: str | None) -> str:
    """正規化店名／商品／美食名稱，去除空白、標點與全半形差異以便比對重複。"""
    if not name:
        return ""
    text = unicodedata.normalize("NFKC", name).lower().strip()
    # 移除括號內補充資訊前的純主體可額外比對，此處先清理標點與空白
    text = re.sub(r"[\s\-_·•・‧'\"`’‘「」『』【】\[\]()（）《》〈〉,.，。!！?？:：;；/|\\~～]+", "", text)
    return text


def core_entity_name(name: str | None) -> str:
    """進一步去除常見行銷修飾字，供同城市同分類的精準重複比對。"""
    norm = normalize_entity_name(name)
    for token in NOISE_TITLE_TOKENS:
        norm = norm.replace(token, "")
    return norm


def _entity_keys(item: SavedItem) -> set[str]:
    keys: set[str] = set()
    candidates: list[str] = []
    for raw in (item.title, item.originalName):
        if not raw:
            continue
        candidates.append(raw)
        # 拆分副標（如「銀座 篝 本店｜米其林推薦...」取主店名「銀座 篝 本店」）
        lead = re.split(r"[｜|—\-:：]", raw, maxsplit=1)[0].strip()
        if lead:
            candidates.append(lead)
        # 去除括號別名（如「銀座 篝 本店 (Ginza Kagari)」拆出主名與英文別名）
        no_paren = re.sub(r"[（(][^）)]*[）)]", "", raw).strip()
        if no_paren:
            candidates.append(no_paren)
        for inner in re.findall(r"[（(]([^）)]+)[）)]", raw):
            if inner.strip():
                candidates.append(inner.strip())

    for cand in candidates:
        n = normalize_entity_name(cand)
        if len(n) >= 2:
            keys.add(n)
        c = core_entity_name(cand)
        if len(c) >= 3:
            keys.add(c)
    if item.souvenirInfo and item.souvenirInfo.brand and item.title:
        combo = normalize_entity_name(f"{item.souvenirInfo.brand}{item.title}")
        if len(combo) >= 3:
            keys.add(combo)
    return keys


def _normalized_address(item: SavedItem) -> str:
    raw = (item.placeInfo.address if item.placeInfo else None) or (
        item.souvenirInfo.whereToBuy if item.souvenirInfo else None
    )
    return normalize_entity_name(raw)


def is_duplicate_item(a: SavedItem, b: SavedItem) -> tuple[bool, str | None]:
    """判斷兩筆收藏是否指向同一店家、美食、景點、商品或網址。"""
    if a.id == b.id:
        return False, None
    if a.deleted or b.deleted:
        return False, None

    # 合輯主卡片與從該合輯拆分獨立出的子卡片絕不互相合併；合輯總覽亦不與單筆店家誤合併
    if a.parentItemId == b.id or b.parentItemId == a.id:
        return False, None
    if bool(a.subItems) != bool(b.subItems):
        return False, None

    # 1. 來源網址正規化相同（若兩筆皆是拆自同一合輯的不同店家／伴手禮，則不單憑合輯網址判定重複）
    same_parent_siblings = bool(a.parentItemId and a.parentItemId == b.parentItemId)
    if not same_parent_siblings:
        urls_a = {normalize_url(u) for u in [a.sourceUrl, *a.mergedSourceUrls] if normalize_url(u)}
        urls_b = {normalize_url(u) for u in [b.sourceUrl, *b.mergedSourceUrls] if normalize_url(u)}
        if urls_a and urls_b and (urls_a & urls_b):
            return True, "相同來源網址"

    # 2. 原文名稱完全匹配（例如同一家店「銀座 篝」或同商品「NEWYORK PERFECT CHEESE」）
    orig_a = normalize_entity_name(a.originalName)
    orig_b = normalize_entity_name(b.originalName)
    same_city = bool(a.city and b.city and normalize_entity_name(a.city) == normalize_entity_name(b.city))
    same_cat = a.category == b.category
    if orig_a and orig_b and len(orig_a) >= 3 and (orig_a == orig_b or orig_a in orig_b or orig_b in orig_a):
        if not a.city or not b.city or same_city:
            return True, "相同原文店名／品名"

    # 3. 標題／實體主名匹配（含前綴副標拆解與同城同類子字串比對）
    keys_a = _entity_keys(a)
    keys_b = _entity_keys(b)
    overlap = keys_a & keys_b
    if overlap and (same_city or same_cat or (not a.city and not b.city)):
        return True, "相同店家／美食／商品名稱"

    if same_city and same_cat:
        for ka in keys_a:
            if len(ka) < 3:
                continue
            for kb in keys_b:
                if len(kb) < 3:
                    continue
                if ka in kb or kb in ka:
                    return True, "相同店家／美食／商品名稱"

    # 4. 同分類且地址高度一致（如「東京都中央区銀座6412」與「東京都中央区銀座64121f」）
    addr_a = _normalized_address(a)
    addr_b = _normalized_address(b)
    if same_cat and len(addr_a) >= 8 and len(addr_b) >= 8 and (addr_a in addr_b or addr_b in addr_a):
        return True, "相同地址與分類"

    # 5. 地理座標極近（< 50 公尺）且名稱有包含關係
    if (
        a.placeInfo
        and b.placeInfo
        and a.placeInfo.latitude is not None
        and a.placeInfo.longitude is not None
        and b.placeInfo.latitude is not None
        and b.placeInfo.longitude is not None
    ):
        dlat = abs(a.placeInfo.latitude - b.placeInfo.latitude)
        dlon = abs(a.placeInfo.longitude - b.placeInfo.longitude)
        if dlat < 0.0005 and dlon < 0.0005:
            na = normalize_entity_name(a.title)
            nb = normalize_entity_name(b.title)
            if na and nb and (na in nb or nb in na):
                return True, "相同座標與店名"

    return False, None


def _dedup_str_list(a: list[str], b: list[str]) -> list[str]:
    result: list[str] = []
    seen: set[str] = set()
    for val in [*a, *b]:
        cleaned = val.strip()
        key = normalize_entity_name(cleaned)
        if cleaned and key not in seen:
            seen.add(key)
            result.append(cleaned)
    return result


def _merge_place_info(base: PlaceInfo | None, incoming: PlaceInfo | None) -> PlaceInfo | None:
    if not base and not incoming:
        return None
    if not base:
        return incoming.model_copy(deep=True) if incoming else None
    if not incoming:
        return base.model_copy(deep=True)
    merged = base.model_copy(deep=True)
    for field in (
        "address",
        "nearestStation",
        "latitude",
        "longitude",
        "openingHours",
        "closedDays",
        "priceRange",
        "paymentMethods",
        "seasonalNote",
        "reservationTip",
        "ticketPrice",
        "recommendedDuration",
    ):
        if getattr(merged, field) in (None, "") and getattr(incoming, field) not in (None, ""):
            setattr(merged, field, getattr(incoming, field))
    merged.mustOrder = _dedup_str_list(merged.mustOrder, incoming.mustOrder)
    return merged


def _merge_souvenir_info(base: SouvenirInfo | None, incoming: SouvenirInfo | None) -> SouvenirInfo | None:
    if not base and not incoming:
        return None
    if not base:
        return incoming.model_copy(deep=True) if incoming else None
    if not incoming:
        return base.model_copy(deep=True)
    merged = base.model_copy(deep=True)
    for field in (
        "brand",
        "whereToBuy",
        "priceAndTaxFree",
        "paymentMethods",
        "seasonalNote",
        "flavorOrSpecs",
        "shelfLifeAndCarryTip",
    ):
        if getattr(merged, field) in (None, "") and getattr(incoming, field) not in (None, ""):
            setattr(merged, field, getattr(incoming, field))
    return merged


def _merge_recipe_info(base: RecipeOrGuideInfo | None, incoming: RecipeOrGuideInfo | None) -> RecipeOrGuideInfo | None:
    if not base and not incoming:
        return None
    if not base:
        return incoming.model_copy(deep=True) if incoming else None
    if not incoming:
        return base.model_copy(deep=True)
    return RecipeOrGuideInfo(
        ingredients=_dedup_str_list(base.ingredients, incoming.ingredients),
        steps=_dedup_str_list(base.steps, incoming.steps),
        actionItems=_dedup_str_list(base.actionItems, incoming.actionItems),
    )


def deduplicate_subitems(subitems: list[SubItem]) -> list[SubItem]:
    """去除合輯內部重複出現的店家／商品子項目，只留一份。"""
    unique: list[SubItem] = []
    seen_keys: set[str] = set()
    for sub in subitems:
        key = normalize_entity_name(sub.originalName or sub.title) or normalize_entity_name(sub.title)
        if key and key in seen_keys:
            continue
        if key:
            seen_keys.add(key)
        unique.append(sub)
    return unique


def merge_duplicate_items(kept: SavedItem, duplicate: SavedItem) -> SavedItem:
    """將重複項目的有效細節安全合併進保留卡片，只保留一份。"""
    merged = kept.model_copy(deep=True)

    # 補齊空白基本欄位
    for field in ("originalName", "subCategory", "country", "city", "area", "sourceAuthor"):
        if getattr(merged, field) in (None, "") and getattr(duplicate, field) not in (None, ""):
            setattr(merged, field, getattr(duplicate, field))

    # 完整度升級
    if merged.completeness == "needs_supplement" and duplicate.completeness == "complete":
        merged.completeness = "complete"
        merged.supplementReason = None

    # 保留更詳盡的介紹；若另一篇也有獨立補充內容則附加
    g1 = (merged.detailedGuide or "").strip()
    g2 = (duplicate.detailedGuide or "").strip()
    if len(g2) > len(g1) + 40:
        merged.detailedGuide = g2
    elif g2 and normalize_entity_name(g2[:60]) not in normalize_entity_name(g1):
        merged.detailedGuide = f"{g1}\n\n---\n### 合併補充紀錄\n{g2}" if g1 else g2

    merged.highlights = _dedup_str_list(merged.highlights, duplicate.highlights)
    merged.warnings = _dedup_str_list(merged.warnings, duplicate.warnings)
    merged.tags = _dedup_str_list(merged.tags, duplicate.tags)
    merged.collectionIds = list(dict.fromkeys([*merged.collectionIds, *duplicate.collectionIds]))

    merged.placeInfo = _merge_place_info(merged.placeInfo, duplicate.placeInfo)
    merged.souvenirInfo = _merge_souvenir_info(merged.souvenirInfo, duplicate.souvenirInfo)
    merged.recipeOrGuideInfo = _merge_recipe_info(merged.recipeOrGuideInfo, duplicate.recipeOrGuideInfo)
    merged.subItems = deduplicate_subitems([*merged.subItems, *duplicate.subItems])

    # 合併來源網址清單
    all_urls: list[str] = []
    seen_norm: set[str] = set()
    primary_norm = normalize_url(merged.sourceUrl)
    if primary_norm:
        seen_norm.add(primary_norm)
    for u in [*merged.mergedSourceUrls, duplicate.sourceUrl, *duplicate.mergedSourceUrls]:
        nu = normalize_url(u)
        if u and nu and nu not in seen_norm:
            seen_norm.add(nu)
            all_urls.append(u)
    merged.mergedSourceUrls = all_urls

    # 合併原始封存文字
    raw1 = (merged.rawArchiveText or "").strip()
    raw2 = (duplicate.rawArchiveText or "").strip()
    if raw2 and raw2 not in raw1:
        merged.rawArchiveText = f"{raw1}\n\n---\n{raw2}".strip() if raw1 else raw2

    # 合併封存圖片（依檔名／DataURL 前段去重，上限 8 張）
    seen_img: set[str] = set()
    merged_imgs = []
    for img in [*merged.archivedImages, *duplicate.archivedImages]:
        sig = (img.dataUrl[:120] if img.dataUrl else "") or img.fileName
        if sig not in seen_img:
            seen_img.add(sig)
            merged_imgs.append(img)
    merged.archivedImages = merged_imgs[:8]

    for k, v in duplicate.fieldProvenance.items():
        if k not in merged.fieldProvenance:
            merged.fieldProvenance[k] = v

    merged.updatedAt = utc_now_iso()
    return merged


@dataclass
class DedupSummary:
    items: list[SavedItem]
    removed_ids: list[str]
    merged_pairs: list[dict[str, str]]


def deduplicate_library(items: list[SavedItem]) -> DedupSummary:
    """掃描整個收藏清單，自動合併並刪除所有重複項目，僅留一份。"""
    kept: list[SavedItem] = []
    removed_ids: list[str] = []
    merged_pairs: list[dict[str, str]] = []

    for candidate in items:
        if candidate.deleted:
            continue
        matched_idx: int | None = None
        matched_reason: str | None = None
        for idx, existing in enumerate(kept):
            dup, reason = is_duplicate_item(existing, candidate)
            if dup:
                matched_idx = idx
                matched_reason = reason
                break

        if matched_idx is not None:
            kept[matched_idx] = merge_duplicate_items(kept[matched_idx], candidate)
            removed_ids.append(candidate.id)
            merged_pairs.append(
                {
                    "keptId": kept[matched_idx].id,
                    "keptTitle": kept[matched_idx].title,
                    "removedId": candidate.id,
                    "removedTitle": candidate.title,
                    "reason": matched_reason or "重複項目",
                }
            )
        else:
            cleaned = candidate.model_copy(deep=True)
            cleaned.subItems = deduplicate_subitems(cleaned.subItems)
            kept.append(cleaned)

    return DedupSummary(items=kept, removed_ids=removed_ids, merged_pairs=merged_pairs)
