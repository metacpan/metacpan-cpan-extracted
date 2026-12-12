package SimpleDNSPlus::Operations::Hosts;

use 5.014;
use strict;
use warnings;

use SimpleDNSPlus::Arguments;
use SimpleDNSPlus::Error::Parse;
use SimpleDNSPlus::Operations;
use SimpleDNSPlus::Record;

our $VERSION = '4.00';

SimpleDNSPlus::Operations->declare(
  update_host => { v1 => '5.0', v2 => '8.0' },
  remove_host => { v1 => '5.0', v2 => '8.0' },
);

my $CHECK = 'SimpleDNSPlus::Arguments';

my %IS_UPDATE_OPTION = map { $_ => 1 } qw(ttl comment);
my @ADDRESS_TYPES    = qw(A AAAA);

my $IPV6_GROUPS = 8;
my $BYTE        = 256;

# 5.0 drops the comment that comes with the address of a host, and writes one of its own
# on the records that are added one by one.
my $FIRST_WITH_COMMENTS_FOR_HOSTS = '5.2';

my $NO_ADDRESS =
  'A host is given one address at least: remove_host takes away the addresses it has';

sub update_host {
  my ($self, $name, $addresses, %options) = @_;
  my $host = $CHECK->host_name($name);
  $CHECK->refuse_unknown(\%options, \%IS_UPDATE_OPTION);
  for my $option (sort keys %options) {
    $CHECK->refuse($option, "'$option' must be a text or a number") if ref $options{$option};
  }
  my @records =
    map { SimpleDNSPlus::Record->new(name => $host, type => _type_of($_), data => $_, %options) }
    _addresses($addresses);
  $self->_check_records('update_host', @records);
  $self->_refuse_unsupported('update_host', 'comment',
    "Simple DNS Plus $FIRST_WITH_COMMENTS_FOR_HOSTS")
    if defined $records[0]->comment && !$self->_server_has($FIRST_WITH_COMMENTS_FOR_HOSTS);
  return $self->_perform('update_host', $host, map { _address_record($_) } @records);
}

sub remove_host {
  my ($self, $name) = @_;
  return $self->_perform('remove_host', $CHECK->host_name($name));
}

# One address or a list of them. Each is checked before anything is sent, because of what
# the servers do with something else: through the API v. 1 it takes the addresses of the
# host away, and through the API v. 2 it has stopped a server altogether. See "Requests
# that stop the server" in docs/api-by-version.md.
sub _addresses {
  my ($given) = @_;
  my @addresses = ref $given eq 'ARRAY' ? @{$given} : grep { defined } $given;
  $CHECK->refuse('ip', $NO_ADDRESS) if !@addresses;
  my %is_given;
  for my $address (@addresses) {
    $CHECK->refuse('ip', q{'ip' must be an IP address, or a list of them}) if !defined $address;
    $CHECK->address(ip => $address);
    $CHECK->refuse('ip', "The address '$address' is given twice")
      if $is_given{ _in_one_form($address) }++;
  }
  return @addresses;
}

sub _type_of {
  my ($address) = @_;
  return $address =~ /:/ ? 'AAAA' : 'A';
}

# An address can be written in several ways, and the same one written in two of them
# would be sent twice.
sub _in_one_form {
  my ($address) = @_;
  return join q{.}, map { $_ + 0 } split /[.]/, $address if _type_of($address) eq 'A';
  my ($before, $after) = split /::/, $address, 2;
  my @groups = _ipv6_groups($before);
  if (defined $after) {
    my @ending = _ipv6_groups($after);
    push @groups, (0) x ($IPV6_GROUPS - @groups - @ending), @ending;
  }
  return join q{:}, map { sprintf '%x', $_ } @groups;
}

# The last two groups of an IPv6 address can be written as an IPv4 address.
sub _ipv6_groups {
  my ($text)  = @_;
  my @groups  = split /:/, $text;
  my @bytes   = @groups && $groups[-1] =~ /[.]/ ? split /[.]/, pop @groups : ();
  my @numbers = map { hex } @groups;
  push @numbers, $bytes[0] * $BYTE + $bytes[1], $bytes[2] * $BYTE + $bytes[3] if @bytes;
  return @numbers;
}

