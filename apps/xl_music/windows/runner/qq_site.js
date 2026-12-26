// Compiled into RCDATA. The two function bodies come from the macOS
// host, so both enforce the same owner and media rules. Only a response to
// an in-flight native operation can cross the boundary. No command listener.
(async function xlQqPage(ticket, expected, section, offset, limit, itemID, ownerKey) {
  const post = window.chrome.webview.postMessage.bind(window.chrome.webview);
  const answer = (status, key = "", body = "") =>
    post(ticket + "|" + status + "|" + key + "|" + body);
  function visible(site, expected, personalQQ, selectedPlaylist) {
    /*XL_VISIBLE_READER*/
  }
  async function request(expected, defaultFavorites, section, offset, limit,
                         itemID, ownerKey, ownerAvatar, timeoutMilliseconds) {
    /*XL_QQ_REQUEST*/
  }
  try {
    const current = () => location.origin === "https://y.qq.com" &&
      location.href === expected;
    if (!current()) return answer("web_changed");
    const verify = section === "verify";
    const raw = verify ? visible("qq", expected, true, "") : null;
    if (verify && (!raw?.library || raw.loading || raw.signedOut)) {
      return answer("loading");
    }
    if (!verify && !ownerKey) return answer("web_changed");
    const result = await request(expected, "", section, offset, limit, itemID,
      ownerKey, raw?.qqAvatar || "", verify ? 3200 : 18000);
    if (!current()) return answer("web_changed");
    if (result?.status !== "ok") return answer(result?.status || "unavailable");
    if (verify) {
      const key = result.qqAccountKey;
      if (!/^[ue]:[0-9a-f]{64}$/.test(key) || (ownerKey && ownerKey !== key)) {
        return answer("web_changed");
      }
      const latest = visible("qq", expected, true, "");
      if (latest?.signedOut || !latest?.library ||
          (raw.qqAvatar && raw.qqAvatar !== latest.qqAvatar)) {
        return answer("web_changed");
      }
      // Do not include raw profile data, URLs from the sign-in page,
      // cookies, or the account's numeric ID in the snapshot.
      return answer("ok", key, JSON.stringify({
        signedIn: true, library: true, name: latest.name || "",
        showsFavorites: !!latest.showsFavorites,
        playlists: latest.playlists || [], libraryTracks: latest.libraryTracks || [],
      }));
    }
    if (section === "stream") return answer("ok", ownerKey, result.url || "");
    if (section === "favoriteAdd" || section === "favoriteRemove") {
      return answer("ok", ownerKey);
    }
    return answer("ok", ownerKey,
      JSON.stringify({items: result.items, nextOffset: result.nextOffset}));
  } catch (_) {
    answer("unavailable");
  }
})
