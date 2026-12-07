import assert from "node:assert/strict";
import test from "node:test";

import {
  normalizeLinkedPageCastPayload,
  normalizeLinkedAppendPayload,
  normalizeLinkedJumpPayload,
  pageCastHasSenderOnlyFields,
  normalizeLinkedSupplyPayload,
  normalizePageCastPayload,
  pageCastRequestWithinLimit,
  pageCastRejectionReason,
} from "../src/geckoview/page-cast";

test("rejects sender-only progressWebhook at request and item boundaries", () => {
  const item = { id: "episode", url: "https://media.example/video.mp4" };
  for (const progressWebhook of [null, false, { url: "https://callback.example/progress", bearerToken: "test-only" }]) {
    assert.equal(normalizePageCastPayload({ ...item, progressWebhook }), undefined);
    assert.equal(normalizePageCastPayload([{ ...item, progressWebhook }]), undefined);
    for (const payload of [
      { items: [item], progressWebhook },
      { items: [{ ...item, progressWebhook }] },
    ]) {
      assert.equal(normalizePageCastPayload(payload), undefined);
      assert.equal(normalizeLinkedPageCastPayload(payload), undefined);
      assert.equal(normalizeLinkedAppendPayload(payload), undefined);
      assert.equal(normalizeLinkedSupplyPayload({ ...payload, requestId: "need-1" }), undefined);
    }
    assert.equal(normalizeLinkedSupplyPayload({ items: [], requestId: "need-1", endOfList: true, progressWebhook }), undefined);
    assert.equal(normalizeLinkedJumpPayload({ index: 0, progressWebhook }), undefined);
  }
  const valid = normalizeLinkedPageCastPayload({ items: [item] })!;
  assert.equal(pageCastHasSenderOnlyFields(valid), false);
  assert.equal(Object.hasOwn(valid, "progressWebhook"), false);
  assert.equal(Object.hasOwn(valid.items[0], "progressWebhook"), false);
  assert.ok(normalizePageCastPayload({ ...item, metadata: { progressWebhook: "just metadata" } }));
});

test("normalizes a page bridge single-item request", () => {
  assert.deepEqual(
    normalizePageCastPayload({
      url: "https://media.example/video.mp4",
      title: "Video",
      metadata: { title: "Video", posterUrl: "https://media.example/poster.jpg" },
    }),
    {
      items: [{ url: "https://media.example/video.mp4", title: "Video", metadata: { title: "Video", posterUrl: "https://media.example/poster.jpg" } }],
      startIndex: 0,
      metadata: { title: "Video", posterUrl: "https://media.example/poster.jpg" },
    },
  );
});

test("normalizes a page bridge playlist and clamps its start index", () => {
  const request = normalizePageCastPayload({
    items: [
      { url: "https://media.example/one.mp4" },
      { url: "https://media.example/two.mp4" },
    ],
    startIndex: 9,
  });
  assert.equal(request?.items.length, 2);
  assert.equal(request?.startIndex, 1);
});

test("preserves an explicit pre-play preference", () => {
  assert.equal(normalizePageCastPayload({
    url: "https://media.example/song.mp3",
    skipPreplay: true,
  })?.skipPreplay, true);
  assert.equal(normalizeLinkedPageCastPayload({
    items: [{ id: "song-1", url: "https://media.example/song.mp3" }],
    skipPreplay: false,
  })?.skipPreplay, false);
  assert.equal(normalizePageCastPayload({
    url: "https://media.example/song.mp3",
    skipPreplay: "yes",
  }), undefined);
});

test("preserves and validates the pre-play opt-in", () => {
  const items = [{ id: "song-1", url: "https://media.example/song.mp3" }];
  assert.equal(normalizePageCastPayload({
    url: "https://media.example/song.mp3",
    preplay: true,
  })?.preplay, true);
  assert.equal(normalizeLinkedPageCastPayload({ items, preplay: true })?.preplay, true);
  assert.equal(normalizeLinkedPageCastPayload({ items })?.preplay, undefined);
  assert.equal(normalizePageCastPayload({
    url: "https://media.example/song.mp3",
    preplay: "yes",
  }), undefined);
  assert.equal(normalizeLinkedPageCastPayload({ items, preplay: 1 }), undefined);
});

