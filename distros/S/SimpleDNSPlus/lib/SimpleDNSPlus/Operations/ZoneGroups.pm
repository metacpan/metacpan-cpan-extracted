package SimpleDNSPlus::Operations::ZoneGroups;

use 5.014;
use strict;
use warnings;

use SimpleDNSPlus::Arguments;
use SimpleDNSPlus::Error::Parse;
use SimpleDNSPlus::Operations;

our $VERSION = '4.01';

SimpleDNSPlus::Operations->declare(
  add_zone_group    => { v1 => '5.1', v2 => '8.0' },
  remove_zone_group => { v1 => '5.1', v2 => '8.0' },
  rename_zone_group => { v1 => '5.1', v2 => '8.0' },
  zone_groups       => { v1 => '5.1', v2 => '8.0' },
);

my $CHECK = 'SimpleDNSPlus::Arguments';

sub zone_groups {
  my ($self) = @_;
  return $self->_perform('zone_groups');
}

sub add_zone_group {
  my ($self, $name) = @_;
  return $self->_perform('add_zone_group', _group_name($name));
}

sub rename_zone_group {
  my ($self, $id, $name) = @_;
  return $self->_perform('rename_zone_group', _group_id($id), _group_name($name));
}

sub remove_zone_group {
  my ($self, $id) = @_;
  return $self->_perform('remove_zone_group', _group_id($id));
}

# 0 is not a zone group: it is what a zone in no group has for one. 5.2 and 5.3 take a
# request to remove it all the same, and remove every zone that is in no group: see
# "Requests that destroy data" in docs/api-by-version.md.
sub _group_id {
  my ($id) = @_;
  $CHECK->refuse('id', 'The number of the zone group is required') if !defined $id;
  my $number = $CHECK->number(id => $id, 'the number of a zone group');
  $CHECK->refuse('id', '0 is not a zone group: it stands for the zones that are in none')
    if !$number;
  return $number;
}

sub _group_name {
  my ($name) = @_;
  $CHECK->refuse('name', 'The name of the zone group is required')
    if !defined $name || ref $name || $name !~ /\S/;
  $CHECK->refuse('name', "The name of a zone group has no control characters: '$name'")
    if $name =~ /\p{Cntrl}/;
  return $name;
}

# The group with a number, among the ones the server has. One API answers with an error for
# a group that is not there and the other has no request about one group, so both are asked
# for their groups first and say the same.
sub _existing_group {
  my ($id, @groups) = @_;
  my ($group) = grep { $_->{ID} == $id } @groups;
  $CHECK->refuse('id', "There is no zone group $id") if !$group;
  return $group;
}

# No server has two groups with one name, whatever the case of its letters.
sub _refuse_taken_name {
  my ($name, @groups) = @_;
  my ($taken) = grep { lc $_->{Name} eq lc $name } @groups;
  $CHECK->refuse('name', "There is a zone group called '$taken->{Name}' already: $taken->{ID}")
    if $taken;
  return;
}

# What must be done before a group is renamed, and whether anything is left to do.
sub _is_to_rename {
  my ($id, $name, @groups) = @_;
  my $group = _existing_group($id, @groups);
  _refuse_taken_name($name, grep { $_->{ID} != $id } @groups);
  return $group->{Name} ne $name;
}

# The API v. 1 removes a group that has zones and those zones with it, without a word. The
# API v. 2 refuses. Neither is asked to: the zones of the group are looked for first.
sub _refuse_to_remove_zones {
  my ($self, $id) = @_;
  my $zones = () = $self->zones(group => $id);
  $CHECK->refuse('id',
    "The zone group $id has zones in it ($zones): delete them or move them out of it first")
    if $zones;
  return;
}

#
# Through the API v. 1
#

sub _v1_zone_groups {
  my ($self) = @_;
  my $list   = $self->_v1->xml('zonegrouplist', format => 'xml');
  my @groups = map { { ID => 0 + $_->attribute('id'), Name => $_->attribute('name') } }
    $list->children('zonegroup');
  return @groups;
}

# The server chooses the number of the new group and answers with it.
sub _v1_add_zone_group {
  my ($self, $name) = @_;
  _refuse_taken_name($name, $self->_v1_zone_groups);
  my ($id) = $self->_v1->change('addzonegroup', name => $name)->text =~ /\A\s*(\d+)\s*\z/;
  SimpleDNSPlus::Error::Parse->throw(
    message => 'The server did not say the number of the new zone group')
    if !defined $id;
  return 0 + $id;
}

sub _v1_rename_zone_group {
  my ($self, $id, $name) = @_;
  return if !_is_to_rename($id, $name, $self->_v1_zone_groups);
  $self->_v1->change('renamezonegroup', id => $id, name => $name);
  return;
}

sub _v1_remove_zone_group {
  my ($self, $id) = @_;
  _existing_group($id, $self->_v1_zone_groups);
  $self->_refuse_to_remove_zones($id);
  $self->_v1->change('removezonegroup', id => $id);
  return;
}

#
# Through the API v. 2
#

sub _v2_zone_groups {
  my ($self) = @_;
  my @groups = $self->_v2->list(['zonegroups']);
  return @groups;
}

# This API has one request for its groups, which replaces them all. So the ones it has are
# read, and sent back with the change, whatever a later server may have added to each.
sub _v2_set_zone_groups {
  my ($self, @groups) = @_;
  $self->_v2->request(PUT => ['zonegroups'], json => \@groups);
  return;
}

# Here it is the client that chooses the number of a new group.
sub _v2_add_zone_group {
  my ($self, $name) = @_;
  my @groups = $self->_v2->exact_list(['zonegroups']);
  _refuse_taken_name($name, @groups);
  my ($highest) = sort { $b <=> $a } 0, map { $_->{ID} } @groups;
  my $id        = $highest + 1;
  $self->_v2_set_zone_groups(@groups, { ID => $id, Name => $name });
  return $id;
}

