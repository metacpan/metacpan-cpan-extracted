# WebService::IGamingTools

WebService::IGamingTools is a Perl interface to the [iGaming Tools](https://i-gaming.tools/) data API.

The API answers in JSON about the slot game market. To build a slot record, iGaming Tools
loads the game's live demo and reads the numbers shown on screen with OCR. The record then
holds each RTP setting, the volatility, the maximum win, the bet range, the bonus buy options,
the game features and the themes. Separate endpoints return game studios and their licence
numbers, gambling regulators, and industry news from studio and regulator websites.
The service is a data publisher and not a casino: there is no real-money play and no bets are taken.

This distribution wraps the six read-only calls and returns decoded JSON as plain Perl
hashes and arrays. It runs on Perl 5.14 or later and uses only modules that ship with
Perl (`HTTP::Tiny`, `JSON::PP`, `Carp`), plus `IO::Socket::SSL` and `Net::SSLeay` for HTTPS.
`URI::Escape` is used when installed.

## Install

```sh
cpanm WebService::IGamingTools
```

From a checkout:

```sh
perl Makefile.PL && make && make test && make install
```

## Get a free API key

1. Sign up at [i-gaming.tools](https://i-gaming.tools/).
2. Confirm your email address.
3. Create a key on your [account page](https://i-gaming.tools/account/).

## Quick start

```perl
use strict;
use warnings;
use WebService::IGamingTools;

my $igt = WebService::IGamingTools->new( api_key => $ENV{IGT_API_KEY} );

my $page = $igt->search_slots(
    provider      => 'pragmatic-play',
    has_bonus_buy => 1,
    rtp_min       => 96,
    page_size     => 20,
);
print "$_->{slug}\t$_->{name}\n" for @{ $page->{results} };

if ( @{ $page->{results} } ) {
    my $slot = $igt->get_slot( $page->{results}[0]{slug} );
    print "$_->{variant}: $_->{rtp}\n" for @{ $slot->{rtp_variants} || [] };
}
```

## Methods

| Method | Endpoint | Parameters |
|---|---|---|
| `search_slots(%params)` | `GET /slots/` | `search`, `provider`, `game_category`, `volatility`, `mechanic`, `has_bonus_buy`, `rtp_min`, `rtp_max`, `released_after`, `released_before`, `ordering`, `page_size`, `cursor` |
| `get_slot($slug)` | `GET /slots/{slug}/` | |
| `list_providers(%params)` | `GET /providers/` | `search`, `country`, `page_size`, `cursor` |
| `get_provider($slug)` | `GET /providers/{slug}/` | |
| `list_regulators(%params)` | `GET /regulators/` | `search`, `country`, `page_size`, `cursor` |
| `list_news(%params)` | `GET /news/` | `brand_slug`, `language`, `published_after`, `published_before`, `page_size`, `cursor` |

Allowed values for each parameter are listed in the
[API documentation](https://i-gaming.tools/docs/).

- Parameters may be given as pairs or as one hash reference.
- `undef` and `''` values are left out of the request.
- Booleans (`JSON::PP::true`, `\1`, `\0`, and Perl 5.36+ built-in booleans) are sent as
  `true`/`false`; `has_bonus_buy` also accepts any plain true or false value.
- An unknown parameter name dies before a request is sent.
- `get_slot` returns the slot record itself (the `data` part of the detail answer).

### Pagination

List methods return `{ results => [...], next_cursor => $cursor }`. Pass `next_cursor`
back as `cursor`, with the same filters, for the next page; it is `undef` on the last one.

```perl
my %params = ( country => 'Malta', page_size => 100 );
while (1) {
    my $page = $igt->list_providers(%params);
    print "$_->{name}\n" for @{ $page->{results} };
    last unless defined $page->{next_cursor};
    $params{cursor} = $page->{next_cursor};
}
```

### Errors

HTTP error answers, network failures, answers that are not a JSON object, and calls
made without a key die with a `WebService::IGamingTools::Error` object. It stringifies
to its message and has `status` (0 when there is no HTTP status), `detail`, `code`
and `field_errors`, as the API sends them:

```perl
use Scalar::Util qw(blessed);

my $slot = eval { $igt->get_slot('no-such-slot') };
if ( blessed $@ && $@->isa('WebService::IGamingTools::Error') ) {
    warn $@->status, ' ', ( $@->code // '' ), ' ', $@->detail, "\n";
}
```

A bad slug (empty, `.`, `..`, or containing `/`) or an unknown parameter dies with a
plain message before any request is made.

### Configuration

```perl
my $igt = WebService::IGamingTools->new(
    api_key  => $ENV{IGT_API_KEY},
    base_url => 'https://i-gaming.tools/api/v1',   # default
    timeout  => 30,                                # seconds, default
    http     => HTTP::Tiny->new( proxy => $proxy ),   # any object with HTTP::Tiny's get()
);
```

## Tests

```sh
make test                              # unit tests, no network
IGT_API_KEY=your-key prove -l t/live.t # one call per method against the live API
```

## Links

- Website: https://i-gaming.tools/
- API documentation: https://i-gaming.tools/docs/
- Source: https://github.com/igamingtools/igaming-tools-perl

## License

MIT, see [LICENSE](LICENSE).