test("preserves and validates the optional phone opening orientation", () => {
  const items = [{ id: "movie", url: "https://media.example/movie.mp4" }];
  for (const initialOrientation of ["auto", "portrait", "landscape"]) {
    assert.equal(normalizeLinkedPageCastPayload({ items, initialOrientation })?.initialOrientation, initialOrientation);
  }
  for (const initialOrientation of [null, true, 1, "sideways", ["portrait"]]) {
    assert.equal(normalizeLinkedPageCastPayload({ items, initialOrientation }), undefined);
  }
  assert.equal(normalizeLinkedPageCastPayload({ items })?.initialOrientation, undefined);
});

test("preserves bounded resume positions for direct and linked casts", () => {
  const direct = normalizePageCastPayload({ url: "https://media.example/movie.mkv", startPositionMs: 120_000 });
  const linked = normalizeLinkedPageCastPayload({ items: [{ id: "episode-1", url: "https://media.example/episode.mkv", startPositionMs: 240_000 }] });
  assert.equal(direct?.items[0].startPositionMs, 120_000);
  assert.equal(linked?.items[0].startPositionMs, 240_000);
  assert.equal(normalizePageCastPayload({ url: "https://media.example/movie.mkv", startPositionMs: -1 }), undefined);
  assert.equal(normalizeLinkedPageCastPayload({ items: [{ id: "one", url: "https://media.example/one.mkv", startPositionMs: 604_800_001 }] }), undefined);
});

test("normalizes bounded exact private-origin requests", () => {
  const direct = normalizePageCastPayload({
    url: "http://media-box.local/video.mp4",
    privateNetworkOrigins: ["http://media-box.local", "http://192.168.1.10:8080/"],
  });
  assert.deepEqual(direct?.privateNetworkOrigins, [
    "http://media-box.local",
    "http://192.168.1.10:8080",
  ]);
  const linked = normalizeLinkedPageCastPayload({
    items: [{ id: "local-1", url: "http://192.168.1.10/live.m3u8" }],
    privateNetworkOrigins: ["http://192.168.1.10"],
  });
  assert.deepEqual(linked?.privateNetworkOrigins, ["http://192.168.1.10"]);
  assert.equal(normalizePageCastPayload({
    url: "https://media.example/video.mp4",
    privateNetworkOrigins: ["http://*.local"],
  }), undefined);
  assert.equal(normalizePageCastPayload({
    url: "https://media.example/video.mp4",
    privateNetworkOrigins: Array.from({ length: 17 }, (_, index) => `http://192.168.1.${index + 1}`),
  }), undefined);
});

test("rejects unsupported page bridge URLs", () => {
  assert.equal(normalizePageCastPayload({ url: "javascript:alert(1)" }), undefined);
  assert.equal(normalizePageCastPayload([{ url: "blob:abc" }]), undefined);
  assert.equal(normalizePageCastPayload({ url: "https://user:pass@media.example/video.mp4" }), undefined);
});

test("normalizes linked items with safe replay data", () => {
  assert.deepEqual(
    normalizeLinkedPageCastPayload({
      items: [{
        id: "episode-1",
        url: "https://cdn.example/one.m3u8",
        contentType: "application/vnd.apple.mpegurl",
        headers: { Referer: "https://example.com/", Authorization: "Bearer token" },
        subtitles: ["https://cdn.example/one.vtt"],
      }],
      startIndex: 0,
    }),
    {
      items: [{
        id: "episode-1",
        url: "https://cdn.example/one.m3u8",
        contentType: "application/vnd.apple.mpegurl",
        headers: { Referer: "https://example.com/", Authorization: "Bearer token" },
        subtitles: ["https://cdn.example/one.vtt"],
      }],
      startIndex: 0,
    },
  );
});

