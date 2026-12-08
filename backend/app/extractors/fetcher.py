"""多層內容擷取與圖片封存模組（YouTube 字幕、公開網頁正文、社群 Metadata、圖片壓縮封存）。"""

from __future__ import annotations

import base64
import html
import io
import json
import re
from dataclasses import dataclass, field
from urllib.parse import parse_qs, urlparse
from uuid import uuid4

import httpx
from bs4 import BeautifulSoup
from PIL import Image

from app.models import ArchivedImage, ImageInput, SourcePlatform

USER_AGENT = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)

SOCIAL_RESTRICTED_PLATFORMS: set[str] = {
    "instagram",
    "threads",
    "tiktok",
    "facebook",
    "x",
}

LOGIN_WALL_PATTERNS = (
    "log in to instagram",
    "login • instagram",
    "登入 instagram",
    "log into facebook",
    "登入 facebook",
    "log in to threads",
    "enable javascript",
    "just a moment",
    "verify you are human",
    "captcha",
)


@dataclass
class ExtractedSource:
    platform: SourcePlatform = "manual"
    url: str | None = None
    title: str | None = None
    author: str | None = None
    description: str | None = None
    body_text: str = ""
    transcript: str = ""
    json_ld: list[dict] = field(default_factory=list)
    archived_images: list[ArchivedImage] = field(default_factory=list)
    scrape_incomplete: bool = False
    supplement_reason: str | None = None

    def combined_text(self, pasted_text: str | None = None, user_notes: str | None = None) -> str:
        parts: list[str] = []
        if self.title:
            parts.append(f"【來源標題】{self.title}")
        if self.author:
            parts.append(f"【作者／頻道】{self.author}")
        if self.description:
            parts.append(f"【摘要說明】\n{self.description}")
        if self.body_text:
            parts.append(f"【擷取正文】\n{self.body_text}")
        if self.transcript:
            parts.append(f"【影片字幕備份】\n{self.transcript}")
        if pasted_text and pasted_text.strip():
            parts.append(f"【使用者貼上原文】\n{pasted_text.strip()}")
        if user_notes and user_notes.strip():
            parts.append(f"【使用者補充筆記】\n{user_notes.strip()}")
        return "\n\n".join(parts).strip()


def detect_platform(url: str | None, has_images: bool = False) -> SourcePlatform:
    if not url:
        return "screenshot" if has_images else "manual"
    host = (urlparse(url).hostname or "").lower()
    if any(k in host for k in ("youtube.com", "youtu.be", "m.youtube.com")):
        return "youtube"
    if "instagram.com" in host or "instagr.am" in host:
        return "instagram"
    if "threads.net" in host or "threads.com" in host:
        return "threads"
    if "tiktok.com" in host:
        return "tiktok"
    if "facebook.com" in host or "fb.watch" in host or "fb.com" in host:
        return "facebook"
    if host in ("x.com", "twitter.com", "www.x.com", "www.twitter.com", "mobile.twitter.com"):
        return "x"
    return "web"


def extract_youtube_video_id(url: str) -> str | None:
    parsed = urlparse(url)
    host = (parsed.hostname or "").lower()
    if "youtu.be" in host:
        vid = parsed.path.strip("/").split("/")[0]
        return vid or None
    if "youtube.com" in host:
        qs = parse_qs(parsed.query)
        if "v" in qs and qs["v"]:
            return qs["v"][0]
        parts = [p for p in parsed.path.split("/") if p]
        if len(parts) >= 2 and parts[0] in ("shorts", "embed", "live"):
            return parts[1]
    return None


