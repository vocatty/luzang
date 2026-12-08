"""旅藏（LuZang）共用資料模型（與 shared/schema/item.schema.json 對齊）。"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Literal
from uuid import uuid4

from pydantic import BaseModel, Field

DEFAULT_CATEGORIES: list[str] = [
    "美食餐廳",
    "旅遊景點",
    "伴手禮購物",
    "食譜料理",
    "生活靈感",
    "影音文章",
    "其他",
]

SourcePlatform = Literal[
    "youtube",
    "instagram",
    "threads",
    "tiktok",
    "facebook",
    "x",
    "web",
    "screenshot",
    "manual",
]

CompletenessState = Literal["complete", "needs_supplement"]
ProvenanceState = Literal["original", "verified_supplement", "user_edited"]
AIProviderType = Literal["free", "gemini", "openai", "claude", "custom"]


def utc_now_iso() -> str:
    return datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")


class PlaceInfo(BaseModel):
    address: str | None = None
    nearestStation: str | None = None
    latitude: float | None = None
    longitude: float | None = None
    openingHours: str | None = None
    closedDays: str | None = None
    priceRange: str | None = None
    paymentMethods: str | None = None
    seasonalNote: str | None = None
    reservationTip: str | None = None
    ticketPrice: str | None = None
    recommendedDuration: str | None = None
    mustOrder: list[str] = Field(default_factory=list)


class SouvenirInfo(BaseModel):
    brand: str | None = None
    whereToBuy: str | None = None
    priceAndTaxFree: str | None = None
    paymentMethods: str | None = None
    seasonalNote: str | None = None
    flavorOrSpecs: str | None = None
    shelfLifeAndCarryTip: str | None = None


class RecipeOrGuideInfo(BaseModel):
    ingredients: list[str] = Field(default_factory=list)
    steps: list[str] = Field(default_factory=list)
    actionItems: list[str] = Field(default_factory=list)


class SubItem(BaseModel):
    id: str = Field(default_factory=lambda: str(uuid4()))
    title: str
    originalName: str | None = None
    category: str = "美食餐廳"
    summary: str
    location: str | None = None
    price: str | None = None
    paymentMethods: str | None = None
    seasonalNote: str | None = None
    highlights: list[str] = Field(default_factory=list)
    latitude: float | None = None
    longitude: float | None = None
    checked: bool = False
    promotedItemId: str | None = None


class ArchivedImage(BaseModel):
    id: str = Field(default_factory=lambda: str(uuid4()))
    fileName: str
    mimeType: str = "image/jpeg"
    dataUrl: str | None = None
    remoteFileId: str | None = None
    caption: str | None = None


class SavedItem(BaseModel):
    id: str = Field(default_factory=lambda: str(uuid4()))
    title: str
    originalName: str | None = None
    category: str = "其他"
    subCategory: str | None = None
    country: str | None = None
    city: str | None = None
    area: str | None = None
    collectionIds: list[str] = Field(default_factory=list)
    tags: list[str] = Field(default_factory=list)
    completeness: CompletenessState = "complete"
    supplementReason: str | None = None
    detailedGuide: str
    highlights: list[str] = Field(default_factory=list)
    warnings: list[str] = Field(default_factory=list)
    placeInfo: PlaceInfo | None = None
    souvenirInfo: SouvenirInfo | None = None
    recipeOrGuideInfo: RecipeOrGuideInfo | None = None
    subItems: list[SubItem] = Field(default_factory=list)
    fieldProvenance: dict[str, ProvenanceState] = Field(default_factory=dict)
    sourceUrl: str | None = None
    mergedSourceUrls: list[str] = Field(default_factory=list)
    sourcePlatform: SourcePlatform = "web"
    sourceAuthor: str | None = None
    rawArchiveText: str | None = None
    archivedImages: list[ArchivedImage] = Field(default_factory=list)
    aiProviderUsed: str | None = None
    parentItemId: str | None = None
    createdAt: str = Field(default_factory=utc_now_iso)
    updatedAt: str = Field(default_factory=utc_now_iso)
    deleted: bool = False


class AIConfig(BaseModel):
    provider: AIProviderType = "free"
    apiKey: str | None = None
    model: str | None = None
    baseUrl: str | None = None


class ImageInput(BaseModel):
    fileName: str = "screenshot.jpg"
    mimeType: str = "image/jpeg"
    dataUrl: str


class IngestRequest(BaseModel):
    url: str | None = None
    pastedText: str | None = None
    userNotes: str | None = None
    images: list[ImageInput] = Field(default_factory=list)
    collectionIds: list[str] = Field(default_factory=list)
    aiConfig: AIConfig = Field(default_factory=AIConfig)
    enableGeocode: bool = True


class SupplementRequest(BaseModel):
    existingItem: SavedItem
    additionalText: str | None = None
    additionalImages: list[ImageInput] = Field(default_factory=list)
    aiConfig: AIConfig = Field(default_factory=AIConfig)
    enableGeocode: bool = True


class GeocodeRequest(BaseModel):
    query: str
    city: str | None = None
    country: str | None = None


class PromoteSubItemRequest(BaseModel):
    parentItem: SavedItem
    subItemId: str
    enableGeocode: bool = True
