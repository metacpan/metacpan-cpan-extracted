package SimpleDNSPlus::API::V2;

use 5.014;
use strict;
use warnings;

use JSON::PP ();

use SimpleDNSPlus::Error::Parse;

our $VERSION = '4.00';

# Every server that has this API has it under this prefix, wherever else it may be.
my $PREFIX    = 'v2';
my $NOT_FOUND = 404;

sub new {
  my ($class, %args) = @_;
  return bless { transport => $args{transport} }, $class;
}

sub request {
  my ($self, $method, $path, %options) = @_;
  return $self->{transport}->request($method => [$PREFIX, @{$path}], %options);
}

sub data {
  my ($self, $path, %query) = @_;
  return _plain($self->request(GET => $path, query => \%query)->json);
}

sub look_up {
  my ($self, $path) = @_;
  my $response = $self->request(GET => $path, any_status => 1);
  return _plain($response->json) if $response->is_success;
  return                         if $response->status == $NOT_FOUND;
  return $self->{transport}->throw_for($response);
}

sub list {
  my ($self, $path, %query) = @_;
  my @items = map { _plain($_) } $self->exact_list($path, %query);
  return @items;
}

sub exact_list {
  my ($self, $path, %query) = @_;
  my $items = $self->request(GET => $path, query => \%query)->json;
  return @{$items} if ref $items eq 'ARRAY';
  return _refuse_answer(GET => $path, 'a list');
}

sub object {
  my ($self, $path, %query) = @_;
  return _plain($self->exact_object($path, %query));
}

sub exact_object {
  my ($self, $path, %query) = @_;
  my $object = $self->request(GET => $path, query => \%query)->json;
  return $object if ref $object eq 'HASH';
  return _refuse_answer(GET => $path, 'an object');
}

# For a request that answers with what has become of what it was sent.
sub put {
  my ($self, $path, $data) = @_;
  my $object = $self->request(PUT => $path, json => $data)->json;
  return _plain($object) if ref $object eq 'HASH';
  return _refuse_answer(PUT => $path, 'an object');
}

sub _refuse_answer {
  my ($method, $path, $expected) = @_;
  return SimpleDNSPlus::Error::Parse->throw(
    message => "The answer to $method /" . join(q{/}, $PREFIX, @{$path}) . " is not $expected");
}

# JSON's true and false become 1 and 0 all the way down: the other API has no such values,
# and what the module returns must not depend on which of the two it came through.
sub _plain {
  my ($data) = @_;
  return $data ? 1 : 0                 if JSON::PP::is_bool($data);
  return [map { _plain($_) } @{$data}] if ref $data eq 'ARRAY';
  return $data                         if ref $data ne 'HASH';
  my %plain = map { $_ => _plain($data->{$_}) } keys %{$data};
  return \%plain;
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::API::V2 - Asks a server through its HTTP API v. 2

=head1 SYNOPSIS

  my $api = SimpleDNSPlus::API::V2->new(transport => $transport);

  my @zones    = $api->list(['zones'], type => 'primary');
  my $settings = $api->object(['zones', 'example.com']);
  $api->request(POST => ['zones', 'example.com', 'suspend']);

=head1 DESCRIPTION

The HTTP API v. 2 of Simple DNS Plus, the REST and JSON one of 8.0 and later. This class
sends its requests. The operations of L<SimpleDNSPlus> use it for a server that has this
API. L<SimpleDNSPlus::API::V1> is its counterpart for the other one.

A path is given as a reference to an array of its parts, as the server's documentation
writes it: C<['zones', $zone, 'records']>. Each part is escaped, and the C</v2> that every
server has this API under is put before it.

The module speaks this API's vocabulary, so there is little to translate. One thing is:
what JSON writes as C<true> or C<false> is returned as C<1> or C<0>, in every answer and at
any depth, because the other API has no such values.

=head1 METHODS

=head2 new

  my $api = SimpleDNSPlus::API::V2->new(transport => $transport);

Takes the L<SimpleDNSPlus::Transport> that reaches the server.

=head2 request

  my $response = $api->request($method, \@path, %options);

Sends one request and returns the L<SimpleDNSPlus::Response>. The options are those of
L<SimpleDNSPlus::Transport/request>.

=head2 data

  my $data = $api->data(\@path, %query);

Sends a C<GET> and returns what the JSON of the answer says, as plain Perl data.

=head2 list

  my @items = $api->list(\@path, %query);

Like L</data>, for an answer that is a list: it returns the items, and dies with a
L<SimpleDNSPlus::Error::Parse> when the answer is something else.

=head2 object

  my $object = $api->object(\@path, %query);

Like L</data>, for an answer that is an object: it returns it as a reference to a hash, and
dies with a L<SimpleDNSPlus::Error::Parse> when the answer is something else.

=head2 exact_object

  my $settings = $api->exact_object(\@path);

Like L</object>, with what JSON writes as C<true> and C<false> left as L<JSON::PP> reads
them. It is for an object that is sent back to the server with something changed in it, so
that the rest goes back as it came.

=head2 exact_list

  my @groups = $api->exact_list(\@path);

Like L</list>, with C<true> and C<false> left as they are, for a list that is sent back to
the server with something changed in it.

=head2 put

  my $key = $api->put(\@path, \%data);

Sends data as JSON with a C<PUT>, for a request that answers with what has become of what
it was sent: it returns the object the server answers with, as L</object> would, and dies
with a L<SimpleDNSPlus::Error::Parse> when the answer is something else.

=head2 look_up

  my $data = $api->look_up(\@path);

Like L</data>, for what may not be there: it returns nothing when the server answers
C<404 Not Found>.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
