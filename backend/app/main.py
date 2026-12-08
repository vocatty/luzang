"""旅藏（LuZang）無狀態解析與代理服務（Starlette + Pydantic，零個人資料庫）。"""

from __future__ import annotations

import os
from pathlib import Path
from typing import Any
from uuid import uuid4

import httpx
from pydantic import ValidationError
from starlette.applications import Starlette
from starlette.middleware import Middleware
from starlette.middleware.cors import CORSMiddleware
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Mount, Route
from starlette.staticfiles import StaticFiles

from app.ai.providers import organize_with_ai
from app.dedup import deduplicate_library, deduplicate_subitems
from app.extractors.fetcher import ExtractedSource, extract_from_source, process_uploaded_images
from app.geo.nominatim import lookup_place_nominatim
from app.models import (
    DEFAULT_CATEGORIES,
    GeocodeRequest,
    IngestRequest,
    PlaceInfo,
    PromoteSubItemRequest,
    SavedItem,
    SouvenirInfo,
    SupplementRequest,
    utc_now_iso,
)

REPO_ROOT = Path(__file__).resolve().parents[2]
WEB_DIR = REPO_ROOT / "web"


async def _enrich_with_free_geocoding(item: SavedItem) -> SavedItem:
    """針對美食、景點與伴手禮商店，若缺座標或地址則透過免費 Nominatim 查證並標註 verified_supplement。"""
    if item.category not in ("美食餐廳", "旅遊景點", "伴手禮購物"):
        return item
    if item.placeInfo and item.placeInfo.latitude is not None and item.placeInfo.longitude is not None:
        return item

    query_target = None
    if item.placeInfo and item.placeInfo.address:
        query_target = item.placeInfo.address
    elif item.souvenirInfo and item.souvenirInfo.whereToBuy:
        query_target = item.souvenirInfo.whereToBuy
    elif item.originalName:
        query_target = item.originalName
    elif not item.subItems:
        query_target = item.title

    if not query_target:
        return item

    geo = await lookup_place_nominatim(query_target, city=item.city, country=item.country)
    if not geo:
        return item

    updated = item.model_copy(deep=True)
    if not updated.placeInfo:
        updated.placeInfo = PlaceInfo()
    updated.placeInfo.latitude = geo.latitude
    updated.placeInfo.longitude = geo.longitude
    updated.fieldProvenance["coordinates"] = "verified_supplement"
    if not updated.placeInfo.address:
        updated.placeInfo.address = geo.display_name
        updated.fieldProvenance["address"] = "verified_supplement"
    if not updated.city and geo.city:
        updated.city = geo.city
    if not updated.country and geo.country:
        updated.country = geo.country
    return updated


async def health(request: Request) -> JSONResponse:
    return JSONResponse(
        {
            "status": "ok",
            "app": "旅藏（LuZang）無狀態解析服務",
            "stateless": True,
            "defaultCategories": DEFAULT_CATEGORIES,
            "supportedAIProviders": ["free", "gemini", "openai", "claude", "custom"],
            "supportedStorageProviders": [
                "google_drive",
                "icloud",
                "webdav",
                "dropbox",
                "onedrive",
                "custom_rest",
                "local",
            ],
        }
    )


async def ingest(request: Request) -> JSONResponse:
    try:
        payload = await request.json()
        req = IngestRequest.model_validate(payload)
    except (ValidationError, Exception) as exc:
        return JSONResponse({"error": f"請求格式錯誤：{exc}"}, status_code=400)

    source = await extract_from_source(
        url=req.url,
        pasted_text=req.pastedText,
        uploaded_images=req.images,
    )
    item, ai_warning = await organize_with_ai(
        source=source,
        ai_config=req.aiConfig,
        pasted_text=req.pastedText,
        user_notes=req.userNotes,
        collection_ids=req.collectionIds,
    )

    if req.enableGeocode:
        item = await _enrich_with_free_geocoding(item)

    return JSONResponse(
        {
            "item": item.model_dump(mode="json"),
            "warning": ai_warning,
        }
    )