sub _v2_rename_zone_group {
  my ($self, $id, $name) = @_;
  my @groups = $self->_v2->exact_list(['zonegroups']);
  return if !_is_to_rename($id, $name, @groups);
  $self->_v2_set_zone_groups(map { $_->{ID} == $id ? { %{$_}, Name => $name } : $_ } @groups);
  return;
}

sub _v2_remove_zone_group {
  my ($self, $id) = @_;
  my @groups = $self->_v2->exact_list(['zonegroups']);
  _existing_group($id, @groups);
  $self->_refuse_to_remove_zones($id);
  $self->_v2_set_zone_groups(grep { $_->{ID} != $id } @groups);
  return;
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Operations::ZoneGroups - The zone groups of a server

=head1 SYNOPSIS

  use SimpleDNSPlus;

  my $dns = SimpleDNSPlus->new(url => 'http://dns.example.net:8053');

  for my $group ($dns->zone_groups) {
    say "$group->{ID}: $group->{Name}";
  }

  my $id = $dns->add_zone_group('Customers');
  $dns->create_zone('example.com', Group => $id);

  $dns->rename_zone_group($id, 'Former customers');
  $dns->remove_zone_group($id);    # dies: the group has a zone in it

=head1 DESCRIPTION

The methods of L<SimpleDNSPlus> that deal with zone groups, which are how Simple DNS Plus
keeps zones together that belong together. They are part of that class: this is not a
class to make objects of, and its methods are called on a L<SimpleDNSPlus> object, as
above.

What L<SimpleDNSPlus/OPERATIONS> says of every operation applies to these. All of them
need Simple DNS Plus 5.1 or later: version 5.0 keeps a zone in a group, and has no request
about the groups themselves.

A zone group is a number and a name. The number is what a zone has for its group, as the
C<Group> of L<SimpleDNSPlus::Operations::Zones/zone>, and it is what these methods take.
0 is not a group: it is what a zone in no group has for one.

No server has two groups with the same name, and a name is the same one whatever the case
of its letters: with a group called C<Customers> there can be no C<CUSTOMERS>. A name is
otherwise kept as it is written, with its upper and lower case, its letters outside ASCII
and any spaces around it.

=head1 OPERATIONS

=head2 zone_groups

  my @groups = $dns->zone_groups;

The zone groups of the server, each as a hash reference:

  { ID => 5, Name => 'Customers' }

=head2 add_zone_group

  my $id = $dns->add_zone_group('Customers');

Adds a zone group with a name, and returns its number.

Through the API v. 1 it is the server that chooses the number, and it does not use again
the number of a group that was removed. Through the API v. 2 it is this module, which
takes one more than the highest number there is. So the number of a new group is not to
be guessed: use the one that is returned.

Dies with a L<SimpleDNSPlus::Error::Invalid> that names C<name> for a name that another
group has, with nothing sent.

=head2 rename_zone_group

  $dns->rename_zone_group($id, 'Former customers');

Gives a zone group another name. The group keeps its number, so its zones stay in it.

Dies with a L<SimpleDNSPlus::Error::Invalid> that names C<id> when there is no group with
that number, or one that names C<name> for a name that another group has. In both cases
nothing is sent. The name the group already has is not an error, and nothing is sent for
it either. That name in another case is a new name.

=head2 remove_zone_group

  $dns->remove_zone_group($id);

Removes a zone group that has no zones in it.

Dies with a L<SimpleDNSPlus::Error::Invalid> that names C<id> when there is no group with
that number, or when the group has zones, with nothing sent. Delete those zones first, or
move them out with L<SimpleDNSPlus::Operations::Zones/update_zone>: a C<Group> of 0 puts a
zone in no group.

This is stricter than the server on purpose. Left to itself, the API v. 1 removes a group
that has zones together with those zones, without saying so, while the API v. 2 refuses.
The module looks for zones first and refuses on every version.

=head1 WHAT A CHANGE SENDS

Each of the three changes first reads the groups of the server, and C<remove_zone_group>
also asks for the zones of the group. That is how the same mistake gets the same error
through both APIs, which do not agree on what they refuse, and how a group with zones is
kept from being removed.

Through the API v. 1 the change is then one command for the one group. Through the API
v. 2 there is a single request for zone groups, which replaces them all: the module sends
back the groups it has just read with the change made, and with anything else that a
server says of a group left as it came.

So a change is not atomic on either API. Something else that changes the zone groups of
the same server between the reading and the writing can have its change undone through
the API v. 2, and a zone that is put in a group at that moment can be removed with it
through the API v. 1. Do not change the groups of one server from two places at once.

Through the API v. 1, looking for the zones of a group means reading the whole list of
zones, which takes a while on a server with many thousands.

=head1 WHAT THE MODULE REFUSES

The number 0 is refused by C<rename_zone_group> and C<remove_zone_group> before anything
is sent, and not only because it is no group. Simple DNS Plus 5.2 and 5.3 answer a
request to remove the group 0 by B<deleting every zone that is in no group>, which on
most servers is every zone there is. It was not tried on 5.1. Anyone who sends that
request without this module, with L<SimpleDNSPlus/request>, should know it.

A name that is empty or blank, or that has control characters in it, is refused as well.

=head1 ERRORS

Besides the errors of every operation, which L<SimpleDNSPlus/ERRORS> describes,
C<add_zone_group> dies with a L<SimpleDNSPlus::Error::Parse> when a server answers the
request for a new group with something that is not its number, which no version was seen
to do. The group may have been added all the same: L</zone_groups> tells.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
