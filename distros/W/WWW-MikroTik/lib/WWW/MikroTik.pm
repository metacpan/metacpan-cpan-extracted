package WWW::MikroTik;

# ABSTRACT: Simple Perl client for the MikroTik RouterOS REST API

use Moo;
use Carp qw( croak );
use Encode qw( encode );
use HTTP::Request;
use JSON::MaybeXS;
use Log::Any qw( $log );
use LWP::UserAgent;
use Types::Standard qw( Bool Enum Int Maybe Str );
use URI;
use URI::Escape qw( uri_escape );
use namespace::clean;

our $VERSION = '0.001';


#### Attributes

has host => (
  is       => 'ro',
  isa      => Str,
  required => 1,
);


has user => (
  is      => 'ro',
  isa     => Str,
  default => sub { 'admin' },
);


has password => (
  is      => 'ro',
  isa     => Str,
  default => sub { '' },
);


has scheme => (
  is      => 'ro',
  isa     => Enum[qw( https http )],
  default => sub { 'https' },
);


has port => (
  is  => 'ro',
  isa => Maybe[Int],
);


has verify_ssl => (
  is      => 'ro',
  isa     => Bool,
  default => sub { 1 },
);


has timeout => (
  is      => 'ro',
  isa     => Int,
  default => sub { 60 },
);


has base_url => (
  is  => 'lazy',
  isa => Str,
);

sub _build_base_url {
  my ( $self ) = @_;
  return $self->scheme.'://'.$self->host
    .( defined $self->port ? ':'.$self->port : '' ).'/rest';
}


has ua => ( is => 'lazy' );

sub _build_ua {
  my ( $self ) = @_;
  return LWP::UserAgent->new(
    agent    => 'WWW-MikroTik/'.$VERSION,
    timeout  => $self->timeout,
    # A followed redirect would resend the Basic auth header to wherever it
    # points; RouterOS does not redirect its REST API, so 3xx is an error.
    max_redirect => 0,
    ssl_opts => {
      verify_hostname => $self->verify_ssl ? 1 : 0,
      SSL_verify_mode => $self->verify_ssl ? 1 : 0,
    },
  );
}


has _json => ( is => 'lazy' );

sub _build__json { JSON::MaybeXS->new( canonical => 1, convert_blessed => 1, utf8 => 1 ) }

#### Core

sub request {
  my ( $self, $method, $path, $body, %query ) = @_;
  my $req = $self->build_request($method, $path, $body, %query);
  return $self->parse_response($self->ua->request($req), $method, $path);
}


sub build_request {
  my ( $self, $method, $path, $body, %query ) = @_;
  my $req = HTTP::Request->new($method => $self->_uri($path, %query));
  $req->authorization_basic($self->user, $self->password);
  $log->debug($method.' '.$self->_uri($path, %{ $self->_masked({ %query }) })->as_string)
    if $log->is_debug;
  if (defined $body) {
    $req->content_type('application/json');
    $req->content($self->_json->encode($body));
    $log->debug('Body: '.$self->_json->encode($self->_masked($body)))
      if $log->is_debug;
  }
  return $req;
}


sub parse_response {
  my ( $self, $res, $method, $path ) = @_;
  $log->info($method.' '.$path.' -> '.$res->code);
  $self->_croak_response($res) if $res->code >= 300;
  my $content = $res->content;
  return unless defined $content && length $content;
  my $data;
  return $data if eval { $data = $self->_json->decode($content); 1 };
  ( my $reason = $@ ) =~ s/\A(.*) at .+? line \d+\.?\s*\z/$1/s;
  $self->_croak($res->status_line.': response body is not JSON: '.$reason);
}


#### HTTP verbs

sub get {
  my ( $self, $path, %query ) = @_;
  return $self->request('GET', $path, undef, %query);
}


sub put {
  my ( $self, $path, $data ) = @_;
  return $self->request('PUT', $path, $data);
}


sub patch {
  my ( $self, $path, $data ) = @_;
  return $self->request('PATCH', $path, $data);
}


sub delete {
  my ( $self, $path ) = @_;
  return $self->request('DELETE', $path);
}


sub post {
  my ( $self, $path, $data ) = @_;
  return $self->request('POST', $path, $data);
}


#### RouterOS verbs

sub list {
  my ( $self, $path, %filter ) = @_;
  return $self->get($path, %filter);
}


