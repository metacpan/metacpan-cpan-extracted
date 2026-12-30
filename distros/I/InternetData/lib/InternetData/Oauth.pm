package InternetData::Oauth;

use strict;
use warnings;

use B ();
use Carp ();
use Digest::SHA ();
use Encode ();
use MIME::Base64 ();
use Mojo::Promise;
use Mojo::URL;
use Mojo::Util ();
use Net::SSLeay ();
use Scalar::Util ();

use InternetData::Error;
use InternetData::OauthError;

our $VERSION = '2.6.2';

use constant DEVICE_CODE_GRANT => 'urn:ietf:params:oauth:grant-type:device_code';
# The only PKCE method the server accepts.
use constant PKCE_METHOD => 'S256';

# Each member a response may carry, by wire name: its type, whether it is
# required, and the name it is surfaced under when that differs.
my %METADATA = (
    issuer => ['string', 1],
    authorization_endpoint => ['string', 1],
    token_endpoint => ['string', 1],
    device_authorization_endpoint => ['string'],
    revocation_endpoint => ['string'],
    scopes_supported => ['list'],
    response_types_supported => ['list'],
    grant_types_supported => ['list'],
    code_challenge_methods_supported => ['list'],
    token_endpoint_auth_methods_supported => ['list'],
    authorization_response_iss_parameter_supported => ['bool'],
    client_id_metadata_document_supported => ['bool'],
    registration_endpoint => ['string'],
    service_documentation => ['string'],
);
my %DEVICE_AUTHORIZATION = (
    device_code => ['string', 1],
    user_code => ['string', 1],
    verification_uri => ['string', 1],
    verification_uri_complete => ['string'],
    expires_in => ['int', 1],
    interval => ['int', 1],
);
my %TOKEN_RESPONSE = (
    access_token => ['string', 1],
    token_type => ['string', 1],
    expires_in => ['int', 1],
    refresh_token => ['string'],
    scope => ['string'],
    'mslm:apikey_id' => ['string', 0, 'apikey_id'],
    'mslm:apikey' => ['string', 0, 'apikey'],
);

my %CLIENT_REGISTRATION = (
    client_id => ['string', 1],
    client_id_issued_at => ['int', 1],
    client_name => ['string', 1],
    redirect_uris => ['list', 1],
    grant_types => ['list'],
    response_types => ['list'],
    token_endpoint_auth_method => ['string', 1],
    scope => ['string'],
);

# The authorization server's discovery document. No call here needs it: each
# builds on the client's base URL.
sub metadata {
    my $self = shift;
    $self->_assert_blocking_ok('metadata');
    return $self->{client}->_wait($self->metadata_p(@_));
}

sub metadata_p {
    my ($self, %options) = @_;
    $self->{client}->_check_options('oauth->metadata', \%options, 'timeout');
    my $path = '/.well-known/oauth-authorization-server';
    return $self->_send_p($path, undef, $self->{client}{retries}, \%options, \%METADATA);
}

# Starts a device sign-in. It consumes nothing, so it is retried like a lookup.
sub device_authorization {
    my $self = shift;
    $self->_assert_blocking_ok('device_authorization');
    return $self->{client}->_wait($self->device_authorization_p(@_));
}

sub device_authorization_p {
    my ($self, $client_id, %options) = @_;
    _assert_argument('device_authorization', client_id => $client_id);
    $self->{client}->_check_options('oauth->device_authorization', \%options, 'scope', 'resource', 'timeout');
    my %form = (client_id => $client_id);
    for my $name (qw(scope resource)) {
        next unless defined $options{$name} && length $options{$name};
        _assert_argument('device_authorization', $name => $options{$name});
        $form{$name} = $options{$name};
    }
    return $self->_send_p(
        '/oauth/device_authorization', \%form, $self->{client}{retries}, \%options, \%DEVICE_AUTHORIZATION,
    );
}

# Asks once whether the person approved. Never retried: an approved code is
# spent by the answer carrying the tokens, so a retry could only lose them.
sub exchange_device_code {
    my $self = shift;
    $self->_assert_blocking_ok('exchange_device_code');
    return $self->{client}->_wait($self->exchange_device_code_p(@_));
}

sub exchange_device_code_p {
    my ($self, $client_id, $device_code, %options) = @_;
    _assert_argument('exchange_device_code', client_id => $client_id, device_code => $device_code);
    $self->{client}->_check_options('oauth->exchange_device_code', \%options, 'timeout');
    return $self->_exchange_p({
        grant_type => DEVICE_CODE_GRANT, device_code => $device_code, client_id => $client_id,
    }, \%options);
}

