package Kubernetes::REST::LWPIO;
our $VERSION = '1.113';
# ABSTRACT: HTTP client using LWP::UserAgent
use Moo;
use LWP::UserAgent;
use Kubernetes::REST::HTTPResponse;
use Types::Standard qw/Bool/;

with 'Kubernetes::REST::Role::IO';


has ssl_verify_server => (is => 'ro', isa => Bool, default => 1);


has ssl_cert_file => (is => 'ro');


has ssl_cert_pem  => (is => 'ro');


has ssl_key_file  => (is => 'ro');


has ssl_key_pem   => (is => 'ro');


has ssl_ca_file   => (is => 'ro');


has ssl_ca_pem    => (is => 'ro');


has timeout => (is => 'ro', default => sub { 310 });


has ua => (is => 'ro', lazy => 1, default => sub {
    my $self = shift;
    require IO::Socket::SSL::Utils;

    my %ssl_opts;
    $ssl_opts{ verify_hostname } = $self->ssl_verify_server;
    $ssl_opts{ SSL_verify_mode } = $self->ssl_verify_server ? 1 : 0;

    # PEM data: convert to X509/EVP_PKEY objects via SSL_cert/SSL_key
    # PEM file paths: use SSL_cert_file/SSL_key_file as normal
    if (defined $self->ssl_cert_pem) {
        $ssl_opts{ SSL_cert } = [ IO::Socket::SSL::Utils::PEM_string2cert($self->ssl_cert_pem) ];
    } elsif (defined $self->ssl_cert_file) {
        $ssl_opts{ SSL_cert_file } = $self->ssl_cert_file;
    }

    if (defined $self->ssl_key_pem) {
        $ssl_opts{ SSL_key } = IO::Socket::SSL::Utils::PEM_string2key($self->ssl_key_pem);
    } elsif (defined $self->ssl_key_file) {
        $ssl_opts{ SSL_key_file } = $self->ssl_key_file;
    }

    if (defined $self->ssl_ca_pem) {
        $ssl_opts{ SSL_ca } = [ IO::Socket::SSL::Utils::PEM_string2cert($self->ssl_ca_pem) ];
    } elsif (defined $self->ssl_ca_file) {
        $ssl_opts{ SSL_ca_file } = $self->ssl_ca_file;
    }

    return LWP::UserAgent->new(
      agent => 'Kubernetes::REST Perl Client ' . ($Kubernetes::REST::VERSION // 'dev'),
      timeout => $self->timeout,
      ssl_opts => \%ssl_opts,
    );
});


sub call {
    my ($self, $req) = @_;


    my $http_req = HTTP::Request->new(
      $req->method,
      $req->url,
      [ %{$req->headers} ],
      $req->content,
    );

    my $res = $self->ua->request($http_req);

    return $self->_response($res, $req->method);
  }

sub call_streaming {
    my ($self, $req, $data_callback) = @_;


    my $http_req = HTTP::Request->new(
      $req->method,
      $req->url,
      [ %{$req->headers} ],
    );

    # LWP catches a die in the content callback, aborts the transfer and only
    # notes it in X-Died / Client-Aborted. Keep the exception, die on to stop
    # the transfer, and rethrow it untouched once the request is over.
    my ( $failed, $error );
    my $received = 0;
    my $res = $self->ua->request($http_req, sub {
      my ($chunk) = @_;
      return if $failed;
      $received += length $chunk;
      unless ( eval { $data_callback->($chunk); 1 } ) {
        ( $failed, $error ) = ( 1, $@ );
        die $error;
      }
    });

    die $error if $failed;

    return $self->_response($res, $req->method, $received);
  }

# charset => 'none' undoes Content-Encoding (gzip et al) but leaves the charset
# alone, so the body stays bytes - which is what Kubernetes::REST and IO::K8s
# expect, and what HTTPTinyIO hands back. Plain decoded_content() would decode
# UTF-8 here and IO::K8s would then decode the characters a second time.
sub _response {
    my ($self, $res, $method, $received) = @_;

    # LWP reports its own failures (cannot connect, TLS module missing,
    # unsupported scheme) as ordinary-looking responses; a transfer cut off
    # mid-body is a 200 with Client-Aborted/X-Died. Neither is an answer from
    # the API server: map both to 599 with the message as content, as
    # HTTPTinyIO does.
    # (A response object without ->header, such as a test double, has no
    # LWP markers.)
    my $has_headers = $res->can('header');
    my $internal = $has_headers && ( $res->header('Client-Warning') // '' ) eq 'Internal response';
    my $aborted  = $has_headers && ( defined $res->header('Client-Aborted') || defined $res->header('X-Died') );

    # LWP does not flag a body shorter than its Content-Length; compare the
    # bytes received on the wire (before Content-Encoding is undone).
    my $truncated;
    # (LWP keeps an error body in the response instead of feeding the callback.)
    if ($has_headers) {
      my $kept = length( $res->content // '' );
      $received = $kept if !defined $received || $kept > $received;
    }
    if ( $has_headers && !$internal && !$aborted && ( $method // '' ) ne 'HEAD'
         && defined $received && !$res->header('Transfer-Encoding') ) {
      my $expected = $res->header('Content-Length');
      $truncated = 1 if defined $expected && $expected =~ /\A\d+\z/ && $received < $expected;
    }

    if ( $internal || $aborted || $truncated ) {
      my $message = $internal
        ? $res->decoded_content(charset => 'none')
        : $truncated ? 'connection closed before the whole response body was received'
        : $res->header('X-Died');
      $message = $res->header('Client-Aborted') // 'transport error'
        unless defined $message && length $message;
      chomp $message;
      return Kubernetes::REST::HTTPResponse->new(
        status  => 599,
        content => $message,
      );
    }

    my $content = $res->decoded_content(charset => 'none');

    return Kubernetes::REST::HTTPResponse->new(
       status => $res->code,
       (defined $content && length $content) ? ( content => $content ) : (),
       headers => $self->_headers($res),
    );
}

# Every header of the response under its lowercased name, each value in the
# order it came - HTTP::Headers keeps a repeated Warning header as several
# values (karr k79). A response object without ->headers, such as a test
# double, has none.
sub _headers {
    my ($self, $res) = @_;
    my %headers;
    $res->headers->scan(sub { push @{ $headers{ lc $_[0] } }, "$_[1]" })
      if $res->can('headers');
    return \%headers;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Kubernetes::REST::LWPIO - HTTP client using LWP::UserAgent

=head1 VERSION

version 1.113

=head1 SYNOPSIS

    use Kubernetes::REST::LWPIO;

    my $io = Kubernetes::REST::LWPIO->new(
        ssl_verify_server => 1,
        ssl_ca_file => '/path/to/ca.crt',
    );

    # Access the LWP::UserAgent for debugging (e.g. with LWP::ConsoleLogger)
    use LWP::ConsoleLogger::Easy qw(debug_ua);
    debug_ua($io->ua);

=head1 DESCRIPTION

HTTP client implementation using L<LWP::UserAgent> for making Kubernetes API requests. This is the default IO backend for L<Kubernetes::REST>.

The C<ua> attribute is exposed so that debugging tools like L<LWP::ConsoleLogger> can be attached to inspect HTTP traffic.

Response bodies are returned as bytes, via C<< decoded_content(charset => 'none') >>: C<Content-Encoding> is undone, the charset is left to L<Kubernetes::REST>. See L<Kubernetes::REST::Role::IO/Encoding contract>.

This backend does not implement C<call_duplex>: L<Kubernetes::REST> methods that
need full-duplex transport (C<port_forward>, C<exec>, C<attach>) croak against
it by design. Use L<Net::Async::Kubernetes> for those.

=head2 ssl_verify_server

Boolean. Whether to verify the server's SSL certificate. Defaults to true.

=head2 ssl_cert_file

Path to a client certificate file (PEM) for TLS client-certificate authentication. Ignored when C<ssl_cert_pem> is set.

=head2 ssl_cert_pem

Client certificate as a PEM string, for TLS client-certificate authentication. Takes precedence over C<ssl_cert_file>.

=head2 ssl_key_file

Path to the private key file (PEM) matching C<ssl_cert_file> or C<ssl_cert_pem>. Ignored when C<ssl_key_pem> is set.

=head2 ssl_key_pem

Private key as a PEM string, matching C<ssl_cert_file> or C<ssl_cert_pem>. Takes precedence over C<ssl_key_file>.

=head2 ssl_ca_file

Path to a CA certificate file (PEM) used to verify the server's certificate. Ignored when C<ssl_ca_pem> is set.

=head2 ssl_ca_pem

CA certificate as a PEM string, used to verify the server's certificate. Takes precedence over C<ssl_ca_file>.

=head2 timeout

Timeout in seconds for HTTP requests. Defaults to 310 (slightly more than the Kubernetes default watch timeout of 300s).

=head2 ua

The underlying L<LWP::UserAgent> instance. Access this to attach middleware such as L<LWP::ConsoleLogger> for HTTP debugging.

=head2 call

    my $response = $io->call($req);

Execute an HTTP request. Receives a fully prepared L<Kubernetes::REST::HTTPRequest> (URL, headers, content all set). Returns a L<Kubernetes::REST::HTTPResponse>.

A failure of L<LWP::UserAgent> itself (cannot connect, TLS error, timeout, unsupported scheme, C<LWP::Protocol::https> not installed) is returned as status C<599> with the message as content; any other status is the API server's. See L<Kubernetes::REST::Role::IO/Error contract>.

The response's headers are filled in, so a C<Warning> header of the API server reaches L<Kubernetes::REST/on_warning>. See L<Kubernetes::REST::Role::IO/Response headers>.

=head2 call_streaming

    my $response = $io->call_streaming($req, sub { my ($chunk) = @_; ... });

Execute an HTTP request with streaming response. The C<$data_callback> is called with each chunk of data as it arrives.

Used internally by L<Kubernetes::REST/watch> and L<Kubernetes::REST/log> for the Watch and Pod Log APIs.

Transport failures, a transfer cut off in the middle of the body included, come back as status C<599>. If the callback dies, the transfer is aborted and the same exception is rethrown unchanged, with no response. See L<Kubernetes::REST::Role::IO/Error contract>.

=head1 SEE ALSO

=over

=item * L<Kubernetes::REST> - Main API client

=item * L<Kubernetes::REST::Role::IO> - IO interface role

=item * L<Kubernetes::REST::HTTPTinyIO> - Alternative HTTP::Tiny backend

=item * L<LWP::ConsoleLogger> - HTTP debugging tool

=back

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/pplu/kubernetes-rest/issues>.

=head2 IRC

Join C<#kubernetes> on C<irc.perl.org> or message Getty directly.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHORS

=over 4

=item *

Torsten Raudssus <getty@cpan.org>

=item *

Jose Luis Martinez Torres <jlmartin@cpan.org>

=back

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2019-2026 by Jose Luis Martinez Torres <jlmartin@cpan.org>.

This is free software, licensed under:

  The Apache License, Version 2.0, January 2004

L<https://raudssus.de/>

=cut
