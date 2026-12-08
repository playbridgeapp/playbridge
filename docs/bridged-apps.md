# Bridged Apps (Android and iOS v1)

The [`bridged-app-development` skill](../.agents/skills/bridged-app-development/SKILL.md) is the workflow guide for building one. Update it when this page changes how sites declare, play or test.

A Bridged App is a website opened inside PlayBridge's existing browser (GeckoView on Android, WKWebView on iOS) with its toolbar hidden. It uses the same `window.playbridge` API as a normal browser tab. New code should use `play()`; `linkCast()` and `cast()` are deprecated (see [Legacy calls](#legacy-calls)). Installation adds a tile to the PlayBridge dashboard; it does not create a system home-screen shortcut or grant casting permission. Public sites require HTTPS. Local development servers on literal private IPv4 or loopback addresses, or `localhost`, may use HTTP.

To opt in, serve `/.well-known/playbridge-app.json` from the same origin as the site:

```json
{
  "protocol": "playbridge-app-v1",
  "name": "Example",
  "start_url": "/",
  "icon_url": "/icon.png",
  "theme_color": "#16433F"
}
```

`start_url` and `icon_url` must resolve to the manifest's origin. The name is limited to 60 characters. The document must return HTTP 200 without redirect and be at most 16 KiB. The browser checks the origin when a page loads and offers **Add Bridged App** in its menu. The icon is optional. `theme_color` is optional too: only `#RGB` or `#RRGGBB` hex (case-insensitive) is accepted; named colors, `rgb()`, alpha and other formats are ignored.

