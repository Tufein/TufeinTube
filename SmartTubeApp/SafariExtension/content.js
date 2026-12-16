// content.js — SmartTube Safari Extension
//
// Detects YouTube watch/shorts/live/embed URLs and sends the video ID to the
// background service worker, which navigates the tab to smarttube://video/<id>
// via browser.tabs.update. Direct window.location navigation of custom URL
// schemes is blocked by Safari without a user gesture, so we delegate to the
// background.
//
// Mirrors the URL formats supported by YouTubeLinkHandler.videoID(from:):
//   - https://www.youtube.com/watch?v=VIDEO_ID
//   - https://m.youtube.com/watch?v=VIDEO_ID
//   - https://www.youtube.com/shorts/VIDEO_ID
//   - https://m.youtube.com/shorts/VIDEO_ID
//   - https://www.youtube.com/live/VIDEO_ID
//   - https://m.youtube.com/live/VIDEO_ID
//   - https://www.youtube.com/embed/VIDEO_ID
//   - https://www.youtube-nocookie.com/embed/VIDEO_ID
//   - https://music.youtube.com/watch?v=VIDEO_ID
//   - https://youtu.be/VIDEO_ID
//
// YouTube is a single-page app: navigating between videos often does not reload
// the page, so we re-check on history.pushState/replaceState, popstate and
// YouTube's yt-navigate-finish event, deduplicating consecutive checks for the
// same video ID.
//
// The 11-character video ID regex [A-Za-z0-9_-]{11} matches YouTubeLinkHandler's
// validID() exactly — keep in sync if that method's constraints change.

(function () {
  'use strict';

  var VIDEO_ID_PATTERN = /^[A-Za-z0-9_-]{11}$/;
  var PATH_VIDEO_PATTERN = /^\/(?:shorts|live|embed|v)\/([A-Za-z0-9_-]{11})(?:[/?#]|$)/;
  var YOUTU_BE_PATTERN = /^\/([A-Za-z0-9_-]{11})(?:[/?#]|$)/;

  var lastVideoID = null;

  function extractVideoID() {
    var hostname = window.location.hostname.toLowerCase()
      .replace(/^www\./, '')
      .replace(/^m\./, '');
    var path = window.location.pathname;
    var params = new URLSearchParams(window.location.search);
    var videoID = null;

    if (hostname === 'youtube.com' || hostname === 'youtube-nocookie.com' || hostname === 'music.youtube.com') {
      if (path === '/watch' || path.indexOf('/watch') === 0) {
        // https://www.youtube.com/watch?v=VIDEO_ID
        videoID = params.get('v');
      } else {
        // /shorts/ID, /live/ID, /embed/ID, /v/ID
        var pathMatch = path.match(PATH_VIDEO_PATTERN);
        if (pathMatch) {
          videoID = pathMatch[1];
        }
      }
    } else if (hostname === 'youtu.be') {
      // https://youtu.be/VIDEO_ID
      var idMatch = path.match(YOUTU_BE_PATTERN);
      if (idMatch) {
        videoID = idMatch[1];
      }
    }

    return videoID && VIDEO_ID_PATTERN.test(videoID) ? videoID : null;
  }

  function check() {
    var videoID = null;
    try {
      videoID = extractVideoID();
    } catch (e) {
      videoID = null;
    }

    if (videoID) {
      if (videoID === lastVideoID) return;
      lastVideoID = videoID;
      browser.runtime.sendMessage({ action: 'openInSmartTube', videoID: videoID });
    } else {
      // Left a video page (e.g. SPA navigation back to Home) — allow the same
      // video to be sent again if the user opens it later.
      lastVideoID = null;
    }
  }

  function installHistoryHooks() {
    if (!window.history) return;
    ['pushState', 'replaceState'].forEach(function (methodName) {
      var original = window.history[methodName];
      if (typeof original !== 'function') return;
      window.history[methodName] = function () {
        var result = original.apply(this, arguments);
        check();
        return result;
      };
    });
  }

  window.addEventListener('popstate', check);
  window.addEventListener('yt-navigate-finish', check);
  window.addEventListener('yt-page-data-updated', check);
  installHistoryHooks();

  check();
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', check);
  }
})();
