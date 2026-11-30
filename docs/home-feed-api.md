# Tidal's Home Feed: Mixes, Recently Played and Recommendations

Findings from probing Tidal's endpoints for the personal home page (November 2026) with the library's login, read-only. They are the background for showing Daily Discovery, New Arrivals and recently played in an app, and for reporting plays to Tidal.

## Where the mixes are

| Endpoint | Has |
|---|---|
| `GET v1/pages/my_collection_my_mixes` | My Mix 1–8 only (`DAILY_MIX`). This is what `Session.mixes()` loads |
| `GET v1/pages/for_you?countryCode=&deviceType=DESKTOP&locale=` | `MIX_LIST` modules: My Daily Discovery (`DISCOVERY_MIX`) and My New Arrivals (`NEW_RELEASE_MIX`), My Mix 1–6, "Radio stations for you" (`ARTIST_MIX`), plus an `ALBUM_LIST` "Because you listened to …" |
| `GET v1/pages/home` | Editorial content only (hits, new albums, editors' playlists), nothing personal |
| `GET v2/home/feed/static` | The whole personal home page, see below |

The items of v1's `MIX_LIST` modules have the shape of `MixesItem`, but `MixType` only knows `MIX_HEADER`, `DAILY_MIX`, `VIDEO_DAILY_MIX` and `DISCOVERY_MIX`. `NEW_RELEASE_MIX`, `ARTIST_MIX` and `TRACK_MIX` fail to decode, so `MixType` needs these cases, or a fallback for unknown ones, before `pages/for_you` can be decoded.

## v2 home feed (`api.tidal.com/v2/home/feed/static`)

`GET https://api.tidal.com/v2/home/feed/static?countryCode=DE&locale=en_US&deviceType=BROWSER&platform=WEB`

- **It needs the header `x-tidal-client-version`.** Without it, every combination of parameters answers `400` with `subStatus 1002`. Its value isn't checked: `1`, `2025.10.29` and `2.150.0` all work.
- `deviceType`/`platform`: `BROWSER`/`WEB` and `PHONE`/`ANDROID` both work. `timeOffset` (`%2B01%3A00`) is optional.
- The response has `header.vibes` (For you `STATIC`, Staff Picks `EDITORIAL`, Uploads `UPLOADS`), `items` with the modules, and `page.cursor` for the next modules.
- Each module has `type`, `moduleId`, `title`, `viewAll` (a path like `home/pages/CONTINUE_LISTEN_TO/view-all`) and `items`. Each item is `{type, data, …}` with `type` `ALBUM`, `TRACK`, `PLAYLIST`, `ARTIST` or `MIX`.
- The module `type` depends on the client version: the same module is `HORIZONTAL_LIST` for one version and `COMPACT_GRID_CARD`, `TRACK_LIST` or `VERTICAL_LIST_CARD` for another. Pick modules by `moduleId`, not by `type`. Android gets fewer items per module.

Modules for the library's login:

| `moduleId` | Title | Items |
|---|---|---|
| `CONTINUE_LISTEN_TO` | Recently played | Albums, tracks and playlists, newest first |
| `DAILY_MIXES` | Custom mixes | My Daily Discovery, My Mix 1–8, My New Arrivals |
| – | Shortcuts (`SHORTCUT_LIST`) | Albums |
| – | Because you listened to, Because you liked (`HORIZONTAL_LIST_WITH_CONTEXT`) | Albums |
| – | Suggested new albums for you, Recommended new tracks, User playlists you'll love | Albums, tracks, playlists |
| – | Personal radio stations | Mixes (`TRACK_MIX`, `ARTIST_MIX`) |
| – | "<genre> & more" | Artists, albums and playlists mixed |

`GET v2/home/pages/{moduleId}/view-all?countryCode=&locale=&deviceType=BROWSER&platform=WEB` with the same header returns one module in full: `title`, `itemLayout`, `filters` and `items`. For recently played it returns 15 items, against 6–10 in the feed. `limit` had no effect.

### Item shapes

- **Albums and tracks** have v1's fields (`id`, `title`, `artists`, `cover`, `audioQuality`, `mediaMetadata`, …) plus a few more, so the existing `Album` and `Track` should decode them. Album items also have `following` and `latestRelease` beside `data`.
- **Mixes don't have v1's shape:** the title is in `titleTextInfo.text`, the subtitle in `subtitleTextInfo`, the images in `mixImages`/`detailMixImages` (`[{size, url, width, height}]`), the kind in `type` (`DISCOVERY_MIX`, …). There are also `sortType`, `updated` (milliseconds) and `isStableId`. The `id` is the same mix ID that `pages/mix?mixId=` plays, so `Session.mixPlaylistTracks(mixId:)` works for them.

## Recently played reflects only reported plays

`CONTINUE_LISTEN_TO` lists what was played in Tidal's own apps. Fetching a stream doesn't count as a play: the official apps report each play as an event, and a client that doesn't won't show up there. Reported by other clients (Seaglass, High Tide 1.7.0, the open python-tidal PR #415), not yet tested with this library:

- `POST https://ec.tidal.com/api/event-batch` with the bearer token, as `application/x-www-form-urlencoded` in the format of SQS `SendMessageBatch`: up to 10 `SendMessageBatchRequestEntry.<n>.Id`/`.MessageBody`/`.MessageAttribute.*` entries. The answer is SQS-style XML, listing the accepted entries in `SendMessageBatchResultEntry` and malformed ones in `BatchResultErrorEntry`.
- The event is group `play_log`, name `playback_session`, version 2, with `playbackSessionId`, start and end timestamps and positions, `productType` `TRACK`, the product IDs, audio mode and quality, `sourceType`/`sourceId` (album, playlist, …) and `actions` (`PLAYBACK_START`/`PLAYBACK_STOP`).
- The `playbackSessionId` has to be sent as the header `x-tidal-streamingsessionid` when fetching `playbackinfopostpaywall`, which the library doesn't do yet.
- An accepted event only means the collector took it. Whether the play counts shows only once it appears in recently played.

## Other endpoints looked at

- `GET v1/users/{userId}/activity` lists favorites being added (`activityType` `ADDED_TO_FAVORITES`, `UPDATED`), with `time`, not plays.
- `GET v2/my-activity/home?currentZonedDateTime=…` with the same header has listening statistics: the top artists with their number of streams, per month. Not a history of plays.
- `GET openapi.tidal.com/v2/userRecommendations/me` and `…/{userId}` answer `404`.
