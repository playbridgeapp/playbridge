---
name: bridged-app-development
description: Build or change a PlayBridge Bridged App, a website that PlayBridge installs as a dashboard tile and opens in its own browser. Use when adding the playbridge-app.json declaration, playing or casting through window.playbridge (destinations, play(), linked queues), testing a site inside PlayBridge, or reviewing a site's bridge integration. The host-side API spec is docs/bridged-apps.md.
---

# Bridged App development

A Bridged App is an ordinary website. PlayBridge opens it in its own browser
(GeckoView on Android, WKWebView on iOS) with the toolbar hidden, and the page
plays media through `window.playbridge`. There is no SDK or package to install.

The specification is [`docs/bridged-apps.md`](../../../docs/bridged-apps.md).
This skill is the workflow; check exact limits and behavior there instead of
repeating them in code comments. Published at
`https://playbridge.app/skills/bridged-apps`.

## 1. Declare the site

Serve `/.well-known/playbridge-app.json` from the site's origin:

```json
{
  "protocol": "playbridge-app-v1",
  "name": "Example",
  "start_url": "/",
  "icon_url": "/icon.png",
  "theme_color": "#16433F"
}
```

- Return it with HTTP 200 and no redirect. Keep `start_url` and `icon_url` on
  the same origin. Public sites need HTTPS; `localhost`, loopback and private
  IPv4 addresses may use HTTP for development.
- `theme_color` takes `#RGB` or `#RRGGBB` only. The icon is optional and is
  shown at up to 128 × 128, so a square PNG is best.
- Static hosts serve `.well-known/` from the build's public folder (for Vite,
  `public/.well-known/playbridge-app.json`). Check the deployed URL directly:
  some hosts hide dot-folders.
- Declaring opts the **whole origin** out of PlayBridge's automatic media
  detection, in ordinary browser tabs too. The site must hand over its media
  through the API; PlayBridge no longer finds `<video>` elements for it.

## 2. Design for the host

- **Cold launches start at the home URL**, not the last deep link. Every route
  must load from a fresh visit; hash routes suit static hosting. Never put
  credentials or signed stream URLs in a route.
- Users manage the app (name, home URL, tile color, removal) in PlayBridge.
  There is no API for it, so don't build one into the site.
- Android Back walks the site's history, then leaves the app. Keep history
  meaningful: push entries for screens, replace them for filters.
- External links open in a normal browser tab while the app keeps its place.
- Without a bridge (a browser with no PlayBridge extension, or an older host),
  keep a working web player or a clear message. Don't make the site depend on
  PlayBridge. A desktop browser with the extension and the desktop app does have
  a bridge, with fewer calls than a phone: see *Desktop browsers* below.

## 3. Use the bridge

Read the bridge when you need it; don't cache it at startup, because the host
may inject it after the first script runs. Feature-detect each capability:

```ts
const api = window.playbridge;
const modern = !!(api?.capabilities?.playback && api.play
  && api.getPlaybackDestination && api.choosePlaybackDestination);
```

Rules that hosts enforce:

- **Never assign, wrap or replace `window.playbridge`.** Tests inject a mock
  through their own hook instead (see section 4).
- **Consent first.** Until the origin has casting consent,
  `getPlaybackDestination()` returns `{ id: null, name: null, kind, connected }`.
  Call `choosePlaybackDestination()` from a click or tap: it asks for consent,
  then opens the native picker. It rejects with `not_allowed` if the user says
  no, and `user_gesture_required` without a real user gesture.
- **Both calls resolve to `{ ok: true, destination }`**, not the destination
  itself. Read `destination.id`; reading `.id` on the reply is always
  `undefined`.
- **Pick once, then reuse.** Call `getPlaybackDestination()` first and use its
  `destination.id` when set. Call `choosePlaybackDestination()` (which always
  opens the picker) only when the id is `null` or the user asks to switch.
- **Play to the chosen destination.** Pass that id to
  `play({ destinationId, items, startIndex })`. Ids are per origin, so never
  store or share them across sites. `this-device` is the literal id for the
  phone itself and also needs a user gesture.
- **Check `destination.kind` before queueing.** `external` (Google Cast, DLNA,
  AirPlay) takes exactly one item; a longer `play()` fails with
  `unsupported_queue` (Android) or `unsupported_target` (iOS).
