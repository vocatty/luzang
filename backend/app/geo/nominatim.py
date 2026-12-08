"""免費地點查證模組（OpenStreetMap Nominatim），不需信用卡或付費 API Key。"""

from __future__ import annotations

from dataclasses import dataclass

import httpx

NOMINATIM_URL = "https://nominatim.openstreetmap.org/search"
NOMINATIM_HEADERS = {
    "User-Agent": "LuZang-PersonalArchive/1.0 (personal-travel-organizer)",
    "Accept-Language": "zh-TW,zh;q=0.9,ja;q=0.8,en;q=0.7",
}


@dataclass
class GeocodeResult:
    display_name: str
    latitude: float
    longitude: float
    city: str | None = None
    country: str | None = None


async def lookup_place_nominatim(
    query: str,
    city: str | None = None,
    country: str | None = None,
) -> GeocodeResult | None:
    """以 OpenStreetMap Nominatim 免費查詢地址與經緯度；查無或離線時回傳 None，絕不捏造座標。"""
    parts = [p.strip() for p in (query, city, country) if p and p.strip()]
    if not parts:
        return None
    full_query = " ".join(parts)

    try:
        async with httpx.AsyncClient(headers=NOMINATIM_HEADERS, timeout=6.0) as client:
            resp = await client.get(
                NOMINATIM_URL,
                params={
                    "q": full_query,
                    "format": "jsonv2",
                    "addressdetails": 1,
                    "limit": 1,
                },
            )
            if resp.status_code != 200:
                return None
            data = resp.json()
            if not isinstance(data, list) or not data:
                return None
            top = data[0]
            addr = top.get("address") or {}
            found_city = (
                addr.get("city")
                or addr.get("town")
                or addr.get("county")
                or addr.get("state")
            )
            found_country = addr.get("country")
            return GeocodeResult(
                display_name=top.get("display_name", full_query),
                latitude=float(top["lat"]),
                longitude=float(top["lon"]),
                city=found_city,
                country=found_country,
            )
    except Exception:
        return None