# A record in the terms of the API v. 2, which is how the operations on records are told
# what to add.
sub _address_record {
  my ($record) = @_;
  my %fields = (Name => $record->name, Type => $record->type, Data => $record->data);
  $fields{TTL}     = $record->ttl     if defined $record->ttl;
  $fields{Comment} = $record->comment if defined $record->comment;
  return \%fields;
}

#
# Through the API v. 1
#

# The command of this API takes one address, replaces the records of that type alone, has
# no TTL to give and finds the zone of the host itself. So that a host ends up with the
# addresses it was given and no others, as through the API v. 2, the rest is done with the
# commands for records, in the zone that the answer to the first command names: what one of
# them fails at leaves the ones before it done.
sub _v1_update_host {
  my ($self, $host, $first, @others) = @_;
  my $zone = $self->_v1_host_command(
    host    => $host,
    data    => $first->{Data},
    comment => $first->{Comment}
  );
  $self->_v1_replace_records($zone, $first) if defined $first->{TTL};

  my %is_set = ($first->{Type} => 1);
  for my $record (@others) {
    if ($is_set{ $record->{Type} }++) { $self->_v1_add_record($zone, $record) }
    else                              { $self->_v1_replace_records($zone, $record) }
  }
  for my $type (grep { !$is_set{$_} } @ADDRESS_TYPES) {
    $self->_v1_remove_records($zone, { Remove => 1, Name => $host, Type => $type });
  }
  return;
}

# Without an address, the command takes away the ones the host has.
sub _v1_remove_host {
  my ($self, $host) = @_;
  $self->_v1_host_command(host => $host);
  return;
}

# The zone of the host, which only the answer to this command tells:
# "OK - Updated A-record www.example.com=192.0.2.10 (zone=example.com)".
sub _v1_host_command {
  my ($self, @parameters) = @_;
  my $answer = $self->_v1->change('updatehost', @parameters)->text;
  my ($zone) = $answer =~ /[(]zone=([^\s)]+)[)]/;
  SimpleDNSPlus::Error::Parse->throw(
    message => 'The answer to POST /updatehost does not name the zone of the host')
    if !defined $zone;
  return $zone;
}

#
# Through the API v. 2
#

# One request, which the server reads from the address alone: it does not look at a form.
sub _v2_update_host {
  my ($self, $host, @records) = @_;
  my $first = $records[0];
  $self->_v2_host_request(
    name    => $host,
    ip      => join(q{,}, map { $_->{Data} } @records),
    ttl     => $first->{TTL},
    comment => $first->{Comment},
  );
  return;
}

sub _v2_remove_host {
  my ($self, $host) = @_;
  $self->_v2_host_request(name => $host);
  return;
}

