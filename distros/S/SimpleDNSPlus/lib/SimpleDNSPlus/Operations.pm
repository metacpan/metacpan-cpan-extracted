package SimpleDNSPlus::Operations;

use 5.014;
use strict;
use warnings;

use Carp ();

our $VERSION = '4.00';

# Where each operation can be asked for: the first version of the server that has it in
# each API. The classes under SimpleDNSPlus::Operations declare their own as they are
# loaded, next to the code that asks for them.
#
# A server does not say that it lacks a command. In v1 the answer is a 404, the same as for
# a zone that does not exist, so this table is the only way to tell the two apart. It
# comes from docs/api-by-version.md, which comes from the servers.
my %FIRST_VERSION;

# The first version of the server that has each API at all.
my %FIRST_WITH_API = (v1 => '5.0', v2 => '8.0');

sub declare {
  my ($class, %first_version) = @_;
  for my $operation (sort keys %first_version) {
    Carp::croak("The operation '$operation' is declared twice") if $FIRST_VERSION{$operation};
    $FIRST_VERSION{$operation} = { %{ $first_version{$operation} } };
  }
  return;
}

sub names {
  my @names = sort keys %FIRST_VERSION;
  return @names;
}

sub is_known {
  my ($class, $operation) = @_;
  return exists $FIRST_VERSION{$operation} ? 1 : 0;
}

# An operation that only one of the APIs has is declared with that one alone.
sub is_in_api {
  my ($class, $operation, $api) = @_;
  return exists $FIRST_VERSION{$operation}{$api} ? 1 : 0;
}

# The version a server must be for an operation to be there in an API that has it, or
# nothing when every server with that API has it, which spares finding out the version.
sub needed_version {
  my ($class, $operation, $api) = @_;
  my $first = $FIRST_VERSION{$operation}{$api};
  return $first eq $FIRST_WITH_API{$api} ? undef : $first;
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Operations - Which server versions have each operation

=head1 SYNOPSIS

  use SimpleDNSPlus;

  my @operations = SimpleDNSPlus::Operations->names;

  my $needed = SimpleDNSPlus::Operations->needed_version('zone_groups', 'v1');    # 5.2

=head1 DESCRIPTION

The table behind L<SimpleDNSPlus/supports>: for each operation of L<SimpleDNSPlus>, the
first version of Simple DNS Plus that has it in each of its two HTTP APIs. It is data, made
from what the servers themselves answered, and asks nothing of a server.

The operations themselves are in the classes under this name, one for each part of the
server: L<SimpleDNSPlus::Operations::Zones>, L<SimpleDNSPlus::Operations::ZoneGroups> and the
others that L<SimpleDNSPlus/OPERATIONS> lists. Each declares its operations here when it is
loaded, and L<SimpleDNSPlus> loads them all, so the table is whole once that module is.

=head1 METHODS

=head2 declare

  SimpleDNSPlus::Operations->declare(
    zones       => { v1 => '5.0', v2 => '8.0' },
    zone_groups => { v1 => '5.2', v2 => '8.0' },
  );

Adds operations to the table: for each name, the first version of the server that has it
in the API v. 1 and in the API v. 2. An operation that only one of them has is declared
with that one alone:

  SimpleDNSPlus::Operations->declare(options => { v2 => '8.0' });

It dies for a name that is already there, which is how two classes are kept from offering
the same operation.

=head2 names

The names of the operations, sorted. Each is also the name of a method of
L<SimpleDNSPlus>.

=head2 is_known

  SimpleDNSPlus::Operations->is_known('zones');    # 1

True when that is the name of an operation.

=head2 is_in_api

  SimpleDNSPlus::Operations->is_in_api('options', 'v1');    # 0

True when that API (C<v1> or C<v2>) has the operation in some version of the server. The
operation must be a known one.

=head2 needed_version

  my $needed = SimpleDNSPlus::Operations->needed_version($operation, $api);

The first version of the server that has the operation in that API (C<v1> or C<v2>), or
C<undef> when every server with that API has it. The operation must be a known one, and
one that the API has.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
