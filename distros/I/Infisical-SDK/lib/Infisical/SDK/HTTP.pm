package Infisical::SDK::HTTP;

use Moo;
use HTTP::Tiny;
use JSON::MaybeXS          ();
use Time::HiRes            ();
use Types::Common::Numeric qw(PositiveNum PositiveOrZeroInt PositiveOrZeroNum);
use Types::Common::String  qw(NonEmptyStr);
use Types::Standard        qw(HasMethods Maybe);

use Infisical::SDK::Error;

use namespace::clean;

my $JSON = JSON::MaybeXS->new( utf8 => 1, canonical => 1, allow_nonref => 1 );

has base_url => (
    is       => 'ro',
    isa      => NonEmptyStr,
    coerce   => sub { my $url = shift; $url =~ s{/+\z}{}; $url },
    required => 1,
);

has timeout => (
    is      => 'ro',
    isa     => PositiveNum,
    default => 10,
);

has max_retries => (
    is      => 'ro',
    isa     => PositiveOrZeroInt,
    default => 4,
);

has retry_delay => (
    is      => 'ro',
    isa     => PositiveOrZeroNum,
    default => 1,
);

has access_token => (
    is  => 'rw',
    isa => Maybe [NonEmptyStr],
);

has ua => (
    is  => 'lazy',
    isa => HasMethods ['request'],
);

sub _build_ua {
    my ($self) = @_;

    # The distribution has one version, in Infisical::SDK. A test can load this class without it.
    my $version = Infisical::SDK->VERSION // 'dev';

    return HTTP::Tiny->new(
        agent      => "infisical-perl-sdk/$version",
        timeout    => $self->timeout,
        verify_SSL => 1,

        # Infisical never redirects API calls, and following one could send the bearer token to another host.
        max_redirect => 0,
    );
}

sub get {
    my ( $self, $path, %opts ) = @_;
    return $self->_request( GET => $path, %opts, idempotent => 1 );
}

sub post {
    my ( $self, $path, %opts ) = @_;
    return $self->_request( POST => $path, %opts );
}

sub patch {
    my ( $self, $path, %opts ) = @_;
    return $self->_request( PATCH => $path, %opts );
}

# Not idempotent for retries: if a lost response hid a successful delete, the retry would fail with a 404.
sub delete {    ## no critic (Subroutines::ProhibitBuiltinHomonyms)
    my ( $self, $path, %opts ) = @_;
    return $self->_request( DELETE => $path, %opts );
}

sub escape_path_segment {
    my ( undef, $segment ) = @_;
    utf8::encode($segment);
    $segment =~ s/([^A-Za-z0-9\-._~])/sprintf '%%%02X', ord $1/ge;
    return $segment;
}

sub _request {
    my ( $self, $method, $path, %opts ) = @_;

    my $url = $self->base_url . $path;
    if ( my $query = $opts{query} ) {
        my %present = map { $_ => $query->{$_} } grep { defined $query->{$_} } keys %{$query};
        $url .= '?' . HTTP::Tiny->www_form_urlencode( \%present ) if %present;
    }

    my %headers = ( Accept => 'application/json' );
    $headers{Authorization} = 'Bearer ' . $self->access_token if defined $self->access_token;

    my %request = ( headers => \%headers );
    if ( exists $opts{json} ) {
        $headers{'Content-Type'} = 'application/json';
        $request{content}        = $JSON->encode( $opts{json} );
    }

    my $res     = $self->ua->request( $method, $url, \%request );
    my $attempt = 0;
    while ( $attempt < $self->max_retries && _is_retryable( $res, $opts{idempotent} ) ) {
        $attempt++;
        Time::HiRes::sleep( $self->_retry_delay_for( $attempt, $res ) );
        $res = $self->ua->request( $method, $url, \%request );
    }

    return _decode_response( $res, $method, $url );
}

# HTTP::Tiny reports transport failures as status 599, with its error message
# as the content. Only a failure to connect, a timeout, or a dropped connection
# can pass on a later attempt; a bad URL or a TLS error such as an untrusted
# certificate never does. A failure to connect means the request never reached
# the server, so it is safe to retry even for a request that changes data; the
# others might have happened after the server acted on it.
my @TEMPORARY_NETWORK_ERRORS = (
    'Could not connect',
    'Could not read',
    'Could not write',
    'Socket closed',
    'Timed out',
    'Unexpected end of stream'
);