- **Re-check after async work.** If the destination changes while you resolve a
  stream, `play()` rejects. Offer reconnecting or This device; never fall back
  to another device silently.
- **Items** carry `id` and `url`, and optionally `title`, `contentType`,
  `startPositionMs`, `headers`, `subtitleResources` and `metadata`. Send only
  media URLs the user is allowed to play.
- **Metadata keys are exact.** `title`, `year`, `overview`, `genres`,
  `posterUrl`, `backdropUrl`, `logoUrl`, `season`, `episode` and
  `episodeTitle`. Anything else (a bare `poster`, `image`, `thumbnail`) is
  ignored. The receivers show the pre-play screen only when `metadata` has a
  `backdropUrl` or `posterUrl`, and it draws the backdrop, with the title as
  `logoUrl` (or as plain text without one). Send `backdropUrl` when you can.
  Set `skipPreplay: true` on the request to go straight to playback.
- **Stay inside the request limits** in the spec's *Request limits* table:
  ids of at most 128 characters (so not page URLs), 50 items per call, 200
  per session, and only allowlisted header names. A breach rejects the whole
  request with a bare `invalid_request`.
- **Photos** are items with an `image/*` `contentType` or an image file
  extension. Websites can't set a display time, so each photo stays up until
  the user presses Next.
- Never send `progressWebhook`, at any level. Requests containing it fail.
- `capabilities.localPlaybackOrientation === 1` allows
  `initialOrientation: 'auto' | 'portrait' | 'landscape'`, for This device only.

### Media on a private network

Playback of a website cast is checked by the receiver's network policy. A media
URL on a private address (`192.168.x.x`, `10.x.x.x`, `172.16-31.x.x`, a `.local`
name) is refused unless the user approved that origin for the site. The refusal
is silent in the page: the receiver reports a failed cast ("couldn't play",
"TV didn't start playback"), and its log shows `local-network media permission
is required`. Public HTTPS media is never affected.

- **Declare the origins.** Add them to the request that starts the session:
  `play({ destinationId, items, privateNetworkOrigins: ['http://192.168.1.33:8000'] })`
  on a phone, or `linkCast({ items, privateNetworkOrigins: [...] })` on a phone
  or in a desktop browser. Entries are bare origins (scheme, host, port; no
  path, query, credentials or wildcards), at most 16, and `localhost` is
  rejected. `append()` and `provideItems()` take the same field. The legacy
  `cast()` takes it on phones but ignores it in a desktop browser. Include the
  origin your own media API is served from, even when it is also the page's
  origin: the page's own origin is not allowed by default.
- **The user approves once per site.** The host asks (a phone prompt, or a
  window from the desktop browser extension), remembers the answer per site and
  re-checks it on later requests. Declaring an origin does not approve it. Ask
  from a user gesture: without one, or if the user says no, the request fails
  with `not_allowed` (as a whole, on a phone). `provideItems()` has no gesture,
  so declare every origin on the call that starts the session.
- **Test it** with the real LAN address of the media server: `localhost` is
  rejected in `privateNetworkOrigins`, so it can't stand in for it.

### Linked sessions and queues

`play()` (and the older `linkCast()`) resolves to a session:

```ts
session.addEventListener('statechange', (e) => { /* e.detail: state, positionMs, durationMs, currentIndex */ });
session.addEventListener('needitems', (e) => {
  const { requestId, count, afterIndex, afterItemId } = e.detail;
  // Resolve up to `count` (at most 10) items after afterItemId, then:
  void session.provideItems(requestId, { items, endOfList });
});
session.addEventListener('ended', (e) => { /* release listeners, save final progress */ });
// Also: session.jump(index), session.unlink()
```

- Resolve only the first item before calling `play()`; supply the rest on
  `needitems`. The page must stay loaded to supply more.
- One request is open at a time, and the host repeats it every 5 seconds
  until answered. More than `count` items, or a repeated id, is rejected.
- A failed or empty lookup is **not** the end of the list. Keep the request
  retryable and only set `endOfList` when nothing is left.
- Fence late results with a generation counter: a lookup that finishes after
  the user started something else must not reach the old session.
- `unlink()` hands control back to PlayBridge; playback may continue on the TV.
- External receivers take single items and fewer subtitle formats; they never
  send `needitems`.

### Desktop browsers (extension)

