package SimpleDNSPlus::Response;

use 5.014;
use strict;
use warnings;

use Encode   ();
use JSON::PP ();

use SimpleDNSPlus::Error::Parse;

our $VERSION = '4.00';

my $SUCCESS_FROM = 200;
my $SUCCESS_TO   = 299;

sub new {
  my ($class, %fields) = @_;
  my $given = $fields{headers} // {};
  my %headers;
  for my $name (keys %{$given}) {
    push @{ $headers{ lc $name } }, ref $given->{$name} ? @{ $given->{$name} } : $given->{$name};
  }
  return bless {
    status  => $fields{status},
    reason  => $fields{reason},
    headers => \%headers,
    bytes   => $fields{bytes} // q{},
    method  => $fields{method},
    url     => $fields{url},
  }, $class;
}

sub status { return $_[0]{status} }
sub reason { return $_[0]{reason} }
sub bytes  { return $_[0]{bytes} }
sub url    { return $_[0]{url} }

# Named as in HTTP::Request. It only clashes with the "method" keyword of the class feature,
# which this distribution cannot use.
sub method { return $_[0]{method} }    ## no critic (Subroutines::ProhibitBuiltinHomonyms)

sub is_success {
  my ($self) = @_;
  return $self->{status} >= $SUCCESS_FROM && $self->{status} <= $SUCCESS_TO;
}

# These answer undef, and not an empty list, so that a call among other values in a list or a
# hash cannot shift the ones after it.
sub header {
  my ($self, $name) = @_;
  my $values = $self->{headers}{ lc $name };
  return defined $values ? join(', ', @{$values}) : undef;
}

sub content_type {
  my ($self) = @_;
  my ($type) = ($self->header('Content-Type') // q{}) =~ m{\A\s*([^;\s]+)};
  return lc($type // q{});
}

sub text {
  my ($self) = @_;
  $self->{text} = $self->_decoded_text if !defined $self->{text};
  return $self->{text};
}

sub json {
  my ($self) = @_;
  return $self->{bytes} =~ /\S/ ? $self->_decoded_json : undef;
}

sub _decoded_json {
  my ($self) = @_;
  my $data = eval { [JSON::PP->new->utf8->allow_nonref->decode($self->{bytes})] } or do {
    my $why = $@ =~ s/ at \S+ line \d+[.]?\s*\z//r;
    SimpleDNSPlus::Error::Parse->throw(message => "The answer is not valid JSON: $why");
  };
  return $data->[0];
}

# Malformed bytes become replacement characters: an answer that can be shown is worth more
# than an error about its encoding.
sub _decoded_text {
  my ($self) = @_;
  my $bytes  = $self->{bytes};
  my $text   = $self->_encoding->decode($bytes);
  $text =~ s/\A\x{FEFF}//;
  return $text;
}

sub _encoding {
  my ($self)    = @_;
  my ($charset) = ($self->header('Content-Type') // q{}) =~ /;\s*charset\s*=\s*"?([^\s;"]+)/i;
  my $named     = defined $charset ? Encode::find_encoding($charset) : undef;
  return defined $named ? $named : Encode::find_encoding('UTF-8');
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Response - An answer from the server

=head1 SYNOPSIS

  my $response = $dns->request(GET => '/v2/zones');

  say $response->status;                  # 200
  say $response->header('Server');        # Simple-DNS-Plus/9.1.117.0 Microsoft-HTTPAPI/2.0
  say $_->{Name} for @{ $response->json };

=head1 DESCRIPTION

What L<SimpleDNSPlus/request> returns: the status, headers and body of one answer from the
server, with the body available as bytes, as text or as decoded JSON.

=head1 METHODS

=head2 new

  my $response = SimpleDNSPlus::Response->new(
    status  => 200,
    reason  => 'OK',
    headers => { 'Content-Type' => 'application/json' },
    bytes   => '["example.com"]',
    method  => 'GET',
    url     => 'http://dns.example.net:8053/v2/zones',
  );

Builds a response. L<SimpleDNSPlus> does this itself; it is only of use in tests. A header
that came more than once is given as an array reference of its values.

=head2 status

The HTTP status code, such as C<200>.

=head2 reason

The text that came with the status code, such as C<OK>.

=head2 is_success

True when the status is from 200 to 299.

=head2 header

  my $server = $response->header('Server');

The value of a header, whatever the case of the name, or C<undef> when the answer does not
have it. A header that came more than once gives its values joined with a comma.

=head2 content_type

The media type of the body in lower case, without its parameters: C<text/plain>,
C<text/xml>, C<application/json>. An empty string when the answer names none.

=head2 bytes

The body as it came, undecoded.

=head2 text

The body as a string of characters. It is decoded with the character set the answer names,
and as UTF-8 when it names none or one that is not known. Bytes that are not valid become
the replacement character instead of an error.

=head2 json

The body decoded from JSON: a reference to an array or a hash, or a plain value where the
server answers with one, as it does with a zone's new serial number. C<undef> when the body
is empty. Dies with a L<SimpleDNSPlus::Error::Parse> when the body is not JSON.

=head2 method

The HTTP method of the request this answers.

=head2 url

The address that request was sent to.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
