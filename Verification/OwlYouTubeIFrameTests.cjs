const {readFileSync} = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const src = readFileSync(process.argv[2], 'utf8');
const script = src.match(/<script>([\s\S]*?)<\/script>/)[1];
const config = JSON.parse(script.match(/const config = (.+);/)[1]);
let options, cue, plays = 0;
const api = {cuePlaylist: x => { cue = {...x}; }, loadPlaylist: x => { cue = {...x}; }, playVideo: () => { plays++; }};
const context = {window:{}, URL, YT:{Player:function(id, params) {
  assert.equal(id, 'owl-player'); options = params; return api;
}}};
vm.runInNewContext(script, context);
context.window.onYouTubeIframeAPIReady();
assert.equal(context.window.owlYT.ready, false);
assert.equal(context.window.owlYT.token, config.token);
const iframe = src.match(/<iframe id="owl-player"[\s\S]*?src="([^"]+)"/)[1];
const address = new URL(iframe.replaceAll('&amp;', '&'));
assert.equal(address.hostname, 'www.youtube.com');
assert.equal(address.pathname, '/embed/' + config.videoID);
assert.equal(address.searchParams.get('origin'), config.origin);
assert.equal(address.searchParams.get('controls'), '1');
assert.equal(address.searchParams.get('autoplay'), config.autoplay ? '1' : '0');
assert.equal(address.searchParams.get('enablejsapi'), '1');
assert.equal(address.searchParams.get('playsinline'), '1');
options.events.onReady({target:api});
assert.equal(context.window.owlYT.ready, true);
assert.equal(cue, undefined, 'a specific watch ID must not be replaced by the playlist default');
assert.equal(plays, Number(config.autoplay));
for (const autoplay of [true, false]) {
  let indexedEvents, method, payload;
  const indexed = {window:{}, URL, YT:{Player:function(id, options) { indexedEvents = options.events; }}};
  vm.runInNewContext(script.replace(/const config = (.+);/, 'const config = ' +
      JSON.stringify({...config, byIndex:true, autoplay}) + ';'), indexed);
  indexed.window.onYouTubeIframeAPIReady();
  indexedEvents.onReady({target:{
    loadPlaylist(v) { method = 'load'; payload = {...v}; },
    cuePlaylist(v) { method = 'cue'; payload = {...v}; }
  }});
  assert.equal(method, autoplay ? 'load' : 'cue');
  assert.deepEqual(payload, {listType:'playlist',list:config.playlistID,index:config.index,startSeconds:config.start});
}
options.events.onAutoplayBlocked();
assert.equal(context.window.owlYT.userGestureRequired, true);
options.events.onStateChange({data:1});
assert.equal(context.window.owlYT.userGestureRequired, false);
options.events.onError({data:153});
assert.equal(context.window.owlYT.error, 153);
options.events.onError({data:101});
assert.equal(context.window.owlYT.error, 101);
options.events.onError({data:150});
assert.equal(context.window.owlYT.error, 150);
options.events.onStateChange({data:1});
assert.equal(context.window.owlYT.error, 0, 'a recovered player must clear the previous error');
// Caption picker: ASR-only English video must select the ASR track
// under its real code, not a guessed zh-Hans.
let chosen = null;
api.getOption = (mod, key) => key === 'tracklist'
  ? [{languageCode: 'en', kind: 'asr'}] : null;
api.loadModule = () => {};
api.setOption = (mod, key, value) => { chosen = value.languageCode; };
context.window.owlYT.captionAttempts = 0;
options.events.onApiChange();
assert.equal(chosen, 'en');
// A zh track wins over ASR when present.
api.getOption = (mod, key) => key === 'tracklist'
  ? [{languageCode: 'en', kind: 'asr'}, {languageCode: 'zh-Hans', kind: ''}] : null;
context.window.owlYT.captionAttempts = 0;
options.events.onApiChange();
assert.equal(chosen, 'zh-Hans');
console.log('PASS: official IFrame configuration and callbacks (mock, no real playback)');

