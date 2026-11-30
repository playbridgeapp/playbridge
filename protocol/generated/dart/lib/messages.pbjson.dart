// This is a generated file - do not edit.
//
// Generated from messages.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, unused_import

import 'dart:convert' as $convert;
import 'dart:core' as $core;
import 'dart:typed_data' as $typed_data;

@$core.Deprecated('Use mouseEventTypeDescriptor instead')
const MouseEventType$json = {
  '1': 'MouseEventType',
  '2': [
    {'1': 'MOUSE_MOVE', '2': 0},
    {'1': 'MOUSE_CLICK', '2': 1},
    {'1': 'MOUSE_SCROLL', '2': 2},
    {'1': 'MOUSE_DOWN', '2': 3},
    {'1': 'MOUSE_UP', '2': 4},
    {'1': 'MOUSE_ZOOM', '2': 5},
    {'1': 'MOUSE_RESET', '2': 6},
    {'1': 'MOUSE_ROTATE', '2': 7},
    {'1': 'MOUSE_TRANSFORM_ANCHOR', '2': 8},
  ],
};

/// Descriptor for `MouseEventType`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List mouseEventTypeDescriptor = $convert.base64Decode(
    'Cg5Nb3VzZUV2ZW50VHlwZRIOCgpNT1VTRV9NT1ZFEAASDwoLTU9VU0VfQ0xJQ0sQARIQCgxNT1'
    'VTRV9TQ1JPTEwQAhIOCgpNT1VTRV9ET1dOEAMSDAoITU9VU0VfVVAQBBIOCgpNT1VTRV9aT09N'
    'EAUSDwoLTU9VU0VfUkVTRVQQBhIQCgxNT1VTRV9ST1RBVEUQBxIaChZNT1VTRV9UUkFOU0ZPUk'
    '1fQU5DSE9SEAg=');

@$core.Deprecated('Use messageEnvelopeDescriptor instead')
const MessageEnvelope$json = {
  '1': 'MessageEnvelope',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'action', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'action', '17': true},
    {'1': 'state', '3': 3, '4': 1, '5': 9, '9': 1, '10': 'state', '17': true},
    {'1': 'position', '3': 4, '4': 1, '5': 3, '9': 2, '10': 'position', '17': true},
    {'1': 'duration', '3': 5, '4': 1, '5': 3, '9': 3, '10': 'duration', '17': true},
    {'1': 'title', '3': 6, '4': 1, '5': 9, '9': 4, '10': 'title', '17': true},
    {'1': 'media_kind', '3': 7, '4': 1, '5': 9, '9': 5, '10': 'mediaKind', '17': true},
    {'1': 'request_id', '3': 8, '4': 1, '5': 9, '9': 6, '10': 'requestId', '17': true},
  ],
  '8': [
    {'1': '_action'},
    {'1': '_state'},
    {'1': '_position'},
    {'1': '_duration'},
    {'1': '_title'},
    {'1': '_media_kind'},
    {'1': '_request_id'},
  ],
};

/// Descriptor for `MessageEnvelope`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List messageEnvelopeDescriptor = $convert.base64Decode(
    'Cg9NZXNzYWdlRW52ZWxvcGUSEgoEdHlwZRgBIAEoCVIEdHlwZRIbCgZhY3Rpb24YAiABKAlIAF'
    'IGYWN0aW9uiAEBEhkKBXN0YXRlGAMgASgJSAFSBXN0YXRliAEBEh8KCHBvc2l0aW9uGAQgASgD'
    'SAJSCHBvc2l0aW9uiAEBEh8KCGR1cmF0aW9uGAUgASgDSANSCGR1cmF0aW9uiAEBEhkKBXRpdG'
    'xlGAYgASgJSARSBXRpdGxliAEBEiIKCm1lZGlhX2tpbmQYByABKAlIBVIJbWVkaWFLaW5kiAEB'
    'EiIKCnJlcXVlc3RfaWQYCCABKAlIBlIJcmVxdWVzdElkiAEBQgkKB19hY3Rpb25CCAoGX3N0YX'
    'RlQgsKCV9wb3NpdGlvbkILCglfZHVyYXRpb25CCAoGX3RpdGxlQg0KC19tZWRpYV9raW5kQg0K'
    'C19yZXF1ZXN0X2lk');

@$core.Deprecated('Use seriesEpisodeRefDescriptor instead')
const SeriesEpisodeRef$json = {
  '1': 'SeriesEpisodeRef',
  '2': [
    {'1': 'season', '3': 1, '4': 1, '5': 5, '10': 'season'},
    {'1': 'episode', '3': 2, '4': 1, '5': 5, '10': 'episode'},
    {'1': 'title', '3': 3, '4': 1, '5': 9, '9': 0, '10': 'title', '17': true},
  ],
  '8': [
    {'1': '_title'},
  ],
};

/// Descriptor for `SeriesEpisodeRef`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List seriesEpisodeRefDescriptor = $convert.base64Decode(
    'ChBTZXJpZXNFcGlzb2RlUmVmEhYKBnNlYXNvbhgBIAEoBVIGc2Vhc29uEhgKB2VwaXNvZGUYAi'
    'ABKAVSB2VwaXNvZGUSGQoFdGl0bGUYAyABKAlIAFIFdGl0bGWIAQFCCAoGX3RpdGxl');

@$core.Deprecated('Use visualMetadataDescriptor instead')
const VisualMetadata$json = {
  '1': 'VisualMetadata',
  '2': [
    {'1': 'title', '3': 1, '4': 1, '5': 9, '10': 'title'},
    {'1': 'year', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'year', '17': true},
    {'1': 'rating', '3': 3, '4': 1, '5': 9, '9': 1, '10': 'rating', '17': true},
    {'1': 'runtime', '3': 4, '4': 1, '5': 9, '9': 2, '10': 'runtime', '17': true},
    {'1': 'overview', '3': 5, '4': 1, '5': 9, '9': 3, '10': 'overview', '17': true},
    {'1': 'genres', '3': 6, '4': 3, '5': 9, '10': 'genres'},
    {'1': 'cast', '3': 7, '4': 3, '5': 9, '10': 'cast'},
    {'1': 'director', '3': 8, '4': 3, '5': 9, '10': 'director'},
    {'1': 'backdrop_url', '3': 9, '4': 1, '5': 9, '9': 4, '10': 'backdropUrl', '17': true},
    {'1': 'poster_url', '3': 10, '4': 1, '5': 9, '9': 5, '10': 'posterUrl', '17': true},
    {'1': 'logo_url', '3': 11, '4': 1, '5': 9, '9': 6, '10': 'logoUrl', '17': true},
    {'1': 'season', '3': 12, '4': 1, '5': 5, '9': 7, '10': 'season', '17': true},
    {'1': 'episode', '3': 13, '4': 1, '5': 5, '9': 8, '10': 'episode', '17': true},
    {'1': 'episode_title', '3': 14, '4': 1, '5': 9, '9': 9, '10': 'episodeTitle', '17': true},
    {'1': 'imdb_id', '3': 15, '4': 1, '5': 9, '9': 10, '10': 'imdbId', '17': true},
    {'1': 'tmdb_id', '3': 16, '4': 1, '5': 9, '9': 11, '10': 'tmdbId', '17': true},
    {'1': 'artist', '3': 17, '4': 1, '5': 9, '9': 12, '10': 'artist', '17': true},
    {'1': 'album', '3': 18, '4': 1, '5': 9, '9': 13, '10': 'album', '17': true},
    {'1': 'album_artist', '3': 19, '4': 1, '5': 9, '9': 14, '10': 'albumArtist', '17': true},
    {'1': 'artwork_url', '3': 20, '4': 1, '5': 9, '9': 15, '10': 'artworkUrl', '17': true},
    {'1': 'track_number', '3': 21, '4': 1, '5': 5, '9': 16, '10': 'trackNumber', '17': true},
  ],
  '8': [
    {'1': '_year'},
    {'1': '_rating'},
    {'1': '_runtime'},
    {'1': '_overview'},
    {'1': '_backdrop_url'},
    {'1': '_poster_url'},
    {'1': '_logo_url'},
    {'1': '_season'},
    {'1': '_episode'},
    {'1': '_episode_title'},
    {'1': '_imdb_id'},
    {'1': '_tmdb_id'},
    {'1': '_artist'},
    {'1': '_album'},
    {'1': '_album_artist'},
    {'1': '_artwork_url'},
    {'1': '_track_number'},
  ],
};

