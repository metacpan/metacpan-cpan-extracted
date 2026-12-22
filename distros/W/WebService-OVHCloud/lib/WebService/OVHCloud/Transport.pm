package WebService::OVHCloud::Transport;
$WebService::OVHCloud::Transport::VERSION = '0.001';
use v5.38;
use Object::Pad;

# ABSTRACT: Signed HTTP transport for the OVHcloud API
# VERSION

use Mojo::UserAgent;
use Mojo::URL;
use Mojo::JSON qw(encode_json);
use Digest::SHA qw(sha1_hex);
use WebService::OVHCloud::Error;

class WebService::OVHCloud::Transport 0.001;

field $endpoint           :param :reader;
field $application_key    :param :reader;
field $application_secret :param = undef;
field $consumer_key       :param :reader = undef;
field $ua                 :param :reader = Mojo::UserAgent->new(request_timeout => 30);
field $time_delta         :reader = undef;
field $synced_at          = undef;

my $SYNC_INTERVAL = 3600;    # seconds before the clock offset is refreshed

method set_consumer_key ($ck) { $consumer_key = $ck; $self }
method set_ua ($new)          { $ua = $new; $self }

# OVH rejects requests whose timestamp drifts from server time.
method sync_time {
    my $res = $self->_result($ua->get("$endpoint/auth/time"), GET => '/auth/time');
    $self->_throw($res, GET => '/auth/time', 'unexpected server time') unless $res->body =~ /^\s*\d+\s*$/;
    my $now = time;
    $time_delta = $res->body - $now;
    $synced_at  = $now;
    return $time_delta;
}

# abs() also catches a local clock that was moved backwards
method _needs_sync { !defined $synced_at || abs(time - $synced_at) >= $SYNC_INTERVAL }

method _throw ($res, $method, $path, $message = undef) {
    my $j = eval { $res->json };
    $j = {} unless ref $j eq 'HASH';    # proxies and gateways may send anything
    WebService::OVHCloud::Error->new(
        code     => $res->code,
        method   => $method,
        path     => $path,
        class    => $j->{class},
        message  => $message // $j->{message} // $res->message // '',
        query_id => $res->headers->header('X-Ovh-QueryID'),
    )->throw;
}

# Return the response, or throw an Error for network and HTTP failures
method _result ($tx, $method, $path) {
    my $err = $tx->error;
    if ($err && !$err->{code}) {
        WebService::OVHCloud::Error->new(
            method => $method, path => $path, message => $err->{message},
        )->throw;
    }
    my $res = $tx->res;
    $self->_throw($res, $method, $path) unless $res->is_success;
    return $res;
}

method signature ($method, $url, $body, $ts) {
    '$1$' . sha1_hex(join '+', $application_secret, $consumer_key, $method, $url, $body, $ts);
}

# $opt{query} hashref, $opt{json} body, $opt{unsigned} for /auth/credential
method request ($method, $path, %opt) {
    $method = uc $method;
    my $url = Mojo::URL->new("$endpoint$path");
    $url->query($opt{query}) if $opt{query};
    my $body = exists $opt{json} ? encode_json($opt{json}) : '';

    my %h = (
        'X-Ovh-Application' => $application_key,
        'Content-Type'      => 'application/json',
        'Accept'            => 'application/json',
    );
    unless ($opt{unsigned}) {
        die "WebService::OVHCloud: application_secret and consumer_key are required for signed calls\n"
            unless defined $application_secret && defined $consumer_key;
        $self->sync_time if $self->_needs_sync;
        my $ts = time + $time_delta;
        $h{'X-Ovh-Consumer'}  = $consumer_key;
        $h{'X-Ovh-Timestamp'} = $ts;
        $h{'X-Ovh-Signature'} = $self->signature($method, "$url", $body, $ts);
    }

    my $tx  = $ua->start($ua->build_tx($method => "$url" => \%h => $body));
    my $res = $self->_result($tx, $method, $path);
    return length $res->body ? $res->json : undef;
}

1;

__END__

=head1 NAME

WebService::OVHCloud::Transport - Signed HTTP transport for the OVHcloud API

=head1 DESCRIPTION

Low-level transport. Builds the C<X-Ovh-*> headers and the C<$1$> SHA1
signature (secret+consumer+method+url+body+timestamp) for each request.
You normally use it through L<WebService::OVHCloud>.

=head1 METHODS

=head2 request

  my $data = $t->request(GET => '/domain/zone', query => \%query);

Sends a request and returns the decoded JSON, or C<undef> if the response is
empty. Options are C<query> (hashref), C<json> (request body) and C<unsigned>
(skip the signature). Throws a L<WebService::OVHCloud::Error> on failure.

=head2 sync_time

Reads the server time and stores the offset from the local clock. It is
called before the first signed request and again when the offset is over an
hour old. Call it yourself if the local clock changes in between.

=head2 time_delta

The current offset in seconds, or C<undef> before the first sync.

=head2 signature

  my $sig = $t->signature($method, $url, $body, $timestamp);

=head2 set_consumer_key

Changes the consumer key. Returns the object.

=head2 set_ua

Changes the L<Mojo::UserAgent>. Returns the object.

=head2 endpoint, application_key, consumer_key, ua

Read-only accessors.

=head1 AUTHOR

SeHarrys <listas@nurmol.com>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by SeHarrys.

This is free software, licensed under The Artistic License 2.0 (GPL Compatible).

=cut