# The refresh token presented is spent whatever happens next, so this is never
# retried either.
sub exchange_refresh_token {
    my $self = shift;
    $self->_assert_blocking_ok('exchange_refresh_token');
    return $self->{client}->_wait($self->exchange_refresh_token_p(@_));
}

sub exchange_refresh_token_p {
    my ($self, $client_id, $refresh_token, %options) = @_;
    _assert_argument('exchange_refresh_token', client_id => $client_id, refresh_token => $refresh_token);
    $self->{client}->_check_options('oauth->exchange_refresh_token', \%options, 'timeout');
    return $self->_exchange_p({
        grant_type => 'refresh_token', refresh_token => $refresh_token, client_id => $client_id,
    }, \%options);
}

# The server answers the same for any token, so the body is never read.
sub revoke {
    my $self = shift;
    $self->_assert_blocking_ok('revoke');
    $self->{client}->_wait($self->revoke_p(@_));
    return;
}

sub revoke_p {
    my ($self, $client_id, $token, %options) = @_;
    _assert_argument('revoke', client_id => $client_id, token => $token);
    $self->{client}->_check_options('oauth->revoke', \%options, 'timeout');
    my %form = (token => $token, client_id => $client_id);
    return $self->_send_p('/oauth/revoke', \%form, $self->{client}{retries}, \%options)->then(sub { return });
}

# Registers a client for the authorization code flow, for an app that cannot
# serve a Client ID Metadata Document, and answers its client_id. Nothing is kept
# until a person approves the client, so it is retried like a lookup.
sub register {
    my $self = shift;
    $self->_assert_blocking_ok('register');
    return $self->{client}->_wait($self->register_p(@_));
}

sub register_p {
    my ($self, $redirect_uris, %options) = @_;
    Carp::croak('InternetData::oauth->register: expected redirect_uris as a list of at least one URI')
        if ref $redirect_uris ne 'ARRAY' || !@$redirect_uris;
    $self->{client}->_check_options('oauth->register', \%options, 'client_name', 'timeout');
    my @uris = @$redirect_uris;
    for my $i (0 .. $#uris) {
        _assert_argument('register', "redirect_uris[$i]" => $uris[$i]);
        _assert_utf8('register', "redirect_uris[$i]", $uris[$i]);
    }
    my %body = (redirect_uris => [map {"$_"} @uris]);
    if (defined $options{client_name} && length $options{client_name}) {
        _assert_argument('register', client_name => $options{client_name});
        _assert_utf8('register', 'client_name', $options{client_name});
        $body{client_name} = "$options{client_name}";
    }
    return $self->_send_p(
        '/oauth/register', undef, $self->{client}{retries}, \%options, \%CLIENT_REGISTRATION, \%body,
    );
}

# The URL to open in the person's browser for the authorization code flow. Makes
# no request, so there is no promise form. Every value is percent-encoded over
# UTF-8 with only A-Z a-z 0-9 - . _ ~ left literal, so a space is %20, never +.
sub authorization_url {
    my ($self, $client_id, $redirect_uri, $code_challenge, %options) = @_;
    my @required = (client_id => $client_id, redirect_uri => $redirect_uri, code_challenge => $code_challenge);
    _assert_argument('authorization_url', @required);
    $self->{client}->_check_options('oauth->authorization_url', \%options, 'scope', 'state', 'resource');
    my @params = (response_type => 'code', @required, code_challenge_method => PKCE_METHOD);
    for my $name (qw(scope state resource)) {
        next unless defined $options{$name} && length $options{$name};
        _assert_argument('authorization_url', $name => $options{$name});
        push @params, $name => $options{$name};
    }
    my @query;
    while (my ($name, $value) = splice @params, 0, 2) {
        push @query, "$name=" . _percent_encode('authorization_url', $name, $value);
    }
    return $self->_url('/oauth/authorize')->to_string . '?' . join('&', @query);
}

# Trades the code a sign-in's redirect brought back for tokens. Never retried: the
# server spends the code on first read, before it checks the verifier.
sub exchange_authorization_code {
    my $self = shift;
    $self->_assert_blocking_ok('exchange_authorization_code');
    return $self->{client}->_wait($self->exchange_authorization_code_p(@_));
}

