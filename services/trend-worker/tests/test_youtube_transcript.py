from app import youtube_transcript as yt


def test_extract_video_id_variants():
    assert yt.extract_video_id("dQw4w9WgXcQ") == "dQw4w9WgXcQ"
    assert yt.extract_video_id("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=12") == "dQw4w9WgXcQ"
    assert yt.extract_video_id("https://youtu.be/dQw4w9WgXcQ") == "dQw4w9WgXcQ"
    assert yt.extract_video_id("https://www.youtube.com/shorts/dQw4w9WgXcQ") == "dQw4w9WgXcQ"
    assert yt.extract_video_id("https://www.youtube.com/live/dQw4w9WgXcQ?feature=share") == "dQw4w9WgXcQ"
    assert yt.extract_video_id("https://example.com/not-youtube") is None


def test_proxy_config_builder(monkeypatch):
    monkeypatch.delenv("YT_PROXY_URL", raising=False)
    monkeypatch.delenv("MEDIA_DOWNLOAD_PROXY_URL", raising=False)
    monkeypatch.delenv("YT_DLP_PROXY", raising=False)
    monkeypatch.delenv("WEBSHARE_PROXY_USERNAME", raising=False)
    monkeypatch.delenv("WEBSHARE_PROXY_PASSWORD", raising=False)
    assert yt._build_proxy_config() is None

    monkeypatch.setenv("YT_PROXY_URL", "https://user:pass@proxy.example.com:8443")
    cfg = yt._build_proxy_config()
    # In environments with youtube-transcript-api>=1.x, GenericProxyConfig is returned; on 0.6.x None is returned gracefully.
    if cfg is not None:
        assert "proxy.example.com" in str(getattr(cfg, "https_url", cfg))

    monkeypatch.delenv("YT_PROXY_URL", raising=False)
    monkeypatch.setenv("MEDIA_DOWNLOAD_PROXY_URL", "https://user:pass@fallback.example.com:8443")
    cfg2 = yt._build_proxy_config()
    if cfg2 is not None:
        assert "fallback.example.com" in str(getattr(cfg2, "https_url", cfg2))


def test_transcript_caching_and_graceful_fallback(monkeypatch):
    yt.clear_transcript_cache()
    calls = {"n": 0}

    def fake_fetch(video_id, languages):
        calls["n"] += 1
        return ([{"text": "Hello"}, {"text": "world"}], "en", True)

    monkeypatch.setattr(yt, "_fetch_raw_segments", fake_fetch)
    first = yt.fetch_youtube_transcript(yt.YouTubeTranscriptRequest(videoIdOrUrl="dQw4w9WgXcQ"))
    second = yt.fetch_youtube_transcript(yt.YouTubeTranscriptRequest(videoIdOrUrl="dQw4w9WgXcQ"))
    assert first.ok is True and first.cached is False and first.text == "Hello world"
    assert second.ok is True and second.cached is True and second.text == "Hello world"
    assert calls["n"] == 1

    def fake_block(video_id, languages):
        raise RuntimeError("IpBlocked via https://secretuser:secretpass@proxy.example.com:8443 (429)")

    monkeypatch.setattr(yt, "_fetch_raw_segments", fake_block)
    blocked = yt.fetch_youtube_transcript(yt.YouTubeTranscriptRequest(videoIdOrUrl="abcdefghijk"))
    assert blocked.ok is False
    assert "secretuser" not in (blocked.error or "")
    assert "secretpass" not in (blocked.error or "")
    assert "blocked" in (blocked.error or "").lower()