def compress_image_to_data_url(raw_bytes: bytes, max_width: int = 1280, quality: int = 82) -> tuple[str, str]:
    """將圖片壓縮為輕量 JPEG Data URL，方便本地快取與同步至 Google Drive / iCloud。"""
    try:
        with Image.open(io.BytesIO(raw_bytes)) as img:
            if img.mode in ("RGBA", "P", "LA"):
                bg = Image.new("RGB", img.size, (255, 255, 255))
                alpha = img.split()[-1] if img.mode in ("RGBA", "LA") else None
                bg.paste(img.convert("RGBA"), mask=alpha)
                img = bg
            elif img.mode != "RGB":
                img = img.convert("RGB")

            if img.width > max_width:
                ratio = max_width / float(img.width)
                img = img.resize((max_width, max(1, int(img.height * ratio))), Image.Resampling.LANCZOS)

            buf = io.BytesIO()
            img.save(buf, format="JPEG", quality=quality, optimize=True)
            encoded = base64.b64encode(buf.getvalue()).decode("ascii")
            return f"data:image/jpeg;base64,{encoded}", "image/jpeg"
    except Exception:
        encoded = base64.b64encode(raw_bytes).decode("ascii")
        return f"data:image/jpeg;base64,{encoded}", "image/jpeg"


def process_uploaded_images(images: list[ImageInput]) -> list[ArchivedImage]:
    archived: list[ArchivedImage] = []
    for idx, img in enumerate(images):
        data_url = img.dataUrl.strip()
        mime = img.mimeType or "image/jpeg"
        if "," in data_url and data_url.startswith("data:"):
            header, b64_part = data_url.split(",", 1)
            try:
                raw = base64.b64decode(b64_part)
                data_url, mime = compress_image_to_data_url(raw)
            except Exception:
                if "image/" in header:
                    mime = header.split(";")[0].replace("data:", "")
        img_id = str(uuid4())
        safe_name = re.sub(r"[^a-zA-Z0-9._-]", "_", img.fileName or f"upload_{idx}.jpg")
        if not safe_name.lower().endswith((".jpg", ".jpeg", ".png", ".webp")):
            safe_name = f"{safe_name}.jpg"
        archived.append(
            ArchivedImage(
                id=img_id,
                fileName=f"{img_id[:8]}_{safe_name}",
                mimeType=mime,
                dataUrl=data_url,
                caption="使用者上傳截圖／照片",
            )
        )
    return archived


async def _download_and_archive_image(client: httpx.AsyncClient, img_url: str, caption: str) -> ArchivedImage | None:
    if not img_url or not img_url.startswith(("http://", "https://")):
        return None
    try:
        resp = await client.get(img_url, timeout=8.0, follow_redirects=True)
        if resp.status_code == 200 and len(resp.content) > 512:
            data_url, mime = compress_image_to_data_url(resp.content)
            img_id = str(uuid4())
            return ArchivedImage(
                id=img_id,
                fileName=f"{img_id[:8]}_cover.jpg",
                mimeType=mime,
                dataUrl=data_url,
                caption=caption,
            )
    except Exception:
        return None
    return None


def _try_youtube_transcript_api(video_id: str) -> str:
    try:
        from youtube_transcript_api import YouTubeTranscriptApi  # type: ignore

        langs = ["zh-Hant", "zh-TW", "zh-HK", "zh", "zh-Hans", "ja", "en"]
        api = YouTubeTranscriptApi()
        if hasattr(api, "fetch"):
            fetched = api.fetch(video_id, languages=langs)
            return " ".join(snippet.text.strip() for snippet in fetched if getattr(snippet, "text", "").strip())
        entries = YouTubeTranscriptApi.get_transcript(video_id, languages=langs)
        return " ".join(e.get("text", "").strip() for e in entries if e.get("text"))
    except Exception:
        return ""


async def _extract_youtube_caption_from_html(client: httpx.AsyncClient, html_text: str) -> str:
    """純 Python 備援：解析 YouTube 頁面內的 captionTracks 字幕 XML。"""
    match = re.search(r'"captionTracks":(\[.*?\])', html_text)
    if not match:
        return ""
    try:
        tracks = json.loads(match.group(1))
    except Exception:
        return ""

    preferred = ["zh-Hant", "zh-TW", "zh-HK", "zh", "zh-Hans", "ja", "en"]
    chosen = None
    for lang in preferred:
        for tr in tracks:
            if tr.get("languageCode", "").lower().startswith(lang.lower()):
                chosen = tr
                break
        if chosen:
            break
    if not chosen and tracks:
        chosen = tracks[0]
    if not chosen or not chosen.get("baseUrl"):
        return ""

    try:
        resp = await client.get(chosen["baseUrl"], timeout=8.0)
        if resp.status_code != 200:
            return ""
        soup = BeautifulSoup(resp.text, "xml")
        lines = [html.unescape(tag.get_text(" ", strip=True)) for tag in soup.find_all("text")]
        return "\n".join(line for line in lines if line)
    except Exception:
        return ""


