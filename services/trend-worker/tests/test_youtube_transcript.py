from app import youtube_transcript as yt


def test_extract_video_id_variants():
    assert yt.extract_video_id("dQw4w9WgXcQ") == "dQw4w9WgXcQ"
    assert yt.extract_video_id("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=12") == "dQw4w9WgXcQ"
    assert yt.extract_video_id("https://youtu.be/dQw4w9WgXcQ") == "dQw4w9WgXcQ"
    assert yt.extract_video_id("https://www.youtube.com/shorts/dQw4w9WgXcQ") == "dQw4w9WgXcQ"
    assert yt.extract_video_id("https://example.com/not-youtube") is None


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
        raise RuntimeError("RequestBlocked: IP blocked")

    monkeypatch.setattr(yt, "_fetch_raw_segments", fake_block)
    blocked = yt.fetch_youtube_transcript(yt.YouTubeTranscriptRequest(videoIdOrUrl="abcdefghijk"))
    assert blocked.ok is False and "IP blocked" in (blocked.error or "")