/// Descriptor for `VisualMetadata`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List visualMetadataDescriptor = $convert.base64Decode(
    'Cg5WaXN1YWxNZXRhZGF0YRIUCgV0aXRsZRgBIAEoCVIFdGl0bGUSFwoEeWVhchgCIAEoCUgAUg'
    'R5ZWFyiAEBEhsKBnJhdGluZxgDIAEoCUgBUgZyYXRpbmeIAQESHQoHcnVudGltZRgEIAEoCUgC'
    'UgdydW50aW1liAEBEh8KCG92ZXJ2aWV3GAUgASgJSANSCG92ZXJ2aWV3iAEBEhYKBmdlbnJlcx'
    'gGIAMoCVIGZ2VucmVzEhIKBGNhc3QYByADKAlSBGNhc3QSGgoIZGlyZWN0b3IYCCADKAlSCGRp'
    'cmVjdG9yEiYKDGJhY2tkcm9wX3VybBgJIAEoCUgEUgtiYWNrZHJvcFVybIgBARIiCgpwb3N0ZX'
    'JfdXJsGAogASgJSAVSCXBvc3RlclVybIgBARIeCghsb2dvX3VybBgLIAEoCUgGUgdsb2dvVXJs'
    'iAEBEhsKBnNlYXNvbhgMIAEoBUgHUgZzZWFzb26IAQESHQoHZXBpc29kZRgNIAEoBUgIUgdlcG'
    'lzb2RliAEBEigKDWVwaXNvZGVfdGl0bGUYDiABKAlICVIMZXBpc29kZVRpdGxliAEBEhwKB2lt'
    'ZGJfaWQYDyABKAlIClIGaW1kYklkiAEBEhwKB3RtZGJfaWQYECABKAlIC1IGdG1kYklkiAEBEh'
    'sKBmFydGlzdBgRIAEoCUgMUgZhcnRpc3SIAQESGQoFYWxidW0YEiABKAlIDVIFYWxidW2IAQES'
    'JgoMYWxidW1fYXJ0aXN0GBMgASgJSA5SC2FsYnVtQXJ0aXN0iAEBEiQKC2FydHdvcmtfdXJsGB'
    'QgASgJSA9SCmFydHdvcmtVcmyIAQESJgoMdHJhY2tfbnVtYmVyGBUgASgFSBBSC3RyYWNrTnVt'
    'YmVyiAEBQgcKBV95ZWFyQgkKB19yYXRpbmdCCgoIX3J1bnRpbWVCCwoJX292ZXJ2aWV3Qg8KDV'
    '9iYWNrZHJvcF91cmxCDQoLX3Bvc3Rlcl91cmxCCwoJX2xvZ29fdXJsQgkKB19zZWFzb25CCgoI'
    'X2VwaXNvZGVCEAoOX2VwaXNvZGVfdGl0bGVCCgoIX2ltZGJfaWRCCgoIX3RtZGJfaWRCCQoHX2'
    'FydGlzdEIICgZfYWxidW1CDwoNX2FsYnVtX2FydGlzdEIOCgxfYXJ0d29ya191cmxCDwoNX3Ry'
    'YWNrX251bWJlcg==');

@$core.Deprecated('Use subtitleResourceDescriptor instead')
const SubtitleResource$json = {
  '1': 'SubtitleResource',
  '2': [
    {'1': 'url', '3': 1, '4': 1, '5': 9, '10': 'url'},
    {'1': 'headers', '3': 2, '4': 3, '5': 11, '6': '.playbridge.SubtitleResource.HeadersEntry', '10': 'headers'},
    {'1': 'label', '3': 3, '4': 1, '5': 9, '9': 0, '10': 'label', '17': true},
    {'1': 'language', '3': 4, '4': 1, '5': 9, '9': 1, '10': 'language', '17': true},
  ],
  '3': [SubtitleResource_HeadersEntry$json],
  '8': [
    {'1': '_label'},
    {'1': '_language'},
  ],
};

@$core.Deprecated('Use subtitleResourceDescriptor instead')
const SubtitleResource_HeadersEntry$json = {
  '1': 'HeadersEntry',
  '2': [
    {'1': 'key', '3': 1, '4': 1, '5': 9, '10': 'key'},
    {'1': 'value', '3': 2, '4': 1, '5': 9, '10': 'value'},
  ],
  '7': {'7': true},
};

/// Descriptor for `SubtitleResource`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List subtitleResourceDescriptor = $convert.base64Decode(
    'ChBTdWJ0aXRsZVJlc291cmNlEhAKA3VybBgBIAEoCVIDdXJsEkMKB2hlYWRlcnMYAiADKAsyKS'
    '5wbGF5YnJpZGdlLlN1YnRpdGxlUmVzb3VyY2UuSGVhZGVyc0VudHJ5UgdoZWFkZXJzEhkKBWxh'
    'YmVsGAMgASgJSABSBWxhYmVsiAEBEh8KCGxhbmd1YWdlGAQgASgJSAFSCGxhbmd1YWdliAEBGj'
    'oKDEhlYWRlcnNFbnRyeRIQCgNrZXkYASABKAlSA2tleRIUCgV2YWx1ZRgCIAEoCVIFdmFsdWU6'
    'AjgBQggKBl9sYWJlbEILCglfbGFuZ3VhZ2U=');

@$core.Deprecated('Use progressIdentityDescriptor instead')
const ProgressIdentity$json = {
  '1': 'ProgressIdentity',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'content_id', '3': 2, '4': 1, '5': 9, '10': 'contentId'},
    {'1': 'video_id', '3': 3, '4': 1, '5': 9, '10': 'videoId'},
    {'1': 'season', '3': 4, '4': 1, '5': 5, '9': 0, '10': 'season', '17': true},
    {'1': 'episode', '3': 5, '4': 1, '5': 5, '9': 1, '10': 'episode', '17': true},
  ],
  '8': [
    {'1': '_season'},
    {'1': '_episode'},
  ],
};

/// Descriptor for `ProgressIdentity`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List progressIdentityDescriptor = $convert.base64Decode(
    'ChBQcm9ncmVzc0lkZW50aXR5EhIKBHR5cGUYASABKAlSBHR5cGUSHQoKY29udGVudF9pZBgCIA'
    'EoCVIJY29udGVudElkEhkKCHZpZGVvX2lkGAMgASgJUgd2aWRlb0lkEhsKBnNlYXNvbhgEIAEo'
    'BUgAUgZzZWFzb26IAQESHQoHZXBpc29kZRgFIAEoBUgBUgdlcGlzb2RliAEBQgkKB19zZWFzb2'
    '5CCgoIX2VwaXNvZGU=');

@$core.Deprecated('Use progressWebhookDescriptor instead')
const ProgressWebhook$json = {
  '1': 'ProgressWebhook',
  '2': [
    {'1': 'url', '3': 1, '4': 1, '5': 9, '10': 'url'},
    {'1': 'bearer_token', '3': 2, '4': 1, '5': 9, '10': 'bearerToken'},
  ],
};

/// Descriptor for `ProgressWebhook`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List progressWebhookDescriptor = $convert.base64Decode(
    'Cg9Qcm9ncmVzc1dlYmhvb2sSEAoDdXJsGAEgASgJUgN1cmwSIQoMYmVhcmVyX3Rva2VuGAIgAS'
    'gJUgtiZWFyZXJUb2tlbg==');

@$core.Deprecated('Use playPayloadDescriptor instead')
const PlayPayload$json = {
  '1': 'PlayPayload',
  '2': [
    {'1': 'url', '3': 1, '4': 1, '5': 9, '10': 'url'},
    {'1': 'title', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'title', '17': true},
    {'1': 'headers', '3': 3, '4': 3, '5': 11, '6': '.playbridge.PlayPayload.HeadersEntry', '10': 'headers'},
    {'1': 'content_type', '3': 4, '4': 1, '5': 9, '9': 1, '10': 'contentType', '17': true},
    {'1': 'subtitles', '3': 5, '4': 3, '5': 9, '10': 'subtitles'},
    {'1': 'detected_by', '3': 6, '4': 1, '5': 9, '9': 2, '10': 'detectedBy', '17': true},
    {'1': 'player_mode', '3': 7, '4': 1, '5': 9, '9': 3, '10': 'playerMode', '17': true},
    {'1': 'preferred_audio_language', '3': 8, '4': 1, '5': 9, '9': 4, '10': 'preferredAudioLanguage', '17': true},
    {'1': 'preferred_subtitle_language', '3': 9, '4': 1, '5': 9, '9': 5, '10': 'preferredSubtitleLanguage', '17': true},
    {'1': 'default_video_quality', '3': 10, '4': 1, '5': 9, '9': 6, '10': 'defaultVideoQuality', '17': true},
    {'1': 'max_bitrate_cap_mbps', '3': 11, '4': 1, '5': 1, '9': 7, '10': 'maxBitrateCapMbps', '17': true},
    {'1': 'visual_metadata', '3': 12, '4': 1, '5': 11, '6': '.playbridge.VisualMetadata', '9': 8, '10': 'visualMetadata', '17': true},
    {'1': 'binge_group', '3': 13, '4': 1, '5': 9, '9': 9, '10': 'bingeGroup', '17': true},
    {'1': 'start_position_ms', '3': 14, '4': 1, '5': 3, '9': 10, '10': 'startPositionMs', '17': true},
    {'1': 'allowed_private_origins', '3': 15, '4': 3, '5': 9, '10': 'allowedPrivateOrigins'},
    {'1': 'subtitle_resources', '3': 16, '4': 3, '5': 11, '6': '.playbridge.SubtitleResource', '10': 'subtitleResources'},
    {'1': 'media_kind', '3': 17, '4': 1, '5': 9, '9': 11, '10': 'mediaKind', '17': true},
    {'1': 'display_duration_ms', '3': 18, '4': 1, '5': 3, '9': 12, '10': 'displayDurationMs', '17': true},
    {'1': 'skip_history', '3': 19, '4': 1, '5': 8, '9': 13, '10': 'skipHistory', '17': true},
    {'1': 'item_id', '3': 20, '4': 1, '5': 9, '9': 14, '10': 'itemId', '17': true},
    {'1': 'progress_identity', '3': 21, '4': 1, '5': 11, '6': '.playbridge.ProgressIdentity', '9': 15, '10': 'progressIdentity', '17': true},
  ],
  '3': [PlayPayload_HeadersEntry$json],
  '8': [
    {'1': '_title'},
    {'1': '_content_type'},
    {'1': '_detected_by'},
    {'1': '_player_mode'},
    {'1': '_preferred_audio_language'},
    {'1': '_preferred_subtitle_language'},
    {'1': '_default_video_quality'},
    {'1': '_max_bitrate_cap_mbps'},
    {'1': '_visual_metadata'},
    {'1': '_binge_group'},
    {'1': '_start_position_ms'},
    {'1': '_media_kind'},
    {'1': '_display_duration_ms'},
    {'1': '_skip_history'},
    {'1': '_item_id'},
    {'1': '_progress_identity'},
  ],
};

@$core.Deprecated('Use playPayloadDescriptor instead')
const PlayPayload_HeadersEntry$json = {
  '1': 'HeadersEntry',
  '2': [
    {'1': 'key', '3': 1, '4': 1, '5': 9, '10': 'key'},
    {'1': 'value', '3': 2, '4': 1, '5': 9, '10': 'value'},
  ],
  '7': {'7': true},
};

