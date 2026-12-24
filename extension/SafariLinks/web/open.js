// Hands a song, album, playlist, artist, episode, show or profile page of Spotify's to the app, by its address alone.
// The scheme is Vitrine's own, because with the App Store Spotify installed too, iOS picks either app for spotify:
// (scripts/pipeline.sh adds it, Shared/Navigation/Links.x reads it).
function vitrineLink(url) {
  const path = url.pathname.split("/").filter(Boolean);
  if (path[0] && path[0].startsWith("intl-")) path.shift();
  if (!/^((track|album|playlist|artist|episode|show|user)\/[^/]+|user\/[^/]+\/playlist\/[^/]+)$/.test(path.join("/"))) return null;
  // An invitation to edit a playlist. Its key would be lost on the way (isTrackingParam in Links.x), so the web page keeps it.
  if (/[?&]pt=/.test(url.search)) return null;
  return "vitrine://open.spotify.com/" + path.join("/") + url.search;
}

// Only a link that was followed. Reload and Back are for someone who wants the web page, and Safari would ask again.
if (typeof document !== "undefined" && performance.getEntriesByType("navigation")[0]?.type === "navigate") {
  const link = vitrineLink(location);
  if (link) location.href = link;
}