// A metadata getter may be unavailable before ready or denied by the player.
// The clock and user controls still work when an optional API fails.
let phase = 1, seconds = 69.75;
Object.assign(api, {
  getPlayerState: () => phase, getCurrentTime: () => seconds,
  getDuration: () => 120, getPlaybackRate: () => 1.25,
  getPlaylist: () => { throw Error("list not ready"); },
  getVideoData: () => ({video_id: config.videoID}),
  getOption: () => { throw Error("no captions"); }
});
const snapshot = () => context.window.owlYT.snapshot();
const originalData = api.getVideoData;
api.getVideoData = () => { throw Error('unavailable'); };
for (const address of ['https://youtube.com.example.org/watch?v=' + config.videoID,
                      'https://other.invalid@youtube.com/watch?v=' + config.videoID,
                      'https://m.youtube.com/watch?v=wrong', 'http://www.youtube.com/watch?v=' + config.videoID]) {
  api.getVideoUrl = () => address;
  assert.equal(snapshot().ready, false);
}
api.getVideoUrl = () => 'https://www.youtube.com/watch?v=' + config.videoID;
assert.equal(snapshot().videoID, config.videoID, 'official getVideoUrl is enough when metadata is missing');
assert.equal(snapshot().time, seconds);
delete api.getVideoUrl;
context.window.owlYT.indexConfirmed = false;
api.getVideoData = () => ({video_id: '00000000000'});
assert.equal(snapshot().ready, false, 'a reordered playlist must start at the bookmarked video');
api.getVideoData = originalData;
assert.equal(snapshot().ready,true);
assert.equal(snapshot().time,69.75);
assert.equal(snapshot().videoID,config.videoID);
assert.equal(snapshot().rate,1.25);
seconds = NaN;
assert.equal(snapshot().ready,false);
seconds = 99;
options.events.onError({data:150});
assert.equal(snapshot().ready,false);
assert.equal(snapshot().error,150);
options.events.onStateChange({data:1});
assert.equal(snapshot().ready,true);

let blockedEvents;
const blocked = {window:{}, URL, YT:{Player:function(id, params) { blockedEvents = params.events; }}};
vm.runInNewContext(script, blocked);
blocked.window.onYouTubeIframeAPIReady();
blockedEvents.onReady({target:{playVideo(){throw new Error('user gesture required');}}});
assert.equal(blocked.window.owlYT.userGestureRequired, config.autoplay);
assert.equal(blocked.window.owlYT.ready, true);
assert.equal(blocked.window.owlYT.error, 0);

let tappedList;
const stalled = {window:{}, URL, YT:{Player:function(id, params) { blockedEvents = params.events; }}};
vm.runInNewContext(script.replace(/const config = (.+);/, 'const config = ' +
    JSON.stringify({...config, videoID:'', byIndex:true, autoplay:true}) + ';'), stalled);
stalled.window.onYouTubeIframeAPIReady();
blockedEvents.onReady({target:{
    loadPlaylist(){throw new Error('gesture required');},
    cuePlaylist(value){tappedList = {...value};}
}});
assert.equal(stalled.window.owlYT.userGestureRequired, true);
assert.equal(stalled.window.owlYT.ready, true);
assert.deepEqual(tappedList, {listType:'playlist',list:config.playlistID,index:config.index,startSeconds:config.start});

let part = 0, videoID = '11111111111', via;
const videos = ['11111111111','22222222222','33333333333'];
const byIndex = {window:{}, URL, YT:{Player:function(id, args) {
  via = args.events;
  return {...api, getVideoData:() => ({video_id:videoID}),
    getPlaylist:() => videos, getPlaylistIndex:() => part, cuePlaylist:()=>{}};
}}};
vm.runInNewContext(script.replace(/const config = (.+);/, 'const config = ' +
    JSON.stringify({...config, videoID:'', index:2, byIndex:true, autoplay:false}) + ';'), byIndex);
byIndex.window.onYouTubeIframeAPIReady();
const session = byIndex.window.owlYT;
via.onReady({target:session.player});
assert.equal(session.snapshot().ready,false, 'ignore the previous episode while the cue takes effect');
assert.equal(session.snapshot().listedID, videos[2], 'use the requested slot only for external navigation');
via.onError({data:101});
assert.equal(session.snapshot().listedID, videos[2]);
assert.equal(session.snapshot().videoID, null, 'blocked embedding does not provide a clock');
assert.equal(session.snapshot().ready, false);
via.onStateChange({data:1});
part = 2;
assert.equal(session.snapshot().videoID,null, 'a stale video ID must not claim the new index');
videoID = null;
assert.equal(session.snapshot().ready,false,'list position alone cannot identify a clock');
videoID = 'bad';
assert.equal(session.snapshot().videoID,null);
videoID = videos[part];
assert.equal(session.snapshot().ready,true);
assert.equal(session.snapshot().videoID,videos[2]);
assert.equal(session.snapshot().listedID,null, 'the first selection cannot override later episode changes');
const seekLog = [];
session.player.seekTo = (t, allow) => seekLog.push([videoID, t, allow]);
assert.equal(session.seekVideo(videos[2], 12.25), true);
assert.equal(session.seekVideo('', 15), false);
assert.equal(session.seekVideo(videos[2], NaN), false);
part = 1;
assert.equal(session.seekVideo(videos[2], 55), false);
assert.equal(session.snapshot().ready,false);
videoID = videos[part];
assert.equal(session.snapshot().videoID,videos[1], 'accept the next explicit in-player change');
assert.equal(session.seekVideo(videos[2], 55), false);
assert.equal(session.seekVideo(videos[1], 0), true);
assert.deepEqual(seekLog, [[videos[2], 12.25, true], [videos[1], 0, true]]);
phase = 2;
via.onAutoplayBlocked();
assert.equal(session.snapshot().tapRequired,true);
console.log('PASS: coherent playlist clocks, gesture blocks, stale IDs and optional getter exceptions');
