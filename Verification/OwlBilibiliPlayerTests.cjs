/* Exercises the shipped WKWebView script, not a copy of its behavior. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const source = fs.readFileSync(path.join(__dirname, "../OwlLuna/Editor/OwlVideoPlayer.swift"), "utf8");
const script = source.match(/private func webCaptureSample\(\)[\s\S]*?run\(bili: """([\s\S]*?)""", yt:/)[1];
const capture = new Function("v", "document", "getComputedStyle", script);
function go({tracks = [], nodes = [], blocked = false, readyState = 4} = {}) {
  const video = {
    readyState, currentTime: 92.375, videoWidth: 1920, videoHeight: 1080,
    textTracks: tracks, getBoundingClientRect: () => ({left:0, top:0, right:460,bottom:260})
  };
  const canvas = {
    getContext: () => ({drawImage(target, x, y, w, h) {
      assert.deepEqual([target, x, y, w, h], [video, 0, 0, 1280, 720]);
    }}),
    toDataURL(type, quality) {
      assert.equal(type, "image/jpeg");
      assert.equal(quality, 0.9);
      if (blocked) throw new Error("tainted");
      return "data:image/jpeg;base64,AA==";
    }
  };
  return capture(video, {
    querySelectorAll: () => nodes,
    createElement: name => { assert.equal(name, "canvas"); return canvas; }
  }, node => node.style || {opacity:"1"});
}
const showing = {mode:"showing", activeCues:[{text:"stripped markup", getCueAsHTML:() => ({textContent:"英语\nEnglish"})}]};
const hidden = {mode:"hidden", activeCues:[{text:"don't capture hidden captions"}]};
assert.deepEqual(go({tracks:[showing, hidden]}), {
  seconds: 92.375, caption: "英语\nEnglish", image:"data:image/jpeg;base64,AA=="
});
assert.deepEqual(go({tracks:[showing], blocked:true}), {seconds:92.375, caption:"英语\nEnglish", image:null});
const box = (top, bottom) => ({left:10, right:70, top, bottom, width:60, height:bottom-top});
const text = (innerText, box, parentElement) => ({innerText, getBoundingClientRect:() => box, parentElement});
const nodes = [
  text("欢迎", box(190, 205)),
  text("欢迎", box(190, 205)),
  text("独立播放器之外", box(280, 298)),
  text("不可见", box(184, 193), {style:{opacity:"0"}})
];
assert.equal(go({nodes, tracks:[hidden]}).caption, "欢迎");
assert.equal(go({readyState:1}), null);
console.log("PASS: official player capture uses visible cue text and exact clock; cross-origin video does not expose pixels");
const focusTemplate = source.match(/enum OwlBiliWatchScript[\s\S]*?"""([\s\S]*?)"""/)[1];
function focus({ wanted, state = false, fitted = false, control = true, mayClick = true, noPlayer = false }) {
  let clicks = 0;
  const root = {
    classList: {contains: () => false},
    getAttribute: name => name === "data-screen" && state ? "web" : null,
    getBoundingClientRect: () => fitted
      ? ({left:0, top:0, width: 460, height:260})
      : ({left:10, top:10, width:390, height:220})
  };
  const doc = {
    body: {classList: {contains: () => false}},
    querySelector(selectors) {
      if (selectors.startsWith(".bpx-player-container")) return noPlayer ? null : root;
      if (selectors.startsWith(".bpx-player-ctrl-web")) return control ? {click() { ++clicks; }} : null;
      if (selectors.startsWith(".bilibili-player-area")) return null;
      assert.fail("No click at a nonspecific selector: " + selectors);
    }
  };
  const js = focusTemplate.replace('\\(wanted ? "true" : "false")', String(wanted));
  const result = new Function("document", "innerWidth", "innerHeight", "mayClick", js)(doc, 460, 260, mayClick);
  return [result, clicks];
}
assert.deepEqual(focus({wanted:true, state:false}), ["clicked", 1]);
assert.deepEqual(focus({wanted:true, fitted:true}), ["matched", 0]);
assert.deepEqual(focus({wanted:false, state:true}), ["clicked", 1]);
assert.deepEqual(focus({wanted:false, state:false}), ["matched", 0]);
assert.deepEqual(focus({wanted:true, control:false}), ["pending", 0]);
assert.deepEqual(focus({wanted:true, mayClick:false}), ["pending", 0]);
assert.deepEqual(focus({wanted:true, noPlayer:true}), ["pending", 0]);
assert.match(source, /OwlBilibiliEmbed\.watchURL\(bvid: bvid, episode: episode, start: start\)/);
assert.match(source.match(/func captureFrame\(at[\s\S]*?private struct WebCaptureSample/)[0], /bilibiliMP4Frame/);
console.log("PASS: official watch-page web fullscreen uses only site's public mode toggle; MP4 frame composite for black-layer captures");

// Run the actual bridge with a plain embed and a watch page. A hidden
// video (e.g. a preloaded next episode) must not supply the clock.
const bridge = source.match(/const selector = location\.hostname === 'player\.bilibili\.com'[\s\S]*?(?=\n        \}\)\(\))/)[0];
const sampleClock = new Function("location", "document", "getComputedStyle", bridge.replace("\\(bili)", "return v.currentTime"));
for (const hostname of ["player.bilibili.com", "www.bilibili.com"]) {
  const v = (time, width, display) => ({currentTime: time, display, getBoundingClientRect: () => ({height:100, width}), setAttribute() {}});
  const clock = sampleClock({hostname}, {querySelectorAll(selector) {
    if (hostname === "player.bilibili.com") assert.equal(selector, "video");
    else assert.ok(selector.includes("#bilibili-player video"));
    return [v(999,1000,"none"), v(22,40,"block"), v(73.42,800,"block")];
  }}, video => video);
  assert.equal(clock, 73.42);
}
console.log("PASS: Bilibili watch and embed select the visible player clock");
