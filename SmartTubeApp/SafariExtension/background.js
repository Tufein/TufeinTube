// background.js — SmartTube Safari Extension
//
// Receives messages from content.js and navigates the active tab to the
// smarttube:// deep link. browser.tabs.update is permitted from the background
// service worker without a user gesture, unlike window.location in content scripts.
//
// Also registers (when the contextMenus API is available) page context-menu items
// on YouTube video pages that open the existing
// smarttube://watchlater/add?v=<id> and smarttube://queue/add?v=<id> routes.
// manifest.json currently declares only the "tabs" permission — no "contextMenus"
// permission — so every contextMenus call below is guarded and failures are
// swallowed silently: without the permission/Safari support the items simply
// never appear and the extension behaves exactly as before. Adding the
// "contextMenus" permission to manifest.json later is enough to enable them;
// no JS change would be needed.

var VIDEO_ID_PATTERN = /^[A-Za-z0-9_-]{11}$/;
var PATH_VIDEO_PATTERN = /^\/(?:shorts|live|embed|v)\/([A-Za-z0-9_-]{11})(?:[/?#]|$)/;
var YOUTU_BE_PATTERN = /^\/([A-Za-z0-9_-]{11})(?:[/?#]|$)/;

var MENU_ADD_WATCH_LATER_ID = 'smarttube-add-to-watch-later';
var MENU_ADD_TO_QUEUE_ID = 'smarttube-add-to-queue';

// Title shown for the items; keep the YouTube page patterns in sync with the
// content_scripts matches in manifest.json.
var VIDEO_PAGE_PATTERNS = [
  '*://www.youtube.com/watch*',
  '*://m.youtube.com/watch*',
  '*://www.youtube.com/shorts/*',
  '*://m.youtube.com/shorts/*',
  '*://www.youtube.com/live/*',
  '*://m.youtube.com/live/*',
  '*://www.youtube.com/embed/*',
  '*://www.youtube-nocookie.com/embed/*',
  '*://youtube-nocookie.com/embed/*',
  '*://music.youtube.com/watch*',
  '*://youtu.be/*'
];

// Mirrors extractVideoID() in content.js, but for an arbitrary page URL
// (the background service worker has no `window.location`).
function extractVideoID(pageURL) {
  if (!pageURL) return null;
  var parsed;
  try {
    parsed = new URL(pageURL);
  } catch (e) {
    return null;
  }
  var hostname = parsed.hostname.toLowerCase()
    .replace(/^www\./, '')
    .replace(/^m\./, '');
  var path = parsed.pathname;
  var videoID = null;

  if (hostname === 'youtube.com' || hostname === 'youtube-nocookie.com' || hostname === 'music.youtube.com') {
    if (path === '/watch' || path.indexOf('/watch') === 0) {
      videoID = parsed.searchParams.get('v');
    } else {
      var pathMatch = path.match(PATH_VIDEO_PATTERN);
      if (pathMatch) {
        videoID = pathMatch[1];
      }
    }
  } else if (hostname === 'youtu.be') {
    var idMatch = path.match(YOUTU_BE_PATTERN);
    if (idMatch) {
      videoID = idMatch[1];
    }
  }

  return videoID && VIDEO_ID_PATTERN.test(videoID) ? videoID : null;
}

function silently(promise) {
  if (promise && typeof promise.catch === 'function') {
    promise.catch(function () {});
  }
}

function safeCall(fn) {
  try {
    silently(fn());
  } catch (e) {
    // No contextMenus permission / API unavailable — stay silent.
  }
}

function openSmartTubeURL(tabId, url) {
  if (!browser.tabs) return;
  safeCall(function () {
    if (tabId !== undefined && tabId !== null && browser.tabs.update) {
      return browser.tabs.update(tabId, { url: url });
    }
    if (browser.tabs.create) {
      return browser.tabs.create({ url: url });
    }
    return undefined;
  });
}

function openActionForVideo(action, videoID, tabId) {
  if (!videoID) return;
  var encodedID = encodeURIComponent(videoID);
  var url = null;
  if (action === 'addToWatchLater') {
    url = 'smarttube://watchlater/add?v=' + encodedID;
  } else if (action === 'addToQueue') {
    url = 'smarttube://queue/add?v=' + encodedID;
  }
  if (url) {
    openSmartTubeURL(tabId, url);
  }
}

browser.runtime.onMessage.addListener(function (message, sender) {
  if (!message) return;
  var tabId = sender.tab && sender.tab.id;
  if (message.action === 'openInSmartTube' && message.videoID) {
    // Percent-encode the path segment so the iOS route parser always receives a safe ID.
    var url = 'smarttube://video/' + encodeURIComponent(message.videoID);
    openSmartTubeURL(tabId, url);
  } else if (message.action === 'addToWatchLater' || message.action === 'addToQueue') {
    var videoID = message.videoID || extractVideoID(sender.tab && sender.tab.url);
    openActionForVideo(message.action, videoID, tabId);
  }
});

// MARK: - Context menus (guarded; see header note about the missing permission) -

function createContextMenus() {
  if (!browser.contextMenus || !browser.contextMenus.create) return;
  function createItems() {
    [
      { id: MENU_ADD_WATCH_LATER_ID, title: 'Add to Watch Later in SmartTube', action: 'addToWatchLater' },
      { id: MENU_ADD_TO_QUEUE_ID, title: 'Add to queue in SmartTube', action: 'addToQueue' }
    ].forEach(function (item) {
      safeCall(function () {
        return browser.contextMenus.create({
          id: item.id,
          title: item.title,
          contexts: ['page'],
          documentUrlPatterns: VIDEO_PAGE_PATTERNS
        });
      });
    });
  }
  // Remove any stale items first, and only create once removal settles so the
  // creates cannot be undone by a late removeAll.
  var removed = null;
  try {
    removed = browser.contextMenus.removeAll ? browser.contextMenus.removeAll() : null;
  } catch (e) {
    removed = null;
  }
  if (removed && typeof removed.then === 'function') {
    removed.then(createItems, createItems);
  } else {
    createItems();
  }
}

if (browser.contextMenus && browser.contextMenus.onClicked &&
    browser.contextMenus.onClicked.addListener) {
  browser.contextMenus.onClicked.addListener(function (info, tab) {
    if (!info) return;
    var tabId = tab && tab.id;
    var videoID = extractVideoID(info.pageUrl);
    if (info.menuItemId === MENU_ADD_WATCH_LATER_ID) {
      openActionForVideo('addToWatchLater', videoID, tabId);
    } else if (info.menuItemId === MENU_ADD_TO_QUEUE_ID) {
      openActionForVideo('addToQueue', videoID, tabId);
    }
  });
}

if (browser.runtime && browser.runtime.onInstalled && browser.runtime.onInstalled.addListener) {
  browser.runtime.onInstalled.addListener(createContextMenus);
} else {
  createContextMenus();
}
