const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const assert = require("node:assert/strict");

const source = fs.readFileSync(path.join(__dirname, "../OwlLuna/Services/NotebookHTML.swift"), "utf8");
const script = source.split('private static let playerScript = #"""')[1].split('"""#')[0];

class Element {
    constructor(tag) {
        this.tagName = tag;
        this.dataset = {};
        this.children = [];
        this.attrs = new Map();
        this.listeners = new Map();
        this.isConnected = true;
        this.hidden = true;
        this.readyState = 1;
        this.duration = 10;
        this.currentTime = 0;
        this.plays = 0;
    }
    addEventListener(name, cb, options = {}) {
        if (!this.listeners.has(name)) this.listeners.set(name, []);
        this.listeners.get(name).push({ cb, once: options.once });
    }
    event(name, arg) {
        for (const { cb, once } of [...(this.listeners.get(name) || [])]) {
            cb(arg);
            if (once) this.listeners.set(name, this.listeners.get(name).filter(x => x.cb !== cb));
        }
    }
    setAttribute(key, value) { this.attrs.set(key, value); }
    getAttribute(key) { return this.attrs.get(key); }
    hasAttribute(key) { return this.attrs.has(key); }
    removeAttribute(key) { this.attrs.delete(key); this[key] = ""; }
    replaceChildren() { this.children = []; }
    append(el) { this.children.push(el); }
    remove() { this.removed = true; }
    closest() { return this; }
    focus() { focus = this; }
    play() { this.plays++; return Promise.resolve(); }
    pause() { this.paused = true; }
    load() {}
}

let focus;
const nodes = Object.fromEntries(["player", "media-holder", "player-title", "original", "player-status", "close-player"]
    .map(key => [key, new Element(key)]));
const blobs = new Map(), revoked = [];
const doc = new Element("document");
doc.getElementById = (id) => nodes[id];
doc.createElement = (tag) => new Element(tag);
const location = { protocol: "file:", hash: "#page-initial" };
vm.runInNewContext(script, {
    document: doc, atob, Blob, Uint8Array, location,
    URL: {
        createObjectURL: blob => { const key = "blob:" + blobs.size; blobs.set(key, blob); return key; },
        revokeObjectURL: url => revoked.push(url)
    }
});

function action(data, url) {
    const node = new Element("trigger");
    node.dataset = data;
    if (url) { node.href = url; node.setAttribute("href", url); }
    doc.event("click", { target: node, preventDefault() {} });
    return node;
}
// Do not send a reader to the site that linked to this notebook.
const back = new Element("button");
back.setAttribute("data-back", "");
doc.event("click", { target: back });
assert.equal(location.hash, "#top");
action({}, "#page-1");
location.hash = "#page-1";
action({}, "#times-0-0");
location.hash = "#times-0-0";
doc.event("click", { target: back });
assert.equal(location.hash, "#page-1");
doc.event("click", { target: back });
assert.equal(location.hash, "#top");

const a = Buffer.alloc(196608, 26), b = Buffer.from([77, 99, 123, 254, 0]);
function asset(id, mime) {
    const chunks = [a, b].map(data => ({ textContent: data.toString("base64") }));
    nodes[id] = Object.assign(new Element("template"), { dataset: { mime }, content: { children: chunks } });
}

(async () => {
    asset("video-1", "video/mp4"); asset("audio-1", "audio/mp4");
    action({ local: "video-1", seconds: "1.125", title: "</script>" });
    let player = nodes["media-holder"].children[0];
    assert.equal(player.tagName, "video");
    assert.equal(player.controls, true);
    assert.equal(player.playsInline, true);
    assert.equal(player.attrs.get("playsinline"), "");
    assert.equal(player.currentTime, 1.125);
    assert.equal(player.plays, 1);
    assert.equal(nodes["player-title"].textContent, "</script>");
    assert.equal(blobs.get(player.src).type, "video/mp4");
    assert.deepEqual(Buffer.from(await blobs.get(player.src).arrayBuffer()), Buffer.concat([a, b]));

    // A poster and a saved time may have independent IDs but share one file.
    nodes["poster-copy"] = Object.assign(new Element("template"), { dataset: { ref: "video-1" } });
    action({ local: "poster-copy", seconds: "3.5" });
    assert.equal(nodes["media-holder"].children[0], player);
    assert.equal(player.currentTime, 3.5);
    assert.equal(blobs.size, 1);

    player.readyState = 0;
    action({ local: "video-1", seconds: "4" });
    action({ local: "video-1", seconds: "6.5" });
    assert.equal(player.currentTime, 3.5);
    player.event("loadedmetadata");
    assert.equal(player.currentTime, 6.5);
    assert.equal(player.plays, 4);

    const recording = action({ local: "audio-1", seconds: "90" });
    assert.equal(player.paused, true);
    assert.deepEqual(revoked, ["blob:0"]);
    player = nodes["media-holder"].children[0];
    assert.equal(player.tagName, "audio");
    assert.equal(player.currentTime, 10);
    assert.equal(blobs.get(player.src).type, "audio/mp4");
    doc.event("keydown", { key: "Escape" });
    assert.deepEqual(revoked, ["blob:0", "blob:1"]);
    assert.equal(nodes["player"].hidden, true);
    assert.equal(focus, recording);

    action({ local: "video-lost" });
    assert.match(nodes["player-status"].textContent, /无法打开/);
    action({ note: "未包含" });
    assert.equal(nodes["player-status"].textContent, "未包含");

    const direct = "https://example.com/movie.mp4";
    action({ direct, seconds: "5" }, direct + "#t=5");
    assert.equal(nodes["media-holder"].children[0].src, direct);
    assert.equal(nodes.original.href, direct + "#t=5");

    const embed = "https://player.bilibili.com/player.html?isOutside=true&bvid=BV1pJ411Z7i4&p=2&t=62";
    const site = "https://www.bilibili.com/video/BV1pJ411Z7i4/?p=2&t=0h1m2s";
    action({ frame: embed, provider: "bilibili" }, site);
    const loading = nodes["media-holder"].children[0];
    assert.equal(loading.className, "frame-loading");
    const iframe = nodes["media-holder"].children[1];
    assert.equal(iframe.tagName, "iframe");
    assert.equal(iframe.dataset.src, embed);
    assert.equal(iframe.src, embed);
    assert.equal(nodes.original.href, site);
    assert.equal(nodes.original.hidden, false);
    assert.equal(iframe.attrs.get("sandbox"), undefined);
    assert.equal(iframe.referrerPolicy, "strict-origin-when-cross-origin");
    assert.match(iframe.allow, /autoplay; encrypted-media; picture-in-picture/);
    assert.equal(iframe.allowFullscreen, true);
    iframe.event("load");
    assert.equal(loading.removed, true);

    const yt = "https://www.youtube-nocookie.com/embed/M7lc1UVf-VE?autoplay=1&playsinline=1&start=62";
    action({ frame: yt, provider: "youtube" }, "https://www.youtube.com/watch?v=M7lc1UVf-VE&t=62s");
    assert.match(nodes["player-status"].textContent, /本地文件.*YouTube.*在原站打开/);
    assert.equal(nodes["media-holder"].children[1].src, yt);
    console.log("PASS: production player script; chunked binary round trip, deferred seeks, media reuse, fallback and disposal.");
})().catch(error => { console.error(error); process.exitCode = 1; });
