"""旅藏（LuZang）無狀態解析後端單元與 API 整合測試。"""

from __future__ import annotations

import base64
import io

from PIL import Image
from starlette.testclient import TestClient

from app.dedup import deduplicate_library, is_duplicate_item, normalize_url
from app.extractors.fetcher import detect_platform, extract_youtube_video_id
from app.main import app
from app.models import PlaceInfo, SavedItem

client = TestClient(app)


def _sample_jpeg_data_url() -> str:
    img = Image.new("RGB", (120, 80), color=(235, 140, 85))
    buf = io.BytesIO()
    img.save(buf, format="JPEG")
    b64 = base64.b64encode(buf.getvalue()).decode("ascii")
    return f"data:image/jpeg;base64,{b64}"


def test_health_endpoint():
    resp = client.get("/api/health")
    assert resp.status_code == 200
    data = resp.json()
    assert data["stateless"] is True
    assert "美食餐廳" in data["defaultCategories"]
    assert "伴手禮購物" in data["defaultCategories"]
    assert "google_drive" in data["supportedStorageProviders"]
    assert "webdav" in data["supportedStorageProviders"]


def test_platform_and_youtube_detection():
    assert detect_platform("https://www.instagram.com/reel/ABC123/") == "instagram"
    assert detect_platform("https://www.threads.net/@foo/post/123") == "threads"
    assert detect_platform("https://youtu.be/dQw4w9WgXcQ?si=xyz") == "youtube"
    assert extract_youtube_video_id("https://youtu.be/dQw4w9WgXcQ?si=xyz") == "dQw4w9WgXcQ"
    assert extract_youtube_video_id("https://www.youtube.com/shorts/abcDEF12345") == "abcDEF12345"


def test_ingest_compilation_with_payment_seasonal_and_subitems():
    pasted = """東京必買伴手禮 3 款推薦！
1. NEWYORK PERFECT CHEESE 起司脆餅
東京車站南口買得到，售價 ¥1,296，支援刷卡與 Suica，上午常常提早售完。
2. PRESS BUTTER SAND 草莓焦糖夾心餅
春季限定口味，東京車站與羽田機場皆有分店，只收現金或刷卡，常溫保存約 10 天。
3. NEWYORK PERFECT CHEESE 起司脆餅
重複提到一次測試合輯內部自動去重。
"""
    resp = client.post(
        "/api/ingest",
        json={
            "pastedText": pasted,
            "images": [{"fileName": "souvenir.jpg", "mimeType": "image/jpeg", "dataUrl": _sample_jpeg_data_url()}],
            "enableGeocode": False,
        },
    )
    assert resp.status_code == 200
    item = resp.json()["item"]
    assert item["category"] == "伴手禮購物"
    assert item["country"] == "日本"
    assert item["city"] == "東京"
    assert item["completeness"] == "complete"
    assert len(item["archivedImages"]) == 1
    assert item["archivedImages"][0]["dataUrl"].startswith("data:image/jpeg;base64,")
    # 合輯內部的重複項目應自動去除，只剩 2 筆不重複伴手禮
    assert len(item["subItems"]) == 2
    assert item["souvenirInfo"]["seasonalNote"] is not None
    assert item["souvenirInfo"]["paymentMethods"] is not None


def test_promote_subitem_to_standalone_card():
    pasted = """京都美食推薦
1. 銀座 篝 雞白湯拉麵
超濃郁雞白湯拉麵，只收現金，人均 ¥1,500。
2. 中村藤吉本店 抹茶聖代
宇治本店限定，支援刷卡，建議早點排隊。
"""
    ingest_resp = client.post("/api/ingest", json={"pastedText": pasted, "enableGeocode": False})
    parent = ingest_resp.json()["item"]
    assert len(parent["subItems"]) == 2
    sub_id = parent["subItems"][0]["id"]

    promo = client.post(
        "/api/promote-subitem",
        json={"parentItem": parent, "subItemId": sub_id, "enableGeocode": False},
    )
    assert promo.status_code == 200
    child = promo.json()["item"]
    assert child["parentItemId"] == parent["id"]
    assert "銀座 篝" in child["title"]


def test_supplement_upgrades_incomplete_card():
    incomplete_item = SavedItem(
        title="IG 貼文待補",
        category="其他",
        completeness="needs_supplement",
        supplementReason="受登入牆限制",
        detailedGuide="待補充",
        sourceUrl="https://www.instagram.com/reel/XYZ/",
        sourcePlatform="instagram",
    )
    resp = client.post(
        "/api/supplement",
        json={
            "existingItem": incomplete_item.model_dump(mode="json"),
            "additionalText": "銀座 篝（銀座 篝 本店）\n地址：東京都中央區銀座6-4-12\n營業時間：11:00-21:30\n付款方式：只收現金\n適合季節：冬季限定松露雞白湯超推薦！",
            "additionalImages": [{"fileName": "ramen.jpg", "mimeType": "image/jpeg", "dataUrl": _sample_jpeg_data_url()}],
            "enableGeocode": False,
        },
    )
    assert resp.status_code == 200
    upgraded = resp.json()["item"]
    assert upgraded["id"] == incomplete_item.id
    assert upgraded["completeness"] == "complete"
    assert upgraded["category"] == "美食餐廳"
    assert upgraded["city"] == "東京"
    assert upgraded["placeInfo"]["paymentMethods"] == "只收現金"
    assert len(upgraded["archivedImages"]) == 1