async def supplement(request: Request) -> JSONResponse:
    """針對標記『待補充』的卡片，合併新補傳截圖／貼文文字後重新 AI 整理並保留原 ID 與圖片。"""
    try:
        payload = await request.json()
        req = SupplementRequest.model_validate(payload)
    except (ValidationError, Exception) as exc:
        return JSONResponse({"error": f"補件請求格式錯誤：{exc}"}, status_code=400)

    existing = req.existingItem
    new_images = process_uploaded_images(req.additionalImages)
    combined_images = [*existing.archivedImages, *new_images][:8]

    merged_raw = "\n\n".join(
        p.strip()
        for p in (existing.rawArchiveText or "", req.additionalText or "")
        if p and p.strip()
    )

    pseudo_source = ExtractedSource(
        platform=existing.sourcePlatform,
        url=existing.sourceUrl,
        title=None if existing.completeness == "needs_supplement" else existing.title,
        author=existing.sourceAuthor,
        body_text=merged_raw,
        archived_images=combined_images,
        scrape_incomplete=False,
        supplement_reason=None,
    )

    rebuilt, ai_warning = await organize_with_ai(
        source=pseudo_source,
        ai_config=req.aiConfig,
        pasted_text=req.additionalText,
        collection_ids=existing.collectionIds,
    )

    # 保留原始識別資訊與既有合併網址
    rebuilt.id = existing.id
    rebuilt.createdAt = existing.createdAt
    rebuilt.updatedAt = utc_now_iso()
    rebuilt.mergedSourceUrls = list(existing.mergedSourceUrls)
    rebuilt.parentItemId = existing.parentItemId
    rebuilt.archivedImages = combined_images
    if req.additionalText and len(req.additionalText.strip()) >= 15:
        rebuilt.completeness = "complete"
        rebuilt.supplementReason = None

    if req.enableGeocode:
        rebuilt = await _enrich_with_free_geocoding(rebuilt)

    return JSONResponse(
        {
            "item": rebuilt.model_dump(mode="json"),
            "warning": ai_warning,
        }
    )


async def geocode(request: Request) -> JSONResponse:
    try:
        payload = await request.json()
        req = GeocodeRequest.model_validate(payload)
    except (ValidationError, Exception) as exc:
        return JSONResponse({"error": f"查詢格式錯誤：{exc}"}, status_code=400)

    res = await lookup_place_nominatim(req.query, city=req.city, country=req.country)
    if not res:
        return JSONResponse({"found": False, "result": None})
    return JSONResponse(
        {
            "found": True,
            "result": {
                "address": res.display_name,
                "latitude": res.latitude,
                "longitude": res.longitude,
                "city": res.city,
                "country": res.country,
            },
        }
    )


async def promote_subitem(request: Request) -> JSONResponse:
    """將合輯卡片中的單一子項目一鍵獨立成專屬防失效卡片。"""
    try:
        payload = await request.json()
        req = PromoteSubItemRequest.model_validate(payload)
    except (ValidationError, Exception) as exc:
        return JSONResponse({"error": f"拆分請求格式錯誤：{exc}"}, status_code=400)

    parent = req.parentItem
    target = next((s for s in parent.subItems if s.id == req.subItemId), None)
    if not target:
        return JSONResponse({"error": "找不到指定的子項目"}, status_code=404)

    now = utc_now_iso()
    new_id = str(uuid4())
    place_info = None
    souvenir_info = None
    if target.category == "伴手禮購物":
        souvenir_info = SouvenirInfo(
            brand=target.originalName,
            whereToBuy=target.location,
            priceAndTaxFree=target.price,
            paymentMethods=target.paymentMethods,
            seasonalNote=target.seasonalNote,
            flavorOrSpecs=target.summary,
        )
        if target.location or target.latitude is not None:
            place_info = PlaceInfo(
                address=target.location,
                latitude=target.latitude,
                longitude=target.longitude,
                paymentMethods=target.paymentMethods,
                seasonalNote=target.seasonalNote,
            )
    else:
        place_info = PlaceInfo(
            address=target.location,
            latitude=target.latitude,
            longitude=target.longitude,
            priceRange=target.price,
            paymentMethods=target.paymentMethods,
            seasonalNote=target.seasonalNote,
        )

    guide_lines = [
        f"### {target.title}",
        target.summary,
        f"\n> 拆自合輯：《{parent.title}》",
    ]
    if target.highlights:
        guide_lines.append("### 推薦重點\n" + "\n".join(f"- {h}" for h in target.highlights))

    promoted = SavedItem(
        id=new_id,
        title=target.title,
        originalName=target.originalName,
        category=target.category,
        country=parent.country,
        city=parent.city,
        collectionIds=list(parent.collectionIds),
        tags=list(dict.fromkeys([t for t in [parent.country, parent.city, target.category, "自合輯獨立"] if t])),
        completeness="complete",
        detailedGuide="\n\n".join(guide_lines),
        highlights=list(target.highlights),
        placeInfo=place_info,
        souvenirInfo=souvenir_info,
        sourceUrl=parent.sourceUrl,
        sourcePlatform=parent.sourcePlatform,
        sourceAuthor=parent.sourceAuthor,
        rawArchiveText=f"拆自合輯：{parent.title}\n\n{target.title}\n{target.summary}",
        archivedImages=parent.archivedImages[:1],
        parentItemId=parent.id,
        createdAt=now,
        updatedAt=now,
    )

    if req.enableGeocode:
        promoted = await _enrich_with_free_geocoding(promoted)

    return JSONResponse({"item": promoted.model_dump(mode="json")})