Dashboard tiles use the user's saved **Tile color** choice first. **Automatic** uses the site's `theme_color` when valid, otherwise a palette color assigned once at install. The assignment picks the least-used color among the other installed apps (their saved choice, or their own automatic color when they don't show a site color), starting from FNV-1a over the UTF-8 origin (without a trailing slash) so it is deterministic. Installed apps therefore get distinct colors until all ten are in use, and the saved color never changes when apps are reordered, added or removed. Apps installed before this existed are assigned once, in install order, on the first launch after updating. Each phone assigns from its own installed apps, so the same site can differ between devices. Android and iOS use the same palette, order and assignment rule. Site colors become a darker top-left and slightly lighter bottom-right gradient; bright colors are darkened until white title/icon text has WCAG contrast of at least 4.5:1 against both stops. **Tile color** in Web app details offers Automatic and named palette swatches. Save applies the draft; Cancel discards it. Name and Home page edits preserve the color. New declarations update the saved site color through existing declaration checks, without a separate color request, and never override a user palette choice.

Artwork uses the declared same-origin `icon_url` first. If it is absent or cannot load, both current browser hosts use one bounded request for the origin's `/favicon.ico`: their ordinary browser favicon cache uses a third-party service and cannot supply same-origin artwork. No page or manifest crawling is performed. Only HTTPS (or the local HTTP policy above), same-origin icons are accepted, and redirects are rejected. Downloads have a 256 KiB limit, a 2048 × 2048 input limit and the declaration fetch's timeout policy; accepted images are saved locally as PNGs of at most 128 × 128 pixels. A failed lookup is remembered as well. If neither icon is usable, a white uppercase first-letter monogram is shown. Dashboard tiles, Customize home and the Info header share this behavior. The cache survives launches, refreshes when the declared icon URL changes, and is deleted on removal; existing installations fill it on first display.

Installed apps appear as tiles beside **Cast History** on the second tile page. Swipe left across the dashboard tiles or tap the second dot below them to reach it. The dashboard header and connection status stay in place. Tap an app to reopen its live app session, or its saved **Home URL** (initially the manifest’s `start_url`) when starting a new session. After closing and reopening PlayBridge or a fresh process launch, installed apps start from that home URL, not their last deep link; cookies/logins remain unchanged. Switching through Dashboard or Remote during the same session keeps the app’s current page. App sessions stay out of the normal tab switcher and its count, search, and close actions. Long press an app tile to open **Bridged App Info**, showing its editable name and Home URL plus its website origin. Save persists edits without interrupting a loaded app; Cancel discards the draft. Names must contain 1–60 characters, and home URLs must remain on the installed origin with the existing HTTPS/local-HTTP policy and no URL credentials. Changing website origins requires removing and reinstalling that site, not moving its permissions. **Remove Bridged App** asks for confirmation, removes the tile and closes its session without deleting website data or casting grants. Dashboard tile order remains unchanged by edits. In app mode, Android Back navigates within the site; at the first page, it returns to the dashboard. On iOS, use **Back** in the edge menu (or swipe through existing page history). An external web link opens in a normal browser tab while the app keeps its place. Existing website casting and private-network permissions still apply. Casts started from a bridged app are left out of cast history by default (a setting under Settings › Cast history on both phones). The **Browser** tile restores an ordinary browser tab. Both platforms persist installations and edited home URLs. App tabs restore at their home URLs after a cold launch; both platforms keep pages lazy until Browser or an app is opened. Ordinary browser tabs retain saved history. Android also leaves a replacement tab unloaded when closing tabs in the tab switcher; see [Android browser lifecycle](android-browser-lifecycle.md).

On Android and iOS, a valid same-origin `/.well-known/playbridge-app.json` declaration disables automatic media detection for the entire origin, including ordinary browser tabs and embedded frames. Both platforms also disable it immediately for installed bridged-app sessions. Android's **Media detect → Advanced → Detect on bridged sites** override can enable selected detector features there; it is off by default. App pages with detection disabled do not start the detector’s DOM observers, player probes, visibility overrides, header capture, or response-body scanning. The lightweight `window.playbridge` casting API and its navigation/session checks stay available. Undeclared websites retain their existing detection behavior. Declaration results are cached for five minutes, and unavailable or invalid manifests do not opt an ordinary website out. Android stops detection once a new origin is recognized; iOS checks before allowing the document to load. Turning detection off also stops observers and pending probes in already-open browser pages and detaches active response scanners.

The frosted edge menu appears only in bridged apps, never in ordinary browser tabs. On Android, drag its handle to move it; it snaps to the nearer side and remembers its position. The menu includes **Remote**. Opening it from a bridged app keeps that app's session and position; the Remote return arrow (and Android Back) reopens the same app. If the app was removed, its tab was closed, or the tab left its app origin, return goes to the dashboard instead. On iOS the edge menu also offers **Back**, **Dashboard**, **Connect TV**, and **Reload**. In iPhone landscape mode the handle stays on the side opposite the front camera, with its chevron pointing inward; portrait keeps it on the right. Closing Dashboard returns to the app which opened it. On iOS the handle hides while a main-page Movi player is fullscreen, including its canvas-based CSS fallback. Inline playback keeps it visible; pausing or buffering in fullscreen keeps it hidden. Exiting fullscreen, removing the player, or leaving the document restores it. This uses a separate lightweight fullscreen observer and does not enable media or image detection.

Linked website casts do not display a mini playback bar over browser or bridged-app pages. Remote shows **Controlled by [website]** with an **Unlink** action while a website controls the session. Unlink releases website control while the current TV playback continues; Remote's playback and queue controls remain available.

## Unified playback destinations

Android and iOS advertise `playbridge.capabilities.playback === 1`. The selected native destination is authoritative, including an explicit **This device** selection. Websites can display and change it without starting media, but the destination identity is consent-gated:

```ts
// Both calls resolve to { ok: true, destination }, never the destination itself.
let { destination } = await playbridge.getPlaybackDestination()
// Before website-casting consent: { id: null, name: null, kind, connected }
// After consent: { id, name, kind: 'local' | 'native' | 'external', connected }
if (!destination.id) ({ destination } = await playbridge.choosePlaybackDestination()) // obtains consent if needed, then opens the native picker
// Or choosePlaybackDestination({ destinationId: 'this-device' }) for explicit local recovery
const session = await playbridge.play({
  destinationId: destination.id,
  // Only for This device, when capabilities.localPlaybackOrientation === 1:
  initialOrientation: 'landscape', // 'auto' | 'portrait' | 'landscape'
  items: [{ id: 'episode-1', url: 'https://media.example/one.mp4', startPositionMs: 120000 }],
  startIndex: 0
})
```

Before the origin has website-casting consent, `getPlaybackDestination()` returns only `{ id: null, name: null, kind, connected }`. `kind` and `connected` are not identifying. After consent, `name` is the device name and `id` is `this-device` for phone playback, or HMAC-SHA256 of an install secret (generated once and stored only on the device) over `origin`, a NUL byte, and the receiver endpoint key. The raw `protocol:stableId` endpoint key is not sent to websites, and two origins do not receive the same id for one receiver. `play()` may pass a consented id from `getPlaybackDestination()` or `choosePlaybackDestination()`; `this-device` remains the literal id for explicit local playback. A previously learned raw endpoint key does not match. A `play()` that omits `destinationId` (or passes `null`) plays to the destination selected now, with the same consent, gesture and private-network checks: it fails with `receiver_changed` when nothing is selected and `connect_failed` when the selected receiver is not connected. A malformed id is `invalid_request`, never "omitted". Pass the id when the page must not play anywhere else if the user changes device in between; omit it when the user's current choice is what the page wants. Hosts older than this change reject a `play()` without an id with `invalid_request`.

Call `choosePlaybackDestination()` from a user interaction to obtain a usable destination id. For an unapproved origin, the host shows the existing website-casting consent prompt before opening the picker or selecting **This device**. Approval is remembered and the response includes the consented destination id; denial or dismissal rejects with `not_allowed` without opening the picker. A cancelled request or a page that navigates away cannot grant consent or change the destination (`session_ended`). Choosing a destination does not grant private-network media permission; play/cast requests still obtain their own required private-server grants.

`choosePlaybackDestination()` and `{ destinationId: 'this-device' }` require a user gesture. The isolated content script reads `navigator.userActivation.isActive` and native code checks that attestation; a page script cannot supply it. Without an attested gesture, native rejects with `user_gesture_required`. While a receiver is connected, `this-device` opens the native picker instead of disconnecting it. A website never disconnects a live receiver by itself.

`play()` uses the linked-session event and `provideItems()` contract. Phone playback opens the existing native fullscreen player; a selected receiver uses its normal native transport. Resume positions, explicit media headers, metadata and supported subtitles travel with the items. Website and private-server permissions apply to playback just as they do to casting, and linked-session operations re-check that consent. The requested destination is checked again after asynchronous preparation; a changed or disconnected target rejects the request, allowing the website to offer reconnect or explicit local playback.

Phone hosts advertise `capabilities.localPlaybackOrientation === 1`. The optional top-level `play()` field `initialOrientation` accepts only `auto`, `portrait`, or `landscape` and is honored only for **This device**. Omission/`auto` preserves the host’s existing orientation policy; explicit choices set the opening orientation without removing native rotation controls. iOS requests scene geometry once and restores the preceding page on dismissal; if the OS refuses the request, playback continues with a visible explanation. Orientation is session presentation state, not receiver playlist metadata, and episode changes do not reopen or rotate the player. Websites must feature-detect this capability rather than assume older hosts support it.

Local playback and native PlayBridge receivers support the website's lazy episode queue. The Android and iOS phone players expose a live **Queue** with next/previous controls; it updates when the website supplies items. Queued episodes advance automatically, and a late supply can continue after the current episode ends. Only resolved items appear in the queue, so Next stays disabled until another item is supplied. The owning page must remain loaded to resolve further episodes; already-delivered items remain playable after Unlink. External receivers retain their existing single-item capabilities; they do not request next episodes. Unsupported external queues fail explicitly. Website subtitles reach external devices only where PlayBridge can show them (AirPlay on iOS, the TV browser on Android); elsewhere the video plays without them. Unlinking releases website control and progress reporting while playback continues. `cast()` and `linkCast()` remain available but are deprecated. A website without the bridge uses its own web player.

### Choosing a destination

`choosePlaybackDestination()` without `destinationId` always opens the native picker. With `{ destinationId: 'this-device' }` it selects the phone directly, unless a receiver is connected, in which case it opens the picker. Any other `destinationId` is rejected with `invalid_request`. To show the picker once and then play straight to the same device, call `getPlaybackDestination()` first and use its `destination.id` when it is set; call `choosePlaybackDestination()` only when it is `null` or the user asks to change device.

### Receiver types

`destination.kind` tells the website what the selected device supports. `local` (this phone) and `native` (a PlayBridge TV) accept a lazy queue. `external` (Google Cast, DLNA, AirPlay and similar) accepts exactly one item: a `play()` with more than one item is rejected with `unsupported_queue` on Android and `unsupported_target` on iOS, and the session ends. Check `kind` before building a queue and send a single item to `external` destinations.

A session started on `local` or `native` supports the whole session contract. Per destination:

| Destination | `replace()` | `append()` | `jump()` | `provideItems()` |
|---|---|---|---|---|
| PlayBridge TV, watch party | yes | yes | yes | yes |
| This device (Android and iPhone) | yes | yes | yes | yes |
| Google Cast, DLNA, AirPlay | no | no | no | no (single item) |

On This device, `replace()` swaps the whole queue in the player that is already open and starts at `startIndex`; the first item of the new queue plays at once. A call an external receiver cannot do is rejected with `unsupported_operation` (Android) or `unsupported_target` (iOS) and the running playback is not changed.

A watch party picked as the target reports `kind: "external"` with the name "Watch party", but on both phones it runs a full linked session: the first item plays in the party, the rest go to its Up next, and the host asks for more with `needitems`. A guest in an "Ask me" party can only ask the host for one video: queue requests fail with `unsupported_queue` and no `needitems` follow. A locked party, or a guest in a party only the host controls, gets `not_allowed`. Links other party members can't open (this phone's own address, loopback) are left out.

