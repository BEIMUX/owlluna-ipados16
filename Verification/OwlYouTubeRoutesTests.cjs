// Source-level verification for the YouTube route chain and the
// invisible corner handles. No Swift toolchain needed:
//   node Verification/OwlYouTubeRoutesTests.cjs
// It extracts the embed query, the navigation host whitelist, and
// the stall thresholds from the Swift sources, then checks URL
// construction, navigation decisions, and degrade decisions against
// them, so a source edit that breaks the chain fails here.
const {readFileSync} = require('node:fs');
const assert = require('node:assert/strict');
const root = __dirname + '/..';
const embed = readFileSync(root + '/OwlLuna/Editor/OwlYouTubeEmbed.swift', 'utf8');
const player = readFileSync(root + '/OwlLuna/Editor/OwlVideoPlayer.swift', 'utf8');
const corners = readFileSync(root + '/OwlLuna/Editor/OwlVideoCorners.swift', 'utf8');

// --- Corner handles: touch zone only, nothing drawn ---
assert.ok(!/Canvas|stroke\(|Path\(\)/.test(corners),
  'corner handle must not draw a bracket');
assert.ok(corners.includes('Color.clear') && corners.includes('.frame(width: 40, height: 40)')
  && corners.includes('.contentShape(Rectangle())'),
  'corner hot zone must stay 40x40 with an explicit content shape');
assert.ok(player.includes('OwlVideoCornerHandle(corner: corner)'),
  'corner drag wiring must remain');

// --- Embed URL construction (params extracted from Swift) ---
const queryBlock = embed.match(/var query: \[URLQueryItem\] = \[([\s\S]*?)\n        \]/)[1];
const params = [...queryBlock.matchAll(/\.init\(name: "([^"]+)", value: ([^)]+)\)/g)]
  .map(m => [m[1], m[2]]);
const names = params.map(p => p[0]);
for (const required of ['origin', 'widget_referrer', 'playsinline', 'controls',
                        'autoplay', 'cc_load_policy', 'cc_lang_pref', 'hl', 'rel']) {
  assert.ok(names.includes(required), 'embed URL missing ' + required);
}
const valueOf = Object.fromEntries(params);
assert.equal(valueOf.cc_load_policy, '"1"');
assert.equal(valueOf.playsinline, '"1"');
assert.ok(valueOf.autoplay.includes('autoplay ? "1" : "0"'),
  'autoplay must follow intent, not be hard-coded off');
assert.ok(embed.includes('url.host = "www.youtube.com"')
  && embed.includes('url.path = "/embed/\\(videoID)"'));
assert.ok(embed.includes('"enablejsapi"'), 'JS API must be enabled for time points');
// Identity chain: baseURL == origin == widget_referrer, strict referrer.
assert.ok(player.includes('view.loadHTMLString(html, baseURL: origin)'));
assert.ok(embed.includes('content="strict-origin-when-cross-origin"'));
assert.ok(embed.includes('referrerpolicy="strict-origin-when-cross-origin"'));
assert.ok(!embed.includes('no-referrer') && !embed.includes('noreferrer'));
// Persistent cookie jar, honest UA on the iframe route, mobile watch.
assert.ok(player.includes('config.websiteDataStore = .default()'));
assert.ok(!player.includes('.nonPersistent()'));
assert.ok(player.includes('view.customUserAgent = nil'));
assert.ok(embed.includes('info.host = "m.youtube.com"') && player.includes('OwlYouTubeEmbed.publicURL('),
  'watch fallback stays on the mobile host');
assert.ok(embed.includes('URLQueryItem(name: "hl", value: "zh-Hans")'));
// Direct route sends the bundle-ID Referer, never youtube.com.
assert.ok(player.includes('request.setValue(origin.absoluteString, forHTTPHeaderField: "Referer")'));

// --- Navigation whitelist (hosts extracted from Swift) ---
const hostBlock = embed.match(/static let mainFrameHosts: Set<String> = \[([\s\S]*?)\]/)[1];
const hosts = new Set([...hostBlock.matchAll(/"([^"]+)"/g)].map(m => m[1]));
for (const required of ['www.youtube.com', 'm.youtube.com', 'consent.youtube.com',
                        'accounts.youtube.com', 'accounts.google.com', 'consent.google.com']) {
  assert.ok(hosts.has(required), 'whitelist missing ' + required);
}
function allowsMainFrame(host, appOriginHost, path) {
  host = host.toLowerCase();
  if (hosts.has(host)) return true;
  return !!appOriginHost && host === appOriginHost.toLowerCase()
    && (path === '' || path === '/');
}
const appHost = 'org.owlluna.community.legacy16full.owlluna';
assert.ok(allowsMainFrame('m.youtube.com', appHost, '/watch'));
assert.ok(allowsMainFrame('accounts.google.com', appHost, '/signin'));
assert.ok(allowsMainFrame(appHost, appHost, '/'));
assert.ok(!allowsMainFrame(appHost, appHost, '/anything'));
assert.ok(!allowsMainFrame('www.youtube.com.evil.test', appHost, '/watch'));
assert.ok(!allowsMainFrame('evil.test', null, '/'));
assert.ok(player.includes('OwlYouTubeEmbed.allowsMainFrame('),
  'navigation policy must use the shared whitelist');

// --- Stall degrader (thresholds extracted from Swift) ---
const stall = embed.match(/static func shouldDegradeToWatch[\s\S]*?\n    \}/)[0];
const thresholds = [...stall.matchAll(/elapsed >= (\d+)/g)].map(m => Number(m[1]));
assert.deepEqual(thresholds, [14, 16, 30], 'stall thresholds changed: ' + thresholds);
function shouldDegrade({elapsed, ready, everPlayed, playing, playIntent, duration, alreadyDegraded}) {
  if (!playIntent || playing || everPlayed || alreadyDegraded) return false;
  if (!ready) return elapsed >= thresholds[0];
  if (duration <= 0) return elapsed >= thresholds[1];
  return elapsed >= thresholds[2];
}
const base = {elapsed: 0, ready: false, everPlayed: false, playing: false,
              playIntent: true, duration: 0, alreadyDegraded: false};
assert.ok(shouldDegrade({...base, elapsed: 15}), 'never-ready embed degrades');
assert.ok(!shouldDegrade({...base, elapsed: 10}), 'slow load gets time');
assert.ok(shouldDegrade({...base, elapsed: 17, ready: true}),
  'ready with no duration (wall) degrades');
assert.ok(!shouldDegrade({...base, elapsed: 20, ready: true, duration: 600}),
  'cued video waiting for a tap does not degrade early');
assert.ok(shouldDegrade({...base, elapsed: 31, ready: true, duration: 600}));
assert.ok(!shouldDegrade({...base, elapsed: 60, everPlayed: true, ready: true, duration: 600}),
  'a video that already played never degrades');
assert.ok(!shouldDegrade({...base, elapsed: 60, playIntent: false}),
  'user-paused never degrades');
assert.ok(!shouldDegrade({...base, elapsed: 60, alreadyDegraded: true}),
  'degrade fires once only');
assert.ok(player.includes('OwlYouTubeEmbed.shouldDegradeToWatch(')
  && player.includes('youtubeAutoDegraded = true'),
  'refresh loop must run the degrader');
// 101/150 still degrade to watch; Safari sheet stays the last resort.
assert.ok(player.includes('code == 101 || code == 150'));
assert.ok(player.includes('SFSafariViewController(url: url)'));

console.log('PASS: corner hot zones invisible, embed URL/identity, navigation whitelist, stall degrade chain');

// Exercise the actual WKWebView watch-page guard. A pending seek for A
// may run only after A is loaded and never on an advertisement or B.
const vm = require('node:vm');
const bridge = player.split('let requiredVideo = pinned.flatMap')[1].split('let script = """')[1].split('"""')[0];
function seekOn(id, required, ad = false, loaded = id) {
  const script = bridge.replace('\\(requiredVideo)', required)
                       .replace('\\(yt)', 'p.seekTo(42); return true');
  const video = {currentTime: 0, setAttribute() {}, getVideoData: () => ({video_id: loaded})};
  const document = {querySelector: s => s.endsWith('.ad-showing') ? ad : video};
  const location = new URL('https://m.youtube.com/watch?v=' + id);
  vm.runInNewContext(script, {document, location, URLSearchParams});
  return video.currentTime;
}
assert.equal(seekOn('AAAAAAAAAAA', 'AAAAAAAAAAA'), 42);
assert.equal(seekOn('BBBBBBBBBBB', 'AAAAAAAAAAA'), 0);
assert.equal(seekOn('BBBBBBBBBBB', ''), 42);
assert.equal(seekOn('bad', ''), 0);
assert.equal(seekOn('AAAAAAAAAAA', 'AAAAAAAAAAA', true), 0);
assert.equal(seekOn('AAAAAAAAAAA', 'AAAAAAAAAAA', false, 'BBBBBBBBBBB'), 0);
console.log('PASS: watch-page bridge pins pending seeks to the requested video');