sub _v2_host_request {
  my ($self, @parameters) = @_;
  return $self->_v2->request(POST => ['updatehost'], query => \@parameters);
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Operations::Hosts - The addresses of one host name

=head1 SYNOPSIS

  use SimpleDNSPlus;

  my $dns = SimpleDNSPlus->new(url => 'http://dns.example.net:8053');

  # The server finds the zone of the host itself
  $dns->update_host('home.example.com', '203.0.113.7');

  $dns->update_host(
    'home.example.com', ['203.0.113.7', '2001:db8::7'],
    ttl     => 300,
    comment => 'set by the router',
  );

  $dns->remove_host('home.example.com');

=head1 DESCRIPTION

The methods of L<SimpleDNSPlus> that set the addresses of one host name, as a dynamic DNS
client does. They are part of that class: this is not a class to make objects of, and its
methods are called on a L<SimpleDNSPlus> object, as above.

What L<SimpleDNSPlus/OPERATIONS> says of every operation applies to them.

A host is named in full, as in C<home.example.com>, and the zone is not given: the server
finds the primary zone the name belongs to, which is the longest one when a zone is inside
another. The name of a zone itself is a host name like any other.

The addresses of a host are its A records, for IPv4, and its AAAA records, for IPv6. The
other records of the name, a TXT or an MX record for instance, are left as they are by both
methods.

=head1 OPERATIONS

=head2 update_host

  $dns->update_host('home.example.com', '203.0.113.7');
  $dns->update_host('home.example.com', ['203.0.113.7', '2001:db8::7'], ttl => 300);

Makes the addresses of a host the ones that are given, and no others: the A and AAAA
records it had are replaced, and a host that is given an IPv4 address alone has no IPv6
address afterwards. The addresses are one text or a reference to a list of them, IPv4 and
IPv6 in any order. The records are made when the host had none.

It takes these, by name, after the addresses:

=over

=item C<ttl>

The TTL of the address records, in seconds. Without it they get the one the server gives:
see L<SimpleDNSPlus::Operations::Records/THE TTL OF A RECORD>, and give one where it
matters.

=item C<comment>

A comment, which each of the address records gets. Not on a 5.0, which does not keep it.

=back

It returns nothing.

The two APIs do not mean the same by a host update, and the module makes them agree.
Through the API v. 2 it is one request, which the server does as a whole or not at all.
The command of the API v. 1 takes one address, replaces the records of that type alone,
leaving an AAAA record where it is given an IPv4 address, and has no TTL. So through that
API the module sends that command and then the commands for records that are needed for
the same result: two requests for one address, and more with a TTL or with several addresses.
They are not done as a whole. When one of them is refused or does not arrive, the
ones before it are done, and the host has part of what it was given. Sending the same
update again puts that right.

=head2 remove_host

  $dns->remove_host('home.example.com');

Takes away the addresses of a host, its A and AAAA records. The other records of the name
stay. It returns nothing, also when the host had no addresses.

This is the only way to remove them: L</update_host> never does, whatever it is given.

=head1 WHAT THE MODULE REFUSES

These are refused before anything is sent, with a L<SimpleDNSPlus::Error::Invalid> whose
C<argument> is C<name>, C<ip>, C<ttl> or C<comment>.

=over

=item *

Anything that is not an IP address where an address is expected, an empty text included.
The servers do not refuse it. Through the API v. 1 they take it for no address and remove
the addresses of the host, so a mistyped address would delete the records. Through the API
v. 2 it has stopped the whole service of a 9.1, DNS included, until it was started again.

=item *

No address at all, or an empty list. L</remove_host> is how the addresses of a host are
removed, so that it is never done by accident.

=item *

The same address twice, also when it is written in two ways, as C<2001:db8::7> and
C<2001:DB8:0:0:0:0:0:7> are.

=item *

A host name with a space, a control character or a C</>, or with characters outside ASCII:
an international name is given in its C<xn--> form.

=item *

A TTL that is not a whole number of seconds, a line break in the comment, a value that is a
reference, and an option that is not one of the two.

=back

These are refused with a L<SimpleDNSPlus::Error::Unsupported>, because the server would
take them and not keep what was sent: a comment on a 5.0, and a comment with characters
outside ASCII on a server before 6.0.

=head1 ERRORS

A L<SimpleDNSPlus::Error::Invalid> or a L<SimpleDNSPlus::Error::Unsupported> for what the
module refuses, as above.

What the server refuses is a L<SimpleDNSPlus::Error::HTTP> with its status and its words,
which are not the same through the two APIs:

=over

=item *

A name that is in no primary zone of the server: 406 C<hostname not in any primary zone
here> through the API v. 1, and 400 C<Host name not in any primary zone> through the API
v. 2. A secondary zone does not count.

=item *

A name that has a CNAME record, which cannot have an address too: 406 C<CNAME-record
already exists for name> through the API v. 1, and 400 C<IP 203.0.113.7 in conflict>
through the API v. 2.

=back

A host of a suspended zone is where the two APIs differ and the module does not make them
agree: through the API v. 1 its addresses are set and removed as in any other zone, and
through the API v. 2 the server answers that the name is in no primary zone.

A L<SimpleDNSPlus::Error::Parse> when the answer of the API v. 1 does not name the zone of
the host, which every version from 5.0 to 8.0 was seen to do.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

L<SimpleDNSPlus::Operations::Records>, for the records of a zone one by one.

=cut
