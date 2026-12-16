# App::FeedDeduplicator

A Perl application to aggregate, deduplicate, and republish web feeds. 

## Features

- Parses multiple feed URLs from a config file
- Detects duplicates (via canonical links or titles)
- Outputs a clean Atom, RSS, or JSON feed

## Usage

```sh
feed-deduplicator [config.json]
```

Will also look in the `FEED_DEDUP_CONFIG` env variable or `~/.feed-deduplicator/config.json` by default.

## Entry limits

Set `max_entries_per_feed` to limit each feed, and optionally set
`max_entries` on an individual feed to override that default:

```json
{
  "output_format": "Atom",
  "max_entries": 10,
  "max_entries_per_feed": 3,
  "feeds": [{
    "name": "Example",
    "feed": "https://example.com/feed",
    "max_entries": 2
  }]
}
```

Per-feed limits are optional non-negative integers; zero excludes the feed.
After deduplication, the most recent entries are kept within each feed's
limit, then the overall `max_entries` limit is applied (default 10).
Without a per-feed limit, a feed can contribute any number of entries.