### Photos

An item is treated as a photo when its `contentType` starts with `image/`, or, without a content type, when its URL path ends in a common image extension (`jpg`, `jpeg`, `png`, `webp`, `avif`, `gif`, `bmp`, `heic`, `heif`). Anything else plays as video. A photo has no display time: it stays on screen until the user moves to the next item. The iOS host also accepts the item fields `mediaKind` (`video`, `audio` or `image`) and `displayDurationMs`; the Android host ignores them, so websites cannot rely on either yet.

### Supplying queue items

The host asks for more items with a `needitems` event whose `detail` is `{ requestId, count, afterIndex, afterItemId }`. `count` is the user's prefetch window (1–10) minus the items already queued after the current one, so a website never needs to hold more than ten items ahead. Only one request is open at a time. The host repeats it every 5 seconds until the website answers with `provideItems(requestId, { items, endOfList })`, and sends none while it waits for the receiver to confirm the queue or after `endOfList`. Supplying more than `count` items, or an id already used in the session, is rejected with `invalid_request`.

### Media on a private network

A website cast is played through the receiver's network policy, which refuses media on a private address (RFC 1918, CGNAT, ULA, `.local` names) unless the user approved that origin for the site. The page declares the origins it needs with `privateNetworkOrigins` on `play()` and `linkCast()` (and on `append()` and `provideItems()`; the legacy `cast()` takes it on phones but ignores it in a desktop browser): bare `http` or `https` origins, at most 16, no path, query, credentials or wildcards, and not `localhost`. The page's own origin is not allowed implicitly, so a site served from the LAN lists itself.