/// Descriptor for `PlayPayload`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List playPayloadDescriptor = $convert.base64Decode(
    'CgtQbGF5UGF5bG9hZBIQCgN1cmwYASABKAlSA3VybBIZCgV0aXRsZRgCIAEoCUgAUgV0aXRsZY'
    'gBARI+CgdoZWFkZXJzGAMgAygLMiQucGxheWJyaWRnZS5QbGF5UGF5bG9hZC5IZWFkZXJzRW50'
    'cnlSB2hlYWRlcnMSJgoMY29udGVudF90eXBlGAQgASgJSAFSC2NvbnRlbnRUeXBliAEBEhwKCX'
    'N1YnRpdGxlcxgFIAMoCVIJc3VidGl0bGVzEiQKC2RldGVjdGVkX2J5GAYgASgJSAJSCmRldGVj'
    'dGVkQnmIAQESJAoLcGxheWVyX21vZGUYByABKAlIA1IKcGxheWVyTW9kZYgBARI9ChhwcmVmZX'
    'JyZWRfYXVkaW9fbGFuZ3VhZ2UYCCABKAlIBFIWcHJlZmVycmVkQXVkaW9MYW5ndWFnZYgBARJD'
    'ChtwcmVmZXJyZWRfc3VidGl0bGVfbGFuZ3VhZ2UYCSABKAlIBVIZcHJlZmVycmVkU3VidGl0bG'
    'VMYW5ndWFnZYgBARI3ChVkZWZhdWx0X3ZpZGVvX3F1YWxpdHkYCiABKAlIBlITZGVmYXVsdFZp'
    'ZGVvUXVhbGl0eYgBARI0ChRtYXhfYml0cmF0ZV9jYXBfbWJwcxgLIAEoAUgHUhFtYXhCaXRyYX'
    'RlQ2FwTWJwc4gBARJICg92aXN1YWxfbWV0YWRhdGEYDCABKAsyGi5wbGF5YnJpZGdlLlZpc3Vh'
    'bE1ldGFkYXRhSAhSDnZpc3VhbE1ldGFkYXRhiAEBEiQKC2JpbmdlX2dyb3VwGA0gASgJSAlSCm'
    'JpbmdlR3JvdXCIAQESLwoRc3RhcnRfcG9zaXRpb25fbXMYDiABKANIClIPc3RhcnRQb3NpdGlv'
    'bk1ziAEBEjYKF2FsbG93ZWRfcHJpdmF0ZV9vcmlnaW5zGA8gAygJUhVhbGxvd2VkUHJpdmF0ZU'
    '9yaWdpbnMSSwoSc3VidGl0bGVfcmVzb3VyY2VzGBAgAygLMhwucGxheWJyaWRnZS5TdWJ0aXRs'
    'ZVJlc291cmNlUhFzdWJ0aXRsZVJlc291cmNlcxIiCgptZWRpYV9raW5kGBEgASgJSAtSCW1lZG'
    'lhS2luZIgBARIzChNkaXNwbGF5X2R1cmF0aW9uX21zGBIgASgDSAxSEWRpc3BsYXlEdXJhdGlv'
    'bk1ziAEBEiYKDHNraXBfaGlzdG9yeRgTIAEoCEgNUgtza2lwSGlzdG9yeYgBARIcCgdpdGVtX2'
    'lkGBQgASgJSA5SBml0ZW1JZIgBARJOChFwcm9ncmVzc19pZGVudGl0eRgVIAEoCzIcLnBsYXli'
    'cmlkZ2UuUHJvZ3Jlc3NJZGVudGl0eUgPUhBwcm9ncmVzc0lkZW50aXR5iAEBGjoKDEhlYWRlcn'
    'NFbnRyeRIQCgNrZXkYASABKAlSA2tleRIUCgV2YWx1ZRgCIAEoCVIFdmFsdWU6AjgBQggKBl90'
    'aXRsZUIPCg1fY29udGVudF90eXBlQg4KDF9kZXRlY3RlZF9ieUIOCgxfcGxheWVyX21vZGVCGw'
    'oZX3ByZWZlcnJlZF9hdWRpb19sYW5ndWFnZUIeChxfcHJlZmVycmVkX3N1YnRpdGxlX2xhbmd1'
    'YWdlQhgKFl9kZWZhdWx0X3ZpZGVvX3F1YWxpdHlCFwoVX21heF9iaXRyYXRlX2NhcF9tYnBzQh'
    'IKEF92aXN1YWxfbWV0YWRhdGFCDgoMX2JpbmdlX2dyb3VwQhQKEl9zdGFydF9wb3NpdGlvbl9t'
    'c0INCgtfbWVkaWFfa2luZEIWChRfZGlzcGxheV9kdXJhdGlvbl9tc0IPCg1fc2tpcF9oaXN0b3'
    'J5QgoKCF9pdGVtX2lkQhQKEl9wcm9ncmVzc19pZGVudGl0eQ==');

@$core.Deprecated('Use playlistPayloadDescriptor instead')
const PlaylistPayload$json = {
  '1': 'PlaylistPayload',
  '2': [
    {'1': 'items', '3': 1, '4': 3, '5': 11, '6': '.playbridge.PlayPayload', '10': 'items'},
    {'1': 'start_index', '3': 2, '4': 1, '5': 5, '10': 'startIndex'},
    {'1': 'visual_metadata', '3': 3, '4': 1, '5': 11, '6': '.playbridge.VisualMetadata', '9': 0, '10': 'visualMetadata', '17': true},
    {'1': 'skip_preplay', '3': 4, '4': 1, '5': 8, '9': 1, '10': 'skipPreplay', '17': true},
    {'1': 'progress_webhook', '3': 5, '4': 1, '5': 11, '6': '.playbridge.ProgressWebhook', '9': 2, '10': 'progressWebhook', '17': true},
    {'1': 'preplay', '3': 6, '4': 1, '5': 8, '9': 3, '10': 'preplay', '17': true},
  ],
  '8': [
    {'1': '_visual_metadata'},
    {'1': '_skip_preplay'},
    {'1': '_progress_webhook'},
    {'1': '_preplay'},
  ],
};

/// Descriptor for `PlaylistPayload`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List playlistPayloadDescriptor = $convert.base64Decode(
    'Cg9QbGF5bGlzdFBheWxvYWQSLQoFaXRlbXMYASADKAsyFy5wbGF5YnJpZGdlLlBsYXlQYXlsb2'
    'FkUgVpdGVtcxIfCgtzdGFydF9pbmRleBgCIAEoBVIKc3RhcnRJbmRleBJICg92aXN1YWxfbWV0'
    'YWRhdGEYAyABKAsyGi5wbGF5YnJpZGdlLlZpc3VhbE1ldGFkYXRhSABSDnZpc3VhbE1ldGFkYX'
    'RhiAEBEiYKDHNraXBfcHJlcGxheRgEIAEoCEgBUgtza2lwUHJlcGxheYgBARJLChBwcm9ncmVz'
    'c193ZWJob29rGAUgASgLMhsucGxheWJyaWRnZS5Qcm9ncmVzc1dlYmhvb2tIAlIPcHJvZ3Jlc3'
    'NXZWJob29riAEBEh0KB3ByZXBsYXkYBiABKAhIA1IHcHJlcGxheYgBAUISChBfdmlzdWFsX21l'
    'dGFkYXRhQg8KDV9za2lwX3ByZXBsYXlCEwoRX3Byb2dyZXNzX3dlYmhvb2tCCgoIX3ByZXBsYX'
    'k=');

@$core.Deprecated('Use queueAddPayloadDescriptor instead')
const QueueAddPayload$json = {
  '1': 'QueueAddPayload',
  '2': [
    {'1': 'item', '3': 1, '4': 1, '5': 11, '6': '.playbridge.PlayPayload', '10': 'item'},
    {'1': 'items', '3': 2, '4': 3, '5': 11, '6': '.playbridge.PlayPayload', '10': 'items'},
    {'1': 'if_playback_id', '3': 3, '4': 1, '5': 9, '9': 0, '10': 'ifPlaybackId', '17': true},
  ],
  '8': [
    {'1': '_if_playback_id'},
  ],
};

/// Descriptor for `QueueAddPayload`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List queueAddPayloadDescriptor = $convert.base64Decode(
    'Cg9RdWV1ZUFkZFBheWxvYWQSKwoEaXRlbRgBIAEoCzIXLnBsYXlicmlkZ2UuUGxheVBheWxvYW'
    'RSBGl0ZW0SLQoFaXRlbXMYAiADKAsyFy5wbGF5YnJpZGdlLlBsYXlQYXlsb2FkUgVpdGVtcxIp'
    'Cg5pZl9wbGF5YmFja19pZBgDIAEoCUgAUgxpZlBsYXliYWNrSWSIAQFCEQoPX2lmX3BsYXliYW'
    'NrX2lk');

@$core.Deprecated('Use playlistJumpPayloadDescriptor instead')
const PlaylistJumpPayload$json = {
  '1': 'PlaylistJumpPayload',
  '2': [
    {'1': 'index', '3': 1, '4': 1, '5': 5, '10': 'index'},
    {'1': 'item_id', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'itemId', '17': true},
    {'1': 'if_playback_id', '3': 3, '4': 1, '5': 9, '9': 1, '10': 'ifPlaybackId', '17': true},
  ],
  '8': [
    {'1': '_item_id'},
    {'1': '_if_playback_id'},
  ],
};

/// Descriptor for `PlaylistJumpPayload`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List playlistJumpPayloadDescriptor = $convert.base64Decode(
    'ChNQbGF5bGlzdEp1bXBQYXlsb2FkEhQKBWluZGV4GAEgASgFUgVpbmRleBIcCgdpdGVtX2lkGA'
    'IgASgJSABSBml0ZW1JZIgBARIpCg5pZl9wbGF5YmFja19pZBgDIAEoCUgBUgxpZlBsYXliYWNr'
    'SWSIAQFCCgoIX2l0ZW1faWRCEQoPX2lmX3BsYXliYWNrX2lk');