sub exchange_authorization_code_p {
    my ($self, $client_id, $code, $code_verifier, $redirect_uri, %options) = @_;
    _assert_argument('exchange_authorization_code',
        client_id => $client_id, code => $code, code_verifier => $code_verifier, redirect_uri => $redirect_uri);
    $self->{client}->_check_options('oauth->exchange_authorization_code', \%options, 'timeout');
    return $self->_exchange_p({
        grant_type => 'authorization_code', code => $code, redirect_uri => $redirect_uri,
        client_id => $client_id, code_verifier => $code_verifier,
    }, \%options);
}

# A fresh PKCE pair for one sign-in, from OpenSSL's secure random source: core
# perl has none, and Net::SSLeay comes with IO::Socket::SSL.
sub create_pkce {
    my ($self) = @_;
    my $bytes;
    Net::SSLeay::RAND_bytes($bytes, 32) == 1 && length $bytes == 32
        or Carp::croak('InternetData::oauth->create_pkce: the secure random source failed');
    my $verifier = MIME::Base64::encode_base64url($bytes);
    return { verifier => $verifier, challenge => _challenge($verifier), method => PKCE_METHOD };
}

sub pkce_challenge {
    my ($self, $verifier) = @_;
    _assert_argument('pkce_challenge', verifier => $verifier);
    return _challenge($verifier);
}

sub poll_device_token {
    my $self = shift;
    $self->_assert_blocking_ok('poll_device_token');
    return $self->{client}->_wait($self->poll_device_token_p(@_));
}

sub poll_device_token_p {
    my ($self, $client_id, $device, %options) = @_;
    _assert_argument('poll_device_token', client_id => $client_id);
    Carp::croak('InternetData::oauth->poll_device_token: expected the device authorization hash')
        unless ref $device eq 'HASH' && defined $device->{device_code} && length $device->{device_code};
    $self->{client}->_check_options('oauth->poll_device_token', \%options, 'timeout');
    my $interval = $device->{interval};
    my $poll = {
        client_id => $client_id,
        device_code => $device->{device_code},
        options => \%options,
        interval => defined $interval && $interval >= 1 ? $interval : 5,
        deadline => $self->{now}->() + ($device->{expires_in} || 0),
    };
    return $self->_poll_p($poll);
}

sub _new {
    my ($class, $client) = @_;
    return bless {
        client => $client,
        # The poll's clock and its wait, replaced together in tests.
        now => \&Mojo::Util::steady_time,
        sleep_p => sub { Mojo::Promise->timer(shift) },
    }, $class;
}