A request whose item or subtitle URL is on a private address the page did not declare (and the user has not already approved) fails up front instead of failing later on the receiver:

- **Desktop browser extension:** rejected with `invalid_request` and the message `item url is on a private address; declare its origin in privateNetworkOrigins`. The message never includes the URL or host. Note that the port is part of the origin: a site on `http://10.8.0.7:8085` whose media is on `http://10.8.0.7:8889` must declare `http://10.8.0.7:8889`.
- **Android and iPhone:** `play()`, `linkCast()` and the like add the private origins of the item URLs themselves and ask the user, so an undeclared origin shows the same prompt. `append()`, `replace()` and `provideItems()` on an open session cannot ask: on Android an origin the page did not declare gets `invalid_request` with the message above, and a declared one the user has not approved gets `not_allowed`.

The check reads the host as written (IPv4 and IPv6 literals, `.local` names); a public name that resolves to a private address is still refused by the receiver's own policy.

Declaring an origin asks for permission; it does not grant it. The host prompts once per site (a phone prompt, or a window from the desktop browser extension), remembers the answer and re-checks it on every later request. The prompt needs a user gesture, and a site the user has not allowed at all is never asked. Without a gesture, or if the user declines, the request fails with `not_allowed`. `provideItems()` has no gesture, so a page declares every origin it will need on the call that starts the session. A refused cast looks like a failed start on the receiver, whose log shows `local-network media permission is required`.

