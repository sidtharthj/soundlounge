/// The page around YouTube's IFrame player, and the few words it exchanges with the app.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Who is asking. YouTube wants an app's own id here, as an address, and answers error 153 without it.
const youTubeAppPage = 'https://com.soundlounge.soundlounge/';

/// Reports `{e: 'ready' | 'offline' | 'blocked'}`, `{e: 'state', s, t, d}` and `{e: 'error', c}`.
/// Everything but the first two carries `g`, the number of the [cue] it belongs to.
final youTubePlayerPage = '''
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src '${_hash(_script)}' https://www.youtube.com; frame-src https://www.youtube.com; style-src '${_hash(_style)}'; base-uri 'none'; form-action 'none'">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="strict-origin-when-cross-origin">
<title>SoundLounge</title>
<style>$_style</style>
</head>
<body>
<div id="p"></div>
<script>$_script</script>
</body>
</html>
''';

/// The page runs this script and YouTube's, and nothing else that may ever find its way into it.
String _hash(String code) => 'sha256-${base64.encode(sha256.convert(utf8.encode(code)).bytes)}';

const _style =
    'html,body{margin:0;height:100%;background:#000;overflow:hidden}#p{position:absolute;left:0;top:0;width:100%;height:100%;border:0}';

const _script = '''
var p, gen = 0, id = '', cueing, loud = 100;
function tell(o) { o.g = gen; Host.postMessage(JSON.stringify(o)); }
function state(s) { tell({e: 'state', s: s, t: p.getCurrentTime() || 0, d: p.getDuration() || 0}); }
function onYouTubeIframeAPIReady() {
  p = new YT.Player('p', {
    width: '100%', height: '100%',
    playerVars: {playsinline: 1, rel: 0, fs: 0, origin: location.origin, widget_referrer: location.href},
    events: {
      onReady: function() { volume(loud); tell({e: 'ready'}); },
      onStateChange: function(x) { if (x.data == 5) cued(); else state(x.data); },
      onError: function(x) { clearInterval(cueing); tell({e: 'error', c: x.data}); },
      onAutoplayBlocked: function() { tell({e: 'blocked'}); }
    }
  });
}
function cued() { clearInterval(cueing); state(5); }
function cue(g, v, at) {
  gen = g; id = v;
  p.cueVideoById({videoId: v, startSeconds: at});
  clearInterval(cueing);
  // Cueing the same song twice reports no change of state.
  cueing = setInterval(function() { if (p.getPlayerState() == 5 && p.getVideoData().video_id == id) cued(); }, 700);
}
// Seeking in a song that has not started would start it.
function seek(at) { if (p.getPlayerState() == 5) cue(gen, id, at); else p.seekTo(at, true); }
function volume(v) { loud = v; if (p && p.setVolume) p.setVolume(v); }
setInterval(function() { if (p && p.getPlayerState && p.getPlayerState() == 1) state(1); }, 500);
var api = document.createElement('script');
api.src = 'https://www.youtube.com/iframe_api';
api.onerror = function() { tell({e: 'offline'}); };
document.head.appendChild(api);
''';
