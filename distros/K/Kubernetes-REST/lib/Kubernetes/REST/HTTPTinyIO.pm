package Kubernetes::REST::HTTPTinyIO;
our $VERSION = '1.115';
# ABSTRACT: HTTP client using HTTP::Tiny
use Moo;
use HTTP::Tiny;
use IO::Socket::SSL;
use Carp qw( croak );
use Kubernetes::REST::HTTPResponse;
use IO::Socket::SSL::Utils ();
use Path::Tiny ();
use Types::Standard qw/Bool/;

with 'Kubernetes::REST::Role::IO';


has ssl_verify_server => (is => 'ro', isa => Bool, default => 1);


has ssl_cert_file => (is => 'ro');


has ssl_cert_pem  => (is => 'ro');


has ssl_key_file  => (is => 'ro');


has ssl_key_pem   => (is => 'ro');


has ssl_ca_file   => (is => 'ro');


has ssl_ca_pem    => (is => 'ro');


# The inline CA written to a file of its own (mode 0600) for SSL_ca_file. It
# lives as long as this object - File::Temp removes it then, and only in the
# process that created it, so a forked child leaves it alone.
has _ssl_ca_pem_file => (is => 'lazy', init_arg => undef);

sub _build__ssl_ca_pem_file {
    my ($self) = @_;
    my $pem = $self->ssl_ca_pem;
    # A PEM without a certificate croaks here, not as a TLS error per request.
    IO::Socket::SSL::Utils::CERT_free(IO::Socket::SSL::Utils::PEM_string2cert($pem));
    my $file = Path::Tiny->tempfile(TEMPLATE => 'kubernetes-rest-ca-XXXXXXXX', SUFFIX => '.pem');
    # Written in place: spew would rename a new file over it, with the umask's
    # mode instead of File::Temp's 0600.
    my $fh = $file->openw_raw;
    print {$fh} $pem or croak __PACKAGE__.': cannot write the CA to '.$file.': '.$!;
    close $fh        or croak __PACKAGE__.': cannot write the CA to '.$file.': '.$!;
    return $file;
}

has timeout => (is => 'ro', default => sub { 310 });