@$core.Deprecated('Use queueRemovePayloadDescriptor instead')
const QueueRemovePayload$json = {
  '1': 'QueueRemovePayload',
  '2': [
    {'1': 'item_ids', '3': 1, '4': 3, '5': 9, '10': 'itemIds'},
    {'1': 'if_playback_id', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'ifPlaybackId', '17': true},
  ],
  '8': [
    {'1': '_if_playback_id'},
  ],
};

/// Descriptor for `QueueRemovePayload`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List queueRemovePayloadDescriptor = $convert.base64Decode(
    'ChJRdWV1ZVJlbW92ZVBheWxvYWQSGQoIaXRlbV9pZHMYASADKAlSB2l0ZW1JZHMSKQoOaWZfcG'
    'xheWJhY2tfaWQYAiABKAlIAFIMaWZQbGF5YmFja0lkiAEBQhEKD19pZl9wbGF5YmFja19pZA==');

@$core.Deprecated('Use queueMovePayloadDescriptor instead')
const QueueMovePayload$json = {
  '1': 'QueueMovePayload',
  '2': [
    {'1': 'item_id', '3': 1, '4': 1, '5': 9, '10': 'itemId'},
    {'1': 'before_item_id', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'beforeItemId', '17': true},
    {'1': 'if_playback_id', '3': 3, '4': 1, '5': 9, '9': 1, '10': 'ifPlaybackId', '17': true},
  ],
  '8': [
    {'1': '_before_item_id'},
    {'1': '_if_playback_id'},
  ],
};

/// Descriptor for `QueueMovePayload`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List queueMovePayloadDescriptor = $convert.base64Decode(
    'ChBRdWV1ZU1vdmVQYXlsb2FkEhcKB2l0ZW1faWQYASABKAlSBml0ZW1JZBIpCg5iZWZvcmVfaX'
    'RlbV9pZBgCIAEoCUgAUgxiZWZvcmVJdGVtSWSIAQESKQoOaWZfcGxheWJhY2tfaWQYAyABKAlI'
    'AVIMaWZQbGF5YmFja0lkiAEBQhEKD19iZWZvcmVfaXRlbV9pZEIRCg9faWZfcGxheWJhY2tfaW'
    'Q=');

@$core.Deprecated('Use queueClearPayloadDescriptor instead')
const QueueClearPayload$json = {
  '1': 'QueueClearPayload',
  '2': [
    {'1': 'if_playback_id', '3': 1, '4': 1, '5': 9, '9': 0, '10': 'ifPlaybackId', '17': true},
  ],
  '8': [
    {'1': '_if_playback_id'},
  ],
};

/// Descriptor for `QueueClearPayload`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List queueClearPayloadDescriptor = $convert.base64Decode(
    'ChFRdWV1ZUNsZWFyUGF5bG9hZBIpCg5pZl9wbGF5YmFja19pZBgBIAEoCUgAUgxpZlBsYXliYW'
    'NrSWSIAQFCEQoPX2lmX3BsYXliYWNrX2lk');

@$core.Deprecated('Use browserPayloadDescriptor instead')
const BrowserPayload$json = {
  '1': 'BrowserPayload',
  '2': [
    {'1': 'url', '3': 1, '4': 1, '5': 9, '10': 'url'},
    {'1': 'browser_mode', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'browserMode', '17': true},
    {'1': 'desktop_mode', '3': 3, '4': 1, '5': 8, '9': 1, '10': 'desktopMode', '17': true},
  ],
  '8': [
    {'1': '_browser_mode'},
    {'1': '_desktop_mode'},
  ],
};

/// Descriptor for `BrowserPayload`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List browserPayloadDescriptor = $convert.base64Decode(
    'Cg5Ccm93c2VyUGF5bG9hZBIQCgN1cmwYASABKAlSA3VybBImCgxicm93c2VyX21vZGUYAiABKA'
    'lIAFILYnJvd3Nlck1vZGWIAQESJgoMZGVza3RvcF9tb2RlGAMgASgISAFSC2Rlc2t0b3BNb2Rl'
    'iAEBQg8KDV9icm93c2VyX21vZGVCDwoNX2Rlc2t0b3BfbW9kZQ==');

@$core.Deprecated('Use controlPayloadDescriptor instead')
const ControlPayload$json = {
  '1': 'ControlPayload',
  '2': [
    {'1': 'command', '3': 1, '4': 1, '5': 9, '10': 'command'},
    {'1': 'subtitle_resource', '3': 2, '4': 1, '5': 11, '6': '.playbridge.SubtitleResource', '9': 0, '10': 'subtitleResource', '17': true},
  ],
  '8': [
    {'1': '_subtitle_resource'},
  ],
};

/// Descriptor for `ControlPayload`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List controlPayloadDescriptor = $convert.base64Decode(
    'Cg5Db250cm9sUGF5bG9hZBIYCgdjb21tYW5kGAEgASgJUgdjb21tYW5kEk4KEXN1YnRpdGxlX3'
    'Jlc291cmNlGAIgASgLMhwucGxheWJyaWRnZS5TdWJ0aXRsZVJlc291cmNlSABSEHN1YnRpdGxl'
    'UmVzb3VyY2WIAQFCFAoSX3N1YnRpdGxlX3Jlc291cmNl');

@$core.Deprecated('Use remotePayloadDescriptor instead')
const RemotePayload$json = {
  '1': 'RemotePayload',
  '2': [
    {'1': 'key', '3': 1, '4': 1, '5': 9, '10': 'key'},
  ],
};

/// Descriptor for `RemotePayload`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List remotePayloadDescriptor = $convert.base64Decode(
    'Cg1SZW1vdGVQYXlsb2FkEhAKA2tleRgBIAEoCVIDa2V5');

@$core.Deprecated('Use mousePayloadDescriptor instead')
const MousePayload$json = {
  '1': 'MousePayload',
  '2': [
    {'1': 'event', '3': 1, '4': 1, '5': 9, '10': 'event'},
    {'1': 'dx', '3': 2, '4': 1, '5': 2, '10': 'dx'},
    {'1': 'dy', '3': 3, '4': 1, '5': 2, '10': 'dy'},
  ],
};

/// Descriptor for `MousePayload`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List mousePayloadDescriptor = $convert.base64Decode(
    'CgxNb3VzZVBheWxvYWQSFAoFZXZlbnQYASABKAlSBWV2ZW50Eg4KAmR4GAIgASgCUgJkeBIOCg'
    'JkeRgDIAEoAlICZHk=');

@$core.Deprecated('Use browserControlPayloadDescriptor instead')
const BrowserControlPayload$json = {
  '1': 'BrowserControlPayload',
  '2': [
    {'1': 'action', '3': 1, '4': 1, '5': 9, '10': 'action'},
  ],
};

/// Descriptor for `BrowserControlPayload`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List browserControlPayloadDescriptor = $convert.base64Decode(
    'ChVCcm93c2VyQ29udHJvbFBheWxvYWQSFgoGYWN0aW9uGAEgASgJUgZhY3Rpb24=');

@$core.Deprecated('Use statusMessageDescriptor instead')
const StatusMessage$json = {
  '1': 'StatusMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'state', '3': 2, '4': 1, '5': 9, '10': 'state'},
    {'1': 'position', '3': 3, '4': 1, '5': 3, '10': 'position'},
    {'1': 'duration', '3': 4, '4': 1, '5': 3, '10': 'duration'},
    {'1': 'title', '3': 5, '4': 1, '5': 9, '9': 0, '10': 'title', '17': true},
    {'1': 'media_kind', '3': 6, '4': 1, '5': 9, '9': 1, '10': 'mediaKind', '17': true},
    {'1': 'playback_id', '3': 7, '4': 1, '5': 9, '9': 2, '10': 'playbackId', '17': true},
    {'1': 'current_item_id', '3': 8, '4': 1, '5': 9, '9': 3, '10': 'currentItemId', '17': true},
    {'1': 'fullscreen', '3': 9, '4': 1, '5': 8, '9': 4, '10': 'fullscreen', '17': true},
    {'1': 'error', '3': 10, '4': 1, '5': 9, '9': 5, '10': 'error', '17': true},
  ],
  '8': [
    {'1': '_title'},
    {'1': '_media_kind'},
    {'1': '_playback_id'},
    {'1': '_current_item_id'},
    {'1': '_fullscreen'},
    {'1': '_error'},
  ],
};

/// Descriptor for `StatusMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List statusMessageDescriptor = $convert.base64Decode(
    'Cg1TdGF0dXNNZXNzYWdlEhIKBHR5cGUYASABKAlSBHR5cGUSFAoFc3RhdGUYAiABKAlSBXN0YX'
    'RlEhoKCHBvc2l0aW9uGAMgASgDUghwb3NpdGlvbhIaCghkdXJhdGlvbhgEIAEoA1IIZHVyYXRp'
    'b24SGQoFdGl0bGUYBSABKAlIAFIFdGl0bGWIAQESIgoKbWVkaWFfa2luZBgGIAEoCUgBUgltZW'
    'RpYUtpbmSIAQESJAoLcGxheWJhY2tfaWQYByABKAlIAlIKcGxheWJhY2tJZIgBARIrCg9jdXJy'
    'ZW50X2l0ZW1faWQYCCABKAlIA1INY3VycmVudEl0ZW1JZIgBARIjCgpmdWxsc2NyZWVuGAkgAS'
    'gISARSCmZ1bGxzY3JlZW6IAQESGQoFZXJyb3IYCiABKAlIBVIFZXJyb3KIAQFCCAoGX3RpdGxl'
    'Qg0KC19tZWRpYV9raW5kQg4KDF9wbGF5YmFja19pZEISChBfY3VycmVudF9pdGVtX2lkQg0KC1'
    '9mdWxsc2NyZWVuQggKBl9lcnJvcg==');