sub add {
  my ( $self, $path, %data ) = @_;
  return $self->put($path, { %data });
}


sub set {
  my ( $self, $path, $id, %data ) = @_;
  $self->_assert_addressable($id);
  return $self->patch($path.'/'.$self->_segment($id), { %data });
}


sub remove {
  my ( $self, $path, $id ) = @_;
  $self->_assert_addressable($id);
  return $self->delete($path.'/'.$self->_segment($id));
}


sub cmd {
  my ( $self, $path, %args ) = @_;
  return $self->post($path, { %args });
}


sub print {
  my ( $self, $path, %args ) = @_;
  my $proplist = delete $args{proplist};
  my $query    = delete $args{query};
  return $self->cmd($path.'/print',
    defined $proplist ? ( '.proplist' => $proplist ) : (),
    defined $query    ? ( '.query'    => $query    ) : (),
    %args,
  );
}


#### Internals

# Path, query keys and query values are character strings: encoded to UTF-8
# here, so the URL does not depend on Perl's internal utf8 flag (URI escapes
# an unflagged "\x{fc}" as %FC, a flagged one as %C3%BC).
sub _uri {
  my ( $self, $path, %query ) = @_;
  $path = '/'.$path unless $path =~ m{\A/};
  my $uri = URI->new(encode('UTF-8', $self->base_url.$path));
  $uri->query_form(map { encode('UTF-8', $_) } map {
    ( $_ => ref $query{$_} eq 'ARRAY' ? join(',', @{$query{$_}}) : $query{$_} )
  } sort keys %query) if %query;
  return $uri;
}

# A record id as one path segment for set/remove: the whole id is
# percent-encoded (UTF-8), '/' included, so it can never end the segment, start
# a query or a fragment. Only the leading '*' of an .id stays literal -
# RouterOS reads it as the id marker and answers %2A with a 404.
#
# The escaping buys one path segment and nothing more: RouterOS 7.18.2 decodes
# no percent-escapes in the REST path, so a name that has to be escaped is
# compared literally and not found by the router. _assert_addressable keeps
# such a name away from here.
sub _segment {
  my ( $self, $id ) = @_;
  my $marker = '';
  $marker = '*' if $id =~ s{\A\*}{};
  return $marker.uri_escape( encode('UTF-8', $id), '^-A-Za-z0-9\-._~' );
}

# A record is addressable over REST by name only if the name consists of
# unreserved characters alone (A-Z, a-z, 0-9, '-', '.', '_', '~'): RouterOS
# 7.18.2 decodes no percent-escapes in the REST path, so a name that has to be
# escaped is compared literally and the router does not find it (measured
# 2026-10-20). The .id - '*' plus hex - addresses every record and is left
# alone. Called before the request is built, so a name the router cannot find
# never reaches the wire.
sub _assert_addressable {
  my ( $self, $id ) = @_;
  return if !defined $id;
  return if $id =~ m{\A\*?[A-Za-z0-9\-._~]*\z};
  $self->_croak(
    'cannot address the record '.$id.' by name: RouterOS 7.18.2 decodes no percent-escapes '
    .'in the REST path, so a name that has to be escaped is not found - address the record '
    .'by its .id'
  );
}

sub _croak_response {
  my ( $self, $res ) = @_;
  my $error = eval { $self->_json->decode($res->content) };
  my $message = ref $error eq 'HASH' && defined $error->{message}
    ? $res->code.' '.$error->{message}
      .( defined $error->{detail} ? ': '.$error->{detail} : '' )
    : $res->status_line;
  $self->_croak($message);
}

sub _croak {
  my ( $self, $message ) = @_;
  $log->error('WWW::MikroTik: '.$message);
  croak 'WWW::MikroTik: '.$message;
}

