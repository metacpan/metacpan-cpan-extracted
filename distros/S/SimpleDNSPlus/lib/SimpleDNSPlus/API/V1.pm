package SimpleDNSPlus::API::V1;

use 5.014;
use strict;
use warnings;

use SimpleDNSPlus::XML;

our $VERSION = '4.00';

my $NOT_FOUND = 404;

sub new {
  my ($class, %args) = @_;
  return bless { transport => $args{transport} }, $class;
}

sub ask {
  my ($self, $command, @parameters) = @_;
  return $self->{transport}->request(GET => "/$command", query => \@parameters);
}

# This API answers 404 for a zone it does not have and for a command it does not have. The
# module asks only for the commands a version has, so here it is the zone.
sub look_up {
  my ($self, $command, @parameters) = @_;
  my $transport = $self->{transport};
  my $response  = $transport->request(GET => "/$command", query => \@parameters, any_status => 1);
  return $response if $response->is_success;
  return           if $response->status == $NOT_FOUND;
  return $transport->throw_for($response);
}

sub xml {
  my ($self, $command, @parameters) = @_;
  return SimpleDNSPlus::XML->parse($self->ask($command, @parameters)->bytes);
}

# The API takes every command as a GET, the ones that change something too. Those are sent
# as a POST with a form all the same: a zone file does not fit in an address, what is sent
# stays out of the logs that keep addresses, and nothing on the way repeats a POST or
# answers it from a cache.
sub change {
  my ($self, $command, @parameters) = @_;
  return $self->{transport}->request(POST => "/$command", form => \@parameters);
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::API::V1 - Asks a server through its HTTP API v. 1

=head1 SYNOPSIS

  my $api = SimpleDNSPlus::API::V1->new(transport => $transport);

  my $list = $api->xml('zonelist', listtype => 'xml');
  my $file = $api->ask('getzone', zone => 'example.com')->text;
  $api->change('suspendzone', zone => 'example.com');

=head1 DESCRIPTION

The HTTP API v. 1 of Simple DNS Plus, the one it has had since 5.0, is a set of commands:
each is a path, such as C</zonelist>, with parameters, and answers in plain text or XML.
This class sends such commands. The operations of L<SimpleDNSPlus> use it for a server that
has only this API, and translate between its terms and those of the API v. 2, which are the
module's own. L<SimpleDNSPlus::API::V2> is its counterpart for the other API.

A command is given by its name, without the slash, followed by its parameters as names and
values, which are sent in that order. A parameter whose value is C<undef> is left out.

=head1 METHODS

=head2 new

  my $api = SimpleDNSPlus::API::V1->new(transport => $transport);

Takes the L<SimpleDNSPlus::Transport> that reaches the server.

=head2 ask

  my $response = $api->ask($command, %parameters);

Sends a command that reads something, as a C<GET>, and returns the
L<SimpleDNSPlus::Response>.

=head2 look_up

  my $response = $api->look_up('zonestatus', zone => $zone);

Like L</ask>, for what may not be there: it returns nothing when the server answers
C<404 Not Found>, which in this API is how it says that it has no such zone.

=head2 xml

  my $root = $api->xml($command, %parameters);

Like L</ask>, for a command that answers in XML: it returns the
L<SimpleDNSPlus::XML::Element> at the root of the answer.

=head2 change

  my $response = $api->change($command, %parameters);

Sends a command that changes something and returns the L<SimpleDNSPlus::Response>. It goes
as a C<POST> with the parameters in a form, which every version accepts for every command.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