### Desktop browsers

A desktop browser with the PlayBridge extension and the desktop app running gets `window.playbridge`. Its `capabilities.playback` is `0` until the extension has connected to the desktop app, then `1`, and a page should read it when it needs it rather than once at load. With `playback: 1`, `getPlaybackDestination()`, `choosePlaybackDestination()` and `play()` work as on a phone: the destination is the one chosen in the extension or the desktop app (`this-device` is the desktop app itself), and `play()` without `destinationId` plays there. Site consent and private-network approval are asked in extension windows. The returned session has the usual events (`needitems`, `statechange`, `ended`) and methods (`provideItems()`, `replace()`, `append()`, `jump()`, `unlink()`); `replace()` also takes `{ privateNetworkOrigins }` as a fourth argument, as `append()` does as its second.

<a id="legacy-calls"></a>
### Legacy calls

`linkCast(payload)` returns the same session as `play()` and is deprecated: it has no destination calls, so a page cannot read or change where it plays. `cast(payload)` is older still, returns nothing, and on a desktop browser forwards only the first item's `url`, `headers`, `title` and `contentType`; it drops `startPositionMs`, `metadata`, `preplay` and `privateNetworkOrigins`. Both keep working; no new feature will be added to them. Use them only when `capabilities.playback` is not `1` (an older host, or a desktop browser not yet connected to the desktop app); there `linkCast()` is the only way to get a session.

### Pre-play screen

Receivers can show a title-only pre-play screen while a video connects: the title (a logo or text) over the artwork, a fill that completes in a few seconds, Select to start at once, and Down to start over when a saved place exists. It is **off by default**. A request opts in with `preplay: true` and must carry `metadata.backdropUrl` or `metadata.posterUrl`; artwork alone never shows it. `skipPreplay: true` always wins when both are set. It applies to video only, to the whole request, and never to the legacy `cast()`. Receivers older than 0.17.0 ignore `preplay` and show the screen whenever artwork is present, so send `skipPreplay: true` if a page needs it hidden everywhere.

### Request limits

Hosts validate every website request and reject it as a whole when any limit is exceeded. Item rejections use `invalid_request`; the session limit uses `resource_limit`. The error's `message` names the broken rule on Android, iOS and the desktop extension (for example `item id exceeds 128 characters`). It is meant for developers: branch on `code`, not on the text, which may change and differs slightly between hosts. Older hosts send a generic message. The source of truth is `parseItems` and its constants in `mobile/android/.../browser/LinkedPageCastCoordinator.kt` and `PageCastRequest.swift` on iOS.

| Rule | Limit |
|---|---|
| Items per `play()` or `provideItems()` call | 1–50 (`provideItems()` may send 0 with `endOfList`) |
| Items per linked session | 200 |
| Item `id` | Required, 1–128 characters, unique within the session |
| Item `url` | `http` or `https` |
| `title` | 4096 characters (iOS drops a longer title instead of rejecting) |
| `contentType` | 256 characters |
| `headers` | 16 entries, 16 KiB in total; names only from `authorization`, `cookie`, `referer`, `origin`, `user-agent`, `accept`, `accept-language`; no control characters; `origin` and `referer` must be URLs |
| Subtitles (`subtitles` plus `subtitleResources`) | 16 per item; resource `label` 256 and `language` 64 characters |
| `metadata` | 16 KiB |
| Whole request | 64 KiB |
| `progressWebhook` | Not allowed anywhere (see below) |

Page URLs are a poor choice of item `id`: they often exceed 128 characters. Use a short stable key, such as a hash or the catalog id.

## Website progress callbacks

Website requests must not contain `progressWebhook` at the envelope, payload,
or item level, even with a null or false value. Linked requests fail with
`invalid_request`; legacy fire-and-forget casts are discarded. Use linked
session events for page progress. See the [page-API policy](../protocol/page-api/README.md);
this restriction does not remove trusted-sender WSS webhook support.

## Playback authority

Installed bridged apps use the same page casting API and permission model as other websites.
A website supplies its own playable media URLs and may maintain a linked playlist through the existing queue API.