# Copy of a request body or query hash for the debug log, with the values of
# secret-looking top-level keys replaced. Never what goes on the wire.
# Structural, not a list of menus: any name containing password, passphrase,
# secret, token or psk, and key itself or any name ending in -key
# (private-key, pre-shared-key, auth-key, tcp-md5-key, ...). public-key is the
# one exception - a WireGuard public key is not a secret.
sub _masked {
  my ( $self, $data ) = @_;
  return $data unless ref $data eq 'HASH';
  return { map {
    ( $_ => /password|passphrase|secret|token|psk|(?:\A|-)key\z/i && !/\Apublic-key\z/i
      ? '***' : $data->{$_} )
  } keys %$data };
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::MikroTik - Simple Perl client for the MikroTik RouterOS REST API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    use WWW::MikroTik;

    my $mt = WWW::MikroTik->new(
      host       => '192.168.88.1',
      user       => 'admin',
      password   => $ENV{MIKROTIK_PASSWORD},
      verify_ssl => 0,                    # lab router, self-signed
    );

    my $addrs = $mt->list('/ip/address', interface => 'ether2');
    my $new   = $mt->add('/ip/address', address => '10.0.0.5/24', interface => 'ether2');
    $mt->set('/ip/address', $new->{'.id'}, comment => 'uplink');
    $mt->remove('/ip/address', $new->{'.id'});

    my ($res) = @{ $mt->cmd('/system/resource/print') };
    my $pings = $mt->cmd('/ping', address => '10.0.0.1', count => '4');
    my $ifs   = $mt->print('/interface', proplist => [qw( name type )],
                           query => [ 'type=ether', 'type=vlan', '#|' ]);

=head1 DESCRIPTION

Thin wrapper around the RouterOS REST API (C<https://E<lt>routerE<gt>/rest>),
available from RouterOS 7.1. The console path is the API surface: C</ip/address>
in the console is C<GET /rest/ip/address> on the wire and C<< $mt->get('/ip/address') >>
here. RouterOS console commands map onto this module one for one:

    Perl method      HTTP method            Console command
    ---------------  ---------------------  -----------------------------
    list / get       GET                    print
    add / put        PUT                    add
    set / patch      PATCH                  set
    remove / delete  DELETE                 remove
    cmd / post       POST                   any command word
    print            POST to $path/print    print (POST form, for .query)

The left-hand name of each pair is the RouterOS-flavored method (flat
C<< key => value >> arguments, the record C<.id> as its own argument), the
right-hand one the plain HTTP verb underneath (full path, hashref body). All
of them go through L</request> and return exactly what it returns, which is
in turn L</build_request>, the C<ua>, and L</parse_response> in a row. Those
are the two seams: swap C<ua> for another blocking HTTP client, or override
C<request> in a subclass to change the transport - asynchronous included -
for every verb at once.

Every RouterOS value is a string in both directions - C<"disabled":"false">,
C<"cpu-count":"16">. This module does not convert anything, in either direction:
compare with C<eq> and send C<'true'>/C<'false'>, never JSON booleans.

Failures from status 300 upwards - a redirect is an error, it is never
followed - C<croak> with
C<< WWW::MikroTik: <status> <message>: <detail> >> - the fields of the
router's JSON error object (C<: E<lt>detailE<gt>> is left out when the router
sends none). A failure without such an object - a body that is not JSON or has
no C<message>, or a connection that never got an answer (LWP reports an
unreachable router or a TLS error as a synthetic C<500> response) - croaks
with the HTTP status line instead: C<< WWW::MikroTik: <status line> >>. A successful status with a
body that is not JSON (a captive portal, a proxy's HTML page) croaks with
C<< WWW::MikroTik: <status line>: response body is not JSON: <reason> >>.
There is no error class; catch with C<eval> or L<Try::Tiny>.

A record name that contains a reserved character is not addressable over
REST: RouterOS 7.18.2 decodes no percent-escapes in the REST path, so such a
name is not found by the router. C<set> and C<remove> refuse it up front with
a C<croak> - only the C<.id> addresses every record (L</set>).

Logging goes through L<Log::Any>: the request line and the JSON request body
at C<debug>, C<< <method> <path> -> <status> >> at C<info>, the croak message
at C<error>. In those two C<debug> lines the value of a top-level body key or
query parameter is replaced by C<***> when its name, in any case, contains
C<password>, C<passphrase>, C<secret>, C<token> or C<psk>, or is C<key> or
ends in C<-key> (C<private-key>, C<pre-shared-key>, C<auth-key>,
C<tcp-md5-key>, ...). The one exception is C<public-key>, which stays
visible. Names that merely resemble these - C<passthrough>, C<keepalive>,
C<key-size> - are logged as they are. The request sent to the router is
unchanged. The debug lines are only built when the logger has C<debug>
enabled. Everything else is logged as sent: a secret under a name outside
that rule (an SNMP community's C<name>, say), one inside a nested structure
or a C<.query> word (C<password=...>), or one in the path. The Basic auth
credentials and successful response bodies are never logged; the C<error>
line carries the router's error text and, for a non-JSON body, the decoder's
reason, which may quote the start of that body.

=head2 host

Router address - IP or hostname. Required.

=head2 user

Console user for HTTP Basic auth. Defaults to C<admin>.

=head2 password

Console password for HTTP Basic auth. Defaults to C<''>, RouterOS's own
default for a fresh C<admin> account.

=head2 scheme

C<https> or C<http>. Defaults to C<https> (RouterOS's C<www-ssl> service,
on by default). C<http> only works from RouterOS 7.9 onward and sends the
Basic auth password in clear - use it on a trusted lab network only.

=head2 port

TCP port. Leave unset to use the scheme's standard port (443 for C<https>,
80 for C<http>); set it only when the router's REST service listens
elsewhere.

=head2 verify_ssl

    verify_ssl => 0,   # lab router, self-signed cert

Verify the router's TLS certificate. Defaults to C<1>. Set it to C<0> only
for a lab router with a self-signed certificate - leave it at the default
against anything reachable from an untrusted network.

=head2 timeout

LWP request timeout in seconds, passed to C<ua>'s constructor. Defaults to
C<60>, matching the router's own request timeout (see L</cmd>) - but
this is this client's socket timeout, enforced independently of whatever
the router does on its end.

=head2 base_url

Lazily built from C<scheme>, C<host> and C<port>:
C<< <scheme>://<host>[:<port>]/rest >>. Every request path is appended to
this.

=head2 ua

Lazily built L<LWP::UserAgent>. This is the extension seam for a blocking
client: anything that responds to C<< ->request($http_request) >> with an
L<HTTP::Response> works here in its place - which is how the test suite runs
the whole client against a mock user agent without ever touching a router.
A transport that cannot answer synchronously (an event loop's HTTP client)
does not go here; it overrides L</request> in a subclass instead and uses
L</build_request> and L</parse_response> around its own send.

C<timeout> and C<verify_ssl> are only applied when this default is built; an
object passed in as C<ua> is used exactly as it is. The default does not follow
redirects (C<max_redirect> C<0>): LWP would resend the Basic auth header to the
redirect's target. A client passed in as C<ua> should not follow them either.

=head2 request

    my $decoded = $mt->request('GET', '/ip/address', undef, interface => 'ether2');

The method every verb below is a thin wrapper around. C<$method> is an HTTP
verb, C<$path> the RouterOS console path (a leading C</> is added if
missing), C<$body> a hashref to JSON-encode as the request body (or
C<undef> for none), and C<%query> becomes the URL query string - keys
sorted, an arrayref value joined with commas. Query keys and values are
form-encoded by L<URI> (C<,> goes out as C<%2C>, C</> as C<%2F>). RouterOS
decodes these as expected: a C<.proplist> sent as C<address%2Cinterface>
returned only the requested keys, and a filter on C<address=10.0.0.1/24> sent
with C<%2F> matched exactly that record (confirmed against RouterOS 7.18.2).
The path is not touched beyond what L<URI> escapes on its own, so a C<*>
stays a C<*> - and a C<?> or C<#> in it still starts a query string or a
fragment: C<$path> is URL syntax here, not a single segment (L</set> and
L</remove> percent-encode their C<$id> as one path segment for you).

The path, the query keys and the query values are character strings, like
the values in C<$body>: they are encoded to UTF-8 before L<URI> percent-escapes
them, so C<"B\x{fc}ro"> goes out as C<B%C3%BCro> whatever Perl's internal
representation of that string is. Pass decoded text, not UTF-8 bytes - bytes
are encoded a second time, exactly as they would be in the JSON body.

Sends HTTP Basic auth with C<user>/C<password> on every request. A response
status of 300 or higher (a redirect is never followed) C<croak>s with
C<< WWW::MikroTik: <status> <message>: <detail> >>, read from the router's
JSON error object (C<detail> optional), or with
C<< WWW::MikroTik: <status line> >> when the response body is not a JSON
object with a C<message>. A status below 300 with a body that
does not decode as JSON C<croak>s with
C<< WWW::MikroTik: <status line>: response body is not JSON: <reason> >>.

Returns the decoded JSON response - an arrayref of records or a single
hashref, depending on the call. An empty response body is not an error: it
returns C<undef> in scalar context and the empty list in list context.

Underneath it is exactly
C<< $self->parse_response($self->ua->request($self->build_request(...)), $method, $path) >>
- see L</build_request> and L</parse_response>. Every verb below (C<get>,
C<put>, C<patch>, C<delete>, C<post>, C<list>, C<add>, C<set>, C<remove>,
C<cmd>, C<print>) returns exactly what C<< $self->request(...) >> returns,
with no post-processing of its own. That is a promise, not an accident: a
subclass that overrides C<request> changes the transport for every verb at
once and keeps all of their path and argument handling - for example a
C<request> that sends the result of L</build_request> with an asynchronous
client and returns a future of L</parse_response>.

=head2 build_request

    my $req = $mt->build_request('PATCH', '/ip/address/*1A', { comment => 'uplink' });

The first half of L</request>, with the same arguments. Returns the
L<HTTP::Request> that L</request> hands to C<ua>: the URL built from
C<base_url>, C<$path> and C<%query> as described there, HTTP Basic auth with
C<user>/C<password>, and - only when C<$body> is defined - a
C<Content-Type: application/json> header with the canonical JSON encoding
of C<$body> as UTF-8 bytes. Nothing is sent. The two C<debug> log lines
(request line and body, secrets masked as described in L</DESCRIPTION>) are
written here, because they describe what was built.

=head2 parse_response

    my $decoded = $mt->parse_response($http_response, 'GET', '/ip/address');

The second half of L</request>. Takes the L<HTTP::Response> to a request
for C<$method> and C<$path> - both are only used for the C<info> log line
C<< <method> <path> -> <status> >> - and returns or C<croak>s exactly as
described under L</request>: the decoded JSON; the empty list, or C<undef>
in scalar context, for an empty body; a C<croak> for a status of 300 or
higher or for a body that is not JSON, with the C<croak> message also logged
at C<error>.

=head2 get

    my $addrs = $mt->get('/ip/address', interface => 'ether2');
    my $addr  = $mt->get('/ip/address/*1A');
    my $slim  = $mt->get('/ip/address', '.proplist' => [qw( address disabled )]);

C<< request('GET', $path, undef, %query) >>. C<list> is the RouterOS-flavored
alias for this same call. A menu path returns an arrayref of records; a path
ending in a record's C<.id> (or its name, on menus that accept one) returns
that one record as a hashref. C<.proplist> in C<%query> limits the fields
that come back - comma string or arrayref.

The path here is raw text that the caller builds - unlike C<set> and
C<remove>, it is not escaped for you, and a C<#> or C<?> in it starts a
fragment or a query string (L</request>). RouterOS 7.18.2 decodes no
percent-escapes in the REST path, so a record name that contains a reserved
character is not addressable over REST at all - only the C<.id> addresses
every record.

=head2 put

    my $rec = $mt->put('/ip/address', { address => '10.0.0.5/24', interface => 'ether2' });

C<< request('PUT', $path, $data) >> - creates a record. This is the HTTP
verb behind C<add>.

=head2 patch

    my $rec = $mt->patch('/ip/address/*1A', { comment => 'uplink' });

C<< request('PATCH', $path, $data) >> - updates a record. This is the HTTP
verb behind C<set>.

=head2 delete

    $mt->delete('/ip/address/*1A');

C<< request('DELETE', $path) >> - removes a record. This is the HTTP verb
behind C<remove>.

=head2 post

    my $result = $mt->post('/ping', { address => '10.155.101.1', count => '4' });

C<< request('POST', $path, $data) >> - runs a console command. This is the
HTTP verb behind C<cmd>. A C<POST> with a record body against a plain menu
path (instead of a command) is a 406 from the router, not a validation
error here: C<PUT> creates, C<POST> runs a command.

=head2 list

    my $addrs = $mt->list('/ip/address', interface => 'ether3');

C<get($path, %filter)> - console C<print>. C<%filter> becomes the query
string and its conditions are ANDed. Every value in the result is a
string - C<< $addrs->[0]{disabled} >> comes back as C<"false">, never a
JSON boolean; compare with C<eq>. The path is raw text that the caller
builds, as under C<get>.

=head2 add

    my $rec = $mt->add('/ip/address', address => '10.0.0.5/24', interface => 'ether2');

C<put($path, \%data)> - console C<add>. Returns the created record,
including its new C<.id> (C<*> followed by hex, e.g. C<*1A>) - pass that
value on to C<set>/C<remove> exactly as given, never URL-encoded. Send only
strings in C<%data> (C<< disabled => 'true' >>, not a JSON boolean) - the
router rejects anything else.

=head2 set

    $mt->set('/ip/address', $rec->{'.id'}, comment => 'uplink');

C<< patch("$path/$id", \%data) >> - console C<set>. C<$id> is the record's
C<.id> (C<*1A>) or, on menus that accept it, its name, and it goes into the
URL as one path segment: the whole of it is percent-encoded (UTF-8), so C<%>,
C<#>, C<?>, C</>, a space and non-ASCII characters all go out as
percent-escapes (C<%25>, C<%23>, C<%3F>, C<%2F>, C<%20>, C<%C3%BC>). That
escaping buys exactly one thing: the id stays one path segment, so it cannot
end the segment, start a query string or a fragment. It does not make the
record findable - RouterOS 7.18.2 decodes no percent-escapes in the REST
path, so a name that has to be escaped - C<vlan#1>, a name with a space, a
slash or a C<%> - is not found by the router (a 500). A name is addressable
only if it consists of unreserved characters alone (C<A-Z>, C<a-z>, C<0-9>,
C<->, C<.>, C<_>, C<~>); the C<.id> addresses every record. C<set> and
C<remove> refuse such a name up front with a C<croak>, instead of letting the
router answer 500.

The only character left as it is the leading C<*> of an C<.id> - the router
reads it as the id marker, and a C<%2A> turns a normal request into a 404 that
looks like "record not found". Pass C<$id> exactly as the router returned it,
never URL-encoded yourself. The encoding happens in one place, in the segment
escaper that C<set> and C<remove> share; every other verb takes the path as
given, where it is URL syntax and a C<?> starts a query string (L</request>).
Returns the full updated record, not just the changed fields, with the same
all-values-are-strings contract as C<list>.

=head2 remove

    $mt->remove('/ip/address', $rec->{'.id'});

C<< delete("$path/$id") >> - console C<remove>. C<$id> is the C<.id>
(C<*1A>) or name, one path segment percent-encoded exactly as under C<set> -
the whole id is escaped (UTF-8), the leading C<*> of an C<.id> stays literal.
A name that has to be escaped is refused with a C<croak> before anything is
sent: RouterOS 7.18.2 decodes no percent-escapes in the REST path, so such a
name is not found by the router. Returns nothing on success.

=head2 cmd

    my $pings = $mt->cmd('/ping', address => '10.155.101.1', count => '4');

C<post($path, \%args)> - console: any command word, not only C<print>.
C<%args> is always sent as a JSON object body, even when empty (C<{}>);
RouterOS accepts that for a command without arguments, e.g.
C<< $mt->cmd('/system/resource/print') >> (confirmed against RouterOS 7.18.2).

RouterOS enforces a 60 second limit on the underlying HTTP request itself
and does not stream output. A command with no natural end of its own -
C<ping> without C<count>, C<monitor> without C<once>, C<bandwidth-test>
without C<duration> - runs past that limit and comes back as a 400
"Session closed" instead of keeping the connection open. Always pass the
command's limiting parameter.

=head2 print

    my $ifs = $mt->print('/interface', proplist => [qw( name type )],
                         query => [ 'type=ether', 'type=vlan', '#|' ]);

C<< cmd("$path/print", %args) >> with C<proplist>/C<query> spelled out as
the dotted protocol keys C<.proplist>/C<.query> for you - this POST form is
the only way to use C<.query>. C<.query> is a stack, not an ANDed set of
conditions: push words, then C<#|> ORs the last two, C<#&> ANDs them, C<#!>
negates the last one; words with no operator between them are ANDed.
C<proplist> may be given as a comma string or as an arrayref - either
passes through unchanged.

=head1 SEE ALSO

=over 4

=item * L<RouterOS REST API|https://help.mikrotik.com/docs/spaces/ROS/pages/47579162/REST+API> - the vendor's own reference

=item * L<Net::Async::MikroTik> - the L<IO::Async>/L<Future> client built on L</build_request> and L</parse_response>

=item * L<LWP::UserAgent> - the default HTTP client; see the C<ua> attribute to swap it out

=item * L<JSON::MaybeXS> - JSON encoding/decoding

=item * L<Log::Any> - this module's debug/info logging

=back

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-www-mikrotik/issues>.

=head2 IRC

Join C<#kubernetes> on C<irc.perl.org> or message Getty directly.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
