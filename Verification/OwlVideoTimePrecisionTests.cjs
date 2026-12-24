// F05-F08 time precision / resume / chrome checks that can run without
// a Swift toolchain: spec arithmetic examples plus source assertions
// pinning the wiring (freeze, floor, tolerance, resident progress,
// 2.5 s auto-hide, brightness restore, manual entry). Run: node this file.
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const root = path.join(__dirname, '..');
const read = (rel) => fs.readFileSync(path.join(root, rel), 'utf8');
const models = read('OwlLuna/Editor/OwlVideoModels.swift');
const player = read('OwlLuna/Editor/OwlVideoPlayer.swift');
const integration = read('OwlLuna/Editor/OwlVideoIntegration.swift');
const editor = read('OwlLuna/Editor/EditorView.swift');
const gestures = read('OwlLuna/Editor/OwlVideoGestureRules.swift');

// --- Spec arithmetic (F06 01:13.420 -> 73420; F08 03:21.800 -> 201800, t=201)
const startSecond = (seconds) => Math.floor(Math.min(Math.max(seconds, 0), 315360000));
assert.equal(startSecond(201.8), 201);
assert.equal(startSecond(201.0), 201);
assert.equal(Math.trunc(201800 / 1000), 201);
assert.equal(Math.round(73.420 * 1000), 73420);
// Horizontal swipe: full width = 90 s.
assert.equal(20 + (80 / 400) * 90, 38);

// --- F06/F07: click time frozen, never overwritten by capture completion
assert.match(editor, /owlVideos\.queueMark\(session, capture: true\)/);
assert.match(editor, /owlVideos\.queueMark\(session, capture: false\)/);
assert.match(editor, /owlVideos\?\.editAnchors\(session: session, remove: remove\)/);
assert.match(integration, /let frozen = frozenCM\?\.seconds \?\? playback\.immediateTime\(\)[\s\S]*?document\.perform/);
assert.match(integration, /guard valid\(request, document\) else \{ return \}\s*switch request.destination/);
assert.match(integration, /case .bind\(let ids\):\s*guard editable/);
assert.match(player, /OwlWebSeek\.confirmed/);
assert.match(integration, /captureFrame\(at: current\)/);
assert.doesNotMatch(integration, /seconds = captured\.seconds/);
assert.match(integration, /milliseconds: OwlVideoTime\.milliseconds\(seconds: current\)/);
assert.match(integration, /frameMilliseconds: frameMilliseconds/);
assert.match(models, /var frameMilliseconds: Int64\?/);
assert.match(models, /preciseLabel/);
assert.match(player, /func immediateTime\(\) -> Double\?/);
// Local取帧容差收紧: exact first, then one 30fps frame; no +-0.3 s window.
assert.doesNotMatch(player, /requestedTimeToleranceBefore = CMTime\(seconds: 0\.3/);
assert.match(player, /exact \? \[0, 1\.0 \/ 30\.0\] : \[1\.0 \/ 30\.0, 0\.1\]/);
assert.match(player, /actual\.seconds/); // actual frame time reported
// Marking disabled while a seek is landing.
assert.match(integration, /guard !playback\.isSeeking, !playback\.isScrubbing else/);
assert.match(player, /action: playback\.youtubeDirect \? onManualMark : onMark\)\s*\n\s*\.disabled\(playback\.isSeeking \|\| playback\.isScrubbing\)/);

// --- F08: floored starts everywhere a t=/start= is built; manual entry
assert.doesNotMatch(player, /Int\(\$0\.rounded\(\)\)/);
assert.match(player, /OwlVideoTime\.startSecond\(seconds: \$0\)/);
assert.match(player, /OwlVideoTime\.startSecond\(seconds: value\)/);
assert.match(models, /static func parseManualTime/);
assert.match(integration, /manualTimePrompt = true/); // unreadable clock -> prompt
assert.match(integration, /func recordManualTime/);
assert.match(integration, /origin: "manual"/);
assert.match(player, /手工输入时间点…/); // long-press 记时间点 entry
assert.match(editor, /手工输入时间点/);
assert.match(editor, /recordManualTime\(text, lessonURL: lesson, session: session\)/);
assert.match(integration, /currentSource\?\.manualYouTubeLesson\(link\)/);
assert.match(integration, /guard link\.isEmpty \|\| lesson != nil else/);
assert.match(integration, /request\.clock\.markLesson\(manualVideoID: manualVideoID\)/);

// --- F05: resume pause point + rate, resident progress, 2.5 s hide,
// brightness restore, +-90 s swipe, axis lock, right-side 448 default
assert.match(integration, /saveResumePoint\(\)/);
assert.match(integration, /owlVideo\.resume\./);
assert.match(player, /func resumeSnapshot\(\)/);
assert.match(player, /initialRate/);
assert.match(player, /let progressVisible = controlsVisible && !playback\.youtubeDirect/);
assert.match(player, /!playback\.showsBilibiliOriginal && !playback\.showsBilibiliEmbed/);
assert.match(player, /view\.isUserInteractionEnabled = gestures\.controlsVisible/);
assert.match(player, /2_500_000_000/);
assert.match(player, /func restoreBrightness\(\)/);
assert.match(player, /brightnessBeforeSwipe/);
assert.match(gestures, /dx \/ width \* 90/);
assert.doesNotMatch(gestures, /\* 120/);
assert.match(gestures, /abs\(dy\) \* 1\.4/);
assert.match(player, /wrappedValue: 448/);
assert.match(player, /container\.width - width - 12/);
// Vertical swipe full-height range, not fixed 220pt.
assert.doesNotMatch(player, /translation\.height\) \/ 220/);

// --- Regression guards: corners, caption selection, Bilibili captioned
// screenshot, YouTube degrade chain untouched in shape.
assert.match(player, /OwlVideoCorner\.allCases/);
assert.match(player, /handleCornerDrag/);
assert.match(player, /captionPanel/);
assert.match(player, /renderCaption\(caption, on: raw\)/);
assert.match(player, /isMostlyBlack/);
assert.match(player, /tryWatchYouTube\(reason:/);
assert.match(player, /youtubeAutoDegraded/);

console.log('PASS: F05-F08 freeze/floor/manual/resume/chrome wiring + spec arithmetic');

// The progress track is drawn even in move mode. Only an intentional tap
// can arm it. Opening, switching and errors must never arm seeking.
assert.equal((player.match(/controlsVisible = true/g) || []).length, 1);
assert.match(player, /armedAtTouchDown = gestures\.controlsVisible/);
assert.match(player, /controlsVisible: armed && controlsVisible/);
assert.match(player, /barAction = OwlVideoGestureRules\.barAction\(armed: controlsVisible/);
assert.match(player, /if barAction == \.seek, let position = sliderPosition, playback\.ready/);
assert.match(player, /if barAction == \.move, dragStart != nil/);
assert.match(player, /close\(\)\s*\}\s*previousSession = fallback/);
assert.equal((player.match(/switchingPlayer: true/g) || []).length, 2);
console.log("PASS: floating progress drag gate, touch-down mode and both Bilibili switch paths");