@$core.Deprecated('Use playerSettingsMessageDescriptor instead')
const PlayerSettingsMessage$json = {
  '1': 'PlayerSettingsMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'loop', '3': 2, '4': 1, '5': 8, '9': 0, '10': 'loop', '17': true},
    {'1': 'speed', '3': 3, '4': 1, '5': 1, '9': 1, '10': 'speed', '17': true},
    {'1': 'scaling', '3': 4, '4': 1, '5': 9, '9': 2, '10': 'scaling', '17': true},
    {'1': 'audio_boost', '3': 5, '4': 1, '5': 8, '9': 3, '10': 'audioBoost', '17': true},
    {'1': 'subtitle_offset_ms', '3': 6, '4': 1, '5': 3, '9': 4, '10': 'subtitleOffsetMs', '17': true},
    {'1': 'engine', '3': 7, '4': 1, '5': 9, '9': 5, '10': 'engine', '17': true},
    {'1': 'quality_max_height', '3': 8, '4': 1, '5': 5, '9': 6, '10': 'qualityMaxHeight', '17': true},
    {'1': 'current_video_height', '3': 9, '4': 1, '5': 5, '9': 7, '10': 'currentVideoHeight', '17': true},
    {'1': 'is_live', '3': 10, '4': 1, '5': 8, '9': 8, '10': 'isLive', '17': true},
    {'1': 'is_seekable', '3': 11, '4': 1, '5': 8, '9': 9, '10': 'isSeekable', '17': true},
    {'1': 'speed_available', '3': 12, '4': 1, '5': 8, '9': 10, '10': 'speedAvailable', '17': true},
    {'1': 'scaling_available', '3': 13, '4': 1, '5': 8, '9': 11, '10': 'scalingAvailable', '17': true},
    {'1': 'audio_boost_available', '3': 14, '4': 1, '5': 8, '9': 12, '10': 'audioBoostAvailable', '17': true},
    {'1': 'quality_available', '3': 15, '4': 1, '5': 8, '9': 13, '10': 'qualityAvailable', '17': true},
    {'1': 'subtitle_offset_available', '3': 16, '4': 1, '5': 8, '9': 14, '10': 'subtitleOffsetAvailable', '17': true},
    {'1': 'engine_available', '3': 17, '4': 1, '5': 8, '9': 15, '10': 'engineAvailable', '17': true},
    {'1': 'loop_available', '3': 18, '4': 1, '5': 8, '9': 16, '10': 'loopAvailable', '17': true},
  ],
  '8': [
    {'1': '_loop'},
    {'1': '_speed'},
    {'1': '_scaling'},
    {'1': '_audio_boost'},
    {'1': '_subtitle_offset_ms'},
    {'1': '_engine'},
    {'1': '_quality_max_height'},
    {'1': '_current_video_height'},
    {'1': '_is_live'},
    {'1': '_is_seekable'},
    {'1': '_speed_available'},
    {'1': '_scaling_available'},
    {'1': '_audio_boost_available'},
    {'1': '_quality_available'},
    {'1': '_subtitle_offset_available'},
    {'1': '_engine_available'},
    {'1': '_loop_available'},
  ],
};

/// Descriptor for `PlayerSettingsMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List playerSettingsMessageDescriptor = $convert.base64Decode(
    'ChVQbGF5ZXJTZXR0aW5nc01lc3NhZ2USEgoEdHlwZRgBIAEoCVIEdHlwZRIXCgRsb29wGAIgAS'
    'gISABSBGxvb3CIAQESGQoFc3BlZWQYAyABKAFIAVIFc3BlZWSIAQESHQoHc2NhbGluZxgEIAEo'
    'CUgCUgdzY2FsaW5niAEBEiQKC2F1ZGlvX2Jvb3N0GAUgASgISANSCmF1ZGlvQm9vc3SIAQESMQ'
    'oSc3VidGl0bGVfb2Zmc2V0X21zGAYgASgDSARSEHN1YnRpdGxlT2Zmc2V0TXOIAQESGwoGZW5n'
    'aW5lGAcgASgJSAVSBmVuZ2luZYgBARIxChJxdWFsaXR5X21heF9oZWlnaHQYCCABKAVIBlIQcX'
    'VhbGl0eU1heEhlaWdodIgBARI1ChRjdXJyZW50X3ZpZGVvX2hlaWdodBgJIAEoBUgHUhJjdXJy'
    'ZW50VmlkZW9IZWlnaHSIAQESHAoHaXNfbGl2ZRgKIAEoCEgIUgZpc0xpdmWIAQESJAoLaXNfc2'
    'Vla2FibGUYCyABKAhICVIKaXNTZWVrYWJsZYgBARIsCg9zcGVlZF9hdmFpbGFibGUYDCABKAhI'
    'ClIOc3BlZWRBdmFpbGFibGWIAQESMAoRc2NhbGluZ19hdmFpbGFibGUYDSABKAhIC1IQc2NhbG'
    'luZ0F2YWlsYWJsZYgBARI3ChVhdWRpb19ib29zdF9hdmFpbGFibGUYDiABKAhIDFITYXVkaW9C'
    'b29zdEF2YWlsYWJsZYgBARIwChFxdWFsaXR5X2F2YWlsYWJsZRgPIAEoCEgNUhBxdWFsaXR5QX'
    'ZhaWxhYmxliAEBEj8KGXN1YnRpdGxlX29mZnNldF9hdmFpbGFibGUYECABKAhIDlIXc3VidGl0'
    'bGVPZmZzZXRBdmFpbGFibGWIAQESLgoQZW5naW5lX2F2YWlsYWJsZRgRIAEoCEgPUg9lbmdpbm'
    'VBdmFpbGFibGWIAQESKgoObG9vcF9hdmFpbGFibGUYEiABKAhIEFINbG9vcEF2YWlsYWJsZYgB'
    'AUIHCgVfbG9vcEIICgZfc3BlZWRCCgoIX3NjYWxpbmdCDgoMX2F1ZGlvX2Jvb3N0QhUKE19zdW'
    'J0aXRsZV9vZmZzZXRfbXNCCQoHX2VuZ2luZUIVChNfcXVhbGl0eV9tYXhfaGVpZ2h0QhcKFV9j'
    'dXJyZW50X3ZpZGVvX2hlaWdodEIKCghfaXNfbGl2ZUIOCgxfaXNfc2Vla2FibGVCEgoQX3NwZW'
    'VkX2F2YWlsYWJsZUIUChJfc2NhbGluZ19hdmFpbGFibGVCGAoWX2F1ZGlvX2Jvb3N0X2F2YWls'
    'YWJsZUIUChJfcXVhbGl0eV9hdmFpbGFibGVCHAoaX3N1YnRpdGxlX29mZnNldF9hdmFpbGFibG'
    'VCEwoRX2VuZ2luZV9hdmFpbGFibGVCEQoPX2xvb3BfYXZhaWxhYmxl');

@$core.Deprecated('Use contextMessageDescriptor instead')
const ContextMessage$json = {
  '1': 'ContextMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'active', '3': 2, '4': 1, '5': 9, '10': 'active'},
    {'1': 'engine', '3': 3, '4': 1, '5': 9, '9': 0, '10': 'engine', '17': true},
  ],
  '8': [
    {'1': '_engine'},
  ],
};

/// Descriptor for `ContextMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List contextMessageDescriptor = $convert.base64Decode(
    'Cg5Db250ZXh0TWVzc2FnZRISCgR0eXBlGAEgASgJUgR0eXBlEhYKBmFjdGl2ZRgCIAEoCVIGYW'
    'N0aXZlEhsKBmVuZ2luZRgDIAEoCUgAUgZlbmdpbmWIAQFCCQoHX2VuZ2luZQ==');

@$core.Deprecated('Use playlistItemInfoDescriptor instead')
const PlaylistItemInfo$json = {
  '1': 'PlaylistItemInfo',
  '2': [
    {'1': 'index', '3': 1, '4': 1, '5': 5, '10': 'index'},
    {'1': 'title', '3': 2, '4': 1, '5': 9, '10': 'title'},
    {'1': 'media_kind', '3': 3, '4': 1, '5': 9, '9': 0, '10': 'mediaKind', '17': true},
    {'1': 'item_id', '3': 4, '4': 1, '5': 9, '9': 1, '10': 'itemId', '17': true},
    {'1': 'season', '3': 5, '4': 1, '5': 5, '9': 2, '10': 'season', '17': true},
    {'1': 'episode', '3': 6, '4': 1, '5': 5, '9': 3, '10': 'episode', '17': true},
    {'1': 'imdb_id', '3': 7, '4': 1, '5': 9, '9': 4, '10': 'imdbId', '17': true},
    {'1': 'tmdb_id', '3': 8, '4': 1, '5': 9, '9': 5, '10': 'tmdbId', '17': true},
    {'1': 'binge_group', '3': 9, '4': 1, '5': 9, '9': 6, '10': 'bingeGroup', '17': true},
  ],
  '8': [
    {'1': '_media_kind'},
    {'1': '_item_id'},
    {'1': '_season'},
    {'1': '_episode'},
    {'1': '_imdb_id'},
    {'1': '_tmdb_id'},
    {'1': '_binge_group'},
  ],
};