def test_deduplication_auto_merges_and_deletes_duplicates():
    assert normalize_url("https://www.instagram.com/reel/ABC/?igsh=123&utm_source=ig") == "https://instagram.com/reel/ABC"

    a = SavedItem(
        id="item-1",
        title="銀座 篝 本店 雞白湯拉麵",
        originalName="銀座 篝",
        category="美食餐廳",
        country="日本",
        city="東京",
        detailedGuide="超濃郁雞白湯拉麵，排隊名店。",
        highlights=["雞白湯拉麵"],
        placeInfo=PlaceInfo(priceRange="¥1,500", paymentMethods="只收現金"),
        sourceUrl="https://www.instagram.com/reel/AAA/?igsh=1",
        sourcePlatform="instagram",
    )
    b = SavedItem(
        id="item-2",
        title="東京必吃 銀座篝 雞白湯",
        originalName="銀座 篝",
        category="美食餐廳",
        country="日本",
        city="東京",
        detailedGuide="東京銀座必吃米其林推薦雞白湯拉麵，附詳細排隊攻略與季節松露版本介紹，湯頭濃郁不膩。",
        highlights=["松露雞白湯", "雞白湯拉麵"],
        placeInfo=PlaceInfo(address="東京都中央區銀座6-4-12", openingHours="11:00-21:30", seasonalNote="秋冬松露限定"),
        sourceUrl="https://www.youtube.com/watch?v=BBB",
        sourcePlatform="youtube",
    )
    c = SavedItem(
        id="item-3",
        title="NEWYORK PERFECT CHEESE 起司脆餅",
        originalName="NEWYORK PERFECT CHEESE",
        category="伴手禮購物",
        country="日本",
        city="東京",
        detailedGuide="東京車站超人氣起司脆餅伴手禮。",
        sourcePlatform="web",
    )

    dup, reason = is_duplicate_item(a, b)
    assert dup is True
    assert reason is not None

    summary = deduplicate_library([a, b, c])
    assert len(summary.items) == 2
    assert summary.removed_ids == ["item-2"]
    kept = next(x for x in summary.items if x.id == "item-1")
    # 確認兩邊資訊都有保留在同一份中，沒有重複留存兩筆
    assert kept.placeInfo.address == "東京都中央區銀座6-4-12"
    assert kept.placeInfo.paymentMethods == "只收現金"
    assert kept.placeInfo.seasonalNote == "秋冬松露限定"
    assert "https://www.youtube.com/watch?v=BBB" in kept.mergedSourceUrls

    # 測試 API 端點
    api_resp = client.post(
        "/api/deduplicate",
        json={"items": [a.model_dump(mode="json"), b.model_dump(mode="json"), c.model_dump(mode="json")]},
    )
    assert api_resp.status_code == 200
    assert api_resp.json()["removedCount"] == 1
    assert len(api_resp.json()["items"]) == 2


def test_dedup_short_store_name_and_promoted_subitem_not_merged_with_parent():
    # 回歸測試 1：帶副標與括號英文名的卡片，應與純短店名「銀座 篝 本店」自動去重
    rich = SavedItem(
        id="rich-1",
        title="銀座 篝 本店｜米其林推薦濃郁雞白湯拉麵",
        originalName="銀座 篝 本店 (Ginza Kagari)",
        category="美食餐廳",
        country="日本",
        city="東京",
        detailedGuide="詳細介紹",
        placeInfo=PlaceInfo(address="東京都中央区銀座6-4-12 1F"),
        sourcePlatform="instagram",
    )
    short = SavedItem(
        id="short-2",
        title="銀座 篝 本店",
        category="美食餐廳",
        country="日本",
        city="東京",
        detailedGuide="只收現金，必點雞白湯拉麵",
        placeInfo=PlaceInfo(address="東京都中央区銀座6-4-12", paymentMethods="只收現金"),
        sourcePlatform="manual",
    )
    dup, reason = is_duplicate_item(rich, short)
    assert dup is True
    assert reason is not None

    # 回歸測試 2：從合輯獨立出的子卡片雖共享合輯 sourceUrl，絕不可誤合併回合輯主卡片
    pasted = """東京伴手禮合輯
1. NEWYORK PERFECT CHEESE 起司脆餅
東京車站南口排隊必買起司脆餅。
2. PRESS BUTTER SAND 焦糖夾心餅
東京車站丸之內南口現烤焦糖餅乾。
"""
    ing = client.post(
        "/api/ingest",
        json={"url": "https://www.youtube.com/watch?v=demo123", "pastedText": pasted, "enableGeocode": False},
    )
    parent = SavedItem.model_validate(ing.json()["item"])
    promo = client.post(
        "/api/promote-subitem",
        json={"parentItem": parent.model_dump(mode="json"), "subItemId": parent.subItems[0].id, "enableGeocode": False},
    )
    child = SavedItem.model_validate(promo.json()["item"])
    assert child.parentItemId == parent.id
    dup_parent_child, _ = is_duplicate_item(parent, child)
    assert dup_parent_child is False


def test_single_line_compilation_and_payment_extraction():
    pasted = "東京必吃：1. 銀座篝 雞白湯拉麵（只收現金） 2. 淺草龜十 銅鑼燒"
    resp = client.post("/api/ingest", json={"pastedText": pasted, "enableGeocode": False})
    assert resp.status_code == 200
    item = resp.json()["item"]
    assert item["originalName"] is None
    assert item["placeInfo"]["paymentMethods"] == "只收現金"
    assert len(item["subItems"]) == 2
    assert "銀座篝" in item["subItems"][0]["title"]
    assert item["subItems"][0]["paymentMethods"] == "只收現金"
    assert "淺草龜十" in item["subItems"][1]["title"]