A desktop browser with the PlayBridge extension gets `window.playbridge` once
the desktop app is running. The page's code is the
same, but the host reports fewer capabilities:
`{ linkedCast: 1, explicitHeaders: 1, privateNetworkOriginPermission: 1, playback: 0 }`.

- **Use `linkCast(payload)`.** It opens a linked session with the same
  `needitems`, `provideItems()`, `replace()`, `append()`, `jump()` and
  `unlink()` as on a phone. `play()`, `getPlaybackDestination()` and
  `choosePlaybackDestination()` exist on the object but are not usable while
  `capabilities.playback` is `0`. Feature-detect `playback` first, as above,
  and fall back to `linkCast`. The destination is the one picked in the
  extension or the desktop app, not chosen by the page.
- **Don't use `cast(payload)` for anything that needs more than a URL.** On the
  extension it sends only the first item's `url`, `headers`, `title` and
  `contentType`: no `startPositionMs`, no `metadata` (so no pre-play) and no
  `privateNetworkOrigins`. It also returns nothing.
- **Consent works as on a phone,** in extension windows: the site is allowed
  once from a user gesture, and the call fails with `not_allowed` otherwise.
- **Check it with the extension build you changed.** An unpacked extension
  keeps running the folder it was loaded from, so reload it from the newest
  build, and reload the page: `window.playbridge` is missing otherwise.

### Older hosts

Hosts without `capabilities.playback` may still offer `cast(payload)` (one-off,
no progress) and `linkCast(payload)` (a linked session with
`capabilities.linkedCast`). Keep these as separate fallbacks; don't mix them
into the destination flow.

## 4. Test

- **Mock bridge.** Have the site read the bridge through one function that
  prefers a test hook, such as
  `window.__bridgedTest?.playbridge ?? window.playbridge`, and inject a fake
  API there from Playwright `addInitScript`. Cover: no bridge, consent denied,
  a missing user gesture, destination changed during preparation, `needitems`
  with a failed lookup, and `ended`.
- **On an Android phone.** Run the dev server, forward it with
  `adb reverse tcp:<port> tcp:<port>`, then open `http://localhost:<port>/` in
  PlayBridge (for example `adb shell am start -a android.intent.action.VIEW
  -d http://localhost:<port>/ -p com.playbridge.sender`). Choose **Add Bridged
  App** from the browser menu to test as an installed app.
- **On an iPhone.** Serve on the computer's private LAN address over HTTP and
  open that address in PlayBridge.
- A local address is a different origin from production: storage, logins and
  casting consent start empty.

## Checklist

- [ ] `/.well-known/playbridge-app.json` returns 200 on the deployed origin,
      with no redirect, and **Add Bridged App** appears.
- [ ] Every route loads on a cold visit; no secrets in URLs.
- [ ] The site works without `window.playbridge`.
- [ ] Destination choice and This device run from user gestures; denial and
      stale destinations show a clear message.
- [ ] Queues supply on `needitems`, retry failures and end only when empty.
- [ ] Item ids are short and unique; requests fit the spec's limits table.
- [ ] `external` destinations get one item, not a queue.
- [ ] No `progressWebhook`; `window.playbridge` is never assigned.
- [ ] Tested on a real phone, both as a browser tab and as an installed app.

## Source of truth

When the spec and behavior disagree, the host code wins; fix the spec too.

- Page API and reply shapes: `extension/src/core/page-bridge.ts` (Android) and
  `PageCastScript.swift` (iOS)
- Android validation, limits and `needitems`:
  `mobile/android/app/src/main/java/com/playbridge/sender/browser/LinkedPageCastCoordinator.kt`
- Android destinations and single-item external playback:
  `PagePlaybackCoordinator.kt` and `PageDestinationPrivacy.kt` (same folder)
- iOS validation and queue: `mobile/apple/PlayBridge Phone/PlayBridge Phone/Browser/PageCastRequest.swift`
  and `PageCastCoordinator.swift`
- Photo detection: `shared/src/commonMain/kotlin/com/playbridge/shared/protocol/MediaKind.kt`

For PlayBridge's own apps (Streams, Jellyfin), also follow the
[`bridged-apps` repo guide](https://github.com/playbridgeapp/bridged-apps/blob/main/AGENTS.md)
and its app skills. Change host behavior in this repository, with
`docs/bridged-apps.md` and the Android, Apple and extension skills.
