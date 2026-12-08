CGI-Info
========

[![Appveyor Status](https://ci.appveyor.com/api/projects/status/1t1yhvagx00c2qi8?svg=true)](https://ci.appveyor.com/project/nigelhorne/cgi-info)
[![CircleCI](https://dl.circleci.com/status-badge/img/circleci/8CE7w65gte4YmSREC2GBgW/THucjGauwLPtHu1MMAueHj/tree/main.svg?style=svg)](https://dl.circleci.com/status-badge/redirect/circleci/8CE7w65gte4YmSREC2GBgW/THucjGauwLPtHu1MMAueHj/tree/main)
[![Coveralls Status](https://coveralls.io/repos/github/nigelhorne/CGI-Info/badge.svg?branch=master)](https://coveralls.io/github/nigelhorne/CGI-Info?branch=master)
[![CPAN](https://img.shields.io/cpan/v/CGI-Info.svg)](http://search.cpan.org/~nhorne/CGI-Info/)
![GitHub Workflow Status](https://img.shields.io/github/actions/workflow/status/nigelhorne/cgi-info/test.yml?branch=master)
![Perl Version](https://img.shields.io/badge/perl-5.26+-blue)
[![Security Policy](https://img.shields.io/badge/security-policy-blue.svg)](SECURITY.md)
<!-- [![Travis Status](https://travis-ci.org/nigelhorne/CGI-Info.svg?branch=master)](https://travis-ci.org/nigelhorne/CGI-Info) -->
[![Tweet](https://img.shields.io/twitter/url/http/shields.io.svg?style=social)](https://x.com/intent/tweet?text=Information+about+the+CGI+Environment+#perl+#CGI&url=https://github.com/nigelhorne/cgi-info&via=nigelhorne)

## Name

CGI::Info - Information about the CGI environment

## Version

Version 1.18

## Synopsis

The `CGI::Info` module is a Perl library designed to provide information about the environment in which a CGI script operates.
It aims to eliminate hard-coded script details,
enhancing code readability and portability.
Additionally, it offers a simple web application firewall to add a layer of security.

All too often,
Perl programs have information such as the script's name
hard-coded into their source.
Generally speaking,
hard-coding is a bad style since it can make programs difficult to read and reduces readability and portability.
CGI::Info attempts to remove that.

Furthermore, to aid script debugging, CGI::Info attempts to do sensible
things when you're not running the program in a CGI environment.

Whilst you shouldn't rely on it alone to provide security to your website,
it is another layer and every little helps.

```perl
use CGI::Info;

my $info = CGI::Info->new(allow => { id => qr/^\d+$/ });
my $params = $info->params();

if($info->is_mobile()) {
    print "Mobile view\n";
} else {
    print "Desktop view\n";
}

my $id = $info->param('id');        # Validated against allow schema
```

## Subroutines/Methods

### New

Creates a CGI::Info object.

It takes optional arguments allow, logger and upload\_dir,
which are documented in the params() method, plus the request-complexity
limits documented below.

It takes other optional parameters:

- `auto_load`

    Enable/disable the AUTOLOAD feature.
    The default is to have it enabled.

- `config_dirs`

    Where to look for `config_file`

- `config_file`

    Points to a configuration file which contains the parameters to `new()`.
    The file can be in any common format,
    including `YAML`, `XML`, and `INI`.
    This allows the parameters to be set at run time.

    On non-Windows system,
    the class can be configured using environment variables starting with "CGI::Info::".
    For example:

    ```
    export CGI::Info::max_upload_size=65536
    ```

    It doesn't work on Windows because of the case-insensitive nature of that system.

    If the configuration file has a section called `CGI::Info`,
    only that section,
    and the `global` section,
    if any exists,
    is used.

- `syslog`

    Takes an optional parameter syslog, to log messages to
    [Sys::Syslog](https://metacpan.org/pod/Sys%3A%3ASyslog).
    It can be a boolean to enable/disable logging to syslog, or a reference
    to a hash to be given to Sys::Syslog::setlogsock.

- `cache`

    An object that is used to cache IP lookups.
    This cache object is an object that understands get() and set() messages,
    such as a [CHI](https://metacpan.org/pod/CHI) object.

- `allow_dtd`

    When false (the default), an XML request body containing a `!DOCTYPE` or
    `!ENTITY` declaration is rejected before it is returned: `params()`
    returns undef and the status is set to `403`.
    Set this to a true value to accept such bodies, for example when parsing a
    trusted feed that ships its own DTD.
    Entity expansion and external entity resolution are then the caller's
    responsibility: parse the body with a proper XML parser that has entity
    expansion disabled.
    Every body accepted under this option is logged as a warning naming the
    declaration, so use of the exception is visible in the audit trail; see
    `dtd_warning_interval` for how those warnings are rate limited.
    This is a constructor, configuration file or environment
    (`CGI__Info__allow_dtd`) setting; it cannot be overridden per `params()`
    call.

- `dtd_warning_interval`

    The minimum number of seconds between audit warnings for XML bodies accepted
    because of `allow_dtd`.
    The default is 60.
    Declarations that are accepted but not logged are counted, and the next
    warning reports how many were suppressed, so a frequently polled feed does
    not hide its traffic while still not writing a line per request.
    Set this to `0` to log every accepted declaration.

    The limit is per process and per request path, so the warnings for
    `/feed/a` and `/feed/b` are counted separately and one busy feed does not
    silence another.
    The path is taken from `PATH_INFO`, falling back to `SCRIPT_NAME` and then
    to the path part of `REQUEST_URI`, and normalised lexically: the query string
    is dropped, `%XX` escapes are decoded, repeated slashes are collapsed and
    `.` and `..` segments are resolved, so the usual spellings of one feed
    (`/feed/a`, `/feed/a/`, `/feed//a`, `/feed/%61`) share a single budget
    instead of splitting it.
    The limiter is not per object, so it also applies when a persistent handler
    (such as mod\_perl, FastCGI or PSGI) creates a new object for every request,
    and `reset()` does not clear it.
    At most 100 paths are tracked at once; when that many are in use the table is
    cleared, which can produce one extra warning per feed.
    It is a constructor, configuration file or environment
    (`CGI__Info__dtd_warning_interval`) setting.

- `max_upload_size`

    The maximum file size in bytes you can upload.
    Use `-1` for no limit.
    The default is 512 KB (524288 bytes).
    It also caps every POST body, whatever `max_body_size` says: a
    `max_body_size` larger than `max_upload_size`, or `-1`, has no effect
    unless `max_upload_size` is raised too.

- `max_body_size`

    The maximum number of bytes read from a POST body.
    This is checked against `CONTENT_LENGTH` before anything is read and
    against any pre-populated body, so it caps the raw request rather than
    the parsed parameter values.
    Use `-1` for no limit.
    When omitted it falls back to `max_upload_size`, preserving the historical
    512 KB default.

- `max_params`

    The maximum number of parameters accepted from one request.
    The check is made on the raw key=value pairs before decoding, so it also
    bounds the amount of work done by the parser.
    For XML bodies (`text/xml`, `application/xml` and structured
    `application/*+xml` types such as `application/soap+xml`), this is the
    number of XML elements, including the root element.
    Use `0` to reject every parameter and `-1` for no limit.
    The default is 1000.

- `max_parts`

    The maximum number of parts in a `multipart/form-data` body.
    Use `0` to reject every part and `-1` for no limit.
    The default is 100.

- `max_part_headers`

    The maximum number of header lines allowed in one `multipart/form-data`
    part, including `Content-Disposition` and `Content-Type`.
    Use `0` to reject any part with headers and `-1` for no limit.
    The default is 20.

- `max_nesting_depth`

    The maximum depth of square-bracket nesting in a parameter name, for
    example `a[b][c]` has a depth of 2.
    This applies to URL-encoded, JSON and multipart parameter names, not to
    values.
    For XML bodies (`text/xml`, `application/xml` and structured
    `application/*+xml` types such as `application/soap+xml`), this is the XML
    element nesting depth, where the root element is depth 1.
    Use `0` to reject any bracketed name (or any XML element) and `-1` for no
    limit.
    The default is 8.

Any of these limits can also be overridden for a single `params()` call,
either individually or through its `limits` hash reference; see ["params"](#params).

The class can be configured at runtime using environment variables and configuration
files; for example, setting `$ENV{'CGI__INFO__carp_on_warn'}` causes warnings to
use [Carp](https://metacpan.org/pod/Carp).  For more information see [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure).

#### Api Specification

##### Input

```perl
{
  allow          => { type => 'hashref',  optional => 1 },
  allow_dtd      => { type => 'boolean',  optional => 1 },
  auto_load      => { type => 'boolean',  optional => 1 },
  cache          => { type => 'object',   optional => 1 },
  carp_on_warn   => { type => 'boolean',  optional => 1 },
  config_dirs    => { type => 'arrayref', optional => 1 },
  config_file    => { type => 'string',   optional => 1 },
  dtd_warning_interval => { type => 'integer', optional => 1, min => 0 },
  logger         => { type => 'object',   optional => 1 },
  max_body_size  => { type => 'integer',  optional => 1, min => -1 },
  max_nesting_depth => { type => 'integer', optional => 1, min => -1 },
  max_params     => { type => 'integer',  optional => 1, min => -1 },
  max_part_headers => { type => 'integer', optional => 1, min => -1 },
  max_parts      => { type => 'integer',  optional => 1, min => -1 },
  max_upload_size=> { type => 'integer',  optional => 1, min => -1 },
  upload_dir     => { type => 'string',   optional => 1 },
}
```

##### Output

```perl
{ type => 'object', isa => 'CGI::Info' }
```

#### Messages

- `use ->new() not ::new() to instantiate`

    **Level**: fatal (croak).
    **Cause**: called as `CGI::Info::new()` (double-colon) instead of `CGI::Info->new()`.
    **Action**: change the call-site to use the arrow notation.

- `Logger must be an object with info() and error() methods`

    **Level**: fatal (croak).
    **Cause**: the `logger` argument is not a blessed object, or does not
    implement `info()`, `warn()`, and `error()` methods.
    **Action**: pass a compliant logger such as a [Log::Abstraction](https://metacpan.org/pod/Log%3A%3AAbstraction)-based object.

- `expect has been deprecated, use allow instead`

    **Level**: fatal (croak).
    **Cause**: the removed `expect` parameter was passed to `new()`.
    **Action**: replace `expect => [...]` with `allow => { key => qr/.../ }`.

### Script\_Name

Retrieves the name of the executing CGI script.
This is useful for POSTing,
thus avoiding hard-coded paths into forms.

```perl
    use CGI::Info;

    my $info = CGI::Info->new();
    my $script_name = $info->script_name();
    # ...
    print "<form method=\"POST\" action=$script_name name=\"my_form\">\n";
```

#### Api Specification

##### Input

None.

##### Output

```perl
{
  type => 'string',
  'min' => 1,
  'nomatch' => qr/^[\/\\]/    # Does not return absolute path
}
```

### Script\_Path

Finds the full path name of the script.

```perl
    use CGI::Info;

    my $info = CGI::Info->new();
    my $fullname = $info->script_path();
    my @statb = stat($fullname);

    if(@statb) {
            my $mtime = localtime $statb[9];
            print "Last-Modified: $mtime\n";
            # TODO: only for HTTP/1.1 connections
            # $etag = Digest::MD5::md5_hex($html);
            printf "ETag: \"%x\"\n", $statb[9];
    }
```

#### Api Specification

##### Input

None.

##### Output

The absolute path of the script, taken from `SCRIPT_FILENAME`, else built
from `DOCUMENT_ROOT` and `SCRIPT_NAME`, else from `$0`.
The value is cached in the object.

```perl
{
  type => 'string',
  min => 1,
}
```

### Script\_Dir

Returns the file system directory containing the script.

```perl
    use CGI::Info;
    use File::Spec;

    my $info = CGI::Info->new();

    print 'HTML files are normally stored in ', $info->script_dir(), '/', File::Spec->updir(), "\n";

    # or
    use lib CGI::Info::script_dir() . '../lib';
```

#### Api Specification

##### Input

None.  Can be called as a class method, in which case a temporary
object is created.

##### Output

The directory part of script\_path(), without a trailing separator.
If script\_path() contains no directory separator it is returned unchanged.

```perl
{
  type => 'string',
  min => 1,
}
```

### Host\_Name

Return the host-name of the current web server, according to CGI.
If the name can't be determined from the web server, the system's host-name
is used as a fall back.
This may not be the same as the machine that the CGI script is running on,
some ISPs and other sites run scripts on different machines from those
delivering static content.
There is a good chance that this will be domain\_name() prepended with either
'www' or 'cgi'.

```perl
    use CGI::Info;

    my $info = CGI::Info->new();
    my $host_name = $info->host_name();
    my $protocol = $info->protocol();
    # ...
    print "Thank you for visiting our <A HREF=\"$protocol://$host_name\">Website!</A>";
```

#### Api Specification

##### Input

None.

##### Output

The host name, without any `http://` or `https://` prefix, taken from
`HTTP_HOST`, `SERVER_NAME` or `SSL_TLS_SNI`, falling back to
[Sys::Hostname](https://metacpan.org/pod/Sys%3A%3AHostname).  Trailing dots are removed.
Logs a warning if no name can be determined.

```perl
{
  type => 'string',
  min => 1,
}
```

### Domain\_Name

Domain\_name is the name of the controlling domain for this website.
Usually it will be similar to host\_name, but will lack the http:// or www prefixes.

Can be called as a class method.

#### Api Specification

##### Input

None.  Can be called as a class method.

##### Output

host\_name() with any leading `www.` removed, or undef if the host name
can't be determined.  The value is cached in the object.

```perl
{
  type => 'string',
  min => 1,
  optional => 1,
}
```

### Cgi\_Host\_Url

Return the URL of the machine running the CGI script.

#### Api Specification

##### Input

None.

##### Output

The URL of the host running the script, always starting with `http://`
or `https://` (the scheme comes from protocol(), defaulting to `http`).

```perl
{
  type => 'string',
  matches => qr{^https?://},
}
```

### Params

Returns a reference to a hash list of the CGI arguments.

CGI::Info helps you to test your script before deployment on a website:
if it is not in a CGI environment (e.g., the script is being tested from the
command line), the program's command line arguments (a list of key=value pairs)
are used, if there are no command line arguments,
then they are read from stdin as a list of key=value lines.
Also,
you can give one of --tablet, --search-engine,
\--mobile and --robot to mimic those agents. For example:

```
    ./script.cgi --mobile name=Nigel
```

Returns undef if the parameters can't be determined or if none were given.

If an argument is given twice or more, then the values are put in a comma
separated string.

Character encoding: values are not decoded to Perl characters, except in a
JSON body.  A URL-encoded or multipart value is returned as the octets that
were sent, after `%XX` and `+` decoding, so `%C3%A9` (UTF-8 for
e-acute) is a string of length 2, and invalid UTF-8 is passed through
unchanged.  A JSON body is decoded by [JSON::MaybeXS](https://metacpan.org/pod/JSON%3A%3AMaybeXS), so the same text
sent as JSON is a string of length 1 with the UTF-8 flag on.
`allow` rules are matched against these values, so a rule such as
`qr/^\w+$/` rejects UTF-8 octets that aren't ASCII.  Decode the values
yourself, for example with `Encode::decode('UTF-8', $value)`, if you need
characters.

The returned hash value can be passed into [CGI::Untaint](https://metacpan.org/pod/CGI%3A%3AUntaint).

Takes the optional parameters allow, logger and upload\_dir.
The request-complexity limits (`max_body_size`, `max_params`, `max_parts`,
`max_part_headers` and `max_nesting_depth`) can be set on the constructor or
in the configuration file, and can also be overridden for a single call.
Pass them individually:

```perl
    my $params = $info->params(max_params => 50, max_nesting_depth => 2);
```

or use a shared `limits` hash reference:

```perl
    my $params = $info->params(limits => {
            max_params        => 50,
            max_nesting_depth => 2,
    });
```

The `limits` hash may contain any of the five limit names; unknown names are
rejected. Individual limit arguments take precedence over values in the
`limits` hash. Passing a limit to `params()` also makes that call re-parse
the request if the cached result was produced with different limits, so a
stricter limit cannot be bypassed by an earlier `params()` call. The per-call
values apply only to that call; the instance's configured limits are unchanged
afterwards.
The parameters are passed in a hash, or a reference to a hash.
The latter is more efficient since it puts less on the stack.

Allow is a reference to a hash list of CGI parameters that you will allow.
The value for each entry is either a permitted value,
a regular expression of permitted values for
the key,
a code reference,
or a hash of [Params::Validate::Strict](https://metacpan.org/pod/Params%3A%3AValidate%3A%3AStrict) rules.
Subroutine exceptions propagate normally, allowing custom error handling.
This works alongside existing regex and Params::Validate::Strict patterns.
A undef value means that any value will be allowed.
Arguments not in the list are silently ignored.
This is useful to help to block attacks on your site.

Upload\_dir is a string containing a directory where files being uploaded are to
be stored.
It must be a writeable directory inside a temporary area: the directory
returned by ["tmpdir"](#tmpdir), a classic system temporary directory such as `/tmp`,
`/var/tmp` or `/usr/tmp`, the area named by `TMPDIR`, `TEMP` or `TMP`, or
on macOS any directory below `/var/folders`.
This matters because a web server usually does not export `TMPDIR`, so
["tmpdir"](#tmpdir) can point somewhere different from the platform's temporary tree.

It has to be a directory _inside_ an area, not the area root itself: `/tmp`
and the like are shared and world-writable, so pass a subdirectory created for
the application instead.
The test is made against the resolved path, so a directory reached through
`..` is judged by where it really is, and a sibling that merely shares a name
prefix with a temporary area is not accepted.
`%XX` escapes are decoded first, so an encoded spelling of a path is judged
like its decoded form.
On Windows both `/` and `\` separate directories, and that is applied after
decoding, so an encoded `%5C` cannot hide a `..` traversal either.
Two Windows spellings are refused because they cannot be checked against a
temporary area by comparing strings: a drive-relative path such as `C:uploads`
(and a bare `C:`), which starts at the current directory on that drive rather
than at its root, and an 8.3 short name such as `PROGRA~1`, which is an alias
for a long name that only the filesystem can expand.
Pass a long, absolute path instead.
The filesystem root is never treated as a temporary area.

Takes an optional parameter logger, which is used for warnings and traces.
It can be an object that understands warn() and trace() messages,
such as a [Log::Log4perl](https://metacpan.org/pod/Log%3A%3ALog4perl) or [Log::Any](https://metacpan.org/pod/Log%3A%3AAny) object,
a reference to code,
a reference to an array,
or a filename.

The allow, logger and upload\_dir arguments can also be passed to the
constructor.

```perl
    use CGI::Info;
    use CGI::Untaint;
    # ...
    my $info = CGI::Info->new();
    my %params;
    if($info->params()) {
            %params = %{$info->params()};
    }
    # ...
    foreach(keys %params) {
            print "$_ => $params{$_}\n";
    }
    my $u = CGI::Untaint->new(%params);

    use CGI::Info;
    use CGI::IDS;
    # ...
    my $info = CGI::Info->new();
    my $allowed = {
            foo => qr/^\d*$/,       # foo must be a number, or empty
            bar => undef,           # bar can be given and be any value
            xyzzy => qr/^[\w\s-]+$/,        # must be alphanumeric
                                            # to prevent XSS, and non-empty
                                            # as a sanity check
    };
    # or
    $allowed = {
            email => { type => 'string', matches => qr/^[^@]+@[^@]+\.[^@]+$/ }, # String, basic email format check
            age => { type => 'integer', min => 0, max => 150 }, # Integer between 0 and 150
            bio => { type => 'string', optional => 1 }, # String, optional
            ip_address => { type => 'string', matches => qr/^(?:[0-9]{1,3}\.){3}[0-9]{1,3}$/ }, #Basic IPv4 validation
    };
    my $paramsref = $info->params(allow => $allowed);
    if(defined($paramsref)) {
            my $ids = CGI::IDS->new();
            $ids->set_scan_keys(scan_keys => 1);
            if($ids->detect_attacks(request => $paramsref) > 0) {
                    die 'horribly';
            }
    }
```

If the request is an XML request (i.e. the content type of the POST is
text/xml, application/xml or a structured application/\*+xml type such as
application/soap+xml), CGI::Info will put the request into the params
element 'XML', thus:

```perl
    use CGI::Info;
    # ...
    my $info = CGI::Info->new();
    my $paramsref = $info->params();        # See BUGS below
    my $xml = $$paramsref{'XML'};
    # ... parse and process the XML request in $xml
```

Before returning the body, XML is checked against `max_params` (the number
of elements, including the root) and `max_nesting_depth` (element depth,
with the root at depth 1). Comments, CDATA sections and processing
instructions are ignored. A body containing a `!DOCTYPE` or `!ENTITY`
declaration is rejected with status `403` and `params()` returns undef,
because such declarations enable entity expansion and external entity
attacks. Pass `allow_dtd => 1` to the constructor to accept them for a
trusted feed; each accepted declaration is still logged as a warning, so the
exception is recorded. These are structural checks, not an XML parser; use a
proper parser with entity expansion disabled for untrusted XML.

Carp if logger is not set and we detect something serious.

Blocks some attacks,
such as SQL and XSS injections,
mustleak and directory traversals,
thus creating a primitive web application firewall (WAF).
Warning - this is an extra layer, not a replacement for your other security layers.

The request-complexity limits (`max_body_size`, `max_params`, `max_parts`,
`max_part_headers` and `max_nesting_depth`) are applied before parameter
decoding and, for multipart bodies, while the body is parsed.
A request that exceeds one of them causes `params()` to return undef
and sets the HTTP status to 413 (Payload Too Large).

#### Validation Subroutine Support

The `allow` parameter accepts subroutine references for dynamic validation,
enabling complex parameter checks beyond static regex patterns.
These callbacks:

- Receive three arguments: the parameter key, value and the `CGI::Info` instance
- Must return a true value to allow the parameter, false to reject
- Can access other parameters through the instance for contextual validation

Basic usage:

```perl
CGI::Info->new(
    allow => {
        # Simple value check
        even_number => sub { ($_[1] % 2) == 0 },

        # Context-aware validation
        child_age => sub {
            my ($key, $value, $info) = @_;
            $info->param('is_parent') ? $value <= 18 : 0
        }
    }
);
```

Advanced features:

```perl
# Combine with regex validation
mixed_validation => {
    email => qr/@/,  # Regex check
    promo_code => \&validate_promo_code  # Subroutine check
}

# Throw custom exceptions
dangerous_param => sub {
    die 'Hacking attempt!' if $_[1] =~ /DROP TABLE/;
    return 1;
}
=head3 API SPECIFICATION
```

##### Input

```perl
{
  allow => { type => 'hashref', optional => 1 },      # name => regex | coderef | undef
  upload_dir => { type => 'string', optional => 1 },  # must be inside a temporary area
  logger => { type => 'object|string|coderef|arrayref', optional => 1 },
  limits => { type => 'hashref', optional => 1 },
  max_body_size => { type => 'integer', min => 0, optional => 1 },
  max_params => { type => 'integer', min => 0, optional => 1 },
  max_parts => { type => 'integer', min => 0, optional => 1 },
  max_part_headers => { type => 'integer', min => 0, optional => 1 },
  max_nesting_depth => { type => 'integer', min => 0, optional => 1 },
}
```

##### Output

A hash reference of sanitised parameters, or undef.
When undef is returned, ["status($status)"](#status-status) gives the reason:

- 200 - no parameters were given
- 400 - the POST body was shorter than `CONTENT_LENGTH`, or a JSON body couldn't be parsed or wasn't a JSON object
- 403 - the WAF blocked the request, or an XML body contained a DOCTYPE/ENTITY declaration (unless `allow_dtd` is set)
- 405 - the request method was OPTIONS, DELETE or PATCH
- 411 - a POST arrived without a valid CONTENT\_LENGTH
- 413 - a request-complexity limit was exceeded
- 422 - a parameter failed its `allow` rule (the parameter is dropped; the others are still returned)
- 500 - `upload_dir` is not absolute, does not exist, is not writable, or is outside every temporary area
- 501 - unsupported method, multipart GET, or a file upload without `upload_dir`

```perl
{
  type => 'hashref|undef',
}
```

### Param($Field)

Get a single CGI parameter value by name.
When called without arguments it delegates to `params()` and returns all parameters.
When called with a field name it returns that parameter's (sanitised) value,
or `undef` if the parameter was not supplied or is not in the allow list.

```perl
    use CGI::Info;
    my $info = CGI::Info->new();
    my $bar  = $info->param('foo');

    # With an allow list:
    my $info2 = CGI::Info->new();
    my $allowed = { foo => qr/\d+/ };
    $info2->params(allow => $allowed);
    my $bar2 = $info2->param('bar');   # logs a warning; returns undef
```

- $field

    Optional. The name of the CGI parameter to retrieve.
    If omitted, all parameters (as a hash-ref) are returned via `params()`.

#### Api Specification

##### Input

```perl
    {
            field => { type => 'scalar', optional => 1 },
    }
```

##### Output

```perl
    # When $field is supplied
    { type => 'scalar', optional => 1 }
    # When $field is omitted (delegates to params())
    { type => 'hashref', optional => 1 }
```

#### Messages

```perl
    | Level | Message                                  | Meaning                              | Action                                  |
    |-------|------------------------------------------|--------------------------------------|-----------------------------------------|
    | warn  | param: <field> isn't in the allow list   | Caller requested a parameter outside | Review the allow list passed to new()   |
    |       |                                          | the schema set by params(allow=>\%h) | or params(); add the key if legitimate  |
```

### Is\_Mobile

Returns a boolean if the website is being viewed on a mobile
device such as a smartphone.
All tablets are mobile, but not all mobile devices are tablets.

Can be overridden by the IS\_MOBILE environment setting:
a true value forces "mobile", and `0` or the empty string forces "not mobile".

#### Api Specification

##### Input

None.

##### Output

1 if the client is a mobile device (including tablets), otherwise 0.
If the `IS_MOBILE` environment variable is set, the result is 1 when it is
true and 0 when it is `0` or the empty string, and nothing else is checked.
Checked, in order: `HTTP_SEC_CH_UA_MOBILE` equal to `?1`,
`HTTP_X_WAP_PROFILE`, the User-Agent, the cache (if one was given), and
[HTTP::BrowserDetect](https://metacpan.org/pod/HTTP%3A%3ABrowserDetect) (if installed).
Returns 0 when there is no User-Agent.

```perl
{
  type => 'boolean',
}
```

### Is\_Tablet

Returns a boolean if the website is being viewed on a tablet such as an iPad.

#### Api Specification

##### Input

None.

##### Output

1 if the User-Agent contains `iPad` or `TabletPC` as a whole word,
otherwise 0.  The value is cached in the object.

```perl
{
  type => 'boolean',
}
```

### As\_String

Converts CGI parameters into a formatted string representation with optional raw mode (no escaping of special characters).
Useful for debugging or generating keys for a cache.

```perl
my $string_representation = $info->as_string();
my $raw_string = $info->as_string({ raw => 1 });
```

#### Api Specification

##### Input

```perl
{
  raw => {
    'type' => 'boolean',
    'optional' => 1,
  }
}
```

##### Output

```perl
{
  type => 'string',
  optional => 1,
}
```

### Protocol

Returns the connection protocol, presumably 'http' or 'https', or undef if
it can't be determined.

#### Api Specification

##### Input

None.  Can be called as a class method.

##### Output

The URI scheme from `SCRIPT_URI`; else `http` if `SERVER_PROTOCOL` starts
with `HTTP/`; else the scheme for `SERVER_PORT` (`http` for port 80,
`https` for port 443); else undef.
When called on an object the result, including undef, is cached.
Logs a warning if the protocol can't be determined while `REMOTE_ADDR` is set.

```perl
{
  type => 'string',
  matches => qr/^[a-zA-Z][a-zA-Z0-9+\-.]*$/,
  optional => 1,
}
```

### Tmpdir

Returns the name of a directory that you can use to create temporary files
in.

The routine is preferable to ["tmpdir" in File::Spec](https://metacpan.org/pod/File%3A%3ASpec#tmpdir) since CGI programs are
often running on shared servers.  Having said that, tmpdir will fall back
to File::Spec->tmpdir() if it can't find somewhere better.

If the parameter 'default' is given, then use that directory as a
fall-back rather than the value in File::Spec->tmpdir().
No sanity tests are done, so if you give the default value of
'/non-existant', that will be returned.

Tmpdir allows a reference of the options to be passed.

```perl
    use CGI::Info;

    my $info = CGI::Info->new();
    my $dir = $info->tmpdir(default => '/var/tmp');
    $dir = $info->tmpdir({ default => '/var/tmp' });

    # or

    my $dir = CGI::Info->tmpdir();
=head3 API SPECIFICATION
```

##### Input

```perl
{
  default => { type => 'string', optional => 1 },
}
```

May be called as a class or an instance method.

##### Output

An untainted directory path.  A `default` that is used is returned
without any sanity checks.

```perl
{
  type => 'string',
  min => 1,
}
```

### Rootdir

Returns the document root.  This is preferable to looking at DOCUMENT\_ROOT
in the environment because it will also work when we're not running as a CGI
script, which is useful for script debugging.

This can be run as a class or object method.

```perl
    use CGI::Info;

    print CGI::Info->rootdir();
```

#### Api Specification

##### Input

None.  Can be called as a class or object method.

##### Output

`C_DOCUMENT_ROOT` if it is a directory, else `DOCUMENT_ROOT` if it is a
directory, else a directory derived from `$0` (the part before any
`cgi-bin` component, or the script's own directory).
Returns the empty string if `$0` is empty.

```perl
{
  type => 'string',
}
```

### Root\_Dir

Synonym of rootdir(), for compatibility with [CHI](https://metacpan.org/pod/CHI).

#### Api Specification

##### Input

As rootdir().

##### Output

As rootdir().

```perl
{
  type => 'string',
}
```

### Documentroot

Synonym of rootdir(), for compatibility with Apache.

#### Api Specification

##### Input

As rootdir().

##### Output

As rootdir().

```perl
{
  type => 'string',
}
```

### Logdir($Dir)

Gets and sets the name of a directory where you can store logs.

- $dir

    Path to the directory where logs will be stored.

#### Api Specification

##### Input

```perl
{
  dir => { type => 'string', optional => 1 }, # an existing, writable directory
}
```

May be called as a class or an instance method.
An undefined or empty `$dir` is treated as a get.

##### Output

The log directory, chosen in order from the value previously set,
`$ENV{LOGDIR}`, ["logdir" in Sys::Path](https://metacpan.org/pod/Sys%3A%3APath#logdir) and ["tmpdir"](#tmpdir).
Returns undef, and logs a warning, if none of those is a writable directory.
Croaks `Invalid logdir: $dir` if `$dir` is given but is not a writable
directory.

```perl
{
  type => 'string|undef',
}
```

### Is\_Robot

Is the visitor a real person or a robot?

```perl
    use CGI::Info;

    my $info = CGI::Info->new();
    unless($info->is_robot()) {
            # update site visitor statistics
    }
```

If the client is seen to be attempting an SQL injection,
set the HTTP status to 403,
and return 1.

#### Api Specification

##### Input

None.

##### Output

A true value if the client is a robot (including AI crawlers and clients
whose User-Agent contains SQL injection), otherwise 0.
When `REMOTE_ADDR` or `HTTP_USER_AGENT` is not set, returns 1 if
is\_ai() is true (for example because `IS_AI` is set), otherwise 0,
so that is\_ai() always implies is\_robot().
When a SQL injection attempt is detected the status is also set to 403.

```perl
{
  type => 'boolean',
}
```

### Is\_Search\_Engine

Is the visitor a search engine?

```
if(CGI::Info->new()->is_search_engine()) {
    # display generic information about yourself
} else {
    # allow the user to pick and choose something to display
}
```

Can be overridden by the IS\_SEARCH\_ENGINE environment setting:
a true value forces "search engine", and `0` or the empty string forces
"not a search engine".

When [HTTP::BrowserDetect](https://metacpan.org/pod/HTTP%3A%3ABrowserDetect) can't be loaded, the client's address is looked
up instead.  It counts as a search engine only if its reverse DNS name is in
`googlebot.com`, `google.com` (other than Google's user proxies),
`search.msn.com` or `crawl.amazonbot.amazon`, and that name resolves back
to the same address (forward-confirmed reverse DNS), or if it is in one of
Alibaba's crawler networks.
IPv4 and IPv6 addresses are both supported.
These lookups can be slow; give a `cache` to avoid repeating them.

#### Api Specification

##### Input

None.

##### Output

1 if the client is a search engine, otherwise 0.
When `$ENV{IS_SEARCH_ENGINE}` is set, the result is 1 when it is true and 0
when it is `0` or the empty string, and nothing else is checked.
Returns 0 when `REMOTE_ADDR` or `HTTP_USER_AGENT` is not set.

```perl
{
  type => 'boolean',
}
```

### Is\_Ai

Returns a boolean indicating whether the visitor is a known AI training or
inference crawler (e.g. GPTBot, ClaudeBot, PerplexityBot).

Use this to withhold training data, serve an opt-out notice, or log AI traffic
separately from regular robot traffic.

**Invariant**: when `is_ai()` returns true, `is_robot()` also returns true,
regardless of the order in which the two methods are called.

Can be overridden by the `IS_AI` environment variable.

#### Example

```perl
use CGI::Info;

my $info = CGI::Info->new();
if ($info->is_ai()) {
    # Decline to serve training data to AI scrapers
    print "Status: 403 Forbidden\r\n\r\n";
    exit;
}

# Route AI crawlers to a lightweight page instead of blocking them
if ($info->is_ai()) {
    serve_ai_summary();
} else {
    serve_full_page();
}
```

#### Api Specification

##### Input

No arguments beyond the implicit object reference (`$self`).

```
# Params::Validate::Strict schema -- no parameters
{}
```

##### Output

```perl
# Return::Set schema
{
    type    => SCALAR,
    values  => [ 0, 1 ],
}
```

Returns `1` if the visiting client is identified as an AI training or
inference crawler; `0` otherwise.

#### Messages

This method produces no log messages of its own.  Upstream callers such as
`is_robot()` may emit WAF warnings; see ["is\_robot"](#is_robot) for that table.

#### Pseudocode

```perl
function is_ai(self):
    if self.{is_ai} is defined:
        return self.{is_ai}                    # instance-level cache

    if IS_AI environment variable is set:
        return self.{is_ai} = IS_AI ? 1 : 0   # override; no robot sync needed
                                               # because is_robot() calls is_ai()

    ua     = HTTP_USER_AGENT
    remote = REMOTE_ADDR

    if not (remote and ua):
        return 0                               # not a CGI request; assume human

    if ua matches any AI_PAT token (case-insensitive):
        self.{is_robot} = 1                    # enforce is_ai => is_robot
        return self.{is_ai} = 1

    return self.{is_ai} = 0
```

### Browser\_Type

Returns a string classifying the visitor's client.  The possible values are:

- `'mobile'` -- smartphone or tablet (checked first)
- `'ai'` -- known AI training or inference crawler (see ["is\_ai"](#is_ai))
- `'search'` -- search-engine crawler
- `'robot'` -- other automated client
- `'web'` -- ordinary desktop or laptop browser

```perl
use Carp;
use Template;
use CGI::Info;

my $info = CGI::Info->new();
my $dir  = $info->rootdir() . '/templates/' . $info->browser_type();

my $filename = ref($info);
$filename =~ s/::/\//g;
$filename = "$dir/$filename.tmpl";

(-f $filename && -r $filename)
    or croak "Cannot open template '$filename'";

my $template = Template->new();
$template->process($filename, {}) or croak $template->error();
```

#### Api Specification

##### Input

None.

##### Output

The first matching type, checked in this order: mobile, ai, search, robot.

```perl
{
  type => 'string',
  memberof => [ 'mobile', 'ai', 'search', 'robot', 'web' ],
}
```

### Get\_Cookie

Returns a cookie's value, or undef if no name is given, or the requested
cookie isn't in the jar.

Deprecated - use cookie() instead.

```perl
use CGI::Info;

my $i = CGI::Info->new();
my $name = $i->get_cookie(cookie_name => 'name');
print "Your name is $name\n";
my $address = $i->get_cookie('address');
print "Your address is $address\n";
```

#### Api Specification

##### Input

As cookie().

##### Output

As cookie(): the cookie's value, or undef if it isn't in the jar.
Croaks if no cookie name is given.

```perl
{
  type => 'string',
  optional => 1,
}
```

### Cookie

Returns a cookie's value, or undef if no name is given, or the requested
cookie isn't in the jar.
API is the same as "param",
it will replace the "get\_cookie" method in the future.

```perl
use CGI::Info;

my $name = CGI::Info->new()->cookie('name');
print "Your name is $name\n";
```

#### Api Specification

##### Input

```perl
{
  cookie_name => {
    'type' => 'string',
    'min' => 1,
    'matches' => qr/^[!#-'*+\-.\^_`|~0-9A-Za-z]+$/    # RFC6265
  }
}
```

##### Output

Cookie not set: `undef`

Cookie set:

```perl
{
  type => 'string',
  optional => 1,
  matches => qr/      # RFC6265
    ^
    (?:
      "[\x21\x23-\x2B\x2D-\x3A\x3C-\x5B\x5D-\x7E]*"   # quoted
    | [\x21\x23-\x2B\x2D-\x3A\x3C-\x5B\x5D-\x7E]*     # unquoted
    )
    $
  /x
}
```

### Status($Status)

Sets or returns the status of the object,
200 for OK,
otherwise an HTTP error code

- $status

    Optional integer value to be set or retrieved.
    If omitted, the value is retrieved.

#### Api Specification

##### Input

```perl
{
  status => { type => 'integer', optional => 1 },
}
```

Croaks `status must be an integer` if a non-integer is given.

##### Output

The status that was set or, if none has been set, 405 for OPTIONS, DELETE and
PATCH requests, 411 for a POST without CONTENT\_LENGTH, otherwise 200.

```perl
{
  type => 'integer',
}
```

### Messages

Returns the messages that the object has generated as a ref to an array of hashes.

```perl
my @messages;
if(my $w = $info->messages()) {
    @messages = map { $_->{'message'} } @{$w};
} else {
    @messages = ();
}
print STDERR join(';', @messages), "\n";
```

#### Api Specification

##### Input

None.

##### Output

A reference to the array of messages logged by the object, oldest first,
each a hash with `level` and `message` keys; or undef if nothing has
been logged.  Messages are recorded whether or not a logger is set.

```perl
{
  type => 'arrayref',
  optional => 1,
}
```

### Messages\_as\_String

Returns the messages of that the object has generated as a string.

#### Api Specification

##### Input

None.

##### Output

The text of every message joined with `'; '`, or the empty string if
nothing has been logged.

```perl
{
  type => 'string',
}
```

### Cache($Cache)

Get/set the internal cache system.

Use this rather than pass the cache argument to `new()` if you see these error messages,
"(in cleanup) Failed to get MD5\_CTX pointer".
It's some obscure problem that I can't work out,
but calling this after `new()` works.

- $cache

    Optional cache object.
    When not given,
    returns the current cache object.

#### Api Specification

##### Input

```perl
{
  cache => { type => 'object', can => [ 'get', 'set' ], optional => 1 },
}
```

Croaks if `$cache` is not a blessed object, or lacks a `get()` or `set()`
method.

##### Output

The current cache object, or undef if none has been set.

```perl
{
  type => 'object|undef',
}
```

### Set\_Logger

Sets the class, array, code reference, or file that will be used for logging.

Sometimes you don't know what the logger is until you've instantiated the class.
This function fixes the catch-22 situation.

#### Api Specification

##### Input

```perl
{
  logger => { type => 'object|string|coderef|arrayref|undef' },
}
```

The `logger` argument is required; `set_logger()` with no arguments croaks.
A blessed object is stored as-is; anything else is passed to
`Log::Abstraction->new()`; undef installs a default
[Log::Abstraction](https://metacpan.org/pod/Log%3A%3AAbstraction) logger.

##### Output

The object, to allow chaining.

```perl
{
  type => 'object',
  isa => 'CGI::Info',
}
```

### Reset

Class method to reset the class.
You should do this in an FCGI environment before instantiating,
but nowhere else.

#### Api Specification

##### Input

None. Must be called as `CGI::Info->reset()`; any other invocant carps
`Reset is a class method` and does nothing.

##### Output

None.

## Bugs

is\_tablet() only currently detects the iPad and Windows PCs. Android strings
don't differ between tablets and smartphones.

params() returns a ref which means that calling routines can change the hash
for other routines.
Take a local copy before making amendments to the table if you don't want unexpected
things to happen.

## See Also

- [Configure an Object at Runtime](https://metacpan.org/pod/Object%3A%3AConfigure)
- [Test Dashboard](https://nigelhorne.github.io/CGI-Info/coverage/)
- [HTTP::BrowserDetect](https://metacpan.org/pod/HTTP%3A%3ABrowserDetect)
- [https://github.com/mitchellkrogza/apache-ultimate-bad-bot-blocker](https://github.com/mitchellkrogza/apache-ultimate-bad-bot-blocker)

## Repository

[https://github.com/nigelhorne/CGI-Info](https://github.com/nigelhorne/CGI-Info)

## Support

This module is provided as-is without any warranty.

Please report any bugs or feature requests through the GitHub issue tracker at
[https://github.com/nigelhorne/CGI-Info/issues](https://github.com/nigelhorne/CGI-Info/issues).
I will be notified, and then you'll
automatically be notified of progress on your bug as I make changes.

You can find documentation for this module with the perldoc command.

```
perldoc CGI::Info
```

You can also look for information at:

- MetaCPAN

    [https://metacpan.org/dist/CGI-Info](https://metacpan.org/dist/CGI-Info)

- GitHub issue tracker

    [https://github.com/nigelhorne/CGI-Info/issues](https://github.com/nigelhorne/CGI-Info/issues)

- CPAN Testers' Matrix

    [http://matrix.cpantesters.org/?dist=CGI-Info](http://matrix.cpantesters.org/?dist=CGI-Info)

## Formal Specification

The following Z-style specifications describe the intended behaviour of
selected methods.

### Specification of New()

```
-- CGI::Info construction
new : ClassName x Params --> CGIInfo

-- Normal (non-clone) path
new(class, params) ^=
  let configured == Object::Configure::configure(class, params)
  in  CGIInfo {
        max_upload_size      |-> configured.max_upload_size ?? MAX_UPLOAD_SIZE_DEFAULT,
        allow_dtd            |-> configured.allow_dtd ?? false,
        dtd_warning_interval |-> configured.dtd_warning_interval ?? DTD_WARNING_INTERVAL_DEFAULT,
        max_body_size        |-> configured.max_body_size ?? null,
        max_params           |-> configured.max_params ?? MAX_PARAMS_DEFAULT,
        max_parts            |-> configured.max_parts ?? MAX_PARTS_DEFAULT,
        max_part_headers     |-> configured.max_part_headers ?? MAX_PART_HEADERS_DEFAULT,
        max_nesting_depth    |-> configured.max_nesting_depth ?? MAX_NESTING_DEPTH_DEFAULT,
        allow                |-> configured.allow ?? null,
        upload_dir           |-> configured.upload_dir ?? null,
        ...configured
      }

-- A null max_body_size means the body limit is max_upload_size;
-- a negative limit means no limit.

-- Pre-conditions
pre new(class, params) ^=
  params.logger = null
  v (blessed(params.logger)
     ^ params.logger.can('warn')
     ^ params.logger.can('info')
     ^ params.logger.can('error'))
  ^ params.expect = null

-- Clone path (invocant is an existing object)
clone : CGIInfo x Params --> CGIInfo
clone(self, params) ^=
  let merged == (self (+) params) \ {paramref}
  in  CGIInfo { ...merged }
```

### Specification of Param()

Let F be the set of all possible CGI field names, V be the set of all
possible (sanitised) scalar values, and allow : F -> Rule | undef be the
current allow-list schema (undef means all fields are permitted), where a
Rule is a regular expression, a code reference called as
rule(f, v, info), or a Params::Validate::Strict rule set.
accepts(r, v) is true when v matches the regular expression r, the code
reference r returns true, or v passes the rule set r.

```perl
param : F? -> V | HashRef | undef

param() =  params()

param(f) =
  f not in dom(allow) /\ allow /= undef            =>  warn; undef
  f in raw() /\ ~accepts(allow(f), raw()(f))       =>  status' = 422; undef
  f in params()                                    =>  params()(f)
  otherwise                                        =>  undef
```

where raw() is the request's parameters before the allow rules are applied.

Safety invariant: for all f, param(f) /= undef => f in dom(allow) \\/ allow = undef.

The invariant holds even after a rule raises an exception that the caller
catches: the allow list and re-entrancy state are restored on the way out.

### Specification of Is\_Ai()

```
-- is_ai ---------------------------------------------------------
-- Given CGIInfo state i, returns a boolean result.
--
-- AI_PAT is the set of known AI crawler token strings.
--
-- ENV denotes the process environment (a partial function from
-- name to value).
--
AI_PAT == {ClaudeBot, Claude-Web, anthropic-ai, GPTBot,
           ChatGPT-User, OAI-SearchBot, Google-Extended,
           meta-externalagent, FacebookBot, Applebot-Extended,
           PerplexityBot, Amazonbot, YouBot, Diffbot,
           cohere-ai, CCBot, Bytespider, AI2Bot, TimpiBot}

is_ai ≜ λ i : CGIInfo •
  -- Environment override takes absolute priority
  IS_AI ∈ dom ENV ⟹
      (ENV IS_AI ≠ '0' ∧ ENV IS_AI ≠ '')

  -- Without both IP and UA we cannot classify
∧ IS_AI ∉ dom ENV ∧
  (REMOTE_ADDR ∉ dom ENV ∨ HTTP_USER_AGENT ∉ dom ENV)
      ⟹ false

  -- UA-pattern match (case-insensitive substring)
∧ IS_AI ∉ dom ENV ∧
  REMOTE_ADDR ∈ dom ENV ∧ HTTP_USER_AGENT ∈ dom ENV
      ⟹ (∃ p : AI_PAT • p ⊑ᵢ ENV HTTP_USER_AGENT)

  -- Invariant: is_ai ⟹ is_robot
∧ is_ai i = true ⟹ is_robot i = true
-- ---------------------------------------------------------------
```

## Author

Nigel Horne, `<njh at nigelhorne.com>`

## Licence and Copyright

Copyright 2010-2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.