# The authorization server is mounted on the apex, not on the API host: `api.`
# is dropped and `api-<env>.` becomes `<env>.`, so https://api.internetdata.io
# signs in at https://internetdata.io, and any other base URL is used as given.
sub _issuer_base {
    my ($base) = @_;
    my $url = Mojo::URL->new($base);
    my $host = $url->host;
    return $base unless defined $host && ($host =~ s/\Aapi\.//i || $host =~ s/\Aapi-([^.]+)\./$1./i);
    return $url->host($host)->to_unsafe_string;
}

sub _url {
    my ($self, $path) = @_;
    # Read off the client each time, so this object holds no base URL a dump would
    # show, a login in it included.
    my $client = $self->{client};
    return $client->_with_login(Mojo::URL->new(_issuer_base($client->_hidden->{base_url}) . $path));
}

# One wait, then one exchange. Recurses through $self rather than a
# self-referential closure, which would be a cycle the interpreter never collects.
# No wait runs past the deadline: an interval that would end after it, served
# that way or widened by slow_down, waits only the time left, and the local
# expiry follows with no request sent.
sub _poll_p {
    my ($self, $poll) = @_;
    my $left = $poll->{deadline} - $self->{now}->();
    # Not above 0 is nothing left, NaN included: a hand-built lifetime that is no
    # number would otherwise wait nothing and ask again at once, for good.
    $left = 0 unless $left > 0;
    my $to_deadline = $left <= $poll->{interval};
    return $self->_sleep_p($to_deadline ? $left : $poll->{interval})->then(sub {
        # A wait that ran to the deadline ends the poll without reading the clock
        # again: a timer may wake before the clock has moved its whole delay, and
        # the deadline would then read as not yet reached.
        die InternetData::OauthExpiredTokenError->new(error_code => 'expired_token')
            if $to_deadline || $self->{now}->() >= $poll->{deadline};
        return $self->_exchange_p({
            grant_type => DEVICE_CODE_GRANT,
            device_code => $poll->{device_code},
            client_id => $poll->{client_id},
        }, $poll->{options})->catch(sub {
            my $error = shift;
            die $error unless Scalar::Util::blessed($error) && $error->isa('InternetData::OauthError');
            # RFC 8628: slow_down widens the interval for every later request, not just the next.
            if ($error->error_code eq 'slow_down') {
                $poll->{interval} += 5;
            }
            elsif ($error->error_code ne 'authorization_pending') {
                die $error;
            }
            return $self->_poll_p($poll);
        });
    });
}

# One wait, taken in pieces of at most InternetData::LONGEST_WAIT. The interval and the lifetime are both
# the server's, and Mojo's reactor spins on a single timer of about 9.2e15 seconds or more (measured: a
# sixth of a core, for good, at 2**63 - 1 with nothing else on the loop).
sub _sleep_p {
    my ($self, $seconds) = @_;
    my $longest = InternetData::LONGEST_WAIT();
    return $self->{sleep_p}->($seconds) if $seconds <= $longest;
    return $self->{sleep_p}->($longest)->then(sub { $self->_sleep_p($seconds - $longest) });
}

sub _exchange_p {
    my ($self, $form, $options) = @_;
    return $self->_send_p('/oauth/token', $form, 0, $options)
        ->then(sub { _members(shift, \%TOKEN_RESPONSE) });
}

# Every OAuth request goes through here, and none carries the API key: they are
# built with build_tx directly, never through the client's _headers.
# Given $members, an attempt is the request AND the read of its answer, so a 2xx
# without them is retried like a 5xx where $retries allows, its status kept.
sub _send_p {
    my ($self, $path, $form, $retries, $options, $members, $json) = @_;
    my $client = $self->{client};
    my $url = $self->_url($path);
    return $client->_retry_p($retries, sub {
        my $ua = $client->_hidden->{ua};
        my %headers = (Accept => 'application/json');
        # Mojo's form generator sends a `+` in a value as %2B and a space as `+`.
        my $tx = defined $json ? $ua->build_tx(POST => $url => \%headers => json => $json)
            : defined $form ? $ua->build_tx(POST => $url => \%headers => form => $form)
            : $ua->build_tx(GET => $url => \%headers);
        return $client->_bounded_p($tx, $options->{timeout})->then(sub {
            my $res = _refusal(shift->res);
            return $members ? _members($res, $members) : $res;
        });
    });
}

# Only a 4xx whose body is a JSON object with a STRING `error` is an OAuth
# refusal. Every 5xx, whatever it says, is the server failing, and is retried
# wherever the operation retries.
sub _refusal {
    my ($res) = @_;
    return $res if $res->is_success;
    my $body = $res->json;
    my $error = InternetData::Error->from_response($res->code, $res->headers, $body);
    die $error if $res->code >= 500 || ref $body ne 'HASH' || !_is_string($body->{error});
    die InternetData::OauthError->_from(
        error_code => $body->{error},
        error_description => _is_string($body->{error_description}) ? $body->{error_description} : undef,
        status => $res->code,
        kind => $error->kind,
    );
}

# The declared members that are present, each checked against its type, so an
# absent one has no key at all and an empty `scope` is present. Anything else the
# server sends is dropped.
sub _members {
    my ($res, $members) = @_;
    my $body = $res->json;
    die InternetData::Error->new(
        kind => 'server_error', status => $res->code,
        message => 'the API did not answer with a JSON object',
    ) unless ref $body eq 'HASH';

    my %present;
    for my $wire (sort keys %$members) {
        my ($type, $required, $name) = @{ $members->{$wire} };
        my $value = $body->{$wire};
        if (!defined $value) {
            die InternetData::Error->new(
                kind => 'server_error', status => $res->code, message => "the answer carried no $wire",
            ) if $required;
            next;
        }
        my $valid = $type eq 'string' ? _is_string($value)
            : $type eq 'int' ? !ref $value && !_is_string($value) && $value =~ /\A-?[0-9]+\z/
            : $type eq 'bool' ? Scalar::Util::blessed($value) && $value->isa('JSON::PP::Boolean')
            : ref $value eq 'ARRAY' && !grep { !_is_string($_) } @$value;
        die InternetData::Error->new(
            kind => 'server_error', status => $res->code, message => "the answer's $wire is not a $type",
        ) unless $valid;
        $present{ defined $name ? $name : $wire } = $type eq 'bool' ? ($value ? 1 : 0) : $value;
    }
    return \%present;
}

# A JSON string rather than a number: Mojo::JSON decodes the two into different
# kinds of scalar, and nothing else in Perl tells `"7"` from `7`.
sub _is_string {
    my ($value) = @_;
    return 0 if !defined $value || ref $value;
    my $flags = B::svref_2object(\$value)->FLAGS;
    return ($flags & B::SVp_POK) && !($flags & (B::SVp_IOK | B::SVp_NOK)) ? 1 : 0;
}

sub _challenge {
    my ($verifier) = @_;
    return MIME::Base64::encode_base64url(Digest::SHA::sha256(Encode::encode('UTF-8', $verifier)));
}

# A value with no UTF-8 at all, such as a lone surrogate, is refused rather than
# sent in perl's own lax encoding.
sub _percent_encode {
    my ($method, $name, $value) = @_;
    my $bytes = eval { Encode::encode('UTF-8', $value, Encode::FB_CROAK | Encode::LEAVE_SRC) };
    Carp::croak("InternetData::oauth->$method: $name has no UTF-8 form") unless defined $bytes;
    $bytes =~ s/([^A-Za-z0-9\-._~])/sprintf('%%%02X', ord $1)/ge;
    return $bytes;
}

# Mojo's JSON generator would send a lone surrogate in perl's own lax encoding.
sub _assert_utf8 {
    my ($method, $name, $value) = @_;
    my $bytes = eval { Encode::encode('UTF-8', $value, Encode::FB_CROAK | Encode::LEAVE_SRC) };
    Carp::croak("InternetData::oauth->$method: $name has no UTF-8 form") unless defined $bytes;
}

sub _assert_argument {
    my ($method, %arguments) = @_;
    for my $name (sort keys %arguments) {
        my $value = $arguments{$name};
        Carp::croak("InternetData::oauth->$method: expected $name as a string")
            if !defined $value || ref $value || !length $value;
    }
}

sub _assert_blocking_ok {
    my ($self, $method) = @_;
    $self->{client}->_assert_blocking_ok("oauth->$method");
}

1;

__END__

=head1 NAME

InternetData::Oauth - sign a person in with OAuth

=head1 SYNOPSIS

    my $client = InternetData->new;

    my $device = $client->oauth->device_authorization('your-client-id',
        scope => 'account.read apikeys.read apikeys.reveal');
    print "Open $device->{verification_uri} and enter $device->{user_code}\n";

    my $token = $client->oauth->poll_device_token('your-client-id', $device);
    my $keyed = InternetData->new(api_key => $token->{apikey});

=head1 DESCRIPTION

A program running on the person's own machine lets them sign in with a browser
and pick one of their API keys, instead of asking them to paste it: the device
flow. An app that can take a browser redirect signs them in there instead: the
authorization code flow, with a PKCE pair made for that one sign-in. Reached
through L<InternetData/oauth>.

It signs in at the apex, wherever the API is: a client on the default
C<https://api.internetdata.io> signs in at C<https://internetdata.io>. Of a base
URL's host, C<api.> is dropped and C<api-E<lt>envE<gt>.> becomes C<E<lt>envE<gt>.>,
and any other base URL is used as given.

Only a client InternetData registered, such as its CLI, can use the device flow.
Any other app uses the authorization code flow, and its client ID is the https
URL of a client metadata document it serves, or the ID that registering returns.
None of these requests carries the client's API key, and none needs one. Every method that sends a request takes a per-call
C<timeout> in seconds, bounding each request it sends, and has a C<_p> twin
returning a L<Mojo::Promise>.

Answers are hash references keyed by the wire names. A member the server did not
send has no key at all, and an empty C<scope> is present.

A refusal dies with a L<InternetData::OauthError>; anything else, a transport
failure or a server error, with the ordinary L<InternetData::Error>.

=head1 METHODS

=head2 metadata(%options)

The authorization server's discovery document: C<issuer>,
C<authorization_endpoint> and C<token_endpoint>, plus whichever of
C<device_authorization_endpoint>, C<revocation_endpoint>, C<scopes_supported>,
C<response_types_supported>, C<grant_types_supported>,
C<code_challenge_methods_supported>, C<token_endpoint_auth_methods_supported>,
C<authorization_response_iss_parameter_supported>,
C<client_id_metadata_document_supported>, C<registration_endpoint> and
C<service_documentation> it carries.

=head2 device_authorization($client_id, %options)

Starts a device sign-in. C<scope> is space-delimited and sent as given, and
C<resource> names the API the tokens are for; both are left out when not given.
Returns C<device_code>, C<user_code>, C<verification_uri>, C<expires_in> and
C<interval>, and C<verification_uri_complete> when the server sends it. Show the
person C<user_code> and C<verification_uri>, then pass the hash to
C<poll_device_token>.

=head2 exchange_device_code($client_id, $device_code, %options)

Asks once whether the person approved. Until they do, it dies with an
L<InternetData::OauthError> coded C<authorization_pending>. Never retried.

=head2 exchange_refresh_token($client_id, $refresh_token, %options)

Trades a refresh token for a new pair. The one presented is spent, so keep the
C<refresh_token> each call returns. A refresh names the key the person picked
(C<apikey_id>) but never reveals it again (C<apikey>). Never retried.

Both exchanges return C<access_token>, C<token_type> and C<expires_in>, and
whichever of C<refresh_token>, C<scope>, C<apikey_id> and C<apikey> the server
sent. C<apikey_id> without C<apikey> is normal: the key itself also needs a
sign-in rather than a refresh, and a key whose secret can be shown again.

=head2 revoke($client_id, $token, %options)

Ends a token. A refresh token ends the whole sign-in and every token it issued,
which is how a program signs the machine out; an access token ends only itself.

=head2 poll_device_token($client_id, $device, %options)

Waits for the person to approve, and returns the tokens. It waits C<interval>
seconds (5 when that is below 1) before EVERY request, the first included, and 5
more for the rest of the call each time the server answers C<slow_down>, but
never past C<expires_in>: a wait that would end later ends then. It ends at the
first answer that is neither: a denial dies with
C<InternetData::OauthAccessDeniedError>, a code that ran out with
C<InternetData::OauthExpiredTokenError> - as does outliving C<expires_in>, counted
from this call, with no C<status>, and a C<expires_in> that is no number at once,
with no request sent - and any other failure as it came. The timeout bounds each
request, never the poll.

There is no cancellation handle: the blocking form returns only at one of those
outcomes. The waits are event-loop timers, so C<poll_device_token_p> shares a
running L<Mojo::IOLoop> with everything else on it.

=head2 authorization_url($client_id, $redirect_uri, $code_challenge, %options)

The URL to open in the person's browser for the authorization code flow, from a
PKCE C<challenge>. Makes no request. C<scope>, C<state> and C<resource> are added
when given and left out when empty; the redirect brings C<state> back as it was
sent, beside a C<code> for C<exchange_authorization_code>, or with an C<error>.
Every value is percent-encoded over UTF-8, leaving only C<A-Z a-z 0-9 - . _ ~>
literal. An empty required value, or one with no UTF-8 form, croaks.

=head2 exchange_authorization_code($client_id, $code, $code_verifier, $redirect_uri, %options)

Trades the C<code> the redirect brought back for tokens, answering as the two
exchanges above do. C<$code_verifier> is the PKCE C<verifier> whose challenge went
into the authorization URL, and C<$redirect_uri> that URL's, exactly. Never
retried: the server spends the code on first read, before it checks the verifier.

=head2 register(\@redirect_uris, %options)

Registers a client for the authorization code flow, for an app that cannot
serve a Client ID Metadata Document, and returns it as a hash reference:
C<client_id>, for C<authorization_url> and C<exchange_authorization_code>;
C<client_id_issued_at>, in Unix seconds; C<client_name>, as the person will see
it; C<redirect_uris>; C<token_endpoint_auth_method>, always C<none>; and, when
the server sends them, C<grant_types>, C<response_types> and C<scope>, the most
the client may be granted.

Each redirect URI must be https on a public host name, or http on a loopback
address, which then matches on any port; the server refuses any other with
C<invalid_redirect_uri>. Options are C<client_name>, shown to the person as the
client's own claim and left out when empty, and C<timeout>. Nothing is kept
until a person approves the client, so registering again costs nothing, and it
is retried like a lookup. No URI at all, an empty one, or one with no UTF-8 form
croaks before anything is sent.

=head2 create_pkce

A fresh PKCE pair for one sign-in, as a hash reference: C<verifier>, 32 bytes
from OpenSSL's secure random source as 43 characters of unpadded base64url;
C<challenge>, its SHA-256 as unpadded base64url; and C<method>, C<S256>, the only
one the server accepts. The challenge goes into the authorization URL, the
verifier only to the exchange.

=head2 pkce_challenge($verifier)

The C<S256> challenge for a verifier of your own.

=cut
