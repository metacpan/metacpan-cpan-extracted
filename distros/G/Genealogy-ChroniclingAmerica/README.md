## Name

Genealogy::ChroniclingAmerica - Find URLs for a given person on the Library of Congress Newspaper Records

## Version

Version 0.09

## Synopsis

```perl
use HTTP::Cache::Transparent;  # be nice
use Genealogy::ChroniclingAmerica;

HTTP::Cache::Transparent::init({
    BasePath => '/tmp/cache'
});
my $loc = Genealogy::ChroniclingAmerica->new({
    firstname => 'John',
    lastname => 'Smith',
    state => 'Indiana',
    date_of_death => 1862
});

while(my $url = $loc->get_next_entry()) {
    print "$url\n";
}
```

## Description

The **Genealogy::ChroniclingAmerica** module allows users to search for historical newspaper records from the **Chronicling America** archive,
maintained by the Library of Congress.
By providing a person's first name,
last name,
and state,
the module constructs and executes search queries,
retrieving the URLs of PDFs of relevant newspaper pages.
It supports additional filters like date of birth and date of death,
enforces **rate-limiting** to comply with API request limits,
local caching,
and includes robust error handling and validation.
Ideal for genealogy research,
this module streamlines access to historical newspaper archives with an easy-to-use interface.