/// Descriptor for `PlaylistItemInfo`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List playlistItemInfoDescriptor = $convert.base64Decode(
    'ChBQbGF5bGlzdEl0ZW1JbmZvEhQKBWluZGV4GAEgASgFUgVpbmRleBIUCgV0aXRsZRgCIAEoCV'
    'IFdGl0bGUSIgoKbWVkaWFfa2luZBgDIAEoCUgAUgltZWRpYUtpbmSIAQESHAoHaXRlbV9pZBgE'
    'IAEoCUgBUgZpdGVtSWSIAQESGwoGc2Vhc29uGAUgASgFSAJSBnNlYXNvbogBARIdCgdlcGlzb2'
    'RlGAYgASgFSANSB2VwaXNvZGWIAQESHAoHaW1kYl9pZBgHIAEoCUgEUgZpbWRiSWSIAQESHAoH'
    'dG1kYl9pZBgIIAEoCUgFUgZ0bWRiSWSIAQESJAoLYmluZ2VfZ3JvdXAYCSABKAlIBlIKYmluZ2'
    'VHcm91cIgBAUINCgtfbWVkaWFfa2luZEIKCghfaXRlbV9pZEIJCgdfc2Vhc29uQgoKCF9lcGlz'
    'b2RlQgoKCF9pbWRiX2lkQgoKCF90bWRiX2lkQg4KDF9iaW5nZV9ncm91cA==');

@$core.Deprecated('Use playlistStatusMessageDescriptor instead')
const PlaylistStatusMessage$json = {
  '1': 'PlaylistStatusMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'items', '3': 2, '4': 3, '5': 11, '6': '.playbridge.PlaylistItemInfo', '10': 'items'},
    {'1': 'current_index', '3': 3, '4': 1, '5': 5, '10': 'currentIndex'},
    {'1': 'total_count', '3': 4, '4': 1, '5': 5, '10': 'totalCount'},
    {'1': 'playback_id', '3': 5, '4': 1, '5': 9, '9': 0, '10': 'playbackId', '17': true},
    {'1': 'queue_revision', '3': 6, '4': 1, '5': 3, '10': 'queueRevision'},
    {'1': 'current_item_id', '3': 7, '4': 1, '5': 9, '9': 1, '10': 'currentItemId', '17': true},
  ],
  '8': [
    {'1': '_playback_id'},
    {'1': '_current_item_id'},
  ],
};

/// Descriptor for `PlaylistStatusMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List playlistStatusMessageDescriptor = $convert.base64Decode(
    'ChVQbGF5bGlzdFN0YXR1c01lc3NhZ2USEgoEdHlwZRgBIAEoCVIEdHlwZRIyCgVpdGVtcxgCIA'
    'MoCzIcLnBsYXlicmlkZ2UuUGxheWxpc3RJdGVtSW5mb1IFaXRlbXMSIwoNY3VycmVudF9pbmRl'
    'eBgDIAEoBVIMY3VycmVudEluZGV4Eh8KC3RvdGFsX2NvdW50GAQgASgFUgp0b3RhbENvdW50Ei'
    'QKC3BsYXliYWNrX2lkGAUgASgJSABSCnBsYXliYWNrSWSIAQESJQoOcXVldWVfcmV2aXNpb24Y'
    'BiABKANSDXF1ZXVlUmV2aXNpb24SKwoPY3VycmVudF9pdGVtX2lkGAcgASgJSAFSDWN1cnJlbn'
    'RJdGVtSWSIAQFCDgoMX3BsYXliYWNrX2lkQhIKEF9jdXJyZW50X2l0ZW1faWQ=');

@$core.Deprecated('Use commandResultMessageDescriptor instead')
const CommandResultMessage$json = {
  '1': 'CommandResultMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'request_id', '3': 2, '4': 1, '5': 9, '10': 'requestId'},
    {'1': 'ok', '3': 3, '4': 1, '5': 8, '10': 'ok'},
    {'1': 'error', '3': 4, '4': 1, '5': 9, '9': 0, '10': 'error', '17': true},
    {'1': 'message', '3': 5, '4': 1, '5': 9, '9': 1, '10': 'message', '17': true},
    {'1': 'playback_id', '3': 6, '4': 1, '5': 9, '9': 2, '10': 'playbackId', '17': true},
    {'1': 'queue_revision', '3': 7, '4': 1, '5': 3, '9': 3, '10': 'queueRevision', '17': true},
  ],
  '8': [
    {'1': '_error'},
    {'1': '_message'},
    {'1': '_playback_id'},
    {'1': '_queue_revision'},
  ],
};

/// Descriptor for `CommandResultMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List commandResultMessageDescriptor = $convert.base64Decode(
    'ChRDb21tYW5kUmVzdWx0TWVzc2FnZRISCgR0eXBlGAEgASgJUgR0eXBlEh0KCnJlcXVlc3RfaW'
    'QYAiABKAlSCXJlcXVlc3RJZBIOCgJvaxgDIAEoCFICb2sSGQoFZXJyb3IYBCABKAlIAFIFZXJy'
    'b3KIAQESHQoHbWVzc2FnZRgFIAEoCUgBUgdtZXNzYWdliAEBEiQKC3BsYXliYWNrX2lkGAYgAS'
    'gJSAJSCnBsYXliYWNrSWSIAQESKgoOcXVldWVfcmV2aXNpb24YByABKANIA1INcXVldWVSZXZp'
    'c2lvbogBAUIICgZfZXJyb3JCCgoIX21lc3NhZ2VCDgoMX3BsYXliYWNrX2lkQhEKD19xdWV1ZV'
    '9yZXZpc2lvbg==');

@$core.Deprecated('Use authMessageDescriptor instead')
const AuthMessage$json = {
  '1': 'AuthMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'token', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'token', '17': true},
  ],
  '8': [
    {'1': '_token'},
  ],
};

/// Descriptor for `AuthMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List authMessageDescriptor = $convert.base64Decode(
    'CgtBdXRoTWVzc2FnZRISCgR0eXBlGAEgASgJUgR0eXBlEhkKBXRva2VuGAIgASgJSABSBXRva2'
    'VuiAEBQggKBl90b2tlbg==');

@$core.Deprecated('Use authResponseDescriptor instead')
const AuthResponse$json = {
  '1': 'AuthResponse',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'success', '3': 2, '4': 1, '5': 8, '10': 'success'},
    {'1': 'token', '3': 3, '4': 1, '5': 9, '9': 0, '10': 'token', '17': true},
    {'1': 'cert_fingerprint', '3': 4, '4': 1, '5': 9, '9': 1, '10': 'certFingerprint', '17': true},
    {'1': 'players', '3': 5, '4': 3, '5': 9, '10': 'players'},
    {'1': 'browsers', '3': 6, '4': 3, '5': 9, '10': 'browsers'},
    {'1': 'screen_mirror_web_rtc', '3': 7, '4': 1, '5': 8, '9': 2, '10': 'screenMirrorWebRtc', '17': true},
    {'1': 'media_kinds', '3': 8, '4': 3, '5': 9, '10': 'mediaKinds'},
    {'1': 'features', '3': 9, '4': 3, '5': 9, '10': 'features'},
    {'1': 'capabilities', '3': 10, '4': 1, '5': 11, '6': '.playbridge.ReceiverCapabilities', '10': 'capabilities'},
  ],
  '8': [
    {'1': '_token'},
    {'1': '_cert_fingerprint'},
    {'1': '_screen_mirror_web_rtc'},
  ],
};

/// Descriptor for `AuthResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List authResponseDescriptor = $convert.base64Decode(
    'CgxBdXRoUmVzcG9uc2USEgoEdHlwZRgBIAEoCVIEdHlwZRIYCgdzdWNjZXNzGAIgASgIUgdzdW'
    'NjZXNzEhkKBXRva2VuGAMgASgJSABSBXRva2VuiAEBEi4KEGNlcnRfZmluZ2VycHJpbnQYBCAB'
    'KAlIAVIPY2VydEZpbmdlcnByaW50iAEBEhgKB3BsYXllcnMYBSADKAlSB3BsYXllcnMSGgoIYn'
    'Jvd3NlcnMYBiADKAlSCGJyb3dzZXJzEjYKFXNjcmVlbl9taXJyb3Jfd2ViX3J0YxgHIAEoCEgC'
    'UhJzY3JlZW5NaXJyb3JXZWJSdGOIAQESHwoLbWVkaWFfa2luZHMYCCADKAlSCm1lZGlhS2luZH'
    'MSGgoIZmVhdHVyZXMYCSADKAlSCGZlYXR1cmVzEkQKDGNhcGFiaWxpdGllcxgKIAEoCzIgLnBs'
    'YXlicmlkZ2UuUmVjZWl2ZXJDYXBhYmlsaXRpZXNSDGNhcGFiaWxpdGllc0IICgZfdG9rZW5CEw'
    'oRX2NlcnRfZmluZ2VycHJpbnRCGAoWX3NjcmVlbl9taXJyb3Jfd2ViX3J0Yw==');

@$core.Deprecated('Use pairingRequestMessageDescriptor instead')
const PairingRequestMessage$json = {
  '1': 'PairingRequestMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'device_name', '3': 2, '4': 1, '5': 9, '10': 'deviceName'},
    {'1': 'device_uuid', '3': 3, '4': 1, '5': 9, '10': 'deviceUUID'},
  ],
};

/// Descriptor for `PairingRequestMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pairingRequestMessageDescriptor = $convert.base64Decode(
    'ChVQYWlyaW5nUmVxdWVzdE1lc3NhZ2USEgoEdHlwZRgBIAEoCVIEdHlwZRIfCgtkZXZpY2Vfbm'
    'FtZRgCIAEoCVIKZGV2aWNlTmFtZRIfCgtkZXZpY2VfdXVpZBgDIAEoCVIKZGV2aWNlVVVJRA==');

@$core.Deprecated('Use pairingCommitMessageDescriptor instead')
const PairingCommitMessage$json = {
  '1': 'PairingCommitMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'commit', '3': 2, '4': 1, '5': 9, '10': 'commit'},
    {'1': 'device_name', '3': 3, '4': 1, '5': 9, '10': 'deviceName'},
    {'1': 'device_uuid', '3': 4, '4': 1, '5': 9, '10': 'deviceUUID'},
  ],
};

