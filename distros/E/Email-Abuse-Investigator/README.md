## Name

Email::Abuse::Investigator - Analyse spam email to identify originating hosts,
hosted URLs, and suspicious domains

## Version

Version 0.15

## Synopsis

**Pattern 1: print a report about one message saved in a file**

```perl
use strict;
use warnings;
use Email::Abuse::Investigator;

open(my $fh, '<:raw', 'spam.eml') or die "Cannot open spam.eml: $!";
my $raw = do { local $/; <$fh> };    # read the whole file
close($fh);

my $analyser = Email::Abuse::Investigator->new();
$analyser->parse_email($raw);
print $analyser->report();
```

**Pattern 2: list the addresses to complain to, and the text to send them**

```perl
use Email::Abuse::Investigator;

my $raw = do { local $/; binmode(STDIN); <STDIN> };
my $analyser = Email::Abuse::Investigator->new()->parse_email($raw);

foreach my $contact ($analyser->abuse_contacts()) {
    print "$contact->{address} ($contact->{role})\n";
}
foreach my $form ($analyser->form_contacts()) {
    print "Fill in by hand: $form->{form}\n";
}
print $analyser->abuse_report_text();
```

**Pattern 3: check many messages, with one new object for each**

```perl
use Email::Abuse::Investigator;

foreach my $file (glob('spam/*.eml')) {
    open(my $fh, '<:raw', $file) or die "Cannot open $file: $!";
    my $raw = do { local $/; <$fh> };
    close($fh);

    my $analyser = Email::Abuse::Investigator->new(timeout => 5);
    my $risk = $analyser->parse_email($raw)->risk_assessment();
    print "$file: $risk->{level} ($risk->{score})\n";
}
```

**Pattern 4: skip your own mail servers**

```perl
use Email::Abuse::Investigator;

my $analyser = Email::Abuse::Investigator->new(
    trusted_relays => [ '203.0.113.7', '198.51.100.0/24' ],
);
$analyser->parse_email($raw);
my $origin = $analyser->originating_ip();
print $origin ? "Sent from $origin->{ip}\n" : "Sender address not found\n";
```

**Pattern 5: ask where to report a domain, without any message**

```perl
use Email::Abuse::Investigator;

my $analyser = Email::Abuse::Investigator->new();
my $entry = $analyser->provider_abuse_for_host('someone.wixsite.com');
print "Report to $entry->{email}\n" if $entry && $entry->{email};
```

## Description

This module looks at one spam or phishing email and helps you complain about
it.  It answers three questions:

- 1. **Which computer sent the message?**
- 2. **Who hosts the web pages that the message links to?**
- 3. **Who is responsible for the email addresses in the message?**

For each answer it tries to find an **abuse address**: the email address where
a company accepts complaints about its customers.

The module only reads and analyses.  **It never sends email.**  The
`submit_abuse_report` script, shipped with it, does the sending.