# After 'SSL connection failed for <host>', this means the TLS handshake timed
# out: IO::Socket::SSL reports it as still waiting on the socket.
my $TLS_STILL_WAITING = qr/: \s SSL \s wants \s a \s (?:read|write) \s first\b/x;

sub _is_retryable {
    my ( $res, $idempotent ) = @_;
    return 1 if $res->{status} == 429;
    return 0 unless $res->{status} == 599;

    my $reason    = $res->{content} // q{};
    my @retryable = $idempotent ? @TEMPORARY_NETWORK_ERRORS : ('Could not connect');
    return 1 if grep { index( $reason, $_ ) == 0 } @retryable;
    return $idempotent && index( $reason, 'SSL connection failed' ) == 0 && $reason =~ $TLS_STILL_WAITING ? 1 : 0;
}

sub _retry_delay_for {
    my ( $self, $attempt, $res ) = @_;

    my $retry_after = $res->{headers}{'retry-after'};
    return $retry_after if defined $retry_after && $retry_after =~ /\A\d+(?:\.\d+)?\z/;

    my $base = $self->retry_delay * 2**( $attempt - 1 );
    return $base + $base * 0.2 * ( rand(2) - 1 );
}

sub _decode_response {
    my ( $res, $method, $url ) = @_;

    my %context = ( method => $method, url => $url );

    if ( $res->{status} == 599 ) {
        my $reason = $res->{content} // 'unknown error';
        $reason =~ s/\s+\z//;
        Infisical::SDK::Error::Network->throw( %context, message => "$method $url failed: $reason" );
    }

    my $body = _parse_body( $res->{content} );

    if ( !$res->{success} ) {
        my $message = ref $body eq 'HASH' && defined $body->{message} ? $body->{message} : $res->{reason};
        $message = $JSON->encode($body)    if $res->{status} == 422 && ref $body;
        $message = $JSON->encode($message) if ref $message;

        Infisical::SDK::Error::Request->throw(
            %context,
            status_code => $res->{status},
            message     => $message // 'Request failed',
            body        => $body,
            ( ref $body eq 'HASH' && defined $body->{reqId} ? ( request_id => $body->{reqId} ) : () ),
        );
    }

    # Something in front of Infisical, such as a proxy or a captive portal, can answer 200 with an HTML page.
    Infisical::SDK::Error->throw( "$method $url returned $res->{status}, but the body is not a JSON object. "
            . 'Check that site_url points to your Infisical instance.' )
        if defined $body && ref $body ne 'HASH';

    return $body;
}

sub _parse_body {
    my ($content) = @_;
    return undef unless defined $content && length $content;
    my $decoded = eval { $JSON->decode($content) };
    return defined $decoded ? $decoded : $content;
}

1;

__END__

=encoding utf8

=head1 NAME

Infisical::SDK::HTTP - Transport layer shared by the Infisical::SDK clients

=head1 DESCRIPTION

This class is internal to L<Infisical::SDK>. It sends JSON requests to the
Infisical API, attaches the access token, retries rate-limited requests and
temporary network errors, and turns error responses into
L<Infisical::SDK::Error> objects.
Configure it through L<Infisical::SDK/new> rather than constructing it
yourself.

=head1 ATTRIBUTES

=head2 base_url, timeout, max_retries, ua

As described in L<Infisical::SDK/new>.

=head2 retry_delay

Seconds to wait before the first retry. Each later retry waits twice as long
as the one before, with 20% jitter. Defaults to C<1>.

=head1 METHODS

=head2 get, post, patch, delete

    my $body = $http->get( '/api/v4/secrets', query => \%query );
    my $body = $http->post( $path, json => \%payload );
    my $body = $http->delete( $path, json => \%payload );

Sends a request and returns the decoded JSON body. C<query> values that are
C<undef> are left out of the query string.

=head2 escape_path_segment

    my $segment = Infisical::SDK::HTTP->escape_path_segment($name);

Percent-encodes a string for use as a single URL path segment.

=head2 access_token

Gets or sets the bearer token sent with every request.

=cut