/// Descriptor for `PairingCommitMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pairingCommitMessageDescriptor = $convert.base64Decode(
    'ChRQYWlyaW5nQ29tbWl0TWVzc2FnZRISCgR0eXBlGAEgASgJUgR0eXBlEhYKBmNvbW1pdBgCIA'
    'EoCVIGY29tbWl0Eh8KC2RldmljZV9uYW1lGAMgASgJUgpkZXZpY2VOYW1lEh8KC2RldmljZV91'
    'dWlkGAQgASgJUgpkZXZpY2VVVUlE');

@$core.Deprecated('Use pairingChallengeMessageDescriptor instead')
const PairingChallengeMessage$json = {
  '1': 'PairingChallengeMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'tv_eph_pub', '3': 2, '4': 1, '5': 9, '10': 'tvEphPub'},
    {'1': 'nonce_t', '3': 3, '4': 1, '5': 9, '10': 'nonceT'},
  ],
};

/// Descriptor for `PairingChallengeMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pairingChallengeMessageDescriptor = $convert.base64Decode(
    'ChdQYWlyaW5nQ2hhbGxlbmdlTWVzc2FnZRISCgR0eXBlGAEgASgJUgR0eXBlEhwKCnR2X2VwaF'
    '9wdWIYAiABKAlSCHR2RXBoUHViEhcKB25vbmNlX3QYAyABKAlSBm5vbmNlVA==');

@$core.Deprecated('Use pairingRevealMessageDescriptor instead')
const PairingRevealMessage$json = {
  '1': 'PairingRevealMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'sender_eph_pub', '3': 2, '4': 1, '5': 9, '10': 'senderEphPub'},
    {'1': 'nonce_s', '3': 3, '4': 1, '5': 9, '10': 'nonceS'},
  ],
};

/// Descriptor for `PairingRevealMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pairingRevealMessageDescriptor = $convert.base64Decode(
    'ChRQYWlyaW5nUmV2ZWFsTWVzc2FnZRISCgR0eXBlGAEgASgJUgR0eXBlEiQKDnNlbmRlcl9lcG'
    'hfcHViGAIgASgJUgxzZW5kZXJFcGhQdWISFwoHbm9uY2VfcxgDIAEoCVIGbm9uY2VT');

@$core.Deprecated('Use pairingConfirmationMessageDescriptor instead')
const PairingConfirmationMessage$json = {
  '1': 'PairingConfirmationMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'mac', '3': 2, '4': 1, '5': 9, '10': 'mac'},
  ],
};

/// Descriptor for `PairingConfirmationMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pairingConfirmationMessageDescriptor = $convert.base64Decode(
    'ChpQYWlyaW5nQ29uZmlybWF0aW9uTWVzc2FnZRISCgR0eXBlGAEgASgJUgR0eXBlEhAKA21hYx'
    'gCIAEoCVIDbWFj');

@$core.Deprecated('Use pairingApprovedMessageDescriptor instead')
const PairingApprovedMessage$json = {
  '1': 'PairingApprovedMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'token', '3': 2, '4': 1, '5': 9, '10': 'token'},
    {'1': 'cert_fingerprint', '3': 3, '4': 1, '5': 9, '9': 0, '10': 'certFingerprint', '17': true},
  ],
  '8': [
    {'1': '_cert_fingerprint'},
  ],
};

/// Descriptor for `PairingApprovedMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pairingApprovedMessageDescriptor = $convert.base64Decode(
    'ChZQYWlyaW5nQXBwcm92ZWRNZXNzYWdlEhIKBHR5cGUYASABKAlSBHR5cGUSFAoFdG9rZW4YAi'
    'ABKAlSBXRva2VuEi4KEGNlcnRfZmluZ2VycHJpbnQYAyABKAlIAFIPY2VydEZpbmdlcnByaW50'
    'iAEBQhMKEV9jZXJ0X2ZpbmdlcnByaW50');

@$core.Deprecated('Use pairingDeniedMessageDescriptor instead')
const PairingDeniedMessage$json = {
  '1': 'PairingDeniedMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
  ],
};

/// Descriptor for `PairingDeniedMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pairingDeniedMessageDescriptor = $convert.base64Decode(
    'ChRQYWlyaW5nRGVuaWVkTWVzc2FnZRISCgR0eXBlGAEgASgJUgR0eXBl');

@$core.Deprecated('Use pingMessageDescriptor instead')
const PingMessage$json = {
  '1': 'PingMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
  ],
};

/// Descriptor for `PingMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pingMessageDescriptor = $convert.base64Decode(
    'CgtQaW5nTWVzc2FnZRISCgR0eXBlGAEgASgJUgR0eXBl');

@$core.Deprecated('Use pongMessageDescriptor instead')
const PongMessage$json = {
  '1': 'PongMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
  ],
};

/// Descriptor for `PongMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pongMessageDescriptor = $convert.base64Decode(
    'CgtQb25nTWVzc2FnZRISCgR0eXBlGAEgASgJUgR0eXBl');

@$core.Deprecated('Use credentialBundleDescriptor instead')
const CredentialBundle$json = {
  '1': 'CredentialBundle',
  '2': [
    {'1': 'token', '3': 1, '4': 1, '5': 9, '10': 'token'},
    {'1': 'cert_fingerprint', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'certFingerprint', '17': true},
    {'1': 'players', '3': 3, '4': 3, '5': 9, '10': 'players'},
    {'1': 'browsers', '3': 4, '4': 3, '5': 9, '10': 'browsers'},
    {'1': 'screen_mirror_web_rtc', '3': 5, '4': 1, '5': 8, '9': 1, '10': 'screenMirrorWebRtc', '17': true},
    {'1': 'media_kinds', '3': 6, '4': 3, '5': 9, '10': 'mediaKinds'},
    {'1': 'features', '3': 7, '4': 3, '5': 9, '10': 'features'},
    {'1': 'capabilities', '3': 8, '4': 1, '5': 11, '6': '.playbridge.ReceiverCapabilities', '10': 'capabilities'},
  ],
  '8': [
    {'1': '_cert_fingerprint'},
    {'1': '_screen_mirror_web_rtc'},
  ],
};

/// Descriptor for `CredentialBundle`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List credentialBundleDescriptor = $convert.base64Decode(
    'ChBDcmVkZW50aWFsQnVuZGxlEhQKBXRva2VuGAEgASgJUgV0b2tlbhIuChBjZXJ0X2Zpbmdlcn'
    'ByaW50GAIgASgJSABSD2NlcnRGaW5nZXJwcmludIgBARIYCgdwbGF5ZXJzGAMgAygJUgdwbGF5'
    'ZXJzEhoKCGJyb3dzZXJzGAQgAygJUghicm93c2VycxI2ChVzY3JlZW5fbWlycm9yX3dlYl9ydG'
    'MYBSABKAhIAVISc2NyZWVuTWlycm9yV2ViUnRjiAEBEh8KC21lZGlhX2tpbmRzGAYgAygJUgpt'
    'ZWRpYUtpbmRzEhoKCGZlYXR1cmVzGAcgAygJUghmZWF0dXJlcxJECgxjYXBhYmlsaXRpZXMYCC'
    'ABKAsyIC5wbGF5YnJpZGdlLlJlY2VpdmVyQ2FwYWJpbGl0aWVzUgxjYXBhYmlsaXRpZXNCEwoR'
    'X2NlcnRfZmluZ2VycHJpbnRCGAoWX3NjcmVlbl9taXJyb3Jfd2ViX3J0Yw==');

@$core.Deprecated('Use receiverCapabilitiesDescriptor instead')
const ReceiverCapabilities$json = {
  '1': 'ReceiverCapabilities',
  '2': [
    {'1': 'version', '3': 1, '4': 1, '5': 13, '10': 'version'},
    {'1': 'surfaces', '3': 2, '4': 3, '5': 11, '6': '.playbridge.ReceiverCapabilities.SurfacesEntry', '10': 'surfaces'},
    {'1': 'volume', '3': 3, '4': 1, '5': 11, '6': '.playbridge.ReceiverVolumeCapabilities', '10': 'volume'},
    {'1': 'host', '3': 4, '4': 1, '5': 11, '6': '.playbridge.ReceiverHostInfo', '10': 'host'},
    {'1': 'companion_hints', '3': 5, '4': 3, '5': 9, '10': 'companionHints'},
  ],
  '3': [ReceiverCapabilities_SurfacesEntry$json],
};

@$core.Deprecated('Use receiverCapabilitiesDescriptor instead')
const ReceiverCapabilities_SurfacesEntry$json = {
  '1': 'SurfacesEntry',
  '2': [
    {'1': 'key', '3': 1, '4': 1, '5': 9, '10': 'key'},
    {'1': 'value', '3': 2, '4': 1, '5': 11, '6': '.playbridge.ReceiverSurfaceCapabilities', '10': 'value'},
  ],
  '7': {'7': true},
};

/// Descriptor for `ReceiverCapabilities`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List receiverCapabilitiesDescriptor = $convert.base64Decode(
    'ChRSZWNlaXZlckNhcGFiaWxpdGllcxIYCgd2ZXJzaW9uGAEgASgNUgd2ZXJzaW9uEkoKCHN1cm'
    'ZhY2VzGAIgAygLMi4ucGxheWJyaWRnZS5SZWNlaXZlckNhcGFiaWxpdGllcy5TdXJmYWNlc0Vu'
    'dHJ5UghzdXJmYWNlcxI+CgZ2b2x1bWUYAyABKAsyJi5wbGF5YnJpZGdlLlJlY2VpdmVyVm9sdW'
    '1lQ2FwYWJpbGl0aWVzUgZ2b2x1bWUSMAoEaG9zdBgEIAEoCzIcLnBsYXlicmlkZ2UuUmVjZWl2'
    'ZXJIb3N0SW5mb1IEaG9zdBInCg9jb21wYW5pb25faGludHMYBSADKAlSDmNvbXBhbmlvbkhpbn'
    'RzGmQKDVN1cmZhY2VzRW50cnkSEAoDa2V5GAEgASgJUgNrZXkSPQoFdmFsdWUYAiABKAsyJy5w'
    'bGF5YnJpZGdlLlJlY2VpdmVyU3VyZmFjZUNhcGFiaWxpdGllc1IFdmFsdWU6AjgB');

