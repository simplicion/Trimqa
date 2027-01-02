"""Cached, rate-limit-resilient YouTube transcript fetcher backed by youtube-transcript-api.

Supports both manual and auto-generated captions with graceful fallback when IP-blocked or disabled.
"""
from __future__ import annotations

import logging
import os
import re
import threading
import time
from collections import OrderedDict
from typing import Any

from pydantic import BaseModel, Field

log = logging.getLogger("trend-worker.youtube-transcript")

_VIDEO_ID_RE = re.compile(r"(?:v=|youtu\.be/|shorts/|embed/|live/)([A-Za-z0-9_-]{11})")
_BARE_ID_RE = re.compile(r"^[A-Za-z0-9_-]{11}$")
_CACHE_TTL_SEC = 6 * 3600
_CACHE_MAX = 256

_cache_lock = threading.Lock()
_cache: OrderedDict[str, tuple[float, dict[str, Any]]] = OrderedDict()


class YouTubeTranscriptRequest(BaseModel):
    videoIdOrUrl: str = Field(min_length=1, max_length=500)
    languages: list[str] = Field(default_factory=lambda: ["en", "hi"])
    maxChars: int = Field(default=12000, ge=500, le=50000)


class YouTubeTranscriptResponse(BaseModel):
    ok: bool
    videoId: str | None = None
    language: str | None = None
    isGenerated: bool | None = None
    text: str = ""
    segmentCount: int = 0
    cached: bool = False
    error: str | None = None


def extract_video_id(value: str) -> str | None:
    raw = (value or "").strip()
    if _BARE_ID_RE.match(raw):
        return raw
    m = _VIDEO_ID_RE.search(raw)
    return m.group(1) if m else None


def _get_cached(key: str) -> dict[str, Any] | None:
    now = time.monotonic()
    with _cache_lock:
        hit = _cache.get(key)
        if not hit:
            return None
        ts, payload = hit
        if now - ts > _CACHE_TTL_SEC:
            del _cache[key]
            return None
        _cache.move_to_end(key)
        return dict(payload)


def _set_cached(key: str, payload: dict[str, Any]) -> None:
    with _cache_lock:
        _cache[key] = (time.monotonic(), dict(payload))
        _cache.move_to_end(key)
        while len(_cache) > _CACHE_MAX:
            _cache.popitem(last=False)


def clear_transcript_cache() -> None:
    with _cache_lock:
        _cache.clear()


def _build_proxy_config() -> Any | None:
    """Builds an optional proxy_config for youtube-transcript-api v1.x from environment variables."""
    ws_user = os.environ.get("WEBSHARE_PROXY_USERNAME", "").strip()
    ws_pass = os.environ.get("WEBSHARE_PROXY_PASSWORD", "").strip()
    yt_proxy = (
        os.environ.get("YT_PROXY_URL", "").strip()
        or os.environ.get("MEDIA_DOWNLOAD_PROXY_URL", "").strip()
        or os.environ.get("YT_DLP_PROXY", "").strip()
    )

    try:
        from youtube_transcript_api import proxies as yt_proxies  # type: ignore
    except Exception:
        return None

    if ws_user and ws_pass and hasattr(yt_proxies, "WebshareProxyConfig"):
        return yt_proxies.WebshareProxyConfig(proxy_username=ws_user, proxy_password=ws_pass)

    if yt_proxy and hasattr(yt_proxies, "GenericProxyConfig"):
        return yt_proxies.GenericProxyConfig(https_url=yt_proxy, http_url=yt_proxy)

    return None


def _fetch_raw_segments(video_id: str, languages: list[str]) -> tuple[list[dict[str, Any]], str | None, bool | None]:
    from youtube_transcript_api import YouTubeTranscriptApi  # type: ignore

    # Support both v1.x instance API (.list/.fetch) and v0.6.x class API (.list_transcripts).
    api = None
    if callable(getattr(YouTubeTranscriptApi, "list", None)):
        proxy_config = _build_proxy_config()
        api = YouTubeTranscriptApi(proxy_config=proxy_config) if proxy_config is not None else YouTubeTranscriptApi()
    if api is not None:
        transcript_list = api.list(video_id)
        try:
            t = transcript_list.find_transcript(languages)
        except Exception:
            t = next(iter(transcript_list))
        fetched = t.fetch()
        raw = fetched.to_raw_data() if hasattr(fetched, "to_raw_data") else list(fetched)
        return raw, getattr(t, "language_code", None), bool(getattr(t, "is_generated", False))

    # v0.6.x fallback
    tlist = YouTubeTranscriptApi.list_transcripts(video_id)
    try:
        t = tlist.find_transcript(languages)
    except Exception:
        t = next(iter(tlist))
    return list(t.fetch()), getattr(t, "language_code", None), bool(getattr(t, "is_generated", False))


_CRED_IN_URL_RE = re.compile(r"://[^/@\s]+@")


def _sanitize_error_message(exc: Exception) -> str:
    raw = _CRED_IN_URL_RE.sub("://***@", str(exc).strip())
    cls_name = exc.__class__.__name__
    lower = raw.lower()
    if cls_name in {"IpBlocked", "RequestBlocked"} or "ipblocked" in lower or "requestblocked" in lower or "429" in lower:
        return "YouTube blocked automated transcript access from this IP (configure YT_PROXY_URL or Webshare residential proxy)."
    if cls_name in {"TranscriptsDisabled", "NoTranscriptFound", "VideoUnavailable"}:
        return f"{cls_name}: {raw}"[:240]
    return raw[:240]


def fetch_youtube_transcript(req: YouTubeTranscriptRequest) -> YouTubeTranscriptResponse:
    video_id = extract_video_id(req.videoIdOrUrl)
    if not video_id:
        return YouTubeTranscriptResponse(ok=False, error="Invalid YouTube video ID or URL")

    langs = [l.strip().lower() for l in req.languages if l.strip()] or ["en"]
    cache_key = f"{video_id}:{','.join(langs)}:{req.maxChars}"
    hit = _get_cached(cache_key)
    if hit is not None:
        return YouTubeTranscriptResponse(**hit, cached=True)

    try:
        segments, lang_code, is_gen = _fetch_raw_segments(video_id, langs)
        texts = [str(s.get("text", "") if isinstance(s, dict) else getattr(s, "text", "")).strip() for s in segments]
        full = re.sub(r"\s+", " ", " ".join(t for t in texts if t)).strip()[: req.maxChars]
        payload = {
            "ok": True,
            "videoId": video_id,
            "language": lang_code,
            "isGenerated": is_gen,
            "text": full,
            "segmentCount": len(segments),
            "error": None,
        }
        _set_cached(cache_key, payload)
        return YouTubeTranscriptResponse(**payload, cached=False)
    except Exception as exc:
        msg = _sanitize_error_message(exc)
        log.warning("youtube transcript unavailable video=%s err=%s", video_id, msg)
        return YouTubeTranscriptResponse(ok=False, videoId=video_id, error=msg or "Transcript unavailable")
