package P2P::qBittorrent::Client;

use v5.36;
use Moose;
use namespace::autoclean;

use Carp qw(croak);
use HTTP::Cookies;
use JSON::MaybeXS;
use LWP::UserAgent;
use URI;

our $VERSION = '0.01';

has 'username'      => (is => 'ro', isa => 'Maybe[Str]');
has 'password'      => (is => 'ro', isa => 'Maybe[Str]');
has 'host'          => (is => 'ro', isa => 'Str',  default => 'localhost');
has 'port'          => (is => 'ro', isa => 'Int',  default => 8080);
has 'scheme'        => (is => 'ro', isa => 'Str',  default => 'http');
has 'timeout'       => (is => 'ro', isa => 'Int',  default => 30);
has 'json'          => (is => 'ro', lazy => 1, default => sub { JSON::MaybeXS->new(utf8 => 1) });
has 'ua'            => (is => 'ro', isa => 'LWP::UserAgent', lazy => 1, builder => '_build_ua');
has 'authenticated' => (is => 'rw', isa => 'Bool', default => 0);

sub _build_ua($self) {
    return LWP::UserAgent->new(
        timeout    => $self->timeout,
        cookie_jar => HTTP::Cookies->new,
    );
}

sub origin($self) {
    return sprintf('%s://%s:%d', $self->scheme, $self->host, $self->port);
}

sub base_url($self) {
    return $self->origin . '/api/v2';
}

sub has_credentials($self) {
    return defined $self->username && length $self->username;
}

sub _build_url($self, $apicall, $query = undef) {
    my $uri = URI->new($self->base_url . '/' . $apicall);
    $uri->query_form($query) if $query && ref($query) eq 'HASH' && keys $query->%*;
    return $uri->as_string;
}

sub authenticate($self) {
    croak 'Cannot authenticate without username' unless $self->has_credentials;

    my $res = $self->ua->post(
        $self->_build_url('auth/login'),
        {
            username => $self->username,
            password => $self->password // '',
        },
        Referer => $self->origin,
    );

    if ($res->code == 401) {
        $self->authenticated(0);
        return 0;
    }

    croak 'qBittorrent authentication failed: ' . $res->status_line
        unless $res->is_success;

    my $body = $res->decoded_content(charset => 'none') // '';
    if ($res->code == 204 || $body eq 'Ok.') {
        $self->authenticated(1);
        return 1;
    }

    $self->authenticated(0);
    return 0;
}

sub _ensure_authenticated($self) {
    return 1 unless $self->has_credentials;
    return 1 if $self->authenticated;
    croak 'qBittorrent authentication rejected'
        unless $self->authenticate;
    return 1;
}

sub _request($self, $method, $apicall, $payload = undef) {
    $self->_ensure_authenticated;

    my $send = sub {
        if ($method eq 'GET') {
            return $self->ua->get(
                $self->_build_url($apicall, $payload),
                Referer => $self->origin,
            );
        }
        my $url = $self->_build_url($apicall);
        return ref($payload) eq 'HASH'
            ? $self->ua->post($url, $payload, Referer => $self->origin)
            : $self->ua->post($url, Content => ($payload // ''), Referer => $self->origin);
    };

    my $res = $send->();
    if ($res->code == 403 && $self->has_credentials) {
        $self->authenticated(0);
        $self->_ensure_authenticated;
        $res = $send->();
    }

    croak "qBittorrent $method $apicall failed: " . $res->status_line
        unless $res->is_success;

    my $body = $res->decoded_content(charset => 'none') // '';
    return 1 if $res->code == 204 || $body eq 'Ok.';
    return if $body eq '' || $body eq 'Fails.';
    return $self->json->decode($body);
}

sub get($self, $apicall, $query = undef) {
    return $self->_request('GET', $apicall, $query);
}

sub post($self, $apicall, $params = {}) {
    return $self->_request('POST', $apicall, $params);
}

__PACKAGE__->meta->make_immutable;
1;

__END__

=encoding utf-8

=head1 NAME

P2P::qBittorrent::Client - Low-level HTTP client for the qBittorrent WebUI API v2

=head1 DESCRIPTION

Handles cookie-based authentication, CSRF C<Referer> headers, URL/form encoding,
UTF-8 JSON decoding, and automatic re-authentication on HTTP 403 responses for
L<P2P::qBittorrent>.

When C<username> is omitted, authentication is skipped (useful when qBittorrent
is configured to bypass authentication on localhost).

=head1 METHODS

=over 4

=item authenticate()

Logs in to C<auth/login>. Returns C<1> on success, C<0> if credentials are
rejected, and croaks on HTTP/transport errors.

=item get($apicall, \%query)

Performs an authenticated GET request against C</api/v2/$apicall>.

=item post($apicall, \%params)

Performs an authenticated form-encoded POST request against C</api/v2/$apicall>.

=back

=cut
