<!doctype html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Live</title>
<style>
  :root { color-scheme: dark; }
  html, body { margin: 0; height: 100%; background: #0b0b0f; color: #eee;
               font-family: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; }
  body { display: flex; align-items: center; justify-content: center; }
  .wrap { width: min(960px, 100%); }
  .screen { position: relative; }
  video { width: 100%; aspect-ratio: 16 / 9; background: #000; display: block; }
  .badge { position: absolute; top: .6rem; left: .6rem; padding: .2rem .55rem; border-radius: 4px;
           font-size: .75rem; font-weight: 700; letter-spacing: .05em; background: #555; color: #fff; }
  .badge.live { background: #e0245e; }
  #status { padding: .6rem; font-size: .9rem; opacity: .75; text-align: center; min-height: 1.4em; }
</style>
</head>
<body>
<div class="wrap">
  <div class="screen">
    <video id="live" controls autoplay muted playsinline></video>
    <span id="badge" class="badge">CONNEXION</span>
  </div>
  <div id="status">Connexion au direct…</div>
</div>
<script src="https://cdn.jsdelivr.net/npm/hls.js@1"></script>
<script>
(function () {
  "use strict";
  var SRC = "__HLS_URL__";
  var RETRY_MS = 5000;
  var video = document.getElementById("live");
  var statusEl = document.getElementById("status");
  var badge = document.getElementById("badge");
  var hls = null, timer = null;

  function setState(live, text) {
    badge.textContent = live ? "EN DIRECT" : "HORS LIGNE";
    badge.className = "badge" + (live ? " live" : "");
    statusEl.textContent = text;
  }

  function retryLater() {
    clearTimeout(timer);
    setState(false, "Pas de direct pour le moment, nouvelle tentative…");
    timer = setTimeout(start, RETRY_MS);
  }

  function start() {
    clearTimeout(timer);
    if (window.Hls && Hls.isSupported()) {
      if (hls) { hls.destroy(); }
      hls = new Hls({ liveSyncDurationCount: 3 });
      hls.on(Hls.Events.MANIFEST_PARSED, function () {
        setState(true, "");
        video.play().catch(function () {});
      });
      hls.on(Hls.Events.ERROR, function (e, data) {
        if (data.fatal) {
          hls.destroy();
          hls = null;
          retryLater();
        }
      });
      hls.loadSource(SRC);
      hls.attachMedia(video);
    } else if (video.canPlayType("application/vnd.apple.mpegurl")) {
      // Safari : HLS natif
      video.src = SRC;
      setState(true, "");
    } else {
      setState(false, "Navigateur non compatible avec le direct.");
    }
  }

  // Safari (HLS natif) : si le flux n'existe pas encore, on réessaie
  video.addEventListener("error", function () {
    if (!(window.Hls && Hls.isSupported())) { retryLater(); }
  });

  start();
})();
</script>
</body>
</html>