- Rate-Limiting

    A minimum interval between successive API calls is enforced to ensure that the API is not overwhelmed and to comply with any request throttling requirements.
    The interval is measured across all objects in the process.

    Rate-limiting is implemented using [Time::HiRes](https://metacpan.org/pod/Time%3A%3AHiRes).
    A minimum interval between API
    calls can be specified via the `min_interval` parameter in the constructor,
    and 0 turns rate-limiting off.
    Before making an API call,
    the module checks how much time has elapsed since the
    last request and,
    if necessary,
    sleeps for the remaining time.

- Timeouts

    The Library of Congress is often slow to answer a search.
    In December 2026 searches were measured taking between 33 and 43 seconds,
    so a timeout of 30 seconds
    can give up on a search which would have succeeded.

    If you pass your own `ua`,
    give it a timeout of at least 120 seconds.
    That is about three times the slowest search measured,
    which leaves room for the server to be busier,
    without waiting indefinitely when it isn't going to answer.
    If you don't pass one,
    the module uses the [LWP::UserAgent](https://metacpan.org/pod/LWP%3A%3AUserAgent) default of 180 seconds,
    which is also fine.

    A longer timeout costs nothing when the server answers promptly,
    but too short a one is expensive:
    the search looks like it has no matches,
    apart from a `500 read timeout` warning,
    and `new` waits again when it repeats the search.

    If your `ua` caches responses,
    don't let it cache failures,
    otherwise one timeout is replayed on every later run.
    For example,
    with [LWP::UserAgent::Cached](https://metacpan.org/pod/LWP%3A%3AUserAgent%3A%3ACached):

    ```perl
    my $ua = LWP::UserAgent::Cached->new(
        cache_dir => '/tmp/lwp-cache',
        timeout => 120,
        nocache_if => sub { !$_[0]->is_success() },
    );

    my $loc = Genealogy::ChroniclingAmerica->new(
        firstname => 'John',
        lastname => 'Smith',
        state => 'Indiana',
        ua => $ua,
    );
    ```

## Subroutines/Methods

### New

Creates a Genealogy::ChroniclingAmerica object and searches for the person.

It takes three mandatory arguments:

- `firstname`
- `lastname`
- `state` - Must be the full name,
not an abbreviation.

Accepts the following optional arguments:

- `cache`

    A caching object.
    If not provided,
    an in-memory cache is created with a default expiration of one hour.

- `middlename`
- `date_of_birth`
- `date_of_death`
- `host` - The domain of the site to search, the default is `www.loc.gov`.
- `ua` - An object that understands the get message,
such as [LWP::UserAgent::Throttled](https://metacpan.org/pod/LWP%3A%3AUserAgent%3A%3AThrottled).
See "Timeouts" in ["DESCRIPTION"](#description) before choosing one.
- `min_interval` - Amount to rate limit.
Defaults to 4 seconds,
in line with [https://libraryofcongress.github.io/data-exploration/loc.gov%20JSON%20API/Chronicling\_America/README.html#rate-limits](https://libraryofcongress.github.io/data-exploration/loc.gov%20JSON%20API/Chronicling_America/README.html#rate-limits)

If only one of `date_of_birth` and `date_of_death` is given,
only that year is searched.

If a search finds nothing it is repeated once,
since the Library of Congress sometimes answers an identical search inconsistently.

Side effects: makes one or more requests of the Library of Congress,
sleeping as needed to honour `min_interval`.

#### Example

```perl
my $loc = Genealogy::ChroniclingAmerica->new(
    firstname => 'Harry',
    middlename => 'James',
    lastname => 'Maxted',
    state => 'District of Columbia',
    date_of_birth => 1943,
    date_of_death => 1943,
);
```

#### Api Specification

##### Input

```perl
{
  firstname => { type => 'string', min => 1, matches => qr/\D/ },
  lastname => { type => 'string', min => 1, matches => qr/\D/ },
  state => { type => 'string', min => 3, matches => qr/^\D+$/ },      # Full name, not an abbreviation
  middlename => { type => 'string', optional => 1 },
  date_of_birth => { type => 'integer', optional => 1 },      # A year
  date_of_death => { type => 'integer', optional => 1 },      # A year
  host => { type => 'string', optional => 1 },
  ua => { type => 'object', can => 'get', optional => 1 },
  cache => { type => 'object', can => ['get', 'set'], optional => 1 },
  min_interval => { type => 'number', optional => 1 },
}
```

The constructor croaks if a mandatory argument is missing or invalid.

##### Output

A blessed `Genealogy::ChroniclingAmerica` object.
Called on an existing object it returns a clone with the new arguments,
without searching again.
Returns undef if called as a function without a class.

#### Messages

```
Message                           Meaning                             Resolution
-------                           -------                             ----------
Firstname is not optional         No firstname was given              Give one
Lastname is not optional          No lastname was given               Give one
State is not optional             No state was given                  Give one
State needs to be the full name   A two letter state was given        Spell it out
Usage: ... invalid input to new() A name is only digits, or the       Correct the argument
                                  state contains a digit
URL: STATUS (warning)             The search failed                   Try again later,
                                                                      or lengthen the ua timeout
URL: invalid response (warning)   The search did not return JSON      Try again later
```

#### Formal Specification

```
[NAME, STATE, YEAR, ITEM]

New
  firstname?, lastname? : NAME
  state? : STATE
  born?, died? : optional YEAR
  items' : seq ITEM
  index' : N
  ---
  #state? > 2
  items' = search(firstname?, lastname?, state?, born?, died?)
  index' = 0
```

#### Pseudocode

```
check the mandatory arguments
create a user agent and a cache unless they were given
name := the given names, separated by single spaces
years := date_of_birth to date_of_death, or the only one given
items := every page of the search results for name, state and years
if items is empty then search once more
return the object
```

### Get\_Next\_Entry

Returns the next match as a URL of a PDF of the newspaper page,
or undef when there are no more matches.

Each call may make up to two requests of the Library of Congress:
one for the item and one for the OCR text of its page.
Items whose text doesn't contain the person's name are skipped,
as are items which have gone (HTTP 404),
have no PDF,
or whose details can't be decoded.
Any other HTTP error returns undef,
and a later call carries on with the following item.
Both requests honour `min_interval`.

The URL is not checked,
the Library of Congress may refuse (HTTP 403) requests for the PDF from some automated clients.

Side effects: advances to the next match, may make requests of the Library of Congress,
and stores the URL in the cache.

#### Example

```perl
while(my $url = $loc->get_next_entry()) {
    print "$url\n";
}
```

#### Api Specification

##### Input

None, other than the object.

##### Output

```perl
{
  type => 'string',
  min => 5,
  matches => qr/\.pdf$/,      # A URL
  optional => 1,      # undef when no more matches
}
```

#### Messages

```
Message                                  Meaning                        Resolution
-------                                  -------                        ----------
get_next_entry: API returned error on    An item could not be fetched   Call again later
URL: STATUS (warning)
ERROR: CONTENT (warning)                 An item was not valid JSON,    None needed,
                                         so it was skipped              or report it
STATUS (fatal)                           The ua returned neither        Check the ua
                                         success nor an error
```

#### Formal Specification

```perl
GetNextEntry
  items : seq ITEM
  index, index' : N
  name : NAME
  url! : optional URL
  ---
  index <= index' <= #items
  url! defined => name in text(items(index')) and url! = pdf(items(index'))
  url! undefined => index' = #items or the request for items(index') failed
```

#### Pseudocode

```
while there are unread items
  take the next item
  if its URL is cached then return it
  fetch the item
  if it has gone, try the next one
  if the fetch failed, warn and return undef
  fetch the OCR text of its page
  if the text contains the name and there is a PDF
    cache and return the PDF's URL
return undef
```

## Author

Nigel Horne, `<njh at nigelhorne.com>`

## Limitations

- If a middle name is given and no match is found,
the search is not repeated without it.
- The name is matched as a phrase anywhere in the text,
so `Ann Lee` also matches `Joann Leeds`.
Names split by hyphenation, written surname first, or misread by the OCR are missed.
- A failed search looks the same as a search with no matches,
apart from the warning.
- `new` does the whole search, so it can take minutes,
and no more than 12 pages of 100 results are read.
- Rate-limiting does not extend across processes,
and it also delays requests answered from a caller's own HTTP cache.
- The Library of Congress can take more than 30 seconds to answer,
and the module can't check the timeout of a `ua` given by the caller.
See "Timeouts" in ["DESCRIPTION"](#description).
- The state is not checked against a list of states.
- Private routines are private by convention only.

## See Also

- [Configure an Object at Runtime](https://metacpan.org/pod/Object%3A%3AConfigure)
- [Test Dashboard](https://nigelhorne.github.io/Genealogy-ChroniclingAmerica/coverage/)
- [https://github.com/nigelhorne/gedcom](https://github.com/nigelhorne/gedcom)
- [https://chroniclingamerica.loc.gov](https://chroniclingamerica.loc.gov)
- [https://github.com/LibraryOfCongress/data-exploration](https://github.com/LibraryOfCongress/data-exploration)

## Support

This module is provided as-is without any warranty.

Please report any bugs or feature requests to `bug-genealogy-chroniclingamerica at rt.cpan.org`,
or through the web interface at
[http://rt.cpan.org/NoAuth/ReportBug.html?Queue=Genealogy-ChroniclingAmerica](http://rt.cpan.org/NoAuth/ReportBug.html?Queue=Genealogy-ChroniclingAmerica).
I will be notified, and then you'll
automatically be notified of progress on your bug as I make changes.

You can find documentation for this module with the perldoc command.

```
perldoc Genealogy::ChroniclingAmerica
```

You can also look for information at:

- RT: CPAN's request tracker

    [http://rt.cpan.org/NoAuth/Bugs.html?Dist=Genealogy-ChroniclingAmerica](http://rt.cpan.org/NoAuth/Bugs.html?Dist=Genealogy-ChroniclingAmerica)

- Search CPAN

    [https://metacpan.org/release/Genealogy-ChroniclingAmerica](https://metacpan.org/release/Genealogy-ChroniclingAmerica)

## License and Copyright

Copyright 2018-2026 Nigel Horne.

This program is released under the following licence: GPL2
