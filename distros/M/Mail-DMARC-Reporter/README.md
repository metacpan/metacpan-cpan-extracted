# Mail::DMARC::Reporter

## Name

Mail::DMARC::Reporter - create and send DMARC aggregate reports from OpenDMARC history

## Synopsis

The normal job: once a day, read the new history and send yesterday's reports.

```perl
    use strict;
    use warnings;
    use Mail::DMARC::Reporter;

    my $reporter = Mail::DMARC::Reporter->new(
            db => '/var/lib/dmarc-reporter/dmarc.sqlite',
    );

    my $imported = $reporter->import_history('/var/spool/opendmarc/history.dat');
    print "Imported $imported messages\n";

    my $result = $reporter->send_reports(
            org_name => 'Example Receiver',
            email => 'dmarc@receiver.example',
            from => 'dmarc-noreply@receiver.example',
    );
    warn "$_->{domain}: $_->{error}\n" foreach @{ $result->{failed} };
```

Look first, send nothing (a "dry run"):

```perl
    my $result = $reporter->send_reports(
            org_name => 'Example Receiver',
            email => 'dmarc@receiver.example',
            dry_run => 1,
    );

    binmode(STDOUT, ':encoding(UTF-8)');
    foreach my $report (@{ $result->{previews} }) {
            print "To: $report->{recipients}\n$report->{xml}\n";
    }
```

Report a day that was missed:

```perl
    $reporter->send_reports(
            org_name => 'Example Receiver',
            email => 'dmarc@receiver.example',
            date => '2026-12-28',    # a UTC day, as year-month-day
    );
```

See which reports have not arrived yet:

```perl
    foreach my $report ($reporter->pending_reports()) {
            print "$report->{domain}: $report->{status}: ", $report->{error} // '', "\n";
    }
```

Try the module without creating any files (the data is lost when the program
ends):

```perl
    my $reporter = Mail::DMARC::Reporter->new(':memory:');
```

Stop with a clear message if something is wrong:

```perl
    my $count = eval { $reporter->import_history($path) };
    die "Import failed: $@" unless(defined($count));
```

From the command line, without writing any Perl:

```
    dmarc-import-history --history history.dat --db dmarc.sqlite

    dmarc-send-reports --dry-run --db dmarc.sqlite \
            --org-name 'Example Receiver' --email dmarc@receiver.example
```

## Description

**In one sentence:** this module tells other mail systems what your mail server
saw when they, or people pretending to be them, sent you mail.

### Words Used in This Document

- DMARC

    A standard (RFC 7489) that lets the owner of a domain say what a receiver
    should do with mail that pretends to come from that domain, and ask for
    reports about it.  The domain owner publishes this as a text record in DNS,
    called the _DMARC record_.

- DNS

    The Internet's public directory of domain names.

- SPF and DKIM

    Two ways to check that mail really comes from a domain.  SPF checks the
    sending computer's address.  DKIM checks a digital signature in the mail.

- Receiver

    The system that accepts the mail: you.

- Aggregate report

    A summary, in XML, of one day of mail that used one domain name.  It counts
    messages; it does not contain them.

- rua

    The part of a DMARC record that lists the addresses, such as
    `mailto:dmarc@example.org`, that want aggregate reports.

- Policy domain

    The domain whose DMARC record applied to a message.  For mail from
    `news.example.org` it is often `example.org`.

- OpenDMARC and the history file

    OpenDMARC is a program that checks DMARC on your mail server.  It can write
    what it saw to a plain text file, the _history file_.

- SQLite

    A database kept in one ordinary file.  No database server is needed.

- sendmail

    The program on your server that accepts a finished email and delivers it.
    Other mail systems, such as Postfix, provide a program of the same name.

- UTC

    The world time standard.  It may differ from the time on your clock.

- cron

    The Unix service that runs programs at set times.

### What You Need First

- Perl 5.16 or later.  CPAN clients install the other modules for you.
- OpenDMARC, set up to write a history file.
- A working `sendmail` program.
- Working DNS on the server.
- An email address that can receive questions about your reports.

