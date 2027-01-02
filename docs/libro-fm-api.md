# Libro.fm API

The private API that Libro.fm's own apps use. It has no public documentation and can
change without notice. Everything here was seen in the API's own answers in December
2026.

## Requests

The base URL is `https://libro.fm`. Bodies and answers are JSON.

| Request | Use |
|---|---|
| [`POST /oauth/token`](#sign-in) | Get an access token |
| [`GET /oauth/token/info`](#token-info) | Get the account ID |
| [`POST /oauth/revoke`](#sign-out) | Revoke an access token |
| [`GET /api/v12/library`](#library) | List books with their positions and bookmarks |
| [`GET /api/v12/users/metadata/by_isbn/{isbn}`](#state-of-one-book) | Get the position and bookmarks of one book |
| [`POST /api/v12/library/sync_library`](#save-positions) | Save positions, and mark books as finished |
| [`GET /api/v12/download-manifest`](#mp3-download) | Get MP3 or M4B links, and tracks |
| [`GET /api/v12/audiobooks/{isbn}/packaged_m4b`](#m4b-download) | Get an M4B link |
| [`GET /api/v12/explore/wishlist`](#wishlist) | List the books on the wishlist |
| [`GET /api/v12/explore/audiobook_details/{isbn}`](#store-details) | Get the store's details of any book |

### Versions

The version is that of the whole API, not of one request. Everything here is version 12. On
2027-01-01, 13 was the newest that answers, and older ones did too, back to 9 or 10 for
downloads.

Version 13 has no bookmarks. They are in none of its answers below, and no other request for
them was found. New ones from Libro.fm's own app were in version 12 within two minutes.
These are different too:

- It has audiobooks and others in the same lists, and `book_type` says what each one is. All
  that was seen were `Audiobook`.
- The library has `items` instead of `audiobooks`. The wishlist has `item_collection` with
  `items` instead of `audiobook_collection` with `audiobooks`.
- `user_metadata` has `track_index` and `track_seconds` in an object `audiobook`. A client
  that doesn't know this takes every book for never played. `position_changed_at` is new, and
  often null for books that have a `changed_at`.
- Store details are `explore/book_details/{isbn}`, with `book` and `related_items` instead of
  `audiobook` and `related_audiobooks`.
- A book has `language` and `language_display` instead of `audio_language` and
  `audio_language_display` in `audiobook_info`, which has `abridged` instead.
  `content_protection` is new, such as `{"scheme": "none", "label": "DRM-free"}`.
- Downloads are the same. What saving positions takes wasn't tried.

To see what is different in another version for a real account, run `compare_versions.dart`
from [below](#checking-the-api).

### Headers

| Header | Value |
|---|---|
| `Authorization` | `Bearer <access_token>`. Not needed for `/oauth/token`, `/oauth/revoke`, and store details |
| `X-LibroFm-AppVer` | A version of Libro.fm's Android app, such as `7.38.2`. Without it, sign-in is blocked, and store details are a 404 for every book |
| `User-Agent` | Doesn't have to be that of Libro.fm's app |

### Data types

- ISBNs are numbers, not strings.
- Times are ISO 8601 in UTC with three decimals, such as `2026-01-31T12:00:00.000Z`. The
  exception is `created_at` in `/oauth` answers, which is in Unix seconds.

## Accounts

Authentication is OAuth 2, served by
[Doorkeeper](https://github.com/doorkeeper-gem/doorkeeper).

### Sign in

`POST /oauth/token`

```json
{"grant_type": "password", "username": "listener@example.com", "password": "…"}
```

```json
{"access_token": "…", "token_type": "bearer", "created_at": 1798316053}
```

Tokens have no expiry date, and there is no refresh token.

### Token info

`GET /oauth/token/info`

```json
{
  "resource_owner_id": 123456,
  "scope": [],
  "expires_in": null,
  "application": {"uid": null},
  "created_at": 1798316053
}
```

`resource_owner_id` is the account ID.

### Sign out

`POST /oauth/revoke`

```json
{"token": "…"}
```

The answer is `{}`, also for a token that doesn't exist. A revoked token is refused with
a 401 right away.

## Library

`GET /api/v12/library?page=1`

```json
{
  "page": 1,
  "total_pages": 1,
  "audiobooks": [],
  "ebooks": [],
  "pending_preorders": {"total_count": 0, "cover_urls": []},
  "tags": []
}
```

Pages count from 1 and hold at least 76 books. The most recently added book is first.

### Book

| Field | Type | Notes |
|---|---|---|
| `id` | integer | |
| `isbn` | integer | Identifies the book in every other request |
| `title` | string | |
| `subtitle` | string or null | |
| `authors` | list of strings | |
| `series` | string or null | Can be empty |
| `series_num` | integer or null | Can be null for books that have a series |
| `description` | string | HTML |
| `publisher` | string | |
| `publication_date` | time | |
| `genres` | list | `{"id": 42, "name": "Essays", "html_name": "essays"}` |
| `abridged` | boolean | |
| `cover_url` | string | Has no scheme: `//covers.libro.fm/<isbn>_1120.jpg` |
| `created_at`, `updated_at` | time | Of the catalog entry |
| `lead` | null | |
| `recommendations` | list | Bookseller reviews, in a different order in every answer |
| `catalog_info` | object | Booleans `bookseller_pick`, `new_release`, and `coming_soon` |
| `audiobook_info` | object | [Audio](#audio) |
| `user_metadata` | object | [Listener state](#listener-state) |

### Audio

`audiobook_info`:

| Field | Type | Notes |
|---|---|---|
| `narrators` | list of strings | |
| `duration` | integer | Seconds |
| `size_bytes` | integer | Size of all MP3 zips together |
| `track_count` | integer | |
| `parts_count` | integer | Number of MP3 zips |
| `version_num` | integer | Version of the audio, also in the download links |
| `tracks_updated_at` | time | |
| `audio_language` | string | Such as `eng` |
| `audio_language_display` | string | Such as `English` |
| `ai_narrated` | boolean | |
| `pdf_extras` | list | `{"filename": "….pdf", "size_bytes": 256114}` |

### Listener state

`user_metadata`:

| Field | Type | Notes |
|---|---|---|
| `track_index` | integer or null | Counts from 0. Null until the book is played |
| `track_seconds` | number | Seconds since the start of the track, with up to three decimals |
| `last_touched_at` | time | When it was last played or finished. Until then, about when it was added |
| `changed_at` | time or null | When the state last changed. Null until the book is played |
| `finished` | boolean | |
| `hidden` | boolean | Whether the book is [archived](#archived-books). Independent of `finished` |
| `added_at` | time | |
| `bookmarks` | list | [Bookmarks](#bookmarks) |
| `tags` | list | |

`track_index` can be larger than the number of tracks. A book at `version_num` 8 had 48
tracks and a `track_index` of 128.

Marking a book as finished in Libro.fm's app sets `finished`, `last_touched_at`, and
`changed_at`. It keeps the position, and doesn't hide the book.

### Archived books

Libro.fm's apps can archive a book.
[Its help](https://support.libro.fm/support/solutions/articles/48001183071-how-do-i-delete-an-audiobook-)
says that this hides it from the library, except for a page of its own. That is `hidden`:
the books that have it are the ones that Libro.fm's app shows as archived.

### Bookmarks

```json
{
  "uuid": "00000000-0000-4000-8000-000000000000",
  "track_index": 6,
  "track_seconds": 7.0,
  "note": "",
  "created_at": "2026-01-31T12:00:00.000Z",
  "changed_at": "2026-01-31T12:00:01.000Z"
}
```

### State of one book

`GET /api/v12/users/metadata/by_isbn/{isbn}`

```json
{"user_metadata": {}}
```

`user_metadata` has the same fields as [in the library](#listener-state).

## Wishlist

`GET /api/v12/explore/wishlist?page=1`

```json
{
  "user_info": {"signed_in": true, "credits": 1},
  "audiobook_collection": {
    "audiobooks": [
      {
        "title": "A Title",
        "isbn": 9780000000000,
        "authors": ["An Author"],
        "cover_url": "//covers.libro.fm/9780000000000_1120.jpg",
        "catalog_info": {"bookseller_pick": false, "new_release": false, "coming_soon": false},
        "audiobook_info": {"narrators": ["A Narrator"]}
      }
    ],
    "page": 1,
    "total_pages": 1
  }
}
```

The books only have these fields of [those in the library](#book). Nothing says which
series they are in, how long they are, or what they cost.

`POST` and `DELETE /api/v12/explore/wishlist/{isbn}` exist, and likely add and remove a
book. They were only tried without a login, which is a 401.

## Save positions

`POST /api/v12/library/sync_library`

```json
{
  "audiobooks": [
    {
      "isbn": 9780000000000,
      "track_index": 1,
      "track_seconds": 12.345,
      "last_touched_at": "2026-01-31T12:00:00.000Z",
      "changed_at": "2026-01-31T12:00:00.000Z",
      "hide": false,
      "finished": null
    }
  ]
}
```

```json
{"updated_isbns": [9780000000000]}
```

| Field | Notes |
|---|---|
| `track_index`, `track_seconds` | Stored exactly as sent |
| `last_touched_at` | Stored as sent, even when older than the stored one |
| `changed_at` | Decides whether the update is accepted |
| `hide` | The new `hidden`. Send the current one to keep it |
| `finished` | The string `"true"` or `"false"`, or null to leave it as it is |

- An update with an older `changed_at` than the stored one is ignored completely. The
  answer is still a 200, but without the ISBN in `updated_isbns`.
- The library has the new position about a second later.
- **`finished` has to be a string**, although the library has a boolean. The boolean
  `true` is accepted, but makes the book unfinished. The boolean `false` does nothing.
- Bookmarks are not affected.

## Downloads

The links are on `assets.libro.fm`, and have a query string.

### MP3 download

`GET /api/v12/download-manifest?isbn=9780000000000`

The parts are zips. With `&format=m4b`, there is one part instead, which is the M4B file.
Its size differs from `size_bytes` in the library, which is that of the zips.

```json
{
  "isbn": 9780000000000,
  "version": 1,
  "expires_at": "2026-01-31T12:45:00.000Z",
  "size_bytes": 336531657,
  "parts": [
    {
      "url": "https://assets.libro.fm/9780000000000/v1/Title+(1+of+2).zip?…",
      "size_bytes": 197249911
    }
  ],
  "tracks": [
    {
      "number": 1,
      "length_sec": 9,
      "length_msec": 8916,
      "chapter_title": null,
      "created_at": "2026-01-31T12:00:00.000Z",
      "updated_at": "2026-01-31T12:00:00.000Z"
    }
  ]
}
```

- `expires_at` is 45 minutes after the request.
- `number` counts from 1, so track `number` 1 is `track_index` 0.
- `chapter_title` is null for every track of about half of the books. Books have titles
  for all of their tracks, or for none.
- `length_sec` is rounded. `length_msec` has milliseconds for nearly all books, and is
  `length_sec` times 1000 for the others.

### M4B download

`GET /api/v12/audiobooks/{isbn}/packaged_m4b`

```json
{"m4b_url": "https://assets.libro.fm/9780000000000/v1/Title.m4b?…"}
```

The [manifest](#mp3-download) with `format=m4b` also has an M4B link, along with the size
and when the link expires.

## Store details

`GET /api/v12/explore/audiobook_details/{isbn}`

```json
{
  "user_info": {"signed_in": false},
  "data": {
    "audiobook": {},
    "sample_url": "…",
    "playlists": [],
    "related_audiobooks": [],
    "purchase_info": {"owned": false, "requires_drm": false},
    "gift_info": {}
  }
}
```

`audiobook` has the same fields as [in the library](#book), except for `user_metadata`.

For an ISBN that Libro.fm doesn't have, the answer is a 404 where `audiobook` and the
others are null.

`purchase_info` has more fields, such as:

| Field | Type | Notes |
|---|---|---|
| `purchase_available`, `for_sale` | boolean | |
| `preorder_available` | boolean | |
| `price` | string | Such as `22.5`, without a currency |
| `publication_date` | string | Such as `February 20, 2018` |
| `credit_restricted` | boolean | |

### Pages for the browser

- `https://libro.fm/audiobooks/{isbn}` is the page of a book.
- `https://libro.fm/search?q={text}` finds books by title and author.

These refuse scripts, so only open them in a browser.

## Errors

| Cause | Status | `server` | `www-authenticate` | Body |
|---|---|---|---|---|
| Wrong email or password | 401 | `nginx` | `error="invalid_grant"` | `{"status_code":401,"status":"unauthorized"}` |
| Unsupported grant type | 401 | `nginx` | `error="unsupported_grant_type"` | `{"status_code":401,"status":"unauthorized"}` |
| Invalid token | 401 | `nginx` | `error="invalid_token"` | `{"error":"Not authorized."}` |
| API version that doesn't exist | 404 | `nginx` | None | `{}` |
| Sign-in without `X-LibroFm-AppVer` | 401 | `awselb/2.0` | None | Empty |

The last one comes from the load balancer, before the request reaches the API. Only the
`server` header and the empty body tell it apart from a rejected login.

## Checking the API

These scripts ask for an account, and save the answers in `tmp/librofm`, without tokens
and link signatures. Git ignores that folder.
`save_answers.dart` saves every known GET request in the home folder instead, to keep them.
The answers have the listener's books, bookmarks, and account ID.

```sh
cd packages/librofm
dart run tool/check_account.dart            # changes nothing
dart run tool/compare_versions.dart         # changes nothing
dart run tool/save_answers.dart             # changes nothing, saves in ~/librofm-answers
dart run tool/check_positions.dart "Title"  # moves a book's position and puts it back
```