async def _extract_youtube(client: httpx.AsyncClient, url: str) -> ExtractedSource:
    result = ExtractedSource(platform="youtube", url=url)
    video_id = extract_youtube_video_id(url)

    # 1. oEmbed 取得穩定標題、頻道與縮圖
    try:
        oembed = await client.get(
            "https://www.youtube.com/oembed",
            params={"url": url, "format": "json"},
            timeout=8.0,
        )
        if oembed.status_code == 200:
            data = oembed.json()
            result.title = data.get("title")
            result.author = data.get("author_name")
            thumb = data.get("thumbnail_url")
            if thumb:
                archived = await _download_and_archive_image(client, thumb, "YouTube 影片封存縮圖")
                if archived:
                    result.archived_images.append(archived)
    except Exception:
        pass

    # 2. 優先以 youtube-transcript-api 抓字幕
    if video_id:
        result.transcript = _try_youtube_transcript_api(video_id)

    # 3. 抓影片頁取得完整說明欄（常包含店家地址／時間軸！）與備援字幕
    try:
        page = await client.get(url, timeout=10.0, follow_redirects=True)
        if page.status_code == 200:
            page_text = page.text
            desc_match = re.search(r'"shortDescription":"((?:\\.|[^"\\])*)"', page_text)
            if desc_match:
                raw_desc = json.loads(f'"{desc_match.group(1)}"')
                result.description = raw_desc.strip()
            if not result.title:
                soup = BeautifulSoup(page_text, "lxml")
                og_title = soup.find("meta", property="og:title")
                if og_title and og_title.get("content"):
                    result.title = og_title["content"].strip()
            if not result.transcript:
                result.transcript = await _extract_youtube_caption_from_html(client, page_text)
    except Exception:
        pass

    if not result.transcript and not result.description:
        result.scrape_incomplete = True
        result.supplement_reason = (
            "目前環境無法自動取得此 YouTube 影片字幕或說明欄，建議貼上影片重點文字或補傳截圖，以補齊完整防失效介紹。"
        )
    return result


def _clean_html_body(soup: BeautifulSoup) -> str:
    for tag in soup(["script", "style", "noscript", "svg", "nav", "footer", "header", "aside", "iframe"]):
        tag.decompose()
    article = soup.find("article") or soup.find("main") or soup.body or soup
    chunks: list[str] = []
    for el in article.find_all(["h1", "h2", "h3", "p", "li"]):
        txt = el.get_text(" ", strip=True)
        if len(txt) >= 8:
            chunks.append(txt)
    if not chunks:
        text = article.get_text("\n", strip=True)
        chunks = [line.strip() for line in text.splitlines() if len(line.strip()) >= 8]
    deduped: list[str] = []
    seen: set[str] = set()
    for c in chunks:
        if c not in seen:
            seen.add(c)
            deduped.append(c)
    return "\n".join(deduped)[:14000]


def _parse_json_ld(soup: BeautifulSoup) -> list[dict]:
    items: list[dict] = []
    for script in soup.find_all("script", type="application/ld+json"):
        raw = script.string or script.get_text()
        if not raw:
            continue
        try:
            parsed = json.loads(raw)
            if isinstance(parsed, list):
                items.extend(x for x in parsed if isinstance(x, dict))
            elif isinstance(parsed, dict):
                items.append(parsed)
        except Exception:
            continue
    return items