@$core.Deprecated('Use receiverSurfaceCapabilitiesDescriptor instead')
const ReceiverSurfaceCapabilities$json = {
  '1': 'ReceiverSurfaceCapabilities',
  '2': [
    {'1': 'engines', '3': 1, '4': 3, '5': 11, '6': '.playbridge.ReceiverSurfaceCapabilities.EnginesEntry', '10': 'engines'},
  ],
  '3': [ReceiverSurfaceCapabilities_EnginesEntry$json],
};

@$core.Deprecated('Use receiverSurfaceCapabilitiesDescriptor instead')
const ReceiverSurfaceCapabilities_EnginesEntry$json = {
  '1': 'EnginesEntry',
  '2': [
    {'1': 'key', '3': 1, '4': 1, '5': 9, '10': 'key'},
    {'1': 'value', '3': 2, '4': 1, '5': 11, '6': '.playbridge.ReceiverEngineCapabilities', '10': 'value'},
  ],
  '7': {'7': true},
};

/// Descriptor for `ReceiverSurfaceCapabilities`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List receiverSurfaceCapabilitiesDescriptor = $convert.base64Decode(
    'ChtSZWNlaXZlclN1cmZhY2VDYXBhYmlsaXRpZXMSTgoHZW5naW5lcxgBIAMoCzI0LnBsYXlicm'
    'lkZ2UuUmVjZWl2ZXJTdXJmYWNlQ2FwYWJpbGl0aWVzLkVuZ2luZXNFbnRyeVIHZW5naW5lcxpi'
    'CgxFbmdpbmVzRW50cnkSEAoDa2V5GAEgASgJUgNrZXkSPAoFdmFsdWUYAiABKAsyJi5wbGF5Yn'
    'JpZGdlLlJlY2VpdmVyRW5naW5lQ2FwYWJpbGl0aWVzUgV2YWx1ZToCOAE=');

@$core.Deprecated('Use receiverEngineCapabilitiesDescriptor instead')
const ReceiverEngineCapabilities$json = {
  '1': 'ReceiverEngineCapabilities',
  '2': [
    {'1': 'transport', '3': 1, '4': 3, '5': 9, '10': 'transport'},
    {'1': 'keys', '3': 2, '4': 3, '5': 9, '10': 'keys'},
    {'1': 'pointer', '3': 3, '4': 3, '5': 9, '10': 'pointer'},
    {'1': 'image_transforms', '3': 4, '4': 3, '5': 9, '10': 'imageTransforms'},
    {'1': 'text', '3': 5, '4': 3, '5': 9, '10': 'text'},
    {'1': 'settings', '3': 6, '4': 3, '5': 9, '10': 'settings'},
    {'1': 'tracks', '3': 7, '4': 3, '5': 9, '10': 'tracks'},
    {'1': 'queue', '3': 8, '4': 3, '5': 9, '10': 'queue'},
    {'1': 'browser', '3': 9, '4': 3, '5': 9, '10': 'browser'},
    {'1': 'reporting', '3': 10, '4': 3, '5': 9, '10': 'reporting'},
  ],
};

/// Descriptor for `ReceiverEngineCapabilities`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List receiverEngineCapabilitiesDescriptor = $convert.base64Decode(
    'ChpSZWNlaXZlckVuZ2luZUNhcGFiaWxpdGllcxIcCgl0cmFuc3BvcnQYASADKAlSCXRyYW5zcG'
    '9ydBISCgRrZXlzGAIgAygJUgRrZXlzEhgKB3BvaW50ZXIYAyADKAlSB3BvaW50ZXISKQoQaW1h'
    'Z2VfdHJhbnNmb3JtcxgEIAMoCVIPaW1hZ2VUcmFuc2Zvcm1zEhIKBHRleHQYBSADKAlSBHRleH'
    'QSGgoIc2V0dGluZ3MYBiADKAlSCHNldHRpbmdzEhYKBnRyYWNrcxgHIAMoCVIGdHJhY2tzEhQK'
    'BXF1ZXVlGAggAygJUgVxdWV1ZRIYCgdicm93c2VyGAkgAygJUgdicm93c2VyEhwKCXJlcG9ydG'
    'luZxgKIAMoCVIJcmVwb3J0aW5n');

@$core.Deprecated('Use receiverVolumeCapabilitiesDescriptor instead')
const ReceiverVolumeCapabilities$json = {
  '1': 'ReceiverVolumeCapabilities',
  '2': [
    {'1': 'scope', '3': 1, '4': 1, '5': 9, '10': 'scope'},
    {'1': 'operations', '3': 2, '4': 3, '5': 9, '10': 'operations'},
    {'1': 'step', '3': 3, '4': 1, '5': 1, '9': 0, '10': 'step', '17': true},
    {'1': 'fallback_scope', '3': 4, '4': 1, '5': 9, '9': 1, '10': 'fallbackScope', '17': true},
  ],
  '8': [
    {'1': '_step'},
    {'1': '_fallback_scope'},
  ],
};

/// Descriptor for `ReceiverVolumeCapabilities`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List receiverVolumeCapabilitiesDescriptor = $convert.base64Decode(
    'ChpSZWNlaXZlclZvbHVtZUNhcGFiaWxpdGllcxIUCgVzY29wZRgBIAEoCVIFc2NvcGUSHgoKb3'
    'BlcmF0aW9ucxgCIAMoCVIKb3BlcmF0aW9ucxIXCgRzdGVwGAMgASgBSABSBHN0ZXCIAQESKgoO'
    'ZmFsbGJhY2tfc2NvcGUYBCABKAlIAVINZmFsbGJhY2tTY29wZYgBAUIHCgVfc3RlcEIRCg9fZm'
    'FsbGJhY2tfc2NvcGU=');

@$core.Deprecated('Use receiverHostInfoDescriptor instead')
const ReceiverHostInfo$json = {
  '1': 'ReceiverHostInfo',
  '2': [
    {'1': 'os_family', '3': 1, '4': 1, '5': 9, '9': 0, '10': 'osFamily', '17': true},
    {'1': 'device_class', '3': 2, '4': 1, '5': 9, '9': 1, '10': 'deviceClass', '17': true},
  ],
  '8': [
    {'1': '_os_family'},
    {'1': '_device_class'},
  ],
};

/// Descriptor for `ReceiverHostInfo`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List receiverHostInfoDescriptor = $convert.base64Decode(
    'ChBSZWNlaXZlckhvc3RJbmZvEiAKCW9zX2ZhbWlseRgBIAEoCUgAUghvc0ZhbWlseYgBARImCg'
    'xkZXZpY2VfY2xhc3MYAiABKAlIAVILZGV2aWNlQ2xhc3OIAQFCDAoKX29zX2ZhbWlseUIPCg1f'
    'ZGV2aWNlX2NsYXNz');

@$core.Deprecated('Use volumePayloadDescriptor instead')
const VolumePayload$json = {
  '1': 'VolumePayload',
  '2': [
    {'1': 'scope', '3': 1, '4': 1, '5': 9, '10': 'scope'},
    {'1': 'level', '3': 2, '4': 1, '5': 1, '9': 0, '10': 'level', '17': true},
  ],
  '8': [
    {'1': '_level'},
  ],
};

/// Descriptor for `VolumePayload`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List volumePayloadDescriptor = $convert.base64Decode(
    'Cg1Wb2x1bWVQYXlsb2FkEhQKBXNjb3BlGAEgASgJUgVzY29wZRIZCgVsZXZlbBgCIAEoAUgAUg'
    'VsZXZlbIgBAUIICgZfbGV2ZWw=');

@$core.Deprecated('Use volumeStateMessageDescriptor instead')
const VolumeStateMessage$json = {
  '1': 'VolumeStateMessage',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'scope', '3': 2, '4': 1, '5': 9, '10': 'scope'},
    {'1': 'level', '3': 3, '4': 1, '5': 1, '9': 0, '10': 'level', '17': true},
    {'1': 'muted', '3': 4, '4': 1, '5': 8, '9': 1, '10': 'muted', '17': true},
  ],
  '8': [
    {'1': '_level'},
    {'1': '_muted'},
  ],
};

/// Descriptor for `VolumeStateMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List volumeStateMessageDescriptor = $convert.base64Decode(
    'ChJWb2x1bWVTdGF0ZU1lc3NhZ2USEgoEdHlwZRgBIAEoCVIEdHlwZRIUCgVzY29wZRgCIAEoCV'
    'IFc2NvcGUSGQoFbGV2ZWwYAyABKAFIAFIFbGV2ZWyIAQESGQoFbXV0ZWQYBCABKAhIAVIFbXV0'
    'ZWSIAQFCCAoGX2xldmVsQggKBl9tdXRlZA==');

@$core.Deprecated('Use receiverCapabilitiesFrameDescriptor instead')
const ReceiverCapabilitiesFrame$json = {
  '1': 'ReceiverCapabilitiesFrame',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'revision', '3': 2, '4': 1, '5': 4, '10': 'revision'},
    {'1': 'capabilities', '3': 3, '4': 1, '5': 11, '6': '.playbridge.ReceiverCapabilities', '10': 'capabilities'},
  ],
};

/// Descriptor for `ReceiverCapabilitiesFrame`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List receiverCapabilitiesFrameDescriptor = $convert.base64Decode(
    'ChlSZWNlaXZlckNhcGFiaWxpdGllc0ZyYW1lEhIKBHR5cGUYASABKAlSBHR5cGUSGgoIcmV2aX'
    'Npb24YAiABKARSCHJldmlzaW9uEkQKDGNhcGFiaWxpdGllcxgDIAEoCzIgLnBsYXlicmlkZ2Uu'
    'UmVjZWl2ZXJDYXBhYmlsaXRpZXNSDGNhcGFiaWxpdGllcw==');

