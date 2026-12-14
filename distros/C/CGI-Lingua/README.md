CGI-Lingua
==========

[![Appveyor Status](https://ci.appveyor.com/api/projects/status/1t1yhvagx00c2qi8?svg=true)](https://ci.appveyor.com/project/nigelhorne/cgi-lingua)
[![CircleCI](https://dl.circleci.com/status-badge/img/circleci/8CE7w65gte4YmSREC2GBgW/THucjGauwLPtHu1MMAueHj/tree/main.svg?style=svg)](https://dl.circleci.com/status-badge/redirect/circleci/8CE7w65gte4YmSREC2GBgW/THucjGauwLPtHu1MMAueHj/tree/main)
[![Coveralls Status](https://coveralls.io/repos/github/nigelhorne/CGI-Lingua/badge.svg?branch=master)](https://coveralls.io/github/nigelhorne/CGI-Lingua?branch=master)
[![CPAN](https://img.shields.io/cpan/v/CGI-Lingua.svg)](http://search.cpan.org/~nhorne/CGI-Lingua/)
![GitHub Workflow Status](https://img.shields.io/github/actions/workflow/status/nigelhorne/cgi-lingua/test.yml?branch=master)
![Perl Version](https://img.shields.io/badge/perl-5.26+-blue)
[![Travis Status](https://travis-ci.org/nigelhorne/CGI-Lingua.svg?branch=master)](https://travis-ci.org/nigelhorne/CGI-Lingua)
[![Tweet](https://img.shields.io/twitter/url/http/shields.io.svg?style=social)](https://x.com/intent/tweet?text=Information+about+the+CGI+Environment+#perl+#CGI&url=https://github.com/nigelhorne/cgi-lingua&via=nigelhorne)

## Name

CGI::Lingua - Create a multilingual web page

## Version

Version 0.89

## Synopsis

Your website tells CGI::Lingua which languages it can show.
CGI::Lingua looks at what the visitor's web browser asks for,
and tells your website which of its languages to use.

### Pick a Language for the Page

```perl
use CGI::Lingua;

# The site has pages in English and French
my $l = CGI::Lingua->new(supported => ['en', 'fr']);

my $language = $l->language();    # 'English', 'French' or 'Unknown'
if($language eq 'English') {
    print "<p>Hello</p>\n";
} elsif($language eq 'French') {
    print "<p>Bonjour</p>\n";
} else {
    # The visitor wants a language that the site does not have
    my $wanted = $l->requested_language();    # e.g. 'German'
    print "<p>Sorry, this page is not available in $wanted.</p>\n";
}
```

### Use the Short Code to Choose a File or Template

```perl
my $l = CGI::Lingua->new(supported => ['en-gb', 'en-us', 'fr']);

my $code    = $l->language_code_alpha2() // 'en';    # 'en' or 'fr'
my $variant = $l->sublanguage_code_alpha2();         # 'gb', 'us' or undef
my $template = defined($variant) ? "$code-$variant.tmpl" : "$code.tmpl";
```

### Show Different Content for Different Countries

```perl
my $l = CGI::Lingua->new(supported => ['en']);

my $country = $l->country() // '';    # e.g. 'us', 'ca', 'gb'
if($country eq 'us') {
    print "Call us on 1-800-555-0100\n";
} elsif($country eq 'ca') {
    print "Call us on 1-888-555-0100\n";
} else {
    print "Email us at help\@example.com\n";
}
```

### Make It Faster With a Cache

Finding the country of an IP address can be slow.
Give CGI::Lingua a [CHI](https://metacpan.org/pod/CHI) cache so that the work is only done once
for each visitor.

```perl
use CHI;
use CGI::Lingua;

my $cache = CHI->new(
    driver    => 'File',
    root_dir  => '/var/cache/myapp',
    namespace => 'CGI::Lingua',
);
my $l = CGI::Lingua->new(supported => ['en', 'fr'], cache => $cache);
```

### Let the Visitor Choose With a "Lang" Parameter

If you pass a [CGI::Info](https://metacpan.org/pod/CGI%3A%3AInfo) object, a `lang=fr` parameter in the URL
is used before the browser's settings.

```perl
use CGI::Info;
use CGI::Lingua;

my $info = CGI::Info->new();
my $l = CGI::Lingua->new(supported => ['en', 'fr', 'de'], info => $info);
print $l->language();    # 'German' for https://example.com/page?lang=de
```

### Set the HTML "Lang" and "Dir" Attributes

```perl
my $l = CGI::Lingua->new(supported => ['en', 'ar', 'he']);
my $code = $l->language_code_alpha2() // 'en';
printf qq{<html lang="%s" dir="%s">\n}, $code, $l->text_direction();
# <html lang="ar" dir="rtl"> for an Arabic-speaking visitor
```

### Choose the Right Plural Form

```perl
my $l = CGI::Lingua->new(supported => ['en', 'ru']);
my %messages = (
    one  => '%d file',
    few  => '%d files (few)',
    many => '%d files (many)',
    other => '%d files',
);
my $n = 3;
printf $messages{$l->plural_category($n)} . "\n", $n;
```

### Load a Translation File

```perl
# Looks for /var/www/i18n/en-gb.json, then /var/www/i18n/en.json
my $l = CGI::Lingua->new(supported => ['en-gb', 'en', 'fr']);
if(my $file = $l->translation_file('/var/www/i18n')) {
    # read and use $file
}
```

### Guess the Visitor's Time Zone and Locale

```perl
my $l = CGI::Lingua->new(supported => ['en']);
my $tz = $l->time_zone() // 'UTC';     # e.g. 'America/New_York'
if(my $locale = $l->locale()) {         # a Locale::Object::Country
    print 'Currency: ', $locale->currency()->code(), "\n";
}
```

### Do Not Guess From the IP Address

```perl
# Only use what the browser asks for; never look up the IP address
my $l = CGI::Lingua->new(supported => ['en', 'fr'], dont_use_ip => 1);
```

## Description

This section explains, in simple steps, how CGI::Lingua finds the answer.

### Finding the Language

When you first call a language method (for example ["language"](#language)),
CGI::Lingua looks for the visitor's language in this order:

- 1. The `lang` parameter of the [CGI::Info](https://metacpan.org/pod/CGI%3A%3AInfo) object, if you gave one
to ["new"](#new) with `info`.
- 2. The `HTTP_ACCEPT_LANGUAGE` environment variable.
The web server sets this from the browser's `Accept-Language` header,
for example `fr-CA,fr;q=0.9,en;q=0.8`.
Languages with a higher `q` value are tried first.
A language with `q=0` means "not acceptable" (RFC 7231) and is never chosen.
Nor is one whose `q` is not a number from 0 to 1 with at most three decimal
places, as RFC 7231 requires (`q=2`, `q=.5`, or anything after the number,
such as a second `q`). The `q` itself may be in either case.
Some browsers still send the old tag `en-uk`; it is treated as `en-gb`
(the code for the United Kingdom is `gb`), with a warning.
- 3. The locale: `LC_ALL`, then `LC_MESSAGES`, then `LANG`.
This is used when you run the program on the command line,
for example `LANG=fr_FR.UTF-8`.
As in POSIX, the first of these that is set and not empty decides, so
`LC_ALL=C` means no language even when `LANG` names one.
The locale is read as the language tag it stands for:
`en_US.UTF-8` is `en-US` (English, United States) and `de_DE@euro` is
`de-DE`; `C` and `POSIX` name no language.
Before 0.88 the locale was passed on as it was written, and `en_US.UTF-8`
matched no language.
- 4. The visitor's country (see below).
CGI::Lingua uses the official language of that country.
This step is skipped when you give `dont_use_ip` to ["new"](#new).

It then compares the answer with your `supported` list.
If a visitor asks for `en-us` and you only support `en-gb`,
CGI::Lingua still chooses English, because the base language is the same.
If nothing matches, ["language"](#language) returns the string `'Unknown'`.

### Finding the Country

["country"](#country) tries these sources in order, and stops at the first answer:

- 1. `GEOIP_COUNTRY_CODE` (set by Apache's mod\_geoip).
- 2. `HTTP_CF_IPCOUNTRY` (set by Cloudflare).
- 3. A local database: a MaxMind GeoIP2 or GeoLite2 database (see
["@CGI::Lingua::GEOIP2\_MMDB"](#cgi-lingua-geoip2_mmdb)), then [IP::Country](https://metacpan.org/pod/IP%3A%3ACountry), then [Geo::IP](https://metacpan.org/pod/Geo%3A%3AIP), then
[Geo::IPfree](https://metacpan.org/pod/Geo%3A%3AIPfree), if they are installed.
- 4. The web services in `geo_providers` (by default [https://country.is/](https://country.is/));
see ["new"](#new).
- 5. A Whois look-up ([Net::Whois::IP](https://metacpan.org/pod/Net%3A%3AWhois%3A%3AIP), then [Net::Whois::IANA](https://metacpan.org/pod/Net%3A%3AWhois%3A%3AIANA)).

Steps 3 to 5 use the visitor's IP address from `REMOTE_ADDR`.
Private addresses (such as `192.168.1.1`) and loopback addresses
(such as `127.0.0.1`) have no country, so the answer is `undef`.

### Remembering Answers

Each object remembers its answers, so a second call to the same method is fast.
If you give a `cache` to ["new"](#new), answers are also stored in the cache when the
object is destroyed. The next object created for the same IP address, the same
requested language and the same `supported` list starts with those answers.
An object adds the answers that the cache does not have yet (for example the
language, where only the country was saved) and does not change the others.

## Subroutines/Methods

### New

Creates a CGI::Lingua object.

You must tell it which languages your website supports, with `supported`.
Each language is a short code, such as `'en'` (English),
`'fr'` (French) or `'en-gb'` (British English).

You can give the arguments as a list, as a hash reference,
as a single array reference (the supported list), or as a single string
(one supported language):

```perl
CGI::Lingua->new(supported => ['en', 'fr']);
CGI::Lingua->new({ supported => ['en', 'fr'] });
CGI::Lingua->new(['en', 'fr']);
CGI::Lingua->new('en');
```

The arguments are:

- `supported` (required)

    The languages your website supports: one short code (a string of 2 to 5
    characters) or a reference to an array of language tags.
    `supported_languages` is another name for the same argument.

    Each entry in the array must look like a language tag: two or three letters,
    optionally followed by subtags, such as `'en'`, `'en-gb'`, `'en_gb'`,
    `'es-419'` or `'zh-Hant'`. Other entries (`undef`, references, `''`, or
    words such as `'english'`) could never match, so they are dropped with the
    warning `"Ignoring '...' in the supported list: not a language code"`.
    An empty list is allowed; ["language"](#language) then always returns `'Unknown'`.

- `cache` (optional)

    An object with `get()`, `set()` and `remove()` methods, such as a [CHI](https://metacpan.org/pod/CHI) object.
    CGI::Lingua stores its answers here so that later requests are faster.
    If a call to the cache dies (for example a full disc, an unreachable server,
    or a [CHI](https://metacpan.org/pod/CHI) object created with `on_get_error => 'die'`), CGI::Lingua
    warns `"Cache get failed: ..."` (or `set` / `remove`) and carries on as if
    the value was not cached. Any method that uses the cache can give this warning.

    Everything read back from the cache is checked before it is used, because a
    cache can be shared with, or written by, other programs. A value that does not
    have the shape CGI::Lingua stores (for example `gb<script>` as a country, or
    a hash where a language name should be) is removed and warned about with
    `"Discarding malformed cache entry for ..."`, and the answer is worked out
    again. So is an entry whose language fields contradict each other, such as a
    language code with the language `'Unknown'`.

- `config_file` (optional)

    The path to a configuration file. It is read by [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure).
    Values in this file **replace** the arguments that you give to `new()`
    (see ["COMMON PITFALLS"](#common-pitfalls)).

- `logger` (optional)

    Where to send messages. This can be an object with `warn()`, `info()` and
    `error()` methods, or any value that [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure) accepts
    (for example an array reference, which collects the messages).
    It is always changed into a [Log::Abstraction](https://metacpan.org/pod/Log%3A%3AAbstraction) object.
    Without a logger, warnings go to [Carp](https://metacpan.org/pod/Carp).

- `info` (optional)

    A [CGI::Info](https://metacpan.org/pod/CGI%3A%3AInfo) object (or any object with a `lang()` method).
    A `lang` parameter in the request is then used before the browser's
    settings. The parameter comes from the visitor, so it is checked like the
    `Accept-Language` header (see ["ENCODING"](#encoding)); a value that fails is ignored with
    the warning `"lang parameter contains invalid characters; ignoring"`.

- `dont_use_ip` (optional, default false)

    When true, CGI::Lingua never guesses the language from the visitor's
    IP address.

- `geo_providers` (optional)

    The web services that ["country"](#country) asks, in order, when no local database
    answers. Each entry is one of:

    - `'country.is'`, the built-in client for the service at
    [https://country.is/](https://country.is/), which is
    free, over HTTPS, with no API key and no quota, but limited to 10 requests
    a second from your server.
    - A hash reference `{ url => ..., field => ... }` for any other
    service that answers with a JSON object. `url` is an `http` or `https` URL
    in which `{ip}`, somewhere after the host name, stands for the visitor's
    address. `field` is the name of the member holding the two-letter
    country code; use dots to reach into nested objects (`'location.country'`).

    The default is `['country.is']`. A single name may be given without the
    array. An empty list means that no web service is asked; a Whois look-up is
    still made. An entry that is neither of the above is dropped with a warning.

    **Privacy:** each service in the list is sent the visitor's IP address.

    ```perl
    CGI::Lingua->new(supported => ['en'], geo_providers => []); # none
    CGI::Lingua->new(supported => ['en'], geo_providers => [
        { url => 'http://localhost:8080/{ip}', field => 'country' },    # self-hosted
        'country.is',
    ]);
    ```

- `timezone_providers` (optional)

    The web services that ["time\_zone"](#time_zone) asks, in order, when no local database
    answers. The entries are as for `geo_providers`, with `field` naming the
    member that holds the IANA time zone name. The built-in names are:

    - `'country.is'` (the default): free, over HTTPS, at most 10 requests a
    second.
    - `'ip-api.com'`: free for non-commercial use, plain HTTP, at most 45
    requests a minute. It is asked only if you name it, or give `ip_api_key`,
    which makes it HTTPS.

    An empty list means that no web service is asked.
    **Privacy:** each service in the list is sent the visitor's IP address.

- `ip_api_key` (optional)

    Your key for the paid service of [https://ip-api.com/](https://ip-api.com/). `'ip-api.com'` in
    `timezone_providers` is then asked over HTTPS (at `pro.ip-api.com`), with
    no request limit. It may hold letters, digits, `-` and `_`. When you give a
    key and no `timezone_providers`, the list is `['ip-api.com']`.

- `timeout` (optional, default 10)

    The number of seconds, which may be a fraction, that a web service in
    `geo_providers` or `timezone_providers` may keep CGI::Lingua waiting before
    it gives up and tries the next source. It is the time without any answer, as
    for ["timeout" in LWP::UserAgent](https://metacpan.org/pod/LWP%3A%3AUserAgent#timeout), not a limit on the whole request.

    Like the other arguments it can be set by [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure), which
    **replaces** the value given to `new()`: with a config file, or with the
    environment variable `CGI__Lingua__timeout`. A value that is not a positive
    number is ignored with a warning.

    It does not apply to Whois look-ups: [Net::Whois::IP](https://metacpan.org/pod/Net%3A%3AWhois%3A%3AIP) and
    [Net::Whois::IANA](https://metacpan.org/pod/Net%3A%3AWhois%3A%3AIANA) use their own timeouts.

- `syslog` (optional)

    Passed on to the logging configuration.

- `debug` (optional, default false)

    When true, [I18N::AcceptLanguage](https://metacpan.org/pod/I18N%3A%3AAcceptLanguage) prints debug information.

If you call `new()` on an existing object, you get a copy of that object.
The arguments you give, if any, replace the values in the copy. A bad `info`
or `cache` is treated as it is for a new object, except that a copy given a bad
`cache` keeps the original's.

Arguments whose names start `_` are ignored, wherever they come from: they
are the object's own state.

A `supported` list or a `logger` given to a copy is treated exactly as one
given to a new object, with the same messages. For the list:

```
Premise 1:  the object relies on C<supported> being a list of language tags.
Premise 2:  a copy is an object.
Conclusion: a copy's list must be checked too.
```

The copy also keeps any answers that the original has already worked out
(see ["COMMON PITFALLS"](#common-pitfalls)).

#### Api Specification

##### Input

```perl
{
    supported           => { type => 'string|arrayref', optional => 0 },
    supported_languages => { type => 'string|arrayref', optional => 1 },
    cache               => { type => 'object', can => ['get', 'set'], optional => 1 },
    config_file         => { type => 'string', optional => 1 },
    logger              => { type => 'object|arrayref|hashref|string', optional => 1 },
    info                => { type => 'object', can => 'lang', optional => 1 },
    dont_use_ip         => { type => 'boolean', optional => 1 },
    geo_providers       => { type => 'string|arrayref', optional => 1 },
    timezone_providers  => { type => 'string|arrayref', optional => 1 },
    ip_api_key          => { type => 'string', optional => 1 },
    timeout             => { type => 'number', optional => 1 },
    syslog              => { type => 'boolean|hashref', optional => 1 },
    debug               => { type => 'boolean', optional => 1 },
}
```

You must give `supported` or its other name `supported_languages`.
A string must be 2 to 5 characters long.

##### Output

```perl
{
    type => 'object',
    isa  => 'CGI::Lingua',
}
```

##### Domains

The limits of each argument. Text outside ASCII is never a valid language
tag, number or key.

```
Input               Valid                         Invalid and the result
------------------  ----------------------------  --------------------------------------
supported (string)  2 to 5 characters             undef, "", 0: croak "You must give..."
                                                  1 or 6+: croak "...short code"
supported (array)   any number of entries,        other references: croak
                    including none
each entry          2 or 3 letters, then subtags  dropped with a warning
                    of 2 to 8 letters or digits,
                    joined by - or _
timeout             above 0; at most 5 digits     0, negative, 100000, .0001,
                    and 3 decimals                1e3: warning, 10 is used
                    (.001 to 99999.999)
ip_api_key          undef, "", or 1 to 128 of     129 or more, anything else:
                    A-Z a-z 0-9 _ -               croak
provider url        http or https, {ip} after     entry dropped with a warning
                    the host
provider field      1 to 4 parts joined by ".",   entry dropped with a warning
                    each 1 to 64 of A-Z a-z
                    0-9 _ -
info                object with lang() or         croak
                    AUTOLOAD
cache               object with get() and set()   ignored with a warning
```

#### Example

```perl
# The most common form: a list of supported codes
my $l = CGI::Lingua->new(supported => ['en', 'fr', 'de']);

# One supported language
my $l = CGI::Lingua->new(supported => 'en');

# With a cache, a logger and a CGI::Info object
use CHI;
use CGI::Info;
my $l = CGI::Lingua->new({
    supported => ['en', 'fr'],
    cache     => CHI->new(driver => 'File', root_dir => '/var/cache/myapp'),
    logger    => \my @messages,
    info      => CGI::Info->new(),
});
```

#### Messages

`new()` dies (with ["croak" in Carp](https://metacpan.org/pod/Carp#croak)) with one of these messages:

```perl
"You must give a list of supported languages"
    - supported is missing, undef, 0 or the empty string
"List of supported languages must be an array ref"
    - supported is a reference, but not to an array
"Supported languages must be the short code"
    - supported is a string shorter than 2 or longer than 5 characters
"Logger must be a blessed object with warn/info/error methods"
    - logger is an object that is missing one of these methods
"CGI::Lingua use ->new() not ::new() to instantiate"
    - new() was called as a function, with arguments
"info must be an object with a lang() method"
    - info is not an object, or has neither lang() nor AUTOLOAD
"geo_providers must be an array ref or a provider name"
    - geo_providers is a reference, but not to an array
"timezone_providers must be an array ref or a provider name"
    - timezone_providers is a reference, but not to an array
"ip_api_key contains invalid characters"
    - ip_api_key is not a string of letters, digits, - and _
```

It warns, and carries on, with:

```
"Ignoring cache: it must be an object with get() and set() methods"
    - cache is not an object, or is missing one of them
"Ignoring '...' in the supported list: not a language code"
    - an entry of the supported list is not a language tag
"Cache get failed: ..."
    - the cache died while looking up saved answers
"Discarding malformed cache entry for ..."
    - the saved answers were not in the shape CGI::Lingua writes, or
      contradicted each other
"Ignoring ... in geo_providers: not a known provider or a { url, field } hash"
    - an entry of geo_providers cannot be used
"Ignoring ... in timezone_providers: not a known provider or a { url, field } hash"
    - an entry of timezone_providers cannot be used
"Ignoring timeout '...': not a positive number of seconds; using 10"
    - timeout, from new() or Object::Configure, is not usable
```

#### Pseudocode

```
1. Read the arguments with Params::Get
2. If called on an object, return a copy with the new arguments on top,
   checking any logger as in step 3 and any supported list as in step 5
3. If logger is an object, check that it has warn, info and error
4. Merge in config_file and environment settings with Object::Configure
5. Check supported (required; string of 2-5 characters, or an arrayref)
6. If there is a cache and REMOTE_ADDR is set, try to load saved answers
   from the cache (JSON); if found, return them as an object
7. Otherwise return a new object with no answers yet
```

### From\_Env($Env)

A constructor for [PSGI](https://metacpan.org/pod/PSGI) and [Plack](https://metacpan.org/pod/Plack) applications, where the request is in
a hash (`$env`) passed to your program instead of in `%ENV`. The other arguments are
those of ["new"](#new).

```perl
sub app {
    my $env = shift;
    my $l = CGI::Lingua->from_env($env, supported => ['en', 'fr']);
    return [ 200,
        [ 'Content-Type' => 'text/plain', @{$l->language_headers()} ],
        [ $l->language() ] ];
}
```

The object takes its own copy of these values, and never reads them from
`%ENV`: `REMOTE_ADDR`, `HTTP_ACCEPT_LANGUAGE`, `HTTP_USER_AGENT`,
`HTTP_CF_IPCOUNTRY`, `GEOIP_COUNTRY_CODE`, `LC_ALL`, `LC_MESSAGES` and
`LANG`. So objects for different requests can be used side by side, and
changing `%env` afterwards makes no difference to them. Create one object
for each request.

Settings of the whole program, such as `CGI__Lingua__timeout` or
`http_proxy`, still come from `%ENV`.

A [CGI::Info](https://metacpan.org/pod/CGI%3A%3AInfo) object given as `info` reads `%ENV` itself. Under PSGI, pass
instead any object whose `lang()` method returns the `lang` parameter.

If there is no `REMOTE_ADDR` in `%env`, ["time\_zone"](#time_zone) gives the time zone of
the server, as on the command line.

#### Api Specification

##### Input

```perl
{
    env       => { type => 'hashref', position => 0 },
    supported => { type => 'string|arrayref', optional => 0 },
}
```

The other arguments of ["new"](#new) may be given too.

##### Output

```perl
{
    type => 'object',
    isa  => 'CGI::Lingua',
}
```

##### Domains

```
Input          Valid                         Invalid and the result
-------------  ----------------------------  ---------------------------------
env            a hash reference, even empty  anything else: croak
values in env  plain strings                 references and undef are left out
```

#### Example

```perl
my $l = CGI::Lingua->from_env(
    { HTTP_ACCEPT_LANGUAGE => 'fr', REMOTE_ADDR => '8.8.8.8' },
    supported => ['en', 'fr'],
);
print $l->language(), "\n"; # French
```

#### Messages

`from_env()` dies with the messages of ["new"](#new), and:

```
"from_env: env must be a hash reference"
    - the first argument is not a hash reference
```

### Language

Returns the name of the language to show to the visitor, in English,
for example `'English'`, `'French'` or `'Japanese'`.
The language is always one of the languages in your `supported` list.

Variants are handled sensibly.
If a visitor asks for American English (`en-us`)
and your site only has British English (`en-gb`),
`language()` returns `'English'`.

If none of the languages that the visitor wants is in your `supported` list,
`language()` returns the string `'Unknown'`.
It never returns `undef`.

#### Api Specification

##### Input

```
{}
```

##### Output

```perl
{
    type => 'string',
    min  => 1,
}
```

##### Domains

No arguments. The request is the input:

```
Input                 Valid                      Invalid and the result
--------------------  -------------------------  ------------------------------
HTTP_ACCEPT_LANGUAGE  1 to 256 of A-Z a-z 0-9    257 or more, other characters:
                      - , ; = . * space tab      ignored with a warning
q value               0 (refused), or up to 1    above 1, negative, 4 decimals:
                      with at most 3 decimals    the tag is dropped
lang parameter        as HTTP_ACCEPT_LANGUAGE;   ignored with a warning
                      it is used first
LC_ALL, LC_MESSAGES,  1 to 256 of A-Z a-z 0-9    ignored with a warning, and no
LANG                  _ . - @; C and POSIX name  later variable is read
                      no language
```

#### Example

```perl
local $ENV{HTTP_ACCEPT_LANGUAGE} = 'fr,en;q=0.9';
my $l = CGI::Lingua->new(supported => ['en', 'fr']);
print $l->language();   # "French"

local $ENV{HTTP_ACCEPT_LANGUAGE} = 'de';
my $l = CGI::Lingua->new(supported => ['en', 'fr']);
print $l->language();   # "Unknown"
```

#### Messages

The first call to ["language"](#language) (or any other language method) warns, and
ignores the value, when one of its inputs is not acceptable:

```
"lang parameter contains invalid characters; ignoring"
"HTTP_ACCEPT_LANGUAGE contains invalid characters; ignoring"
"LC_ALL contains invalid characters; ignoring"
"LC_MESSAGES contains invalid characters; ignoring"
"LANG contains invalid characters; ignoring"
```

It also warns when it changes the deprecated tag `en-uk` into `en-gb`:

```
"Resetting country code to GB for ..."
```

and when it cannot name the region of the tag that it matched, in which case
["sublanguage"](#sublanguage) is `'Unknown'`:

```
"Can't determine values for ..."
```

### Preferred\_Language

Another name for ["language"](#language). It takes no arguments and returns the same value.

#### Api Specification

##### Input

```
{}
```

##### Output

```perl
{
    type => 'string',
    min  => 1,
}
```

##### Domains

No arguments. The domain is that of the request: see ["language"](#language).

### Name

Another name for ["language"](#language), so that a CGI::Lingua object can be used where a
[Locale::Object::Language](https://metacpan.org/pod/Locale%3A%3AObject%3A%3ALanguage) object is expected.

#### Api Specification

##### Input

```
{}
```

##### Output

```perl
{
    type => 'string',
    min  => 1,
}
```

##### Domains

No arguments. The domain is that of the request: see ["language"](#language).

### Sublanguage

Returns the name of the variant (usually a country) of the chosen language,
for example `'United Kingdom'` when the chosen language is `en-gb`.

Returns `undef` when there is no variant, for example when the chosen
language is just `en`, or when no language was found.

#### Api Specification

##### Input

```
{}
```

##### Output

```perl
{
    type     => 'string',
    min      => 1,
    optional => 1,
}
```

##### Domains

No arguments. The domain is that of the request: see ["language"](#language).

#### Example

```perl
local $ENV{HTTP_ACCEPT_LANGUAGE} = 'en-gb';
my $l = CGI::Lingua->new(supported => ['en-gb']);
print $l->sublanguage();   # "United Kingdom"
```

### Language\_Code\_alpha2

Returns the two-letter code (ISO 639-1) of the chosen language,
for example `'en'` when the chosen language is `en-gb`.

Returns `undef` when none of the languages that the visitor wants is in your
`supported` list (that is, when ["language"](#language) returns `'Unknown'`).

#### Api Specification

##### Input

```
{}
```

##### Output

```perl
{
    type     => 'string',
    min      => 2,
    max      => 2,
    optional => 1,
}
```

##### Domains

No arguments. The domain is that of the request: see ["language"](#language).

#### Example

```perl
local $ENV{HTTP_ACCEPT_LANGUAGE} = 'en-gb';
my $l = CGI::Lingua->new(supported => ['en-gb']);
print $l->language_code_alpha2();   # "en"
```

### Code\_alpha2

Another name for ["language\_code\_alpha2"](#language_code_alpha2), kept so that old programs still work.

#### Api Specification

##### Input

```
{}
```

##### Output

```perl
{
    type     => 'string',
    min      => 2,
    max      => 2,
    optional => 1,
}
```

##### Domains

No arguments. The domain is that of the request: see ["language"](#language).

### Sublanguage\_Code\_alpha2

Returns the two-letter code of the variant of the chosen language,
in lower case, for example `'gb'` when the chosen language is `en-gb`.

Returns `undef` when there is no variant.

#### Api Specification

##### Input

```
{}
```

##### Output

```perl
{
    type     => 'string',
    min      => 2,
    max      => 2,
    optional => 1,
}
```

##### Domains

No arguments. The domain is that of the request: see ["language"](#language).

#### Example

```perl
local $ENV{HTTP_ACCEPT_LANGUAGE} = 'en-gb';
my $l = CGI::Lingua->new(supported => ['en-gb']);
print $l->sublanguage_code_alpha2();   # "gb"
```

### Sublanguage\_Code

Returns the region code of the variant of the chosen language, in lower case:
a two-letter country code (`'gb'`), a three-digit UN M.49 area (`'419'`,
Latin America and the Caribbean, as in `es-419`), or a three-letter country
code (`'arg'`) if that is how your `supported` list spells it.

It differs from ["sublanguage\_code\_alpha2"](#sublanguage_code_alpha2) only for the three-character
codes, for which that method returns `undef`.

Returns `undef` when there is no variant.

#### Api Specification

##### Input

```
{}
```

##### Output

```perl
{
    type     => 'string',
    min      => 2,
    max      => 3,
    optional => 1,
}
```

##### Domains

No arguments. The domain is that of the request: see ["language"](#language).

#### Example

```perl
local $ENV{HTTP_ACCEPT_LANGUAGE} = 'es-419';
my $l = CGI::Lingua->new(supported => ['es-419']);
print $l->sublanguage_code(), "\n"; # 419
print $l->sublanguage(), "\n";      # Latin America and the Caribbean
```

### Requested\_Language

Returns, in English, the language that the visitor asked for,
**whether or not your site supports it**.
Use it to tell the visitor that their language is not available.

If the visitor asked for a variant, it is shown in brackets,
for example `'English (United Kingdom)'`. A variant that is not a known
country code is shown as it was sent, for example `'English (Unknown: zz)'`.

Returns `'Unknown'` when the visitor's language cannot be found at all.
It never returns `undef`.

#### Api Specification

##### Input

```
{}
```

##### Output

```perl
{
    type => 'string',
    min  => 1,
}
```

##### Domains

No arguments. The domain is that of the request: see ["language"](#language).

#### Example

```perl
local $ENV{HTTP_ACCEPT_LANGUAGE} = 'en-gb';
my $l = CGI::Lingua->new(supported => ['en']);
print $l->language();             # "English"
print $l->requested_language();   # "English (United Kingdom)"

local $ENV{HTTP_ACCEPT_LANGUAGE} = 'de';
my $l = CGI::Lingua->new(supported => ['en']);
print $l->language();             # "Unknown"
print $l->requested_language();   # "German"
```

### Lookup\_Chain

Returns a reference to an array of the language tags to try for this visitor,
best first, following the "lookup" scheme of RFC 4647 (section 3.4).

The visitor's choices are taken from the same place as for ["language"](#language):
the `lang` parameter, then `Accept-Language`, then the locale when run on
the command line. Each choice, in the order of its `q` value, is followed by
ever shorter forms of itself. For
`Accept-Language: zh-Hant-TW, fr-CA;q=0.8` the answer is

```
['zh-Hant-TW', 'zh-Hant', 'zh', 'fr-CA', 'fr']
```

Tags are given their usual spelling (`zh-Hant-TW`), `_` becomes `-`, and
`en-uk` becomes `en-GB`. A tag given `q=0`, or a `q` that is not valid
(see ["language"](#language)), is left out, as are `*` and
anything that is not a language tag. Each tag holds only letters, digits and
`-`, so it is safe to use in a file name.

The array is empty when the visitor expresses no preference. The visitor's IP
address is not used.

#### Api Specification

##### Input

```
{}
```

##### Output

```perl
{
    type => 'arrayref',
}
```

##### Domains

No arguments. The domain is that of the request: see ["language"](#language).

#### Example

```perl
for my $tag (@{$l->lookup_chain()}) {
    if(-r "messages/$tag.json") {
        load("messages/$tag.json");
        last;
    }
}
```

### Lookup($Default)

Returns the entry of your `supported` list that best suits the visitor, by
RFC 4647 lookup: the first tag of ["lookup\_chain"](#lookup_chain) that is in the list. The
comparison ignores case and treats `_` as `-`. The answer is spelt as in
your list.

When there is none, returns `$default`, or `undef` if you give none.

This is stricter and simpler than ["language"](#language), and does not change what that
returns. A visitor asking for `en-GB` gets your `en`, but one asking for
`en` does not get your `en-GB`: list both if you want that. Unlike
["language"](#language), it works with tags such as `zh-Hant` and `es-419`.

#### Api Specification

##### Input

```perl
{
    default => { type => 'string', optional => 1, position => 0 },
}
```

##### Output

```perl
{
    type     => 'string',
    optional => 1,
}
```

##### Domains

```
Input    Valid                        Invalid and the result
-------  ---------------------------  ----------------------
default  any value, including "" and  none
         text outside ASCII; it is
         returned unchanged
```

#### Example

```perl
my $l = CGI::Lingua->new(supported => ['en', 'zh-Hant']);
# Accept-Language: zh-Hant-TW
print $l->lookup('en'), "\n";       # zh-Hant
```

### Content\_Language

Returns the tag of the language negotiated by ["language"](#language), for the HTTP
`Content-Language` header or the HTML `lang` attribute: for example `'en'`
or `'en-GB'`.

Returns `undef` when ["language"](#language) is `'Unknown'`.

#### Api Specification

##### Input

```
{}
```

##### Output

```perl
{
    type     => 'string',
    optional => 1,
}
```

##### Domains

No arguments. The domain is that of the request: see ["language"](#language).

#### Example

```perl
my $tag = $l->content_language() // 'en';
print qq{<html lang="$tag">\n};
```

### Language\_Headers

Returns the HTTP headers that describe the choice of language, as a reference
to an array of names and values, the form PSGI uses:

```perl
['Content-Language' => 'en-GB', 'Vary' => 'Accept-Language']
```

`Vary` tells caches that the page depends on the `Accept-Language` header of
the request, so it is always returned. `Content-Language` is left out when
there is no language to name.

Takes these optional arguments, as a list:

- `vary`

    The `Vary` value your program already has, for example `'Cookie'`.
    `Accept-Language` is added to it unless it is there, or the value is `*`.

- `content_language`

    The tag of the language you are really sending, if it is not
    ["content\_language"](#content_language), for example the answer from ["lookup($default)"](#lookup-default).

**Caching:** if the language can come from the visitor's IP address (no
`dont_use_ip`), `Vary` cannot express that, so do not let shared caches keep
the page (for example send `Cache-Control: private`).

#### Api Specification

##### Input

```perl
{
    vary             => { type => 'string', optional => 1 },
    content_language => { type => 'string', optional => 1 },
}
```

##### Output

```perl
{
    type => 'arrayref',
}
```

##### Domains

```
Input             Valid                         Invalid and the result
----------------  ----------------------------  ------------------------------
vary              0 to 1024 of A-Z a-z 0-9      longer, CR, LF, others:
                  - _ * , space tab             warning; the value is dropped
content_language  tags of 1 to 8 letters, then  "" and anything else: warning,
                  subtags of 1 to 8, separated  no Content-Language
                  by commas; undef for the
                  negotiated one
```

#### Example

```perl
my %headers = @{$l->language_headers(vary => 'Cookie')};
print "$_: $headers{$_}\r\n" for sort keys %headers;

# Name the language found by lookup()
my $headers = $l->language_headers(content_language => $l->lookup('en'));
```

#### Messages

These are warnings. `language_headers()` does not die.

```
"language_headers: ignoring an invalid vary value"
    - vary holds characters that do not belong in a list of header names
"language_headers: ignoring an invalid content_language"
    - content_language is not a language tag, or a list of them; no
      Content-Language header is returned
```

### Country

Returns the two-letter country code (ISO 3166-1) of the visitor,
in lower case, for example `'us'`, `'gb'` or `'fr'`.

Returns `undef` when the country cannot be found, for example when
`REMOTE_ADDR` is not set, is not a valid IP address, or is a private
(`192.168.1.1`) or loopback (`127.0.0.1`) address.

In one special case it returns the string `'Unknown'`:
when a source says the address is in the European Union (`EU`),
which is not a country.

Two answers are corrected: `hk` (Hong Kong) is returned as `cn`, and a Whois
record that says `US` with the state `PR` is returned as `pr` (Puerto Rico
has its own country code; RT#131347).

See ["Finding the country"](#finding-the-country) for the order in which the sources are tried.
If you have no GeoIP2 / GeoLite2 database and none of [IP::Country](https://metacpan.org/pod/IP%3A%3ACountry),
[Geo::IP](https://metacpan.org/pod/Geo%3A%3AIP) or [Geo::IPfree](https://metacpan.org/pod/Geo%3A%3AIPfree) installed,
every look-up goes over the network, so please use a `cache` (see ["new"](#new)).

The answer is remembered, so a second call on the same object is fast.

The web services asked are set by the `geo_providers` argument of ["new"](#new).
They need [LWP::Simple::WithCache](https://metacpan.org/pod/LWP%3A%3ASimple%3A%3AWithCache) and [JSON::Parse](https://metacpan.org/pod/JSON%3A%3AParse).
An `XX` answer ("not known") is treated as no answer.
Earlier versions asked geoplugin.net, which no longer has a free tier.

Legacy MaxMind `GeoIP.dat` databases, as used by [Geo::IP](https://metacpan.org/pod/Geo%3A%3AIP), are no
longer updated (Debian's `geoip-database` package is frozen at
2019-12-24), so they can give the wrong country for addresses that
have been reallocated since then.
A MaxMind GeoLite2 database is free (it needs a MaxMind account), is
updated twice a week, and is used before any other local database.
Install [IP::Geolocation::MMDB](https://metacpan.org/pod/IP%3A%3AGeolocation%3A%3AMMDB) or [MaxMind::DB::Reader](https://metacpan.org/pod/MaxMind%3A%3ADB%3A%3AReader) to read it,
and keep it up to date with MaxMind's `geoipupdate` program,
which writes it to `/var/lib/GeoIP` on Debian and Ubuntu.

#### Api Specification

##### Input

```
{}
```

##### Output

```perl
{
    type     => 'string',
    matches  => qr/^(?:[a-z][a-z]|Unknown)$/,
    optional => 1,
}
```

##### Domains

No arguments. The request is the input:

```
Input                Valid                         Invalid and the result
-------------------  ----------------------------  ----------------------
GEOIP_COUNTRY_CODE,  exactly two of A-Z;           ignored with a warning
HTTP_CF_IPCOUNTRY    HTTP_CF_IPCOUNTRY=XX means
                     "not known"
REMOTE_ADDR, public  IPv4 with each part 0 to      undef with a warning
                     255, IPv6, or ::ffff:a.b.c.d
REMOTE_ADDR, local   10/8, 172.16/12,
                     192.168/16, 127/8, ::1,
                     fc00::/7: undef, no warning
```

#### Example

```perl
# Behind Apache mod_geoip: no IP look-up is needed
local $ENV{GEOIP_COUNTRY_CODE} = 'DE';
my $l = CGI::Lingua->new(supported => ['en']);
print $l->country();   # "de"

# From the IP address (the answer depends on your geo database)
local $ENV{REMOTE_ADDR} = '8.8.8.8';
my $l = CGI::Lingua->new(supported => ['en']);
print $l->country() // 'not known';   # "us"
```

#### Messages

These are warnings. `country()` does not die.

```
"GEOIP_COUNTRY_CODE contains an invalid country code; ignoring"
"HTTP_CF_IPCOUNTRY contains an invalid country code; ignoring"
"X.X.X.X isn't a valid IP address"
"cache contains a numeric country: N"
"IP matches to a numeric country"
"... returned unparseable JSON: ..." (naming the web service)
"Discarding malformed country code '...'"
"... lookup failed: ..." (naming the web service)
"Cache get failed: ...", "Cache set failed: ...", "Cache remove failed: ..."
"Discarding malformed cache entry for ..."
"Can't open ... with Geo::IP; not using it"
"Can't open ... with IP::Geolocation::MMDB or MaxMind::DB::Reader; not using it"
```

These are debug messages, sent only to the logger:

```
"Can't determine country from LAN connection X"
"Can't determine country from loopback connection X"
```

#### Pseudocode

```
1. Return the remembered answer if there is one
2. Check GEOIP_COUNTRY_CODE env var (mod_geoip); validate /^[A-Z]{2}\z/
3. Check HTTP_CF_IPCOUNTRY (Cloudflare); skip 'XX'; validate /^[A-Z]{2}\z/
4. Untaint and validate REMOTE_ADDR; return undef if absent or invalid;
   change ::ffff:a.b.c.d into a.b.c.d
5. Skip private and loopback IPs (return undef)
6. Check CHI cache; return cached value if present
7. Try a GeoIP2 / GeoLite2 .mmdb file from @GEOIP2_MMDB (local DB,
   read with IP::Geolocation::MMDB or MaxMind::DB::Reader)
8. Try IP::Country::Fast (local DB)
9. Try Geo::IP (local DB)
10. Try Geo::IPfree (local DB, skip $BROKEN_GEOIPFREE)
11. Try each of geo_providers in turn (LWP::Simple::WithCache
    and JSON::Parse)
12. Last resort: Net::Whois::IP then Net::Whois::IANA
13. Sanitise: discard numeric, normalise HK->CN, handle EU special case,
    discard anything that is not two lower-case letters
14. Store in CHI cache; return result
```

### Locale

Returns a [Locale::Object::Country](https://metacpan.org/pod/Locale%3A%3AObject%3A%3ACountry) object for the visitor's country.
You can use it to find, for example, the currency or the country's name.

HTTP does not send a browser's local settings (such as the currency or the
date format), so this is a **best guess**. It is not always right.

It tries these, in order:

- 1. A language tag such as `en-GB` inside the `HTTP_USER_AGENT` string.
- 2. [HTTP::BrowserDetect](https://metacpan.org/pod/HTTP%3A%3ABrowserDetect), if it is installed.
- 3. ["country"](#country).
- 4. `GEOIP_COUNTRY_CODE`.

Returns `undef` when nothing is found.

#### Api Specification

##### Input

```
{}
```

##### Output

```perl
{
    type     => 'object',
    isa      => 'Locale::Object::Country',
    optional => 1,
}
```

##### Domains

No arguments. Besides the inputs of ["country"](#country):

```
Input            Valid                     Invalid and the result
---------------  ------------------------  ----------------------
HTTP_USER_AGENT  1 to 512 printable ASCII  ignored with a warning
                 characters
```

#### Example

```perl
local $ENV{REMOTE_ADDR} = '8.8.8.8';
my $l = CGI::Lingua->new(supported => ['en']);
if(my $locale = $l->locale()) {
    print $locale->name(), "\n";              # e.g. "United States"
    print $locale->currency()->code(), "\n";  # e.g. "USD"
}
```

#### Messages

```
"HTTP_USER_AGENT contains invalid characters or exceeds length limit; ignoring"
```

#### Pseudocode

```
1. Return the remembered answer if there is one
2. Parse HTTP_USER_AGENT parenthetical for xx-YY language tag
3. Try HTTP::BrowserDetect on the full User-Agent string
4. Fall back to country() IP lookup
5. Fall back to GEOIP_COUNTRY_CODE env var (ISO 3166-1 validated)
6. Return undef if all strategies fail
```

### Time\_Zone

Returns the visitor's time zone, as an IANA time zone name,
for example `'Europe/London'` or `'America/New_York'`.

When `REMOTE_ADDR` is set, it uses a MaxMind GeoIP2 or GeoLite2 City database
(see ["@CGI::Lingua::GEOIP2\_MMDB"](#cgi-lingua-geoip2_mmdb)), then [Geo::IP](https://metacpan.org/pod/Geo%3A%3AIP), if a database is installed,
and otherwise asks the web services in the `timezone_providers` argument of
["new"](#new) (by default country.is; this needs [LWP::UserAgent::Throttled](https://metacpan.org/pod/LWP%3A%3AUserAgent%3A%3AThrottled) and
[JSON::Parse](https://metacpan.org/pod/JSON%3A%3AParse), and [LWP::Protocol::https](https://metacpan.org/pod/LWP%3A%3AProtocol%3A%3Ahttps) for an `https` service).

**Request limits.** Requests to a built-in service are spaced to stay within
its limit, so a process that looks up several visitors in quick succession
waits, up to 0.1 seconds for country.is and 1.4 seconds for ip-api.com. If a service says that its limit is
reached (HTTP status 429, or ip-api.com's `X-Rl: 0`), it is not asked again
until the time it gives, and never for more than an hour. Give a `cache` to
["new"](#new) so that this, and each answer (for an hour), is shared between
processes; this matters for CGI scripts, where every request is a new process.

When `REMOTE_ADDR` is not set (for example on the command line),
it returns the time zone of the computer that runs the program.

Returns `undef` when the time zone cannot be found.

#### Api Specification

##### Input

```
{}
```

##### Output

```perl
{
    type     => 'string',
    matches  => qr/^[A-Za-z][A-Za-z0-9_+\-\/]*$/,
    optional => 1,
}
```

##### Domains

No arguments. Besides REMOTE\_ADDR (as for ["country"](#country), except that private
addresses are looked up too):

```
Input                  Valid                          Invalid and the result
---------------------  -----------------------------  ------------------------
zone, from any source  1 to 51 characters: a letter,  undef with a warning
                       then A-Z a-z 0-9 _ + - /
the zone file          its first word, within its     the next source is tried
                       first 256 bytes
```

#### Example

```perl
local $ENV{REMOTE_ADDR} = '8.8.8.8';
my $l = CGI::Lingua->new(supported => ['en']);
print $l->time_zone() // 'unknown';   # e.g. "America/New_York"
```

#### Messages

These are warnings. `time_zone()` does not die.

```
"Couldn't determine the timezone"
"X.X.X.X isn't a valid IP address"
"LWP::UserAgent::Throttled is absent; cannot ask for the time zone over the web"
"JSON::Parse is absent; cannot read ... answers" (naming the service)
"... returned unparseable JSON: ..."
"... rate limit reached; not asking it for N seconds"
"DateTime::TimeZone::Local failed: ..."
"Discarding malformed timezone '...'"
"... lookup failed: ..."
"Cache get failed: ...", "Cache set failed: ..."
"Discarding malformed cache entry for ..."
"Can't open ... with IP::Geolocation::MMDB or MaxMind::DB::Reader; not using it"
```

#### Pseudocode

```
1. Return the remembered answer if there is one
2. If REMOTE_ADDR is set:
   a. Untaint and validate the IP
   b. Try location/time_zone in a GeoIP2 / GeoLite2 City .mmdb (local DB)
   c. Try Geo::IP->time_zone() (local DB)
   d. Return the zone saved in the cache for this address, if any
   e. Ask each of timezone_providers in turn with
      LWP::UserAgent::Throttled, skipping one that is backing off
3. If REMOTE_ADDR is absent (local/CLI mode):
   a. Read /etc/timezone if readable
   b. Fall back to DateTime::TimeZone::Local->TimeZone()->name()
4. Discard the answer if it does not look like an IANA name
5. Warn "Couldn't determine the timezone" and return undef if all fail
```

### Script($Tag)

Returns the script a language is written in, as an ISO 15924 code such as
`'Latn'`, `'Cyrl'`, `'Arab'`, `'Hans'` or `'Hant'`.

With a language tag, it answers for that tag:

- 1. the script the tag names (`sr-Latn` is `Latn`);
- 2. else the usual script of the language in that region
(`zh-TW` is `Hant`, `pa-PK` is `Arab`);
- 3. else the usual script of the language (`zh` is `Hans`, `sr` is
`Cyrl`). A language not known to use another script is taken to use
`Latn`.

Without a tag (or with `undef`), it answers for the language negotiated by
["language"](#language), using what the visitor said about it: the script or region of
their highest-priority tag in that language, or a locale such as
`sr_RS@latin` on the command line. If they said nothing about that language,
the region comes from their country when it is already known.

Returns `undef` when there is no language, or `$tag` is not a language tag.

A tag with a script, such as `zh-Hant`, in your `supported` list is not
matched by ["language"](#language); use ["lookup($default)"](#lookup-default) for those, and give its
answer to this method.

#### Api Specification

##### Input

```perl
{
    tag => { type => 'string', optional => 1, position => 0 },
}
```

##### Output

```perl
{
    type     => 'string',
    matches  => qr/^[A-Z][a-z]{3}$/,
    optional => 1,
}
```

##### Domains

```
Input  Valid                      Invalid and the result
-----  -------------------------  ----------------------
tag    a language of 2 or 3       anything else: undef
       letters, then subtags of
       1 to 8, joined by - or _;
       undef for the negotiated
       language
```

#### Example

```perl
$l->script('zh-TW');        # Hant
$l->script('sr');   # Cyrl
$l->script('sr-Latn-RS');   # Latn

# Accept-Language: sr-Latn
my $l = CGI::Lingua->new(supported => ['sr']);
print $l->script(), "\n";   # Latn
```

### Is\_Rtl($Tag)

Returns `1` if a language is written from right to left, and `0` if it is
not. It goes by the script (see ["script($tag)"](#script-tag)), not by the language alone:
`az` is left to right, but `az-IR` and `az-Arab` are right to left; Kurdish
(`ku`) is right to left, but `ku-TR` and `ku-Latn` are not.

`$tag` is a language tag, such as the answer from ["lookup($default)"](#lookup-default).
Without one, the negotiated language is used; when there is none, the answer
is `0`.

The right-to-left scripts are Adlam, Arabic, Hanifi Rohingya, Hebrew,
Mandaic, N'Ko, Samaritan, Syriac, Thaana and Yezidi.

#### Api Specification

##### Input

```perl
{
    tag => { type => 'string', optional => 1, position => 0 },
}
```

##### Output

```perl
{
    type     => 'boolean',
    memberof => [0, 1],
}
```

##### Domains

`tag` is as for ["script($tag)"](#script-tag). Anything that is not a language tag gives
`0`.

#### Example

```perl
local $ENV{HTTP_ACCEPT_LANGUAGE} = 'ar';
my $l = CGI::Lingua->new(supported => ['ar', 'en']);
print $l->is_rtl();   # 1
print $l->is_rtl('pa-PK');   # 1
```

### Text\_Direction($Tag)

Returns `'rtl'` (right to left) or `'ltr'` (left to right), as
["is\_rtl($tag)"](#is_rtl-tag) decides it. You can use the value directly in the HTML `dir`
attribute.

When there is no language, it returns `'ltr'`.

#### Api Specification

##### Input

```perl
{
    tag => { type => 'string', optional => 1, position => 0 },
}
```

##### Output

```perl
{
    type     => 'string',
    memberof => ['ltr', 'rtl'],
}
```

##### Domains

`tag` is as for ["script($tag)"](#script-tag). Anything that is not a language tag gives
`'ltr'`.

#### Example

```perl
local $ENV{HTTP_ACCEPT_LANGUAGE} = 'he';
my $l = CGI::Lingua->new(supported => ['he', 'en']);
print '<html dir="', $l->text_direction(), '">';   # <html dir="rtl">
```

### Plural\_Category($N)

Many languages use a different word form for different numbers.
English has two forms ("1 file", "2 files"); Russian has more;
Japanese has only one.

`plural_category($n)` tells you which form to use for the number `$n`
in the chosen language.
It returns one of `'zero'`, `'one'`, `'two'`, `'few'`, `'many'` or
`'other'`. These are the Unicode CLDR plural category names.

The rules for about 70 languages are built in, including Arabic (6 forms),
Slavic languages (3 or 4 forms), Celtic languages (up to 6 forms), Hebrew,
Maltese, Romanian, Latvian, Lithuanian and Slovenian.
Other languages use the English rule: `'one'` for 1, otherwise `'other'`.

Portuguese counts 0 and 1 as `'one'`, as in Brazil.
When the chosen variant is European Portuguese (`pt-PT`), only 1 is.

When no language was found, it always returns `'other'`.

`$n` should be a whole number that is zero or more.
A number with a fractional part is cut down to a whole number first
(2.7 becomes 2).
For full CLDR rules, including fractions, use [Locale::CLDR](https://metacpan.org/pod/Locale%3A%3ACLDR).

#### Api Specification

##### Input

```perl
[
    { type => 'number', min => 0 },
]
```

##### Output

```perl
{
    type     => 'string',
    memberof => ['zero', 'one', 'two', 'few', 'many', 'other'],
}
```

##### Domains

```
Input  Valid                         Invalid and the result
-----  ----------------------------  ------------------------------
$n     0 or more; a fraction is cut  undef: croak
       to a whole number             negative or not a number:
                                     outside the contract; Perl may
                                     warn, and the answer means
                                     nothing
```

#### Example

```perl
local $ENV{HTTP_ACCEPT_LANGUAGE} = 'ru';
my $l = CGI::Lingua->new(supported => ['ru']);
print $l->plural_category(1);    # "one"
print $l->plural_category(3);    # "few"
print $l->plural_category(11);   # "many"
```

#### Messages

```
"plural_category: $n must be defined"
    - dies (croak) when $n is undef
```

### Translation\_File($Dir, $Ext)

Finds the translation file for the chosen language in the directory `$dir`,
and returns its path.

It tries these file names, in order, and returns the first one that is a
readable regular file:

- 1. `$dir/$lang-$sublang.$ext`  (for example `en-gb.json`)
- 2. `$dir/$lang.$ext`           (for example `en.json`)

`$ext` is the file extension. It is `'json'` if you do not give it.
You can write it with or without the dot (`'po'` or `'.po'`).

Returns `undef` when no such file exists, when no language was found,
when `$dir` is `undef`, or when `$dir` or `$ext` is unsafe (see below).
A directory, a device (such as `/dev/urandom`), a broken symbolic link or a
file you cannot read is never returned, even if it has the right name.

For safety, `$dir` must be a non-empty string (not a reference) without
`..` or a null byte, and `$ext` may only contain letters, digits and `-`.
Control characters in a rejected value are shown as `\xNN` in the warning.

#### Api Specification

##### Input

```perl
[
    { type => 'string', min => 1 },
    { type => 'string', min => 1, matches => qr/^\.?[A-Za-z0-9-]+$/, optional => 1 },
]
```

##### Output

```perl
{
    type     => 'string',
    optional => 1,
}
```

##### Domains

```
Input  Valid                        Invalid and the result
-----  ---------------------------  ----------------------------
$dir   non-empty string without     undef: undef
       ".." or NUL; any encoding    others: undef with a warning
       the file system takes
$ext   one or more of A-Z a-z 0-9   undef with a warning
       -, with or without one
       leading dot; undef for json
```

#### Example

```perl
local $ENV{HTTP_ACCEPT_LANGUAGE} = 'en-gb';
my $l = CGI::Lingua->new(supported => ['en-gb', 'en']);

my $path = $l->translation_file('/var/www/i18n');
# '/var/www/i18n/en-gb.json' if it exists,
# else '/var/www/i18n/en.json' if it exists,
# else undef

# A different extension
my $po = $l->translation_file('/var/www/i18n', 'po');
```

#### Messages

These are warnings. `translation_file()` does not die.

```
"translation_file: unsafe directory '...' rejected"
"translation_file: unsafe extension '...' rejected"
```

## Common Pitfalls

- **Configuration files and environment variables win over your arguments**

    ["new"](#new) passes its arguments to [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure).
    If a configuration file (`config_file`) or an environment variable such as
    `CGI__Lingua__supported` sets a value, that value **replaces** the value you
    gave to `new()`.

    Values are replaced, not merged. If you pass `supported => ['en', 'fr']`
    and the configuration file says `supported: [de]`, the object supports only
    `de`, not `en`, `fr` and `de`.
    For nested values (hashes inside hashes) see the rules in [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure).

- **A copy made with `$object->new()` keeps old answers**

    When you call `new()` on an object, the copy starts with every answer that the
    original has already worked out. So if the original has already called
    ["language"](#language), the copy returns the same language,
    even if you give the copy a different `supported` list:

    ```perl
    my $l = CGI::Lingua->new(supported => ['en', 'fr']);
    print $l->language();             # "French"
    my $copy = $l->new(supported => ['en']);
    print $copy->language();          # still "French"
    ```

    Make the copy before you call any other method, or create a new object with
    `CGI::Lingua->new()`.

- **'Unknown' is not the same as undef**

    Some methods return the **string** `'Unknown'` and some return `undef`
    when they do not know the answer. `'Unknown'` is a true value in Perl,
    so `if($l->language())` is always true.

    ```
    Method                    When it does not know
    ------------------------  -----------------------------
    language()                'Unknown'  (never undef)
    requested_language()      'Unknown'  (never undef)
    sublanguage()             undef
    language_code_alpha2()    undef
    sublanguage_code_alpha2() undef
    country()                 undef  ('Unknown' for EU addresses)
    locale()                  undef
    time_zone()               undef
    translation_file()        undef
    is_rtl()                  0
    text_direction()          'ltr'
    plural_category()         'other'
    ```

    Always test with `eq 'Unknown'` or `defined()`, as the table shows.

    `undef` really is one value, even in list context, so it is safe to build a
    hash from the results:

    ```perl
    my %vars = (country => $l->country(), zone => $l->time_zone());
    # $vars{zone} is the time zone even when country() is undef
    ```

- **plural\_category() returns 'other' when there is no language**

    When no supported language was found, `plural_category(1)` returns
    `'other'`, not `'one'`. Have an `'other'` form for every message.
    `plural_category(undef)` dies.

- **`supported => 0` and `supported => ''` count as missing**

    A false value for `supported` is treated as if you did not give it,
    so `new()` dies with "You must give a list of supported languages".

- **Answers are worked out once, then remembered**

    The first call to a language method reads `%ENV` and remembers the answer.
    If you change `%ENV` afterwards, the object does not notice.
    Create a new object for each web request.

- **country() reads REMOTE\_ADDR when you call it**

    Except for objects made by ["from\_env($env)"](#from_env-env),
    `country()` reads `$ENV{REMOTE_ADDR}` when you **call** it,
    not when you create the object. In tests, call `country()` while
    `REMOTE_ADDR` still has the value you want:

    ```perl
    {
        local $ENV{REMOTE_ADDR} = '8.8.8.8';
        my $l = CGI::Lingua->new(supported => ['en']);
        $country = $l->country();    # correct: inside the block
    }
    ```

- **A bad header is ignored completely**

    If `HTTP_ACCEPT_LANGUAGE` is longer than 256 characters, or contains a
    character that is not allowed (see ["ENCODING"](#encoding)), the whole header is ignored
    with a warning. CGI::Lingua then uses the locale (`LC_ALL`, `LC_MESSAGES`,
    `LANG`) or the IP address instead.

- **The supported list holds tags, not names**

    `supported => ['english', 'fr']` supports only French: `'english'` is not a
    language tag, so it is dropped (with a warning). Use `'en'`.

- **Language names are in English**

    ["language"](#language) returns `'French'`, not `'Francais'`, and `'German'`, not
    `'Deutsch'`. Use ["language\_code\_alpha2"](#language_code_alpha2) if you want to show the name in
    the language itself.

- **The logger you pass is replaced**

    [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure) always changes `logger` into a new [Log::Abstraction](https://metacpan.org/pod/Log%3A%3AAbstraction)
    object, so `$l->{logger}` is not the object you passed.

- **Whole objects are only cached when REMOTE\_ADDR is set**

    The answers of an object are read from the cache in ["new"](#new), and written to it
    when the object is destroyed, only when `REMOTE_ADDR` is set.
    On the command line, only smaller look-ups (such as code-to-name) are cached.

- **Local geo databases can be out of date**

    Old `GeoIP.dat` files can give the wrong country for some addresses
    (see ["country"](#country)); use a GeoLite2 database instead.

## Encoding

CGI::Lingua works with ASCII text. This table shows what each input accepts.

```
Input                   Accepted characters        Non-ASCII / UTF-8 / emoji
----------------------  -------------------------  -------------------------
supported               language tags (en, en-gb,   no: entry is ignored,
                        es-419); a plain string     with a warning
                        must be 2-5 chars
HTTP_ACCEPT_LANGUAGE    A-Z a-z 0-9 - , ; = . *     no: header is ignored
                        space and tab (never CR or
                        LF); max 256 chars
lang (CGI::Info)        as HTTP_ACCEPT_LANGUAGE     no: parameter is ignored
LC_ALL, LC_MESSAGES,    A-Z a-z 0-9 _ . - @         no: the variable is
LANG                                                ignored
HTTP_USER_AGENT         printable ASCII             no: user agent ignored
                        (0x20-0x7E), max 512 chars
REMOTE_ADDR             IPv4 or IPv6 address        no: address is rejected
GEOIP_COUNTRY_CODE      exactly two of A-Z          no: value is ignored
HTTP_CF_IPCOUNTRY       exactly two of A-Z          no: value is ignored
translation_file $dir   any, except ".." and NUL    yes, if your file system
                                                    supports it (pass bytes
                                                    encoded as the file
                                                    system expects)
translation_file $ext   A-Z a-z 0-9 -               no: undef is returned
plural_category $n      a number                    not applicable
```

All values that CGI::Lingua returns are plain ASCII: language names
(`'French'`), country names (`'Reunion'`), codes and time zone names.
You do not need to decode them.

## Configuration Variables

Two package variables say where CGI::Lingua looks for files on the local
machine. You do not normally need to change them; tests and unusual
installations can, with `local`:

- `$CGI::Lingua::ZONE_FILE`

    The file that ["time\_zone"](#time_zone) reads when there is no `REMOTE_ADDR` (command-line
    use). The default is `/etc/timezone`. Only a readable regular file is used,
    and only its first 256 bytes are read; otherwise [DateTime::TimeZone](https://metacpan.org/pod/DateTime%3A%3ATimeZone) is used.

    ```
    local $CGI::Lingua::ZONE_FILE = '/srv/myapp/timezone';
    ```

- `@CGI::Lingua::GEOIP_DAT`

    The places where ["country"](#country) and ["time\_zone"](#time_zone) look for the legacy MaxMind
    `GeoIP.dat` used by [Geo::IP](https://metacpan.org/pod/Geo%3A%3AIP); the first readable regular file is used. The
    default is `/usr/share/GeoIP/GeoIP.dat` and `/usr/local/share/GeoIP/GeoIP.dat`
    (and `c:/GeoIP/GeoIP.dat` first, on Windows). A file that [Geo::IP](https://metacpan.org/pod/Geo%3A%3AIP) cannot
    open is skipped with the warning `"Can't open ... with Geo::IP; not using it"`.

    ```
    local @CGI::Lingua::GEOIP_DAT = ('/opt/geo/GeoIP.dat');
    ```

- `@CGI::Lingua::GEOIP2_MMDB`

    The places where ["country"](#country) and ["time\_zone"](#time_zone) look for a MaxMind GeoIP2 or
    GeoLite2 database (a `.mmdb` file); the first readable regular file is used.
    The default is `GeoIP2-City.mmdb`, `GeoLite2-City.mmdb`,
    `GeoIP2-Country.mmdb` and `GeoLite2-Country.mmdb`, in that order, in each of
    `/var/lib/GeoIP`, `/usr/share/GeoIP` and `/usr/local/share/GeoIP` (and
    `c:/GeoIP` first, on Windows). Only a City database holds time zones.

    The file is read with [IP::Geolocation::MMDB](https://metacpan.org/pod/IP%3A%3AGeolocation%3A%3AMMDB) (fast, needs the libmaxminddb
    C library) or, if that is not installed, [MaxMind::DB::Reader](https://metacpan.org/pod/MaxMind%3A%3ADB%3A%3AReader) (pure Perl,
    installed with [GeoIP2::Database::Reader](https://metacpan.org/pod/GeoIP2%3A%3ADatabase%3A%3AReader)). If neither is installed the
    database is not used. A file that neither can open is skipped with the warning
    `"Can't open ... with IP::Geolocation::MMDB or MaxMind::DB::Reader; not using it"`.

    ```
    local @CGI::Lingua::GEOIP2_MMDB = ('/srv/geo/GeoLite2-City.mmdb');
    ```

## Limitations

- **Scripts come from a small built-in table**

    ["script($tag)"](#script-tag) knows the common languages and regions, not all of CLDR.

- **language() does not match tags that name a script**

    `zh-Hant` or `sr-Latn` in `supported` are found by ["lookup($default)"](#lookup-default),
    not by ["language"](#language).

- **plural\_category() uses embedded CLDR rules, not Locale::CLDR**

    The embedded rules cover ~70 languages and truncate fractional `$n` to an
    integer.  For full CLDR v42 accuracy (including fractional forms and
    languages not in the table) install and use `Locale::CLDR` directly.

- **The logger is always a Log::Abstraction object**

    The `logger` argument can be an object with `warn()`, `info()` and
    `error()` methods, or any value that [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure) accepts (such as an
    array reference or a hash reference of options).  In every case
    [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure) replaces it with a [Log::Abstraction](https://metacpan.org/pod/Log%3A%3AAbstraction) object.  An object
    that is missing one of the three methods is rejected by ["new"](#new).

- **Regions are matched by name, not by what they contain**

    `es-419` in `supported` is chosen for a visitor who asks for `es-419`, but
    not for one who asks for `es-AR`, although Argentina is in Latin America.

- **Whois lookups are slow and unreliable**

    Without a GeoIP2 / GeoLite2 database, `IP::Country`, `Geo::IP`, or `Geo::IPfree`, `country()`
    falls back to Whois queries against live RIPE/ARIN/IANA servers.  These can
    time out under load.  Install at least one local geo-database module and enable
    the CHI cache to avoid this.

- **Private methods are accessible from outside the package**

    The `_*` methods use the naming convention for privacy but Perl does not enforce
    it.  `Sub::Private` or `Sub::Protected` should be added once all white-box
    tests (`t/function.t`, `t/extended_tests.t`) are updated to use the public API
    exclusively.

- **IPv4-mapped IPv6 addresses are normalised to IPv4**

    `REMOTE_ADDR` values in the form `::ffff:a.b.c.d` (RFC 4291 section 2.5.5)
    are silently rewritten to the embedded `a.b.c.d` IPv4 address before any
    geo-lookup.  This is correct for country detection purposes but means the raw
    address string is not preserved in cache keys or log messages.

- **Link-local addresses depend on Data::Validate::IP**

    When [Data::Validate::IP](https://metacpan.org/pod/Data%3A%3AValidate%3A%3AIP) is installed, a link-local address (`169.254.x.x`
    or `fe80::/10`) is not treated as private, so ["country"](#country) looks it up. Without
    that module it is treated as private, and ["country"](#country) returns `undef` at once.

- **EU country code is irresolvable (with one exception)**

    IP addresses that Whois reports as country `EU` are mapped to `'Unknown'`
    unless they fall within Baidu's known subnet (RT-86809).  There is no ISO
    3166-1 country code for the European Union.

- **country() does not cache undef results**

    When `country()` cannot determine a country (private IPs, loopback,
    unresolvable addresses), it returns `undef` without storing the result.  A
    second call on the same object repeats the full validation pipeline.  This is
    intentional: `country()` reads `REMOTE_ADDR` at call time rather than at
    construction time, so caching `undef` would return a wrong answer if
    `REMOTE_ADDR` changes between calls.  In practice this is rarely a problem
    because `country()` is called once per request and CGI applications typically
    create a fresh object per request.

## Author

Nigel Horne, `<njh at nigelhorne.com>`

## Bugs

Uses [I18N::AcceptLanguage](https://metacpan.org/pod/I18N%3A%3AAcceptLanguage) to find the highest priority accepted language.
This means that if you support languages at a lower priority, it may be missed.

Please report any bugs or feature requests to `bug-cgi-lingua at rt.cpan.org`,
or through the web interface at
[http://rt.cpan.org/NoAuth/ReportBug.html?Queue=CGI-Lingua](http://rt.cpan.org/NoAuth/ReportBug.html?Queue=CGI-Lingua).
I will be notified, and then you'll
automatically be notified of progress on your bug as I make changes.

## See Also

- [Configure an Object at Runtime](https://metacpan.org/pod/Object%3A%3AConfigure)
- [Test Dashboard](https://nigelhorne.github.io/CGI-Lingua/coverage/)
- VWF - Versatile Web Framework [https://github.com/nigelhorne/vwf](https://github.com/nigelhorne/vwf)
- [HTTP::BrowserDetect](https://metacpan.org/pod/HTTP%3A%3ABrowserDetect)
- [I18N::AcceptLanguage](https://metacpan.org/pod/I18N%3A%3AAcceptLanguage)
- [Locale::Country](https://metacpan.org/pod/Locale%3A%3ACountry)

## Support

This module is provided as-is without any warranty.

You can find documentation for this module with the perldoc command.

```
perldoc CGI::Lingua
```

You can also look for information at:

- MetaCPAN

    [https://metacpan.org/release/CGI-Lingua](https://metacpan.org/release/CGI-Lingua)

- RT: CPAN's request tracker

    [https://rt.cpan.org/NoAuth/Bugs.html?Dist=CGI-Lingua](https://rt.cpan.org/NoAuth/Bugs.html?Dist=CGI-Lingua)

- CPANTS

    [http://cpants.cpanauthors.org/dist/CGI-Lingua](http://cpants.cpanauthors.org/dist/CGI-Lingua)

- CPAN Testers' Matrix

    [http://matrix.cpantesters.org/?dist=CGI-Lingua](http://matrix.cpantesters.org/?dist=CGI-Lingua)

- CPAN Testers Dependencies

    [https://cpandeps.grinnz.com/?dist=CGI-Lingua](https://cpandeps.grinnz.com/?dist=CGI-Lingua)

## Formal Specification

This section describes each method in the Z notation.
You do not need it to use the module.

### Types and State

```
[LANGTAG, LANGNAME, CNAME, IPADDR, PATH, ZONE, LOCALE]

CC2      == { s : seq CHAR | #s = 2 ∧ ran s ⊆ 'a'..'z' }
LC2      == CC2
PLURAL   ::= zero | one | two | few | many | other
GEO      ::= unknown | absent | present
DIR      ::= ltr | rtl
RTL_SCRIPTS == { Adlm, Arab, Hebr, Mand, Nkoo, Rohg, Samr, Syrc, Thaa, Yezi }
script : LANGTAG ⇸ SCRIPT   -- named, else likely for language and region

⊥ marks a value that has not been worked out yet (or is undef).

┌─ Lingua ──────────────────────────────────────────────────────
│ supported   : seq LANGTAG
│ slanguage   : LANGNAME ∪ {Unknown, ⊥}
│ rlanguage   : LANGNAME ∪ {Unknown, ⊥}
│ code2       : LC2 ∪ {⊥}
│ subcode2    : CC2 ∪ {⊥}
│ variety     : (CC2 ∪ CC3 ∪ M49) ∪ {⊥}
│ sublanguage : CNAME ∪ {⊥}
│ country     : CC2 ∪ {Unknown, ⊥}
│ locale      : LOCALE ∪ {⊥}
│ timezone    : ZONE ∪ {⊥}
│ ipc, gip, gipf : GEO
│ dont_use_ip : 𝔹
├───────────────────────────────────────────────────────────────
│ slanguage ∉ {Unknown, ⊥} ⇒
│     code2 ≠ ⊥ ∧ (∃ t : ran supported • base(t) = code2)
│ slanguage = Unknown ⇒ code2 = ⊥ ∧ subcode2 = ⊥ ∧ variety = ⊥
│ subcode2 ≠ ⊥ ⇒ code2 ≠ ⊥
│ sublanguage ≠ ⊥ ⇒ variety ≠ ⊥
│ (slanguage = ⊥) ⇔ (rlanguage = ⊥)
└───────────────────────────────────────────────────────────────

request   : ENV ⇸ seq (LANGTAG × ℝ)   -- lang param, Accept-Language or locale
negotiate : seq (LANGTAG × ℝ) × seq LANGTAG ⇸ LANGTAG
geo       : IPADDR ⇸ CC2              -- first answer of the geo sources
official  : CC2 ⇸ LANGTAG             -- official language of a country

┌─ Resolve ─────────────────────────────────────────────────────
│ ΔLingua
│ env? : ENV
├───────────────────────────────────────────────────────────────
│ slanguage = ⊥
│ let t == negotiate(request(env?), supported) •
│   t ≠ ⊥ ⇒ slanguage' = name(base(t)) ∧ code2' = base(t)
│          ∧ subcode2' = variety(t)
│   t = ⊥ ∧ ¬ dont_use_ip ∧ official(geo(env?.REMOTE_ADDR)) ∈ ran supported
│          ⇒ slanguage' = name(official(geo(env?.REMOTE_ADDR)))
│   otherwise slanguage' = Unknown
│ rlanguage' ≠ ⊥
└───────────────────────────────────────────────────────────────

EnsureResolved ≙ (Resolve ∨ (ΞLingua ∧ slanguage ≠ ⊥))
```

### New

```
┌─ New ─────────────────────────────────────────────────────────
│ Lingua'
│ supported? : LANGTAG ∪ seq LANGTAG
│ cache? : CACHE ∪ {⊥}
│ env? : ENV
├───────────────────────────────────────────────────────────────
│ supported? ∈ LANGTAG ⇒ 2 ≤ #supported? ≤ 5
│ supported' = (if supported? ∈ LANGTAG then ⟨supported?⟩ else supported?)
│                 ↾ SUPPORTED_TAGS        -- other entries dropped, with a warning
│ ipc' = gip' = gipf' = unknown
│ dont_use_ip' = dont_use_ip?             -- never taken from the cache
│ let ip == untaint_ip(env?.REMOTE_ADDR); saved == decode(cache?(key(ip))) •
│ (cache? ≠ ⊥ ∧ ip ≠ ⊥ ∧ key(ip) ∈ dom cache?
│      ∧ (∀ f : dom saved ∩ dom RESTORABLE • saved(f) ∈ RESTORABLE(f)))
│     ⇒ (∀ f : dom saved ∩ dom RESTORABLE • θLingua'.f = saved(f))
│ (cache? ≠ ⊥ ∧ ip ≠ ⊥ ∧ key(ip) ∈ dom cache?
│      ∧ (∃ f : dom saved ∩ dom RESTORABLE • saved(f) ∉ RESTORABLE(f)))
│     ⇒ key(ip) ∉ dom cache?'            -- poisoned entry removed, with a warning
│ otherwise
│     slanguage' = rlanguage' = country' = locale' = timezone' = ⊥
└───────────────────────────────────────────────────────────────

RESTORABLE : FIELD ⇸ ℙ seq CHAR
RESTORABLE ≙ { slanguage, rlanguage, sublanguage ↦ NAME,
               slanguage_code_alpha2, sublanguage_code_alpha2 ↦ LANGCODE,
               country ↦ CC2 ∪ {Unknown} }

NewError ≙ [ supported? = ⊥ ∨ supported? ∉ LANGTAG ∪ seq LANGTAG
             ∨ (info? ≠ ⊥ ∧ ¬ can(info?, lang) ∧ ¬ can(info?, AUTOLOAD)) ] ⇒ croak
```

### Language

```
┌─ Language ────────────────────────────────────────────────────
│ EnsureResolved
│ result! : LANGNAME ∪ {Unknown}
├───────────────────────────────────────────────────────────────
│ result! = slanguage'
└───────────────────────────────────────────────────────────────

PreferredLanguage ≙ Language
Name              ≙ Language
```

### Sublanguage

```
┌─ Sublanguage ─────────────────────────────────────────────────
│ EnsureResolved
│ result! : CNAME ∪ {⊥}
├───────────────────────────────────────────────────────────────
│ result! = sublanguage'
└───────────────────────────────────────────────────────────────
```

### Language\_Code\_alpha2

```
┌─ LanguageCodeAlpha2 ──────────────────────────────────────────
│ EnsureResolved
│ result! : LC2 ∪ {⊥}
├───────────────────────────────────────────────────────────────
│ result! = code2'
│ slanguage' = Unknown ⇒ result! = ⊥
└───────────────────────────────────────────────────────────────

CodeAlpha2 ≙ LanguageCodeAlpha2
```

### Sublanguage\_Code\_alpha2

```
┌─ SublanguageCodeAlpha2 ───────────────────────────────────────
│ EnsureResolved
│ result! : CC2 ∪ {⊥}
├───────────────────────────────────────────────────────────────
│ result! = subcode2'
└───────────────────────────────────────────────────────────────
```

### Sublanguage\_Code

```
┌─ SublanguageCode ─────────────────────────────────────────────
│ EnsureResolved
│ result! : (CC2 ∪ CC3 ∪ M49) ∪ {⊥}
├───────────────────────────────────────────────────────────────
│ result! = variety'
│ -- the region of the matched tag; subcode2' = variety' when it
│ -- has two letters, and ⊥ otherwise
└───────────────────────────────────────────────────────────────
```

### Requested\_Language

```
┌─ RequestedLanguage ───────────────────────────────────────────
│ EnsureResolved
│ result! : seq CHAR
├───────────────────────────────────────────────────────────────
│ result! = rlanguage'
│ -- rlanguage' = name(b) ⁀ " (" ⁀ cname(v) ⁀ ")" when the visitor
│ -- asked for base b with variety v; name(b) when no variety;
│ -- Unknown when nothing was asked for.
└───────────────────────────────────────────────────────────────
```

### Country

```
┌─ Country ─────────────────────────────────────────────────────
│ ΔLingua
│ env? : ENV
│ result! : CC2 ∪ {Unknown, ⊥}
├───────────────────────────────────────────────────────────────
│ country ≠ ⊥ ⇒ result! = country ∧ θLingua' = θLingua
│ country = ⊥ ⇒
│   ( env?.GEOIP_COUNTRY_CODE ∈ CC2↑ ⇒ result! = lc(env?.GEOIP_COUNTRY_CODE) )
│   ( env?.HTTP_CF_IPCOUNTRY ∈ CC2↑ \ {XX} ⇒ result! = lc(env?.HTTP_CF_IPCOUNTRY) )
│   ( ip = canon(env?.REMOTE_ADDR) ∈ PUBLIC_IP ⇒ result! = norm(geo(ip)) )
│   ( ip ∉ PUBLIC_IP ⇒ result! = ⊥ )
│ country' = result!
│ ipc' ≠ unknown ∨ ipc' = ipc ;  gip' ≠ unknown ∨ gip' = gip
│ -- norm maps hk ↦ cn, eu ↦ Unknown (or cn for the Baidu subnet),
│ -- and anything ∉ CC2 ↦ ⊥
└───────────────────────────────────────────────────────────────

where CC2↑ is CC2 in upper case, and canon(::ffff:a.b.c.d) = a.b.c.d.
```

### Locale

```
┌─ Locale ──────────────────────────────────────────────────────
│ ΔLingua
│ env? : ENV
│ result! : LOCALE ∪ {⊥}
├───────────────────────────────────────────────────────────────
│ locale ≠ ⊥ ⇒ result! = locale ∧ θLingua' = θLingua
│ locale = ⊥ ⇒ result! = first ⊥-free of
│     ⟨ uatag(env?.HTTP_USER_AGENT), browserdetect(env?.HTTP_USER_AGENT),
│       loc(Country.result!), loc(env?.GEOIP_COUNTRY_CODE) ⟩
│ result! ≠ ⊥ ⇒ locale' = result!
└───────────────────────────────────────────────────────────────
```

### Time\_Zone

```
┌─ TimeZone ────────────────────────────────────────────────────
│ ΔLingua
│ env? : ENV
│ result! : ZONE ∪ {⊥}
├───────────────────────────────────────────────────────────────
│ timezone ≠ ⊥ ⇒ result! = timezone
│ timezone = ⊥ ∧ env?.REMOTE_ADDR ≠ ⊥ ⇒
│     result! = first ⊥-free of ⟨ mmdb_tz(ip), geoip_tz(ip), web_tz(ip) ⟩
│ timezone = ⊥ ∧ env?.REMOTE_ADDR = ⊥ ⇒
│     result! = first ⊥-free of ⟨ etc_timezone, local_tz ⟩
│ result! ∉ ZONE ⇒ result! = ⊥
│ timezone' = result!
└───────────────────────────────────────────────────────────────
```

### Is\_Rtl

```
┌─ IsRtl ───────────────────────────────────────────────────────
│ EnsureResolved
│ result! : {0, 1}
├───────────────────────────────────────────────────────────────
│ tag? : LANGTAG ∪ {⊥}
│ result! = 1 ⇔ script(tag? or negotiated) ∈ RTL_SCRIPTS
└───────────────────────────────────────────────────────────────
```

### Text\_Direction

```
┌─ TextDirection ───────────────────────────────────────────────
│ IsRtl
│ dir! : DIR
├───────────────────────────────────────────────────────────────
│ dir! = (if result! = 1 then rtl else ltr)
└───────────────────────────────────────────────────────────────
```

### Plural\_Category

```
PLURAL_RULES : LC2 ⇸ (ℕ → PLURAL)
english == λ n : ℕ • (if n = 1 then one else other)

┌─ PluralCategory ──────────────────────────────────────────────
│ EnsureResolved
│ n? : ℝ
│ result! : PLURAL
├───────────────────────────────────────────────────────────────
│ n? ≠ ⊥
│ code2' = ⊥ ⇒ result! = other
│ code2' = "pt" ∧ subcode2' = "pt" ⇒ result! = english(trunc n?)
│ otherwise
│   code2' ∈ dom PLURAL_RULES ⇒ result! = PLURAL_RULES(code2')(trunc n?)
│   code2' ∉ dom PLURAL_RULES ∪ {⊥} ⇒ result! = english(trunc n?)
└───────────────────────────────────────────────────────────────

PluralError ≙ [ n? = ⊥ ] ⇒ croak
```

### Translation\_File

```
┌─ TranslationFile ─────────────────────────────────────────────
│ EnsureResolved
│ dir? : PATH ∪ {⊥}
│ ext? : seq CHAR ∪ {⊥}
│ files : ℙ PATH                       -- readable regular files
│ result! : PATH ∪ {⊥}
├───────────────────────────────────────────────────────────────
│ e == (if ext? = ⊥ then "json" else strip_dot(ext?))
│ (dir? = ⊥ ∨ dir? = ⟨⟩ ∨ ".." ⊆ dir? ∨ NUL ∈ ran dir?
│     ∨ ¬ (ran e ⊆ ALNUM ∪ {'-'})) ⇒ result! = ⊥
│ otherwise
│   cands == ⟨ code2' ⁀ "-" ⁀ subcode2' | subcode2' ≠ ⊥ ⟩ ⁀ ⟨ code2' | code2' ≠ ⊥ ⟩
│   result! = first p : ran cands • dir? ⁀ "/" ⁀ p ⁀ "." ⁀ e ∈ files
│             (⊥ if there is none)
└───────────────────────────────────────────────────────────────
```

## State Diagram

A CGI::Lingua object has several independent parts. Each part starts
empty and is filled in the first time a method needs it.
After that, the part does not change (it is remembered).

Part 1: the language (used by language(), preferred\_language(), name(),
sublanguage(), language\_code\_alpha2(), code\_alpha2(),
sublanguage\_code\_alpha2(), sublanguage\_code(), requested\_language(),
script(), is\_rtl(), text\_direction(), content\_language(),
language\_headers(), plural\_category(), translation\_file())

```perl
                              new()
                                |
                                v
                  +---------------------------+
                  |   LANGUAGE NOT CHECKED    |
                  |   _slanguage = undef      |
                  +---------------------------+
                                |
             first call to any language method:
             take the request (see below) and compare it
             with the supported list
                                |
              +-----------------+------------------+
              |                                    |
         a match                               no match
              |                                    |
              |                      +-------------+-------------+
              |                      |                           |
              |               dont_use_ip is false         dont_use_ip
              |               side effect: country()       is true
              |               is called (Part 2), and           |
              |               the country's official            |
              |               language is tried                 |
              |                 |               |               |
              |            supported     not supported          |
              v                 v               v               v
       +----------------------------+   +------------------------------+
       |          MATCHED           |   |          UNMATCHED           |
       | language() = 'English' ... |   | language() = 'Unknown'       |
       | language_code_alpha2() set |   | language_code_alpha2() undef |
       +----------------------------+   +------------------------------+

    Both MATCHED and UNMATCHED are final: later calls return the same
    answers, even if %ENV changes.

    The request is the first of: the lang param; HTTP_ACCEPT_LANGUAGE;
    the first of LC_ALL, LC_MESSAGES and LANG that is set and not
    empty.  It is read once, by the first method that needs it, which
    may be lookup() or lookup_chain(); they use it too but leave
    Part 1 alone.
```

Part 2: the country (used by country(), locale(), and the language IP path)

```
+----------------------+   country(): REMOTE_ADDR missing, invalid,
|  COUNTRY NOT KNOWN   |---------------------------------------------+
|  _country = undef    |   private or loopback, or no source answers |
+----------------------+<--------------------------------------------+
           |                (returns undef; NOT remembered, so the
           |                 next call tries again)
           | country(): a source gives a valid code
           | side effects: geo modules loaded, sentinels set, value
           |               stored in cache (if any); a code from
           |               GEOIP_COUNTRY_CODE or HTTP_CF_IPCOUNTRY
           |               loads and stores nothing
           v
+----------------------+
|    COUNTRY KNOWN     |  later calls return the same value
|  _country = 'xx'     |  (or 'Unknown' for EU addresses)
+----------------------+
```

Part 3: each geo source (GeoIP2 .mmdb, IP::Country, Geo::IP, Geo::IPfree)

```perl
+-----------+  first use: module loads   +-----------+
|  UNKNOWN  |--------------------------->|  PRESENT  |
|   (-1)    |                            |    (1)    |
+-----------+--------------------------->+-----------+
               first use: module or      +-----------+
               database is missing ----->|  ABSENT   |
                                         |    (0)    |
                                         +-----------+
```

Part 4: locale() and time\_zone()

```
+------------+  locale() / time_zone() finds a value  +------------+
| NOT KNOWN  |--------------------------------------->|   KNOWN    |
|  (undef)   |<-------+                               | remembered |
+------------+        | nothing found: returns undef, +------------+
      |               | stays NOT KNOWN (time_zone()
      +---------------+ also warns)
```

Part 5: the life of the object

```
new() ----------------------> ALIVE ----------------------> DESTROYED
  |   no cache entry, or        ^      object goes out of     side effect:
  |   no REMOTE_ADDR            |      scope (DESTROY)        if cache and
  |                             |                             REMOTE_ADDR are
  +---- valid cache entry ------+                             set, answers
  |     found (the seven answer |                             that the cache
  |     fields restored, each   |                             entry does not
  |     checked; geo sentinels  |                             hold yet are
  |     reset to UNKNOWN; with  |                             added to it
  |     a lang param, only the  |                             (as JSON); the
  |     country is kept)        |                             others are
  |                             |                             left alone
  +---- malformed cache entry --+
  |     found (removed, warned;
  |     answers worked out again)
  |
  +---- REMOTE_ADDR not a valid address: the cache is not used
  |
  +---- bad arguments ---> croak (no object)

$obj->new() or $obj->new(...) makes a copy in the ALIVE state that
keeps all the answers of $obj (all parts keep their current state).

No argument, configuration file or environment variable can set the
object's private fields (those starting "_"): they are ignored.
```

## License and Copyright

Copyright 2010-2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.