async def extract_from_source(
    url: str | None,
    pasted_text: str | None = None,
    uploaded_images: list[ImageInput] | None = None,
) -> ExtractedSource:
    """依網址平台與上傳截圖執行多層擷取，回傳標準化原始證據與封存圖片。"""
    archived_uploads = process_uploaded_images(uploaded_images or [])
    platform = detect_platform(url, has_images=bool(archived_uploads))

    if not url:
        res = ExtractedSource(
            platform=platform,
            url=None,
            archived_images=archived_uploads,
        )
        if not (pasted_text and pasted_text.strip()) and not archived_uploads:
            res.scrape_incomplete = True
            res.supplement_reason = "尚未提供網址、貼文文字或截圖，請補充內容。"
        return res

    headers = {
        "User-Agent": USER_AGENT,
        "Accept-Language": "zh-TW,zh;q=0.9,ja;q=0.8,en;q=0.7",
    }

    async with httpx.AsyncClient(headers=headers, follow_redirects=True) as client:
        if platform == "youtube":
            res = await _extract_youtube(client, url)
            res.archived_images = archived_uploads + res.archived_images
            if pasted_text and len(pasted_text.strip()) >= 30:
                res.scrape_incomplete = False
                res.supplement_reason = None
            return res

        res = ExtractedSource(platform=platform, url=url, archived_images=list(archived_uploads))
        fetched_ok = False
        try:
            resp = await client.get(url, timeout=10.0)
            if resp.status_code == 200 and resp.text:
                fetched_ok = True
                lower_html = resp.text[:6000].lower()
                soup = BeautifulSoup(resp.text, "lxml")
                res.json_ld = _parse_json_ld(soup)

                def meta_content(prop: str, attr: str = "property") -> str | None:
                    tag = soup.find("meta", attrs={attr: prop})
                    if tag and tag.get("content"):
                        return tag["content"].strip()
                    return None

                res.title = (
                    meta_content("og:title")
                    or meta_content("twitter:title", "name")
                    or (soup.title.string.strip() if soup.title and soup.title.string else None)
                )
                res.description = (
                    meta_content("og:description")
                    or meta_content("description", "name")
                    or meta_content("twitter:description", "name")
                )
                res.author = meta_content("author", "name") or meta_content("og:site_name")

                og_image = meta_content("og:image") or meta_content("twitter:image", "name")
                if og_image:
                    archived = await _download_and_archive_image(client, og_image, "原網頁封存封面圖")
                    if archived:
                        res.archived_images.append(archived)

                res.body_text = _clean_html_body(soup)

                hit_login_wall = any(pat in lower_html for pat in LOGIN_WALL_PATTERNS)
                text_len = len((res.description or "") + res.body_text)
                if hit_login_wall or (platform in SOCIAL_RESTRICTED_PLATFORMS and text_len < 120):
                    res.scrape_incomplete = True
                    res.supplement_reason = (
                        f"此 {platform.upper()} 連結受到登入牆或反爬蟲限制，僅取得有限公開資訊；"
                        "建議補傳貼文截圖或貼上貼文內文，讓 AI 補全防失效詳細介紹。"
                    )
        except Exception as exc:
            res.scrape_incomplete = True
            res.supplement_reason = (
                f"無法自動連線抓取原網址（{type(exc).__name__}）；已先保留連結，"
                "請補傳截圖或貼上貼文文字讓 AI 完成分類與詳細介紹。"
            )

        if not fetched_ok and not res.scrape_incomplete:
            res.scrape_incomplete = True
            res.supplement_reason = "原網址目前無法公開讀取，建議補傳截圖或貼上重點文字。"

        # 若使用者已同時貼上足夠文字或附上多張截圖，解除待補充狀態（待 AI 處理）
        if (pasted_text and len(pasted_text.strip()) >= 30) or len(archived_uploads) >= 1:
            if not (pasted_text and len(pasted_text.strip()) >= 30) and len(archived_uploads) >= 1:
                # 只有截圖時，在免費無 Key 模式下由 AI 層判斷是否仍需補字
                pass
            else:
                res.scrape_incomplete = False
                res.supplement_reason = None

        return res