async def deduplicate(request: Request) -> JSONResponse:
    """批次掃描並自動合併刪除重複的店家、美食、伴手禮與景點，只保留一份。"""
    try:
        payload = await request.json()
        raw_items = payload.get("items", [])
        items = [SavedItem.model_validate(x) for x in raw_items]
    except (ValidationError, Exception) as exc:
        return JSONResponse({"error": f"去重資料格式錯誤：{exc}"}, status_code=400)

    summary = deduplicate_library(items)
    return JSONResponse(
        {
            "items": [it.model_dump(mode="json") for it in summary.items],
            "removedIds": summary.removed_ids,
            "mergedPairs": summary.merged_pairs,
            "removedCount": len(summary.removed_ids),
        }
    )


async def webdav_proxy(request: Request) -> Response:
    """無狀態 WebDAV 轉發代理，解決瀏覽器直連 NAS／Nextcloud／pCloud 等 WebDAV 空間時的 CORS 限制。"""
    try:
        payload: dict[str, Any] = await request.json()
        method = str(payload.get("method", "GET")).upper()
        url = str(payload.get("url", "")).strip()
        username = payload.get("username") or ""
        password = payload.get("password") or ""
        body = payload.get("body")
        content_type = payload.get("contentType") or "application/json; charset=utf-8"
        extra_headers = payload.get("headers") or {}
    except Exception as exc:
        return JSONResponse({"error": f"WebDAV 代理參數錯誤：{exc}"}, status_code=400)

    if method not in ("GET", "PUT", "DELETE", "MKCOL", "PROPFIND", "HEAD"):
        return JSONResponse({"error": "不支援的 WebDAV HTTP 方法"}, status_code=400)
    if not url.startswith(("http://", "https://")):
        return JSONResponse({"error": "WebDAV URL 必須以 http:// 或 https:// 開頭"}, status_code=400)

    headers = {str(k): str(v) for k, v in extra_headers.items()}
    if body is not None:
        headers.setdefault("Content-Type", content_type)
    auth = (username, password) if (username or password) else None

    try:
        async with httpx.AsyncClient(timeout=20.0, follow_redirects=True) as client:
            resp = await client.request(
                method=method,
                url=url,
                auth=auth,
                headers=headers,
                content=body.encode("utf-8") if isinstance(body, str) else None,
            )
            return JSONResponse(
                {
                    "status": resp.status_code,
                    "ok": 200 <= resp.status_code < 300 or resp.status_code in (207, 405),
                    "text": resp.text,
                }
            )
    except Exception as exc:
        return JSONResponse({"error": f"無法連線至指定 WebDAV 空間：{exc}"}, status_code=502)


routes = [
    Route("/api/health", health, methods=["GET"]),
    Route("/api/ingest", ingest, methods=["POST"]),
    Route("/api/supplement", supplement, methods=["POST"]),
    Route("/api/geocode", geocode, methods=["POST"]),
    Route("/api/promote-subitem", promote_subitem, methods=["POST"]),
    Route("/api/deduplicate", deduplicate, methods=["POST"]),
    Route("/api/storage/webdav", webdav_proxy, methods=["POST"]),
]

if WEB_DIR.exists():
    routes.append(Mount("/", app=StaticFiles(directory=str(WEB_DIR), html=True), name="web"))

cors_origins = [o.strip() for o in os.getenv("LUZANG_CORS_ORIGINS", "*").split(",") if o.strip()]

app = Starlette(
    debug=False,
    routes=routes,
    middleware=[
        Middleware(
            CORSMiddleware,
            allow_origins=cors_origins,
            allow_methods=["*"],
            allow_headers=["*"],
        )
    ],
)