### How It Works

1. `import_history` copies new lines of the history file into the database.
2. `send_reports` groups one day of messages by policy domain, makes one report
for each, and mails it to the addresses in that domain's `rua`.
3. A report that could not be sent is kept, and sent on a later run.

This module is the receiving side of DMARC reporting.  It reads the flat
history file written by [OpenDMARC](https://github.com/trusteddomainproject/OpenDMARC),
stores the messages in SQLite, builds RFC 7489 aggregate reports, and sends
them to the reporting addresses in the sending domain's DMARC record.

It does not check DMARC itself and it does not reject or quarantine mail.
OpenDMARC does that.  It needs SPF and DKIM results, from its own SPF support
and from an upstream DKIM check such as OpenDKIM.  Configure OpenDMARC with a
`HistoryFile`.  The default `RecordAllMessages` setting records only messages
whose `From:` domain published a DMARC record, which is what this module
needs.  Then add the
OpenDMARC milter to Sendmail and start it, and run the two programs in this
distribution from cron:

```
    dmarc-import-history --history /var/spool/opendmarc/history.dat \
            --db /var/lib/dmarc-reporter/dmarc.sqlite

    dmarc-send-reports --db /var/lib/dmarc-reporter/dmarc.sqlite \
            --org-name 'Example Receiver' --email dmarc@receiver.example \
            --from dmarc-noreply@receiver.example
```

The importer remembers the inode and byte offset of the history file in
SQLite, so each line is imported once.  If the file is truncated or replaced,
it starts again from the beginning.  A trailing line without a newline, and a
final record without its `action` line, are left for the next run.  A message
record is imported only when it has a valid `From:` domain, source address and
receipt time; messages for domains with no DMARC record are normally never
written by OpenDMARC.

Reports cover one UTC day.  The day starts at 00:00:00 UTC and ends at the next
00:00:00 UTC.  By default the day is yesterday in UTC.  Only messages that have
not been used in an earlier report are selected.  A report belongs to one policy
domain: the domain where the DMARC record was found.  The `header_from` value
in each record keeps the From: domain of the message.  Messages are grouped into
records by source address, disposition, DKIM and SPF alignment, `header_from`,
`envelope_from`, SPF result and DKIM signature results.  Each record has a
`count` of how many messages are in the group.

Only domains with a `mailto:` address in the `rua` tag of their DMARC record
get a report.

An address outside the policy domain and its subdomains is used only if its
domain agrees, by publishing a TXT record starting `v=DMARC1` at
`policy-domain._report._dmarc.address-domain` (RFC 7489 section 7.1).  That
record may give its own `rua`, which replaces the address if it is at the same
domain; an `rua` at any other domain is not used.  If DNS cannot answer, no
report is made for that policy domain and its messages are left unreported.

The size suffix that may follow a reporting address, such as
`!10m`, sets the maximum size of the report email.  The units `k`, `m`,
`g` and `t` are powers of two; without a unit the number is bytes.  The
limit applies to the complete email message, including headers and base64
encoding.  Each recipient gets its own report email, so its limit is
checked against that message.  A recipient whose limit is smaller than its
report email is not used.  If no recipient can accept the report, the domain is
recorded as `skipped` so its messages are not selected again.

The XML follows Appendix C of RFC 7489.  It includes `version`, `fo`,
`envelope_from` and the SPF `scope` element.  The attachment name uses the
RFC 7489 form `receiver!policy-domain!begin!end.xml.gz`, and the Subject
`Report-ID` is a message identifier.

Reports are sent as an email with a gzip-compressed XML attachment.  The
message is handed to sendmail with `-t -f` and the configured `from`
address.  The report is saved in SQLite before sending.  If sending fails, the
report has status `failed` and is tried again on the next run with the same
XML, without making a new report for the same messages.  A report that was sent
has status `sent`.

## Installation

Install the module and the programs with a CPAN client, for the same Perl that
will run them:

```
    cpanm Mail::DMARC::Reporter
```

It needs Perl 5.16 or later.  Setting up OpenDMARC, OpenDKIM and Sendmail to
feed it is described, step by step, in
[Mail::DMARC::Reporter::Installation](https://metacpan.org/pod/Mail%3A%3ADMARC%3A%3AReporter%3A%3AInstallation).

## Common Pitfalls

### Outside Settings Replace Your Arguments

`new` also reads settings from environment variables and configuration files
(see [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure)).  They **replace** what your program passes:

1. An environment variable, such as `Mail__DMARC__Reporter__db`, wins over
everything.
2. Next comes a configuration file: one named with `config_file`, or files that
[Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure) finds by itself, for example under `~/.conf`.  A `db`
entry in a general section (`global` or `UNIVERSAL`) counts too.
3. The argument you pass is used only if nothing above sets it.

This is also true for `--db` on the command line.  If the wrong database is
being used, look at the environment and these files first.

Some configuration files are looked for in the directories `conf` and
`config` below the current directory.  Run the programs from a directory
that other users cannot write to.

Settings for this module are single values.  Sources are not combined: a
later source replaces the whole value of an earlier one.

### What `Undef` Means

`undef` is Perl's "no value".

- For `db`, `org_name`, `email` and the history path, `undef` is an
error.
- For `resolver`, `from`, `date` and `sendmail`, `undef` is the same
as leaving the argument out, so the default is used.
- For `dry_run`, `undef` means "no": **the reports are really sent**.

An empty string is not the same as `undef`: `date => ''` is an error.

### Other Surprises

- `send_reports` takes a list of names and values, not a hash reference.
`new` accepts either.
- `send_reports` does not die when a report cannot be delivered.  You
must look at `failed` in the result.
- `date` is a UTC day, not your local day.
- A dry run still asks DNS questions, and does not show reports that are
waiting to be sent again.
- A skipped domain stays skipped: its messages are not looked at again.
- A message imported after its day was reported is sent only if you run
that date again.
- Use full path names in cron jobs.  A relative name such as
`dmarc.sqlite` depends on the current directory, and may silently create a new,
empty database.
- Always give the history file by the same name.  Two names for one file
make every message count twice.

## Encoding

A _character string_ is text as Perl understands it, one item per character.
A _byte string_ is the raw data in a file or on a command line.  UTF-8 is the
usual way to write characters as bytes.

- `org_name`

    **Any language and emoji are safe**, as a character string.  In a Perl program,
    `use utf8;` or `Encode::decode` gives you one.  Passing UTF-8 bytes encodes
    the text twice and garbles it.  `dmarc-send-reports` does this conversion for
    you: give `--org-name` as UTF-8.  Control characters are refused.

- `email`, `from` and `rua` addresses

    **Printable ASCII only.**  Other characters and emoji are refused, or, in a
    `rua`, the address is ignored.  The part before the `@` may contain only
    letters, digits, dots and `` ! # $ % & ' * + - / = ? ^ _ ` { | } ~ ``, and must
    not start with `-`.

- Domain names

    ASCII letters, digits and hyphens.  A domain in another alphabet must be in its
    `xn--` form (called Punycode), which is how mail servers normally write it.

- The history file

    Read as bytes.  Domain names must be ASCII.  A DKIM selector (the name of a
    signing key) with non-ASCII bytes appears garbled in the report; real
    selectors are ASCII.

- File names (`db` and the history path)

    Give UTF-8 byte strings, as they arrive from the command line or the
    environment.  A Perl character string with accented letters may name a
    different file from the one you expect.

- Text you get back

    The `xml` of a preview is a character string: set an encoding before printing
    it, as shown in SYNOPSIS.  Text read back by `pending_reports`, such as
    `org_name`, is UTF-8 bytes: use `Encode::decode('UTF-8', ...)`.

## Methods

A _method_ is a function called on an object, written
`$reporter->name(...)`.  When something is wrong, a method _dies_: the
program stops with a message unless you catch it with `eval`.

No method changes Perl's global variables `$_`, `$!` and `$?`, or a running
`alarm` timer.  `$@` changes only when a method dies.

The _API SPECIFICATION_ parts describe inputs and outputs in the form used by
[Params::Validate::Strict](https://metacpan.org/pod/Params%3A%3AValidate%3A%3AStrict) and [Return::Set](https://metacpan.org/pod/Return%3A%3ASet).  You can skip them.

### New

Opens or creates the database.

#### Purpose

Make an object that imports history and sends reports.

#### Arguments

`db` is the SQLite database file.  It is required, must be a string or an
object that stringifies to one, and must not contain a semicolon or a NUL byte.  `:memory:` gives a temporary database.

The arguments may be given as a list of names and values or as a hash
reference, and `db` may also be given by itself.

`resolver` is optional.  It is the object used for DNS queries, by default a
new [Net::DNS::Resolver](https://metacpan.org/pod/Net%3A%3ADNS%3A%3AResolver).  It must have the `send` and `errorstring` methods.
It can only be given as an argument, not by a configuration file or the
environment.

`max_recipients` is optional.  It is the most addresses that one domain's
report is sent to, 10 by default.  Later addresses in its `rua` are ignored.

Settings are also read through [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure), from configuration files
(one may be named with `config_file`) and from environment variables such as
`Mail__DMARC__Reporter__db`.  **A setting found there replaces the argument
given to `new`.**  They are read only when at least one argument is given, if
only an empty hash reference.

#### Returns

A `Mail::DMARC::Reporter` object.

#### Side Effects

Creates the database file and any missing tables and columns.  New database and
lock files can be read by their owner only.  The permissions of files that
already exist are not changed.

#### Example

```perl
    my $reporter = Mail::DMARC::Reporter->new(db => '/var/lib/dmarc-reporter/dmarc.sqlite');
    my $temporary = Mail::DMARC::Reporter->new(':memory:');
```

#### Api Specification

##### Input

```perl
    {
            db => { type => 'string', min => 1 },
            config_file => { type => 'string', min => 1, optional => 1 },
            resolver => { type => 'object', can => [ 'send', 'errorstring' ], optional => 1 },
            max_recipients => { type => 'integer', min => 1, optional => 1 },
    }
```

##### Output

```perl
    { type => 'object', isa => 'Mail::DMARC::Reporter' }
```

#### Messages

```perl
    Message                          Meaning                  Resolution
    Usage: ...::new(db => $val)      No arguments at all      Pass db
    db is required                   db is empty              Pass db
    db must be a file name           Reference, glob or NUL   Pass a string
    db must not contain a semicolon  DBI would split it       Rename the file
    max_recipients must be a positive whole number
                                     Not a number above 0     Correct it
```

Errors from [DBI](https://metacpan.org/pod/DBI) are passed on, as are those from [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure),
such as for a `config_file` that does not exist.

### Import\_History

Reads new records from an OpenDMARC history file.

#### Purpose

Store each message once.

#### Arguments

The path of the history file, as the only argument.  It must be a regular file
or the null device.

#### Returns

The number of message records imported, which may be 0.  Unknown history keys
are ignored.  Records without a valid `From:` domain, source address, receipt
time or job identifier are ignored.  An IPv4 source address must have all four
parts.  A number longer than 18 digits is ignored, and a record whose receipt
time is such a number is not imported.  A line longer than 65536 bytes is
ignored, as are `dkim` or `rua` lines after the first 100 of a message.  A
record still being written is left for the next call.  The null device, such
as `/dev/null`, is treated as an empty file.

#### Side Effects

Takes a shared lock on the history file and, unless the database is in memory,
an exclusive lock on `db.import.lock`.  Stores the messages and the position
reached.  On any error nothing is stored.

#### Example

```perl
    my $count = $reporter->import_history('/var/spool/opendmarc/history.dat');
    print "Imported $count\n";
```

#### Api Specification

##### Input

```perl
    { path => { type => 'string', min => 1 } }
```

##### Output

```perl
    { type => 'integer', min => 0 }
```

#### Messages

```
    Message                     Meaning                        Resolution
    history path is required    No path was given              Pass the path
    Cannot open PATH: REASON    Unreadable, or a directory     Check the path
    Cannot open PATH: not a regular file
                                A device or pipe               Use a regular file
    Cannot lock PATH: REASON    A lock was refused             Check the filesystem
    Cannot open lock file PATH: REASON
                                db.import.lock is unusable     Check permissions
    Cannot seek PATH: REASON    Not a seekable file            Use a regular file
    Cannot read PATH: REASON    Reading back failed            Check the file
    Cannot import history       A failure with no description  Check the database
    database is locked          Another run held the database  Run again
                                for more than 5 seconds
```

Errors from [DBI](https://metacpan.org/pod/DBI) are passed on, including `database is locked`.

### Pending\_Reports

Lists reports that have not been delivered.

#### Purpose

Show what the next run will retry.

#### Arguments

None.

#### Returns

A list of hash references, one for each report with status `pending` or
`failed`, oldest first.  Each has the columns of the `reports` table.  In
scalar context it returns the number of them.

#### Side Effects

None.

#### Example

```perl
    foreach my $report ($reporter->pending_reports()) {
            print "$report->{domain}: $report->{status}\n";
    }
```

#### Api Specification

##### Input

```
    {}
```

##### Output

```perl
    { type => 'arrayref', element_type => 'hashref' }
```

The schema describes the returned list collected into an array.

#### Messages

None of its own.  Errors from [DBI](https://metacpan.org/pod/DBI) are passed on.

### Send\_Reports

Retries undelivered reports, then builds and sends reports for one UTC day.

#### Purpose

Deliver each message's result to its domain owner once.

#### Arguments

A list of name and value pairs.  The text values must be strings, or objects
that stringify.  An email address must be printable ASCII, with only the
characters listed under ["ENCODING"](#encoding) before the `@`.

- `org_name`

    The organization name put in `report_metadata`.  Required.

- `email`

    The reporting contact put in `report_metadata`.  Required, and must be a
    valid email address.

- `from`

    The envelope sender and `From:` address of the report email.  Defaults to
    `email`.  Must be a valid email address.

- `date`

    The UTC day to report, as `YYYY-MM-DD`.  The default is yesterday in UTC.

- `sendmail`

    The sendmail program.  Default `/usr/sbin/sendmail`.  A path to something
    that is not an executable file is not run, and the report is listed in
    `failed`.

- `dry_run`

    If true, build the reports and return them in `previews` without sending or
    changing the database.  Pending and failed reports are not retried in a dry
    run.

#### Returns

A hash reference of four array references:

- `sent`

    Each item has `domain`, `report_id` and `recipients`.  A new report also
    has `message_count`.  A retried report has `retried` set to 1.

- `failed`

    Each item has `domain` and `error`, and `report_id` if a report was built.
    A domain whose external address could not be checked has none; run its date
    again once DNS works.
    A retry that could not be checked has a `report_id`, and stays waiting.

- `skipped`

    Each item has `domain` and `reason`.  The reason is one of
    `no mailto rua in DMARC record`, `external rua address not authorized` or
    `report size exceeds all rua size limits`.

- `previews`

    The reports of a dry run.  Each has `domain`, `report_id`, `recipients`,
    `filename`, `message_count` and the XML text in `xml`.

#### Side Effects

Unless `dry_run` is set: takes an exclusive lock on `db.send.lock` (not for
`:memory:`), runs `sendmail` once for each recipient, and records reports and
their status.  A retry is sent only to recipients not already reached.  Makes
DNS queries for external reporting addresses, also in a dry run.  Before a
retry, outside addresses not yet reached are checked again.  Those that no
longer agree are dropped; if none is left, the report becomes `skipped`.

#### Example

```perl
    my $result = $reporter->send_reports(
            org_name => 'Example Receiver',
            email => 'dmarc@receiver.example',
            date => '2026-12-28',
    );
    warn "$_->{domain}: $_->{error}\n" foreach @{$result->{failed}};
```

#### Api Specification

##### Input

```perl
    {
            org_name => { type => 'string', min => 1 },
            email => { type => 'string', min => 3 },
            from => { type => 'string', min => 3, optional => 1 },
            date => { type => 'string', matches => qr/\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z/, optional => 1 },
            sendmail => { type => 'string', min => 1, optional => 1 },
            dry_run => { type => 'boolean', optional => 1 },
    }
```

##### Output

```perl
    { type => 'hashref' }
```

#### Messages

These are thrown:

```
    Message                             Meaning                 Resolution
    NAME is required                    org_name, email, from   Pass a value
                                        or sendmail is empty
    NAME must be a string               The same four are a     Pass a string
                                        reference or glob
    NAME contains a control character   The same four           Remove it
    email is not a valid address: X     Bad contact address     Correct it
    from is not a valid address: X      Bad sender address      Correct it
    date must be YYYY-MM-DD: X          Wrong format            Correct it
    Invalid date: X                     No such day             Correct it
    Cannot open lock file PATH: REASON  db.send.lock unusable   Check permissions
    Cannot lock PATH: REASON            Lock refused            Check the filesystem
    Cannot compress report: REASON      gzip failed             Check memory
    Cannot store report                 A failure with no       Check the database
                                        description
```

These are returned as the `error` of a `failed` item:

```
    Error                                   Meaning               Resolution
    Report has no ID                        Damaged report row    Remove the row
    Report has no content                   Damaged report row    Remove the row
    Report has no recipients                Damaged report row    Remove the row
    Invalid recipient: X                    Damaged report row    Remove the row
    Report has an invalid header value      Damaged report row    Remove the row
    Cannot run PATH: REASON                 sendmail not started  Check sendmail
    sendmail failed                         sendmail was killed   Check mail logs
    sendmail failed with status N           sendmail refused it   Check mail logs
    DNS lookup of NAME failed: REASON; run again with date D
                                            Temporary DNS error   Run that date again
    DNS lookup of NAME failed: REASON
                                            The same, on a retry  Run again later
    database is locked                      Another run held it   Run again
                                            for over 5 seconds
```

In the DNS messages, REASON is `no reason given` when the resolver gives none.

Errors from [DBI](https://metacpan.org/pod/DBI) are passed on, including `database is locked`.

#### Pseudocode

```
    check the arguments
    unless dry run: lock, then retry each pending or failed report
    for each policy domain with unreported messages that day
            keep the rua addresses that may receive its reports
            if DNS could not say, list it as failed and record nothing
            else if no address is left, skip it
            else build the report and drop addresses whose limit is too small
            if none is left, skip it
            else if dry run, preview it, else store it and send it
```

## Database

The SQLite database has these tables:

- `import_state`

    The path, inode and byte offset last read from each history file.

- `messages`

    One row per imported message, with the fields from the OpenDMARC history file.

- `signatures`

    One row per DKIM signature listed in the history file.

- `reports`

    One row per generated report, including the gzip-compressed XML as base64 and
    the delivery status.

- `report_messages`

    The messages included in each report, so that a message is never reported
    twice.

Imported messages are never deleted.  Indexes keep the time to report one day
independent of how many older messages are stored, when SQLite is version 3.9
or later.  With an older SQLite, reports are the same but slower to build when
many domains send mail.  A large database takes a while to open the first time
a new index is made.

## Code Mappings

OpenDMARC stores numeric result codes in its history file.  This module maps
them to the values that RFC 7489 allows in a report:

- DKIM and SPF alignment

    `4` is `pass`; everything else is `fail`.

- Disposition

    `0` and `1` are `reject`, `4` is `quarantine`, and everything else is
    `none`.

- SPF authentication result

    `0` pass, `2` softfail, `3` neutral, `4` temperror, `5` permerror,
    `6` none, `7` fail, `8` fail, `9` permerror, `10` pass, `12` fail;
    anything else is `none`.

- DKIM authentication result

    `0` pass, `2` fail, `3` neutral, `4` temperror, `5` permerror,
    `6` none, `7` fail, `8` policy, `9` permerror, `10` pass, `12` fail;
    anything else is `none`.

The `p` value is mapped to `none`, `quarantine` or `reject`.  An
unspecified `sp` uses `p`, and unspecified `adkim` and `aspf` use `r`.
A missing or out-of-range `pct` is reported as `100`.

## Limitations

- There is no public suffix list, so an address at a parent or sibling of the
policy domain is treated as external.  A report to it is sent only if it
publishes the RFC 7489 section 7.1 record.
- Each run reports one UTC day.  Messages from a day that was missed, or imported
after its report was built, are reported only if that day is run again with
`date`.
- The published policy, the reporting addresses, and whether a domain is skipped
all come from the newest message of the day.
- Lines that are still unread when the history file is rotated are lost.  A file
named by two different paths is imported twice.
- Nothing is ever deleted from the database, and a failed report is retried on
every run with no limit.
- An error while storing one domain's report stops the run, so later domains are
not processed.
- There is no time limit on `sendmail`.  If it never finishes, neither does the
run, and later runs wait for the send lock.
- Percent-encoded characters in `rua` addresses are not decoded.
- `org_name` must be a character string.  A string of UTF-8 bytes is encoded a
second time.

## COMPARISON WITH Mail::DMARC

[Mail::DMARC](https://metacpan.org/pod/Mail::DMARC) is a larger DMARC
package.  It validates messages, stores and parses aggregate reports, and
sends reports.  Its report module is
[Mail::DMARC::Report](https://metacpan.org/pod/Mail::DMARC::Report).  It
stores data in SQLite, MySQL or PostgreSQL.  It needs Perl
5.36 or later and many CPAN modules for full reporting, such as
`DBD::SQLite`, `XML::LibXML` and `Email::Sender::Simple`.  It does not
include a Sendmail milter.  You must call it from another filter or milter.

This module does only the reporting side.  It reads the history file from the
OpenDMARC milter and sends aggregate reports through the local Sendmail.  It
needs Perl 5.16 or later and a few CPAN modules.  It does not check DMARC or DKIM,
parse received reports or use a database server.  OpenDMARC needs a DKIM
filter such as OpenDKIM; [Mail::DMARC::Reporter::Installation](https://metacpan.org/pod/Mail%3A%3ADMARC%3A%3AReporter%3A%3AInstallation) shows how to install and
configure both filters.  It stores data in a local SQLite file.

Use `Mail::DMARC` if you want validation and reporting in one package, or if
you do not use OpenDMARC.  Use this module if OpenDMARC already checks your
mail and you only need aggregate reports.

## See Also

- [Configure an Object at Runtime](https://metacpan.org/pod/Object%3A%3AConfigure)
- [Test Dashboard](https://nigelhorne.github.io/Mail-DMARC-Reporter/coverage/)
- [Mail::Send::DKIM](https://metacpan.org/pod/Mail%3A%3ASend%3A%3ADKIM)
- [Log::Dispatch::Email::DKIM](https://metacpan.org/pod/Log%3A%3ADispatch%3A%3AEmail%3A%3ADKIM)

[Mail::DMARC](https://metacpan.org/pod/Mail::DMARC),
[Mail::DMARC::Report](https://metacpan.org/pod/Mail::DMARC::Report),
[OpenDMARC](https://github.com/trusteddomainproject/OpenDMARC),
RFC 7489, `dmarc-import-history`, `dmarc-send-reports`.

## Author

Nigel Horne, `<njh at nigelhorne.com>`

## State Diagram

A _state_ is the situation something is in.  An arrow shows what moves it to
another state.

### A Message

```
      line in the history file
                 |
                 | import_history
                 v
        +-----------------+  no action line yet, or no newline
        | complete?       |-------> WAITING: read again by the next
        +-----------------+         import_history
                 | yes
                 v
        +-----------------+  no valid From: domain, address,
        | usable?         |-------> IGNORED: never stored
        +-----------------+         time or job
                 | yes (stored in the messages table)
                 v
        +-----------------+<------- DNS could not answer: the domain is
        |   UNREPORTED    |         listed in "failed", nothing is stored
        +-----------------+
                 | send_reports for the message's UTC day
                 | (dry_run: no change, only a preview)
                 |
          +------+---------------------------+
          |                                  |
          | no address may receive it,       | a report is built
          | or all are too small             | and stored
          v                                  v
      SKIPPED (final)                  report: PENDING
```

### A Report

```
                      PENDING  (stored, not yet delivered)
                         |
                         | sendmail runs, once for each recipient
              +----------+-----------+
              |                      |
              | every one accepted   | one fails
              v                      v
            SENT (final)          FAILED (error is saved)
              ^                      |
              |                      | next send_reports that is not a
              +----------------------+ dry run, for any date: only the
                all the rest accepted  recipients not yet reached
                                       (still failing: stays FAILED)
```

Before a PENDING or FAILED report is tried again, outside addresses not yet
reached are asked for permission once more.  If none still agrees, and no
address is left, the report becomes SKIPPED (final).

If the program stops during sending, the report stays PENDING and the next run
sends it.  A damaged report row (see MESSAGES under send\_reports) is listed in
`failed` and keeps its state.

### Transitions

```perl
    From        Trigger                      To          Effect
    ----------  ---------------------------  ----------  -------------------------
    (none)      new                          (ready)     database and tables made
    history     import_history               UNREPORTED  message stored, position
                                                         in the file saved
    history     import_history fails         (history)   nothing is stored
    UNREPORTED  send_reports, dry_run        UNREPORTED  preview returned
    UNREPORTED  send_reports, DNS failure    UNREPORTED  listed in failed
    UNREPORTED  send_reports, no recipient   SKIPPED     reason saved
    UNREPORTED  send_reports                 PENDING     report saved
    PENDING     sendmail accepts all         SENT        time of sending saved
    PENDING     sendmail fails               FAILED      error saved
    FAILED      later send_reports succeeds  SENT        listed with retried => 1
    PENDING or  send_reports, no address     SKIPPED     reason saved
    FAILED      still agrees to receive it
    any report  pending_reports              (same)      PENDING and FAILED listed
```

## Formal Specification

This part is for readers who know Z notation, a mathematical way to say what an
operation changes.  You do not need it to use the module.

### New

```
    New ≙ [ db? : PATH; self! : Reporter |
            db? ≠ ⟨⟩ ∧ ';' ∉ ran db? ∧ self!.db = db? ∧ tables ⊆ schema(db?) ]
```

### Import\_History

```
    Import ≙ [ ΔDatabase; path? : PATH; count! : ℕ |
            let new == complete(unread(path?)) •
                    messages' = messages ⁀ valid(new) ∧ count! = #(valid(new)) ]
```

### Pending\_Reports

```
    Pending ≙ [ ΞDatabase; rows! : seq Report |
            ran rows! = { r : reports | r.status ∈ {pending, failed} } ∧
            ∀ i, j : dom rows! | i < j • (rows! i).id < (rows! j).id ]
```

### Send\_Reports

```
    Send ≙ [ ΔDatabase; date? : DATE; dry? : 𝔹; result! : Result |
            let U == { m : messages | day(m) = date? ∧ m ∉ ⋃ ran covered } •
                    (dry? ⇒ reports' = reports ∧ result!.sent = ⟨⟩) ∧
                    (∀ d : policy⦇U⦈ • d ∈ domains(result!.sent ⁀ result!.failed
                            ⁀ result!.skipped ⁀ result!.previews)) ]
```

## License and Copyright

Copyright 2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.