test("binds provider headers to an explicit cross-origin subtitle resource", () => {
  const request = normalizeLinkedPageCastPayload({
    items: [{
      id: "episode-1",
      url: "https://video.provider.example/one.m3u8",
      headers: { Referer: "https://provider.example/watch" },
      subtitleResources: [{
        url: "https://subtitles.other-provider.example/one.vtt",
        headers: {
          Authorization: "Bearer subtitle-token",
          Referer: "https://other-provider.example/",
        },
        language: "en",
        label: "English",
      }],
    }],
  });
  assert.deepEqual(request?.items[0].subtitleResources, [{
    url: "https://subtitles.other-provider.example/one.vtt",
    headers: {
      Authorization: "Bearer subtitle-token",
      Referer: "https://other-provider.example/",
    },
    language: "en",
    label: "English",
  }]);
});

test("rejects duplicate linked IDs and unsafe headers", () => {
  assert.equal(normalizeLinkedPageCastPayload({
    items: [
      { id: "same", url: "https://cdn.example/one.mp4" },
      { id: "same", url: "https://cdn.example/two.mp4" },
    ],
  }), undefined);
  assert.equal(normalizeLinkedPageCastPayload({
    items: [{ id: "one", url: "https://cdn.example/one.mp4", headers: { Host: "internal" } }],
  }), undefined);
  assert.equal(normalizeLinkedPageCastPayload({
    items: [{ id: "one", url: "https://cdn.example/one.mp4", headers: null }],
  }), undefined);
  assert.equal(normalizeLinkedPageCastPayload({
    items: [{
      id: "one",
      url: "https://cdn.example/one.mp4",
      headers: { Authorization: "ok", authorization: "duplicate" },
    }],
  }), undefined);
  assert.equal(normalizeLinkedPageCastPayload({
    items: [{
      id: "one",
      url: "https://cdn.example/one.mp4",
      headers: { Authorization: "Bearer good\r\nX-Evil: yes" },
    }],
  }), undefined);
});

test("rejects oversized or structurally abusive bridge data", () => {
  assert.equal(normalizePageCastPayload({
    url: "https://media.example/video.mp4",
    metadata: { overview: "x".repeat(17 * 1024) },
  }), undefined);
  assert.equal(pageCastRequestWithinLimit({ value: "x".repeat(65 * 1024) }), false);
  assert.equal(normalizePageCastPayload({
    items: Array.from({ length: 51 }, (_, index) => ({
      url: `https://media.example/${index}.mp4`,
    })),
  }), undefined);
});

test("origin and referer headers may identify a cross-origin provider", () => {
  assert.notEqual(normalizePageCastPayload({
    url: "https://cdn.example/video.mp4",
    headers: { Referer: "https://provider.example/watch" },
  }), undefined);
  assert.equal(normalizePageCastPayload({
    url: "https://cdn.example/video.mp4",
    headers: { Referer: "not a URL" },
  }), undefined);
});

test("requires explicit end-of-list for an empty lazy response", () => {
  assert.equal(normalizeLinkedSupplyPayload({ requestId: "need-1", items: [] }), undefined);
  assert.deepEqual(
    normalizeLinkedSupplyPayload({ requestId: "need-1", items: [], endOfList: true }),
    { requestId: "need-1", items: [], endOfList: true },
  );
});

test("names the rule a rejected request broke", () => {
  const media = "https://media.example/a.mp4";
  const why = (item: Record<string, unknown>) => pageCastRejectionReason(
    normalizeLinkedPageCastPayload, { items: [{ id: "a", url: media, ...item }] });
  assert.equal(why({ id: "x".repeat(129) }), "item id exceeds 128 characters");
  assert.equal(why({ id: "" }), "item id is required");
  assert.equal(why({ url: "file:///a" }), "item url must be an http or https URL");
  assert.equal(why({ headers: { "X-Foo": "secret" } }), "header name not allowed: x-foo");
  assert.equal(why({ headers: { Cookie: "a\nb" } }), "header cookie contains control characters");
  assert.equal(why({ startPositionMs: -1 }), "startPositionMs must be a whole number from 0 to 604800000");
  assert.equal(why({}), undefined);
});