The same distribution also handles DMARC aggregate reports (see
["WORDS USED IN THIS DOCUMENT"](#words-used-in-this-document)).  [Email::Abuse::Investigator::DMARC](https://metacpan.org/pod/Email%3A%3AAbuse%3A%3AInvestigator%3A%3ADMARC) reads
them, the `dmarc_abuse` script writes abuse reports from them to files, and
the `submit_dmarc_report` script sends those reports.

## Before You Start

- You need Perl 5.10 or later and the modules in ["REQUIRED MODULES"](#required-modules).
- You need the **complete original message**, with all its header lines.
This is often called "raw", "source" or ".eml".  A forwarded copy, or only
the text you see on screen, is not enough.
- Most analysis needs a working internet connection, because the module
asks DNS, RDAP and WHOIS servers about addresses and domains.
- Some features work only when an optional module is installed.  See
["REQUIRED MODULES"](#required-modules).

## Words Used in This Document

- **header** - a line such as `From:` or `Subject:` at the top of a
message.  The headers end at the first empty line.  The rest is the **body**.
- **Received: header** - a line that each mail server adds when it passes
a message on.  Together they show the path of the message.  The newest is at
the top.
- **IP address** - the number of a computer on the internet, such as
`8.8.8.8` (IPv4) or `2001:4860:4860::8888` (IPv6).
- **private address** - an IP address used only inside a local network,
or reserved for examples.  Nobody can be reported for it.
- **DNS** - the internet's phone book: it turns a name into an IP
address.  A **PTR** or **reverse DNS** (rDNS) lookup does the opposite.  An
**MX** record names a domain's mail server, and an **NS** record names its DNS
server.
- **WHOIS** and **RDAP** - two services that say who owns an IP address or
a domain.  RDAP is the newer one.
- **registrar** - the company where a domain name was bought.
- **registrable domain** - the part of a name that somebody buys:
`example.co.uk` in `www.shop.example.co.uk`.
- **URL shortener** - a service that hides a long web address behind a
short one.  A **redirect cloaker** is a cloud or file-hosting address used in
the same way.
- **SPF**, **DKIM** and **DMARC** - three checks that mail servers use to
see whether a sender is who it claims to be.  A **DMARC aggregate report** is
a daily XML summary that a mail provider sends to the owner of a domain.
- **provider table** - a list built into this module that says, for well
known companies, where their complaints go.
- **cache** - stored answers, so that the same question is not asked
twice.

## Common Pitfalls

### Use a New Object for Each Message

Calling `parse_email()` a second time on the same object clears the results,
but **not all of the old message text**.  Links from the earlier message can
then appear in the new report, and after an empty message the old headers are
still there.  Always call `new()` again for each message.  It is cheap,
because lookup answers are cached outside the object.

### Call Parse\_Email() First

Before `parse_email()`, methods return empty lists or `undef`, not an error.
`risk_assessment()` is surprising: with no message it still reports problems
(no date, no recipient), so it gives `LOW`, not `INFO`.

### Example IP Addresses Give No Result

`192.0.2.x`, `198.51.100.x` and `203.0.113.x` are reserved for examples,
and addresses such as `10.x.x.x` are private.  `originating_ip()` ignores
them all.  A test message that uses only these gives `undef`.

### Give Bytes, Not Decoded Text

Open message files with `'<:raw'`.  If you decode the text first, many
characters are silently deleted.  See ["ENCODING"](#encoding).

### Undef and Missing Values

- `originating_ip()` returns `undef` when no sender is found.  Test it
before you use it: `$origin->{ip}` on `undef` stops your program under
`use strict`.
- "Unknown" is not written the same way everywhere.  The originating IP
and URL results use the text `(unknown)`, `(no reverse DNS)` or
`(unresolved)`.  Domain results from `mailto_domains()` simply **do not
have** the key.  `country` can be `undef`.
- `header_value()` returns an **empty list** in list context when the
header is missing.  Inside a list, write
`scalar($analyser->header_value('Subject'))`.
- Do not pass `timeout => undef` to `new()`.  It is stored as
`undef` and does not fall back to the default.  Leave the key out instead.
- `parse_email(undef)` and `parse_email('')` are accepted and give an
empty result.  `parse_email()` with nothing at all stops your program.

### Settings From Outside Your Program Win

Values from environment variables or configuration files (see
["CONFIGURATION"](#configuration)) **replace** the values that you pass to `new()`.

### How Your Settings Combine With the Built-In Ones

- `trusted_domains` and `url_shorteners` **add to** the built-in lists.
You cannot remove a built-in name.
- A `provider_abuse` entry **replaces** the whole built-in entry for that
domain.  The fields are not merged: if you give only `email`, the built-in
`form`, `note` and `name` for that domain are lost.
- These three tables **cannot** be passed to `new()`.  `new()` accepts
only `timeout`, `trusted_relays` and `verbose`, and any other name stops
your program.

### Do Not Change the Results You Are Given

The hashrefs that methods return are the module's own stored copies.  If you
change one, later calls and reports see your change.  Copy it first.

### The Message Can Lie

Spammers can write any header, including `Authentication-Results:` and
extra `Received:` lines.  The results are good leads, not proof.  Read the
report before you send a complaint.

### A Lookup That Fails Looks Like "Nothing Found"

A time-out or a rate limit gives an empty answer, not an error.

### Trusted Relays Must Be Exact

`trusted_relays` understands single addresses, and IPv4 ranges written as
`address/bits`.  A wrong range, or an IPv6 range, never matches and gives no
warning.

## Encoding

An **encoding** says how characters are stored as bytes.  This module works
with the bytes of the message.  It does not convert between character sets.

- **Message passed to parse\_email()**: pass the raw bytes.  Bytes of
UTF-8 text, including emoji, are kept as they are.
- **Already decoded Perl text** is **not** safe.  Every character above
number 255 is deleted, which includes emoji and most non-Latin scripts.
Characters from 128 to 255 stay as single Latin-1 characters.
- **Control characters** (except tab and line ends) are deleted.
- **header\_value()** returns bytes.  A header written in the coded form
`=?UTF-8?B?...?=` is returned as written.  The report decodes it into the
bytes of the character set that it names, and does not convert that set.
- **report() and abuse\_report\_text()** mostly contain bytes, so write them
to a handle with no encoding layer.  An `:encoding(UTF-8)` layer encodes the
bytes a second time and garbles non-ASCII text.
- **Organisation names from RDAP** are decoded characters, unlike the
rest.  A name with non-ASCII letters can therefore look wrong, or cause a
"Wide character" warning, when printed next to message text.
- **Domain names**: write international names in their ASCII form, which
starts with `xn--`.  A non-ASCII name in an email address is not recognised.
- **trusted\_relays** and host names that you pass in must be ASCII.

## Methods

### New( %Options )

Creates a new analyser object.  It holds one message at a time.  Creating it
does no network work.

#### Usage

```perl
my $analyser = Email::Abuse::Investigator->new();

my $analyser = Email::Abuse::Investigator->new(
    timeout        => 15,
    trusted_relays => [ '203.0.113.7', '10.0.0.0/8' ],
    verbose        => 1,
);
```

#### Arguments

All are optional.  Give them as `name => value` pairs, or as one hashref.

- `timeout` (whole number, 0 or more; default 10)

    The number of seconds to wait for one network answer.

- `trusted_relays` (arrayref of strings; default empty)

    Addresses of your own mail servers, so that they are not reported.  Each is
    one address (`203.0.113.7`) or an IPv4 range (`10.0.0.0/8`).

- `verbose` (true or false; default false)

    When true, progress messages are written to standard error.

#### Returns

A new `Email::Abuse::Investigator` object.

#### Side Effects

When the `CHI` module is installed, a cache is created that all objects in
your program share.  Settings from the environment and configuration files are
read (see ["CONFIGURATION"](#configuration)).

#### Messages

`new()` stops with a message from [Params::Validate::Strict](https://metacpan.org/pod/Params%3A%3AValidate%3A%3AStrict) for an unknown
option name, a negative `timeout`, or a value of the wrong type.

#### Api Specification

##### Input

```perl
{
    timeout        => { type => 'integer', optional => 1, min => 0, default => 10 },
    trusted_relays => { type => 'arrayref', element_type => 'string', optional => 1 },
    verbose        => { type => 'boolean', optional => 1, default => 0 },
}
```

##### Output

```perl
{ type => 'object', isa => 'Email::Abuse::Investigator' }
```

### Parse\_Email( $Text )

Gives the message to the object.  Call it once, before the other methods.  It
reads the headers and the body; it does no network work.

#### Usage

```perl
$analyser->parse_email($raw);
$analyser->parse_email(\$raw);     # a reference avoids a copy

# The method returns the object, so calls can be chained
my $risk = Email::Abuse::Investigator->new()->parse_email($raw)->risk_assessment();
```

#### Arguments

- `$text` (string, or reference to a string)

    The complete message as bytes: headers, an empty line, then the body.  Lines
    may end with LF or CRLF.

#### Returns

The same object.

#### Side Effects

Stores the headers, decodes the body (quoted-printable, base64 and multipart)
and notes which mail software was used.  Earlier results are thrown away.

#### Notes

Use a new object for each message: see ["COMMON PITFALLS"](#common-pitfalls).  A damaged
base64 or quoted-printable part does not stop your program.  Multipart
messages nested more than 20 deep produce a warning, and the rest is skipped.

#### Messages

- `parse_email() requires a string or scalar reference`

    You passed another kind of reference, such as an array.

#### Api Specification

##### Input

```perl
{ text => { type => [ 'string', 'scalarref' ], position => 0 } }
```

##### Output

```perl
{ type => 'object', isa => 'Email::Abuse::Investigator' }
```

### Originating\_Ip()

Finds the computer that sent the message.  It reads the `Received:` headers
from the oldest to the newest, and takes the first address that is neither
private nor in `trusted_relays`.

#### Usage

```perl
my $origin = $analyser->originating_ip();
if ($origin) {
    print "$origin->{ip} belongs to $origin->{org}\n";
}
```

#### Arguments

None.  Call `parse_email()` first.

#### Returns

`undef` when no address is found.  Otherwise a hashref:

- `ip` - the address
- `rdns` - its host name, or `(no reverse DNS)`
- `org` - the organisation that owns it, or `(unknown)`
- `abuse` - where to complain, or `(unknown)`
- `country` - two-letter country code, or `undef`
- `confidence` - `high` (two or more public addresses in the path),
`medium` (one), or `low` (taken from the `X-Originating-IP:` header, which
is used only when the path has no public address)
- `note` - a sentence saying where the address came from

#### Side Effects

One reverse DNS lookup and one owner lookup, the first time.

#### Api Specification

##### Input

```
# No arguments
{}
```

##### Output

```perl
{
    type => 'hashref',
    optional => 1,
    keys => {
        ip         => { type => 'string' },
        rdns       => { type => 'string' },
        org        => { type => 'string' },
        abuse      => { type => 'string' },
        country    => { type => 'string', optional => 1 },
        confidence => { type => 'string', memberof => [ 'high', 'medium', 'low' ] },
        note       => { type => 'string' },
    },
}
```

### Embedded\_Urls()

Lists the web addresses (`http://` and `https://`) in the body, with the
owner of each host.

#### Usage

```perl
foreach my $link ($analyser->embedded_urls()) {
    print "$link->{url} is hosted by $link->{org}\n";
}
```

#### Arguments

None.  Call `parse_email()` first.

#### Returns

A list with one hashref for each different address, or an empty list:

- `url` - the web address
- `host` - the host name in it
- `ip` - the address of the host, or `(unresolved)`
- `org`, `abuse` - owner and complaint address, or `(unknown)`
- `country` - country code, or `undef`

#### Side Effects

DNS and owner lookups for each host.  For URL shorteners and redirect
cloakers, **the address is visited** (at most 3 steps) to find where it leads,
if `LWP::UserAgent` is installed.  Visiting a link from a spam message tells
that server that the message was looked at.

#### Notes

The destination found by following a shortener is added to the list; the
short address stays too.  Addresses that start with `//` are read as
`https://`.

#### Api Specification

##### Input

```
# No arguments
{}
```

##### Output

```perl
{ type => 'arrayref', element_type => 'hashref' }   # returned as a list
```

### Mailto\_Domains()

Lists the domains of the email addresses in the message, and looks each one
up.  Addresses are taken from the `From:`, `Reply-To:`, `Return-Path:` and
`Sender:` headers, the `Message-ID:`, DKIM signatures, `List-Unsubscribe:`
(which may also give web addresses) and the body.

#### Usage

```perl
foreach my $domain ($analyser->mailto_domains()) {
    my $registrar = $domain->{registrar} // 'unknown registrar';
    print "$domain->{domain}: $registrar ($domain->{source})\n";
}
```

#### Arguments

None.  Call `parse_email()` first.

#### Returns

A list of hashrefs, or an empty list.  `domain` and `source` (where it was
found) are always present.  The other keys are present only when the lookup
found something:

- `web_ip`, `web_org`, `web_abuse` - the web server
- `mx_host`, `mx_ip`, `mx_org`, `mx_abuse` - the mail server
- `ns_host`, `ns_ip`, `ns_org`, `ns_abuse` - the DNS server
- `registrar`, `registrar_abuse` - where the domain was bought
- `registered`, `expires` - dates
- `recently_registered` - 1 when registered less than 180 days ago
- `whois_raw` - the start of the WHOIS answer

Domains of the **recipients** are left out, and so are well known services
that are never the target of a complaint.

#### Side Effects

Several DNS and WHOIS lookups for each domain.

#### Notes

The `mx_` and `ns_` keys need the `Net::DNS` module.

#### Api Specification

##### Input

```
# No arguments
{}
```

##### Output

```perl
{ type => 'arrayref', element_type => 'hashref' }   # returned as a list
```

### All\_Domains()

Lists every registrable domain in the message, from both the web addresses and
the email addresses.

#### Usage

```perl
print "$_\n" foreach $analyser->all_domains();
```

#### Arguments

None.  Call `parse_email()` first.

#### Returns

A list of lower-case domain names, without repeats.

#### Side Effects

Runs `embedded_urls()` and `mailto_domains()` if they have not run yet.

#### Notes

`Domain::PublicSuffix`, when installed, finds the registrable part more
accurately.

#### Api Specification

##### Input

```
# No arguments
{}
```

##### Output

```perl
{ type => 'arrayref', element_type => 'string' }   # returned as a list
```

### Unresolved\_Contacts()

Lists the hosts and domains for which no complaint address was found, so that
a person can look at them.

#### Usage

```perl
foreach my $item ($analyser->unresolved_contacts()) {
    print "Check by hand: $item->{domain} ($item->{source})\n";
}
```

#### Arguments

None.  Call `parse_email()` first.

#### Returns

A list of hashrefs with `domain`, `type` (`url_host` or `domain`) and
`source`.

#### Side Effects

Runs the other lookups if they have not run yet.

#### Notes

Domains seen only in `From:`, `Return-Path:` or `Sender:` are left out,
because anyone can fake these headers.

#### Api Specification

##### Input

```
# No arguments
{}
```

##### Output

```perl
{ type => 'arrayref', element_type => 'hashref' }   # returned as a list
```

### Sending\_Software()

Lists headers that show which program or web script sent the message.  On
shared web hosting they can name the exact script and account, which helps the
hosting company.

#### Usage

```perl
foreach my $clue ($analyser->sending_software()) {
    print "$clue->{header}: $clue->{value}\n";
}
```

#### Arguments

None.  Call `parse_email()` first.

#### Returns

A list of hashrefs with `header` (lower case), `value` and `note` (what
it means), in header-name order.  The headers looked for are `X-Mailer`,
`User-Agent`, `X-PHP-Originating-Script`, `X-Source`, `X-Source-Host` and
`X-Source-Args`.

#### Side Effects

None.  The data was collected by `parse_email()`.

#### Api Specification

##### Input

```
# No arguments
{}
```

##### Output

```perl
{ type => 'arrayref', element_type => 'hashref' }   # returned as a list
```

### Received\_Trail()

Lists what each mail server wrote about the message.  A mail company can use
these details to find the message in its records.

#### Usage

```perl
foreach my $hop ($analyser->received_trail()) {
    my $id = $hop->{id} // '?';
    print "server id $id\n";
}
```

#### Arguments

None.  Call `parse_email()` first.

#### Returns

A list of hashrefs, oldest first.  `received` is the whole header; `ip`,
`for` (the recipient) and `id` (the server's reference) may each be
`undef`.  Private addresses are included here.

#### Side Effects

None.  The data was collected by `parse_email()`.

#### Api Specification

##### Input

```
# No arguments
{}
```

##### Output

```perl
{ type => 'arrayref', element_type => 'hashref' }   # returned as a list
```

### Risk\_Assessment()

Gives a score that says how much the message looks like spam or phishing, with
the reasons.

#### Usage

```perl
my $risk = $analyser->risk_assessment();
print "$risk->{level}: score $risk->{score}\n";
foreach my $flag (@{ $risk->{flags} }) {
    print "  [$flag->{severity}] $flag->{detail}\n";
}
```

#### Arguments

None.  Call `parse_email()` first.

#### Returns

A hashref with `level`, `score` and `flags`.  Each flag has `severity`,
`flag` (a fixed short name) and `detail` (a sentence).

A HIGH flag adds 3 to the score, MEDIUM adds 2, LOW adds 1 and INFO adds 0.
A score of 9 or more is `HIGH`, 5 or more is `MEDIUM`, 2 or more is `LOW`,
and anything less is `INFO`.

The flag names, by severity:

- HIGH

    `residential_sending_ip` (looks like a home connection), `no_reverse_dns`,
    `spf_fail`, `dkim_fail`, `dmarc_fail`, `display_name_domain_spoof` (the
    shown name mentions another domain), `recently_registered_domain`,
    `domain_expires_soon` (within 30 days), `domain_expired`,
    `lookalike_domain` (contains a well known brand name)

- MEDIUM

    `low_confidence_origin`, `spf_softfail`, `dkim_domain_mismatch` (when DKIM
    did not pass), `missing_date`, `implausible_timezone`,
    `free_webmail_sender`, `reply_to_differs_from_from`,
    `undisclosed_recipients`, `url_shortener`, `redirect_cloaker`

- LOW

    `suspicious_date` (more than 7 days from now), `encoded_subject`,
    `http_not_https`

- INFO

    `high_spam_country`, `dkim_domain_mismatch` (when DKIM passed)

#### Side Effects

Runs the lookups that the checks need.

#### Notes

The SPF, DKIM and DMARC results are read from the
`Authentication-Results:` header.  The module does not check them itself.

#### Api Specification

##### Input

```
# No arguments
{}
```

##### Output

```perl
{
    type => 'hashref',
    keys => {
        level => { type => 'string', memberof => [ 'HIGH', 'MEDIUM', 'LOW', 'INFO' ] },
        score => { type => 'integer', min => 0 },
        flags => { type => 'arrayref' },
    },
}
```

### Abuse\_Report\_Text()

Builds a short plain-text complaint that you can put in an email to an abuse
desk: the risk level, the reasons, the sender's address, the web addresses,
the contacts and the message headers.  The message body is left out.

#### Usage

```perl
my $text = $analyser->abuse_report_text();
foreach my $contact ($analyser->abuse_contacts()) {
    # send $text to $contact->{address} with your own mail code
}
```

#### Arguments

None.  Call `parse_email()` first.

#### Returns

A string that ends with a new line.  It is never empty.

#### Side Effects

Runs the lookups that it needs.

#### Notes

Control characters are removed.  The headers include the recipient's
address, so check that you are happy to share it.

#### Api Specification

##### Input

```
# No arguments
{}
```

##### Output

```perl
{ type => 'string', min => 1 }
```

### Abuse\_Contacts()

Lists the email addresses to complain to.  It collects them from the sender's
network, the web hosts, the domains in the message (web, mail, DNS and
registrar), the mail provider named in the headers, the DKIM signer, the
`List-Unsubscribe:` service and reply addresses in the body.

#### Usage

```perl
my @addresses = map { $_->{address} } $analyser->abuse_contacts();
```

#### Arguments

None.  Call `parse_email()` first.

#### Returns

A list with one hashref for each different address, or an empty list:

- `address` - the email address.  Note: the key is `address`, not `email`.
- `role` - why this address is listed, as one readable string
- `roles` - arrayref of all the reasons
- `note` - extra detail
- `via` - `provider-table`, `ip-whois` or `domain-whois`

#### Side Effects

Runs the lookups that it needs.

#### Notes

Companies that take complaints only through a web page are in
`form_contacts()` instead.  Addresses at the internet address registries are
left out (see `is_referral_address()`).  When the reasons are too long to
read, `role` becomes a summary that starts "N routes:".

#### Api Specification

##### Input

```
# No arguments
{}
```

##### Output

```perl
{ type => 'arrayref', element_type => 'hashref' }   # returned as a list
```

### Provider\_Abuse\_for\_Host()

Looks up one host name in the provider table.  It needs no message and does no
network work.

#### Usage

```perl
my $entry = $analyser->provider_abuse_for_host('digitalocean.com');
print "Use the form at $entry->{form}\n" if $entry && $entry->{form};
```

#### Arguments

- `$host` (string, not empty)

    A host or domain name.  If the full name is not in the table, parts are
    removed from the left until a match is found: `a.wixsite.com` matches
    `wixsite.com`.

#### Returns

`undef` when nothing matches.  Otherwise a hashref with some of `name`
(company), `email`, `form`, `note`, `form_paste`, `form_upload` and
`netnames`.

#### Side Effects

None.

#### Messages

- `provider_abuse_for_host() needs a hostname`

    The host was `undef` or empty.

#### Api Specification

##### Input

```perl
{ host => { type => 'string', min => 1, position => 0 } }
```

##### Output

```perl
{ type => 'hashref', optional => 1 }
```

### Provider\_Abuse\_for\_Network()

Looks up a **network name** in the provider table.  A network name is the label
that WHOIS gives a block of addresses, such as `SD-VIN`, which may look
nothing like the company's name.

#### Usage

```perl
my $entry = $analyser->provider_abuse_for_network('SD-VIN');
```

#### Arguments

- `$name` (string, not empty)

    The network name.  Capital letters, spaces and punctuation do not matter.

#### Returns

The table entry as a hashref, or `undef`.

#### Side Effects

None.

#### Messages

- `provider_abuse_for_network() needs a network name`

    The name was `undef` or empty.

#### Api Specification

##### Input

```perl
{ name => { type => 'string', min => 1, position => 0 } }
```

##### Output

```perl
{ type => 'hashref', optional => 1 }
```

### Is\_Referral\_Address()

Says whether a complaint address is useless because it belongs to an internet
address registry (`afrinic.net`, `apnic.net`, `arin.net`, `lacnic.net`,
`ripe.net`) or is the placeholder `no-email@`.  Mail sent there does not
reach the owner of the network.

#### Usage

```
print "skip\n" if $analyser->is_referral_address('abuse@ripe.net');
```

#### Arguments

- `$address` (string, may be missing)

#### Returns

1 for a referral address.  0 for anything else, including `undef`.

#### Side Effects

None.

#### Api Specification

##### Input

```perl
{ address => { type => 'string', optional => 1, position => 0 } }
```

##### Output

```perl
{ type => 'boolean' }
```

### Form\_Contacts()

Lists the companies that want complaints through a web page, not by email.  A
person has to fill in each form.

#### Usage

```perl
foreach my $form ($analyser->form_contacts()) {
    print "Open $form->{form}\n";
    print "Paste: $form->{form_paste}\n" if $form->{form_paste};
}
```

#### Arguments

None.  Call `parse_email()` first.

#### Returns

A list with one hashref for each different form, or an empty list:
`form` (the web page), `role`, `note`, `via`, and sometimes
`form_domain` (which domain it is about).  `form_paste` and `form_upload`
say what to paste or upload, and may be empty strings.

#### Side Effects

Runs the lookups that it needs.

#### Api Specification

##### Input

```
# No arguments
{}
```

##### Output

```perl
{ type => 'arrayref', element_type => 'hashref' }   # returned as a list
```

### Report()

Builds the full report for a person to read: headers, risk, sender, mail
software, server references, web addresses, domains and where to complain.

#### Usage

```perl
open(my $out, '>:raw', 'report.txt') or die "Cannot write report.txt: $!";
print {$out} $analyser->report();
close($out);
```

#### Arguments

None.  Call `parse_email()` first.

#### Returns

A string that ends with a new line.  It is never empty.

#### Side Effects

Runs all the analysis that has not run yet.

#### Notes

Calling it twice gives the same text.  Use `abuse_report_text()` for the
message that you send to other people.

#### Api Specification

##### Input

```
# No arguments
{}
```

##### Output

```perl
{ type => 'string', min => 1 }
```

### Header\_Value( $Name )

Returns the value of one header of the message.

#### Usage

```perl
my $subject = $analyser->header_value('Subject');
```

#### Arguments

- `$name` (string)

    The header name without the colon.  Capital letters do not matter.

#### Returns

The text after the colon, not decoded.  If the header appears more than
once, the first one.  If it is missing, `undef` (an empty list in list
context).

#### Side Effects

None.

#### Messages

A missing header is not an error.  Calling the method with no name stops your
program with a usage message.

#### Api Specification

##### Input

```perl
{ name => { type => 'string', position => 0 } }
```

##### Output

```perl
{ type => 'string', optional => 1 }
```

## Configuration

[Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure) can change settings without changing your program.  One
way is an environment variable named after the class, with `__` in place of
`::`:

```
export Email__Abuse__Investigator__timeout=30
export Email__Abuse__Investigator__verbose=1
```

Three tables can be extended this way: `trusted_domains`, `url_shorteners`
and `provider_abuse`.  A shell cannot `export` a name that contains a dot, so
use the `env` command:

```
env 'Email__Abuse__Investigator__trusted_domains__example.org=1' \
    abuse_check spam.eml
```

See ["COMMON PITFALLS"](#common-pitfalls) for how these combine, and [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure) for
configuration files.

## How a Domain Is Looked Up

```
domain name
    |
    +-- web server address ----> owner and complaint address
    +-- mail server (MX) ------> owner and complaint address
    +-- DNS server (NS) -------> owner and complaint address
    +-- WHOIS -----------------> registrar, registration and expiry dates
```

## Caching

Two stores save lookups.  Each object remembers its domain results for its
current message.  With the `CHI` module installed, a second store is shared
by every object in your program and keeps answers for one hour.

## Security

- Control characters are removed from WHOIS questions, so a strange
domain name cannot add a second command.
- IP addresses are checked before they are put into an RDAP web address.
- The `abuse_check` and `submit_abuse_report` scripts refuse file
names that contain line ends, zero bytes or `../`.

## ipv6 Support

IPv6 addresses are read from `Received:` headers and looked up like IPv4
addresses.  `trusted_relays` ranges work only for IPv4.  Looking up the IPv6
address of a host needs `Net::DNS`.

## See Also

- [Email::Abuse::Investigator::DMARC](https://metacpan.org/pod/Email%3A%3AAbuse%3A%3AInvestigator%3A%3ADMARC),
[Email::Abuse::Investigator::DMARC::XARF](https://metacpan.org/pod/Email%3A%3AAbuse%3A%3AInvestigator%3A%3ADMARC%3A%3AXARF),
[Email::Abuse::Investigator::Sender](https://metacpan.org/pod/Email%3A%3AAbuse%3A%3AInvestigator%3A%3ASender),
[Email::Abuse::Investigator::Whois](https://metacpan.org/pod/Email%3A%3AAbuse%3A%3AInvestigator%3A%3AWhois)
- [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure)
- [Test Dashboard](https://nigelhorne.github.io/Email-Abuse-Investigator/coverage/)
- [ARIN RDAP](https://rdap.arin.net/)

## Repository

[https://github.com/nigelhorne/Email-Abuse-Investigator](https://github.com/nigelhorne/Email-Abuse-Investigator)

## Support

This module is provided as-is without any warranty.

Please report any bugs or feature requests to `bug-email-abuse-investigator at rt.cpan.org`,
or through the web interface at
[http://rt.cpan.org/NoAuth/ReportBug.html?Queue=Email-Abuse-Investigator](http://rt.cpan.org/NoAuth/ReportBug.html?Queue=Email-Abuse-Investigator).
I will be notified, and then you'll
automatically be notified of progress on your bug as I make changes.

You can find documentation for this module with the perldoc command.

```
perldoc Email::Abuse::Investigator
```

You can also look for information at:

- MetaCPAN

    [https://metacpan.org/dist/Email-Abuse-Investigator](https://metacpan.org/dist/Email-Abuse-Investigator)

- RT: CPAN's request tracker

    [https://rt.cpan.org/NoAuth/Bugs.html?Dist=Email-Abuse-Investigator](https://rt.cpan.org/NoAuth/Bugs.html?Dist=Email-Abuse-Investigator)

- CPAN Testers' Matrix

    [http://matrix.cpantesters.org/?dist=Email-Abuse-Investigator](http://matrix.cpantesters.org/?dist=Email-Abuse-Investigator)

- CPAN Testers Dependencies

    [http://deps.cpantesters.org/?module=Email-Abuse-Investigator](http://deps.cpantesters.org/?module=Email-Abuse-Investigator)

## Required Modules

The following modules are mandatory:

```
autodie                   Carp
Digest::SHA               File::Basename
File::Path                File::Spec
Getopt::Long              IO::Select
IO::Socket::INET          JSON::PP
MIME::Base64              MIME::QuotedPrint
Net::SMTP                 Object::Configure
Params::Get               Params::Validate::Strict
Pod::Usage                POSIX
Readonly                  Readonly::Values::Months
Socket                    Sub::Private
Sub::Protected            Time::Piece
XML::PP
```

The following are optional but strongly recommended:

```
Net::DNS            -- enables MX, NS, AAAA record lookups
LWP::UserAgent      -- enables RDAP (faster and richer than raw WHOIS)
                      and following redirect chains for URL shorteners
                      and cloud-storage redirect cloakers
LWP::ConnCache      -- enables HTTP connection reuse (used with LWP::UserAgent)
HTML::LinkExtor     -- enables structural HTML link extraction with entity decoding
CHI                 -- enables cross-message IP/domain result caching
IO::Socket::IP      -- enables IPv6 WHOIS connections
Domain::PublicSuffix -- enables accurate eTLD+1 domain normalisation
AnyEvent::DNS       -- enables parallel DNS resolution for multiple URL hosts
```

## Limitations

- The message text is not converted between character sets.
- The built-in reader of multipart messages is simple.  It skips parts
that it cannot read, and does not open attached messages.
- `trusted_relays` ranges are IPv4 only.
- WHOIS rate limits are not retried.
- The module is not safe to share between threads.
- DMARC results come from the message headers; no DNS check is made.
- `abuse_contacts()` and `form_contacts()` collect from the same places
with separate code.

## Author

Nigel Horne, `<njh@nigelhorne.com>`

## Formal Specification

This part is for readers who know the Z notation.  You do not need it to use
the module.

### Types

```
[BYTES, STRING]
CACHE_SLOT ::= empty | full
State == [ headers : seq HEADER; body : BYTES; origin, urls, domains, contacts, risk : CACHE_SLOT ]
```

### New

```
new == [ State'; timeout? : N |
         headers' = <> /\ body' = {} /\
         origin' = urls' = domains' = contacts' = risk' = empty ]
```

### Parse\_Email

```perl
parse_email == [ Delta State; text? : BYTES |
         origin' = urls' = domains' = contacts' = risk' = empty /\
         (text? has a header block => headers' = headersOf(text?)) /\
         (text? has no header block => headers' = headers /\ body' = body) ]
```

### Originating\_Ip

```perl
Xi State (cached results may change from empty to full)
result! = first { ip : reverse(received) | ip notin PRIVATE u TRUSTED }
(no such ip => result! = x_originating_ip or undefined)
```

### Embedded\_Urls

```
Xi State (cached results may change from empty to full)
ran result! = { u : urls_in(body) } u { follow(u) | u : shorteners u cloakers }
```

### Mailto\_Domains

```
Xi State (cached results may change from empty to full)
dom result! = domains_of(headers, body) \ (recipients u TRUSTED_DOMAINS)
```

### All\_Domains

```
Xi State (cached results may change from empty to full)
ran result! = registrable (| hosts(embedded_urls) u domains(mailto_domains) |)
```

### Unresolved\_Contacts

```
Xi State (cached results may change from empty to full)
ran result! = (hosts u domains) \ covered(abuse_contacts, form_contacts)
```

### Sending\_Software

```
Xi State (cached results may change from empty to full)
ran result! = { h : headers | h.name in SOFTWARE_HEADERS }
```

### Received\_Trail

```
Xi State (cached results may change from empty to full)
result! = map(tracking, reverse(received))
```

### Risk\_Assessment

```
Xi State (cached results may change from empty to full)
result!.score = (sum f : result!.flags @ w(f.severity))
w = { HIGH |-> 3, MEDIUM |-> 2, LOW |-> 1, INFO |-> 0 }
result!.level = if score >= 9 then HIGH else if score >= 5 then MEDIUM
                else if score >= 2 then LOW else INFO
```

### Abuse\_Report\_Text

```
Xi State (cached results may change from empty to full)
result! = render(risk, origin, urls, contacts, forms, headers) /\ result! /= <>
```

### Abuse\_Contacts

```perl
Xi State (cached results may change from empty to full)
forall c1, c2 : ran result! @ c1.address = c2.address => c1 = c2
forall c : ran result! @ not referral(c.address)
```

### Provider\_Abuse\_for\_Host

```
result! = table(longest suffix s of host? with s in dom table)
```

### Provider\_Abuse\_for\_Network

```
result! in { e : ran table | normalise(name?) in normalise(| e.netnames |) }
or result! = undefined
```

### Is\_Referral\_Address

```perl
result! = 1 <=> local(address?) = 'no-email' \/
                domain(address?) in REGISTRY_DOMAINS_AND_SUBDOMAINS
```

### Form\_Contacts

```perl
Xi State (cached results may change from empty to full)
forall c1, c2 : ran result! @ c1.form = c2.form => c1 = c2
```

### Report

```
Xi State (cached results may change from empty to full)
result! = render(all results) /\ last(result!) = newline
```

### Header\_Value

```
Xi State (cached results may change from empty to full)
result! = (first h : headers | lower(h.name) = lower(name?)).value
```

## State Diagram

An object is in one of these states.

```perl
  new(...)
     |  makes the object; reads settings; creates the shared cache
     v
+-----------+   parse_email(empty or undef)   +---------------+
|  NO       |<---------- (only if nothing was |               |
|  MESSAGE  |             loaded before) -----|  (stays here) |
+-----------+                                 +---------------+
     |
     |  parse_email(message)
     |  stores headers and body; no network
     v
+-----------+   header_value, sending_software, received_trail
|  LOADED   |---+  (answer from the headers; the state does not change)
|           |<--+
+-----------+
     |  originating_ip, embedded_urls, mailto_domains, all_domains
     |  network lookups; the answers are stored
     v
+-----------+
|  PARTLY   |---+  another of the four lookup methods: more lookups
|  ANALYSED |<--+  the same method again: stored answer, no network
+-----------+
     |  risk_assessment, abuse_contacts, form_contacts,
     |  unresolved_contacts, abuse_report_text, report
     |  runs any lookup still missing
     v
+-----------+
|  ANALYSED |---+  any method: stored answers, no new lookups
|           |<--+
+-----------+

From LOADED, PARTLY ANALYSED or ANALYSED:
  parse_email(new message)  -> LOADED, with stored answers cleared.
                               Old body text can survive (see
                               COMMON PITFALLS), so use new() instead.
  parse_email(empty)        -> the old headers and body stay.
```

`provider_abuse_for_host()`, `provider_abuse_for_network()` and
`is_referral_address()` work in every state and change nothing.

## License and Copyright

Copyright 2026 Nigel Horne.

This program is released under the GNU General Public License, version 2
(gpl\_2), as in the `LICENSE` file.