has ua => (is => 'ro', lazy => 1, default => sub {
    my $self = shift;

    my %options;
    $options{ SSL_verify_mode } = $self->ssl_verify_server ? SSL_VERIFY_PEER : SSL_VERIFY_NONE;

    if (defined $self->ssl_cert_pem) {
        $options{ SSL_cert } = [ IO::Socket::SSL::Utils::PEM_string2cert($self->ssl_cert_pem) ];
    } elsif (defined $self->ssl_cert_file) {
        $options{ SSL_cert_file } = $self->ssl_cert_file;
    }

    if (defined $self->ssl_key_pem) {
        $options{ SSL_key } = IO::Socket::SSL::Utils::PEM_string2key($self->ssl_key_pem);
    } elsif (defined $self->ssl_key_file) {
        $options{ SSL_key_file } = $self->ssl_key_file;
    }

    # The inline CA goes in as a file: HTTP::Tiny adds the system bundle or
    # Mozilla::CA as SSL_ca_file unless SSL_options carry one, and given both
    # SSL_ca and SSL_ca_file IO::Socket::SSL trusts both (k87).
    if (defined $self->ssl_ca_pem) {
        $options{ SSL_ca_file } = $self->_ssl_ca_pem_file->stringify;
    } elsif (defined $self->ssl_ca_file) {
        $options{ SSL_ca_file } = $self->ssl_ca_file;
    }

    return HTTP::Tiny->new(
      agent => 'Kubernetes::REST Perl Client ' . ($Kubernetes::REST::VERSION // 'dev'),
      timeout => $self->timeout,
      max_redirect => 0,
      verify_SSL => $self->ssl_verify_server ? 1 : 0,
      SSL_options => \%options,
    );
});


sub call {
    my ($self, $req) = @_;


    if (my $why = $self->_authorization_refusal($req)) {
      return Kubernetes::REST::HTTPResponse->new( status => 599, content => $why );
    }

    # Never follow a redirect with the request's credentials or body, with a ua
    # passed in either.
    my $ua = $self->ua;
    local $ua->{max_redirect} = 0;
    my $res = $ua->request(
      $req->method,
      $req->url,
      {
        headers => $req->headers,
        (defined $req->content) ? (content => $req->content) : (),
      }
    );

    return $self->_redact_response($req, Kubernetes::REST::HTTPResponse->new(
       status => $res->{ status },
       (defined $res->{ content })?( content => $res->{ content } ) : (),
       headers => $self->_headers($res->{ headers }),
    ));
  }

sub call_streaming {
    my ($self, $req, $data_callback) = @_;


    if (my $why = $self->_authorization_refusal($req)) {
      return Kubernetes::REST::HTTPResponse->new( status => 599, content => $why );
    }

    # HTTP::Tiny turns a die in data_callback into a 599; keep the original
    # exception and rethrow it unchanged after the request.
    my ( $failed, $error );
    my $ua = $self->ua;
    local $ua->{max_redirect} = 0;
    my $res = $ua->request(
      $req->method,
      $req->url,
      {
        headers => $req->headers,
        data_callback => sub {
          return if $failed;
          unless ( eval { $data_callback->(@_); 1 } ) {
            ( $failed, $error ) = ( 1, $@ );
            die $error;
          }
        },
      }
    );

    die $error if $failed;

    return $self->_redact_response($req, Kubernetes::REST::HTTPResponse->new(
       status => $res->{ status },
       (defined $res->{ content })?( content => $res->{ content } ) : (),
       headers => $self->_headers($res->{ headers }),
    ));
  }

# HTTP::Tiny's headers - lowercased names, a string for a header that came
# once and an arrayref for a repeated one - as an arrayref of values each, in
# the order they came (karr k79). A response without headers has none.
sub _headers {
    my ($self, $headers) = @_;
    return {} unless ref $headers eq 'HASH';
    my %headers;
    for my $name (keys %$headers) {
      my $value = $headers->{$name};
      $headers{ lc $name } = [ ref $value eq 'ARRAY' ? @$value : $value ];
    }
    return \%headers;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Kubernetes::REST::HTTPTinyIO - HTTP client using HTTP::Tiny

=head1 VERSION

version 1.115

=head1 SYNOPSIS

    use Kubernetes::REST::HTTPTinyIO;

    my $io = Kubernetes::REST::HTTPTinyIO->new(
        ssl_verify_server => 1,
        ssl_ca_file => '/path/to/ca.crt',
    );

=head1 DESCRIPTION

HTTP client implementation using L<HTTP::Tiny> for making Kubernetes API requests. Lighter alternative to L<Kubernetes::REST::LWPIO>.

Response bodies are returned as bytes - L<HTTP::Tiny> hands back the body unmodified and never decodes a charset. See L<Kubernetes::REST::Role::IO/Encoding contract>.

This backend does not implement C<call_duplex>: L<Kubernetes::REST> methods that
need full-duplex transport (C<port_forward>, C<exec>, C<attach>) croak against
it by design. Use L<Net::Async::Kubernetes> for those.

=head2 ssl_verify_server

Boolean. Whether to verify the server's SSL certificate. Defaults to true.

The value drives both C<verify_SSL> of L<HTTP::Tiny> and the C<SSL_verify_mode> handed to L<IO::Socket::SSL> (C<SSL_VERIFY_PEER> or C<SSL_VERIFY_NONE>), so it covers the certificate chain and the hostname check together. Both are set explicitly; the backend does not rely on the L<HTTP::Tiny> default (on since 0.083). This distribution requires L<HTTP::Tiny> 0.056 or newer: a missing or unreadable C<ssl_ca_file> then dies, where older releases fell back silently to the system CA bundle.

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

The PEM is written to a private temporary file (mode 0600, in C<TMPDIR>) the first time C<ua> is built, and that file is handed to L<HTTP::Tiny> as C<SSL_ca_file>. This CA is then the B<only> one trusted: neither the system CA bundle nor L<Mozilla::CA> is added next to it. A bundle holding several certificates is trusted as a whole. A PEM without a certificate croaks when the file is written, not as a TLS error on every request.

The file belongs to this object: it is deleted when the object goes away, and only in the process that created it, so a forked child leaves it alone. A C<ua> taken out of the object does not outlive it - once the object is gone so is the file, and new connections of that C<ua> fail.

=head2 timeout

Timeout in seconds for HTTP requests. Defaults to 310 (slightly more than the Kubernetes default watch timeout of 300s).

=head2 ua

The underlying L<HTTP::Tiny> instance.

No request follows a redirect: the one built here has C<max_redirect =E<gt> 0>,
and one passed to the constructor has it set to 0 for the duration of each
L</call> and L</call_streaming>, its own setting restored afterwards. A 3xx
response is returned as it is; L<Kubernetes::REST/check_response> dies on it.

=head2 call

    my $response = $io->call($req);

Execute an HTTP request. Receives a fully prepared L<Kubernetes::REST::HTTPRequest> (URL, headers, content all set). Returns a L<Kubernetes::REST::HTTPResponse>.

A transport failure is returned as status C<599> with the message as content, as L<HTTP::Tiny> reports it; any other status is the API server's. See L<Kubernetes::REST::Role::IO/Error contract>.

The response's headers are filled in, so a C<Warning> header of the API server reaches L<Kubernetes::REST/on_warning>. See L<Kubernetes::REST::Role::IO/Response headers>.

=head2 call_streaming

    my $response = $io->call_streaming($req, sub { my ($chunk) = @_; ... });

Execute an HTTP request with streaming response. The C<$data_callback> is called with each chunk of data as it arrives.

Used internally by L<Kubernetes::REST/watch> and L<Kubernetes::REST/log> for the Watch and Pod Log APIs.

Transport failures come back as status C<599>. If the callback dies, the transfer is aborted and the same exception is rethrown unchanged, with no response: it is not turned into the 599 L<HTTP::Tiny> would report for it. See L<Kubernetes::REST::Role::IO/Error contract>.

=head1 SEE ALSO

=over

=item * L<Kubernetes::REST> - Main API client

=item * L<Kubernetes::REST::Role::IO> - IO interface role

=item * L<Kubernetes::REST::LWPIO> - LWP::UserAgent backend (default)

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
