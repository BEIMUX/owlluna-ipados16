#!/usr/bin/env python3
"""Exercise the production inline player JS offline in Chromium; not an iPad app build test.
Requires Playwright, Chromium and ffmpeg (H.264/AAC).
"""
import base64
import os
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from playwright.sync_api import expect, sync_playwright

SOURCE = Path(__file__).resolve().parents[1] / "OwlLuna/Services/NotebookHTML.swift"
PLAYER = SOURCE.read_text().split('private static let playerScript = #"""', 1)[1].split('"""#', 1)[0]


def media(work, output, *args):
    path = work / output
    subprocess.run(["ffmpeg", "-loglevel", "error", "-f", "lavfi", *args, "-t", "4.0", str(path)], check=True)
    return path.read_bytes()


def inert(id_, mime, data):
    # Use the production chunk size, but cap fixture chunks smaller so we test
    # reconstruction through multiple chunks even for tiny valid media files.
    size = 113
    chunks = "".join("<b>" + base64.b64encode(data[n:n+size]).decode() + "</b>" for n in range(0, len(data), size))
    return f'<template id="{id_}" data-mime="{mime}">{chunks}</template>'


with TemporaryDirectory() as temp:
    work = Path(temp)
    video = media(work, "sample.mp4", "-i", "color=c=blue:s=160x96:r=12", "-c:v", "libx264", "-pix_fmt", "yuv420p")
    audio = media(work, "sample.m4a", "-i", "sine=frequency=660:sample_rate=44100", "-c:a", "aac")
    # Read production head markup (including CSP) and footer IDs. Only the
    # Swift dynamic interpolation is substituted for this independent fixture.
    swift = SOURCE.read_text()
    head = swift.split('return """\n        <!doctype html', 1)[1].split('"""', 1)[0]
    head = "<!doctype html" + head.replace(r"\(title)", "笔记 &amp; &quot;安全测试&quot;").replace(r"\(nonce)", "fixtureNonce")
    footer = swift.split('private static func footer', 1)[1].split('"""', 2)[1]
    footer = footer.replace(r"\(nonce)", "fixtureNonce").replace(r"\(playerScript)", PLAYER)
    path = work / "fixture.html"
    path.write_text(head + """
      <nav><a href="#page-two">跳到下一页</a></nav>
      <section id="page-one">
      <button data-local="video-1" data-seconds="1.25" data-title="视频 &amp; 字幕">视频打点</button>
      <button data-local="video-1" data-seconds="2.8" data-title="第二个打点">另一个打点</button>
      <button data-local="audio-1" data-seconds="0.3" data-title="录音">录音标签</button>
      <button data-note="页面没有导出">未导出按钮</button>
      <button data-local="video-missing" data-seconds="0">缺失媒体</button>
      <a href="https://www.bilibili.com/video/BV1pJ411Z7i4/?p=2&amp;t=0h1m2s" data-frame="https://player.bilibili.com/player.html?isOutside=true&amp;bvid=BV1pJ411Z7i4&amp;p=2&amp;t=62" data-provider="bilibili" target="_blank">B站标签</a>
      <a href="https://www.youtube.com/watch?v=M7lc1UVf-VE&amp;t=62s" target="_blank" rel="noopener noreferrer">YouTube 标签</a>
      </section><section id="page-two">第二页</section>
      <script>window.untrustedCodeRan = true</script>
    """ + inert("video-1", "video/mp4", video) + inert("audio-1", "audio/mp4", audio) + footer)
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=os.environ.get("CHROMIUM", "/usr/bin/chromium"),
                                    args=["--no-sandbox", "--disable-dev-shm-usage"])
        page = browser.new_page()
        # No real network requests, including Bilibili: verify that the
        # embed isn't loaded before click and fallback keeps the desired time.
        remote = []
        page.route(re.compile(r"^https:"), lambda route: (remote.append(route.request.url),
                                                         route.fulfill(body="<p>fixture</p>", content_type="text/html")))
        errors = []
        page.on("pageerror", lambda error: errors.append(str(error)))
        # Managed browsers can block file: navigation. Still exercise the same
        # self-contained HTML and CSP without ever serving it over the network.
        if os.environ.get("OWL_INLINE_FIXTURE") == "1":
            page.set_content(path.read_text(encoding="utf-8"))
        else:
            page.goto(path.as_uri())
        assert not page.evaluate("window.untrustedCodeRan")
        assert not remote
        page.get_by_role("link", name="跳到下一页").click()
        assert page.evaluate("location.hash") == "#page-two"
        page.get_by_role("button", name="视频打点", exact=True).click()
        expect(page.locator("#player-title")).to_have_text("视频 & 字幕")
        page.wait_for_function("() => { const v = document.querySelector('video'); return v && v.currentTime >= 1.25 && !v.paused; }")
        old_src = page.locator("video").get_attribute("src")
        page.get_by_role("button", name="另一个打点").click()
        page.wait_for_function("document.querySelector('video').currentTime >= 2.8")
        assert page.locator("video").get_attribute("src") == old_src
        page.get_by_role("button", name="录音标签").click()
        page.wait_for_function("() => { const a = document.querySelector('audio'); return a && a.currentTime >= 0.3 && !a.paused; }")
        assert page.locator("video").count() == 0
        page.keyboard.press("Escape")
        expect(page.locator("#player")).to_be_hidden()
        assert page.locator("audio").count() == 0
        assert page.evaluate("document.activeElement.textContent") == "录音标签"
        page.get_by_role("button", name="未导出按钮").click()
        expect(page.locator("#player-status")).to_have_text("页面没有导出")
        page.get_by_role("button", name="缺失媒体").click()
        expect(page.locator("#player-status")).to_contain_text("无法打开")
        page.get_by_role("link", name="B站标签").click()
        page.wait_for_function("document.querySelector('iframe').src.includes('t=62')")
        expect(page.locator("#original")).to_have_attribute("href", re.compile(r"p=2&t=0h1m2s$"))
        expect(page.locator("#original")).to_be_visible()
        assert page.locator("iframe").get_attribute("sandbox") is None
        assert "encrypted-media" in page.locator("iframe").get_attribute("allow")
        assert page.locator("iframe").get_attribute("referrerpolicy") == "strict-origin-when-cross-origin"
        assert page.locator("iframe").get_attribute("allowfullscreen") is not None
        expect(page.get_by_role("link", name="YouTube 标签")).to_have_attribute("href", re.compile("t=62s$"))
        assert not errors, errors
        browser.close()
print("PASS: offline HTML, CSP, page links, real H.264/AAC video and AAC recording, blob reuse, seeking, cleanup, and original-site timed links")
