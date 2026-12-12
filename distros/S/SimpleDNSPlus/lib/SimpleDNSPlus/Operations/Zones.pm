package SimpleDNSPlus::Operations::Zones;

use 5.014;
use strict;
use warnings;

use JSON::PP ();
use POSIX    ();

use SimpleDNSPlus::Arguments;
use SimpleDNSPlus::Error::Parse;
use SimpleDNSPlus::Operations;

our $VERSION = '4.00';

SimpleDNSPlus::Operations->declare(
  create_zone  => { v1 => '5.0', v2 => '8.0' },
  delete_zone  => { v1 => '5.0', v2 => '8.0' },
  resume_zone  => { v1 => '5.2', v2 => '8.0' },
  suspend_zone => { v1 => '5.2', v2 => '8.0' },
  update_zone  => { v1 => '5.0', v2 => '8.0' },
  zone         => { v1 => '5.0', v2 => '8.0' },
  zone_state   => { v1 => '5.2', v2 => '8.0' },
  zones        => { v1 => '5.0', v2 => '8.0' },
);

my $CHECK = 'SimpleDNSPlus::Arguments';

# The version that brought the status of one zone, suspending and the list of zone groups.
my $FIRST_WITH_STATUS = '5.2';
my $NEEDS_STATUS      = "Simple DNS Plus $FIRST_WITH_STATUS";
my $NEEDS_V2          = 'the HTTP API v. 2 of Simple DNS Plus 8.0';

my %IS_ZONE_FILTER = map { $_ => 1 } qw(type group suspended account);
my %TYPE_NAME      = (primary => 'Primary', secondary => 'Secondary');

# The settings of a zone, and what makes each one right.
my %CHECKED_SETTING = (
  Type       => \&_type_name,
  Group      => sub { return $CHECK->number(Group => $_[0], 'the number of a zone group') },
  PrimaryIP  => sub { return $CHECK->address(PrimaryIP => $_[0]) },
  Suspended  => sub { return $_[0] ? 1 : 0 },
  DefaultTTL => sub { return $CHECK->number(DefaultTTL => $_[0], 'a number of seconds') },
);

# How each setting is written in the JSON of the API v. 2: one sent as text where the
# server wants a number or a truth value is refused.
my %JSON_SETTING = (
  Group      => sub { return 0 + $_[0] },
  Suspended  => sub { return $_[0] ? JSON::PP::true : JSON::PP::false },
  DefaultTTL => sub { return 0 + $_[0] },
);

# The zone that the API v. 2 makes when it is given no data, which is what this module makes
# through the API v. 1 as well: these values, and the name of the server.
my $NEW_ZONE_TTL = 10_800;
my $NEW_ZONE_SOA = 'nobody.invalid. ( %s01 10800 3600 1209600 3600 )';

sub zones {
  my ($self, %filter) = @_;
  $CHECK->refuse_unknown(\%filter, \%IS_ZONE_FILTER);

  my ($type, $group) = @filter{qw(type group)};
  $CHECK->refuse('type', "'type' must be 'primary' or 'secondary': '$type'")
    if defined $type && !$TYPE_NAME{ lc $type };
  $CHECK->number(group => $group, 'the number of a zone group') if defined $group;
  $filter{type} = lc $type                                      if defined $type;

  return $self->_perform('zones', %filter);
}

sub zone {
  my ($self, $name) = @_;
  return $self->_perform('zone', $CHECK->zone_name($name));
}

sub zone_state {
  my ($self, $name) = @_;
  return $self->_perform('zone_state', $CHECK->zone_name($name));
}

sub create_zone {
  my ($self, $name, %settings) = @_;
  my $zone   = $CHECK->zone_name($name);
  my %wanted = (Type => 'Primary', _checked_settings(%settings));
  _check_primary_address(\%wanted);
  return $self->_perform('create_zone', $zone, %wanted);
}

# The type is the one setting that is not changed. The API v. 1 cannot, and through the
# API v. 2 a secondary zone that was turned into a primary one stopped the whole service of
# an 8.0: see "Requests that stop the server" in docs/api-by-version.md.
sub update_zone {
  my ($self, $name, %settings) = @_;
  my $zone = $CHECK->zone_name($name);
  $CHECK->refuse('Type',
    q{The 'Type' of a zone is not changed: delete the zone and create it again})
    if defined $settings{Type};
  my %changes = _checked_settings(%settings);
  $CHECK->refuse('settings', 'Which settings of the zone to change?') if !%changes;
  return $self->_perform('update_zone', $zone, %changes);
}

sub delete_zone {
  my ($self, $name) = @_;
  return $self->_perform('delete_zone', $CHECK->zone_name($name));
}

sub suspend_zone {
  my ($self, $name) = @_;
  return $self->_perform('suspend_zone', $CHECK->zone_name($name));
}

sub resume_zone {
  my ($self, $name) = @_;
  return $self->_perform('resume_zone', $CHECK->zone_name($name));
}

# A setting given as undef is one that was not given.
sub _checked_settings {
  my (%given) = @_;
  $CHECK->refuse_unknown(\%given, \%CHECKED_SETTING);
  my @names = grep { defined $given{$_} } sort keys %given;
  return map { $_ => $CHECKED_SETTING{$_}->($given{$_}) } @names;
}

sub _type_name {
  my ($type) = @_;
  my $name = ref $type ? undef : $TYPE_NAME{ lc $type };
  $CHECK->refuse('Type', "'Type' must be 'Primary' or 'Secondary': '$type'") if !defined $name;
  return $name;
}

# For the settings a zone would end up with.
sub _check_primary_address {
  my ($settings) = @_;
  my ($type, $address) = @{$settings}{qw(Type PrimaryIP)};
  $CHECK->refuse('PrimaryIP', q{A secondary zone needs 'PrimaryIP', the address of its primary})
    if $type eq 'Secondary' && !defined $address;
  $CHECK->refuse('PrimaryIP', q{'PrimaryIP' is for a secondary zone, and this one is primary})
    if $type eq 'Primary' && defined $address;
  return;
}

# Both APIs take a request to make a zone for one about a zone that is there, and carry it
# out on that zone: v. 2 replaces its settings and v. 1 its records.
sub _refuse_existing {
  my ($zone) = @_;
  return $CHECK->refuse('zone', "The zone '$zone' already exists");
}

#
# Through the API v. 1
#

# The XML list says everything about each zone, so it is asked for whole and filtered
# here: the server's own filters give names alone, or leave the group out of the answer.
sub _v1_zones {
  my ($self, %filter) = @_;
  $self->_refuse_unsupported('zones', 'account', $NEEDS_V2) if defined $filter{account};

  my @zones = map { { Name => $_->attribute('name'), _described($_) } } $self->_v1_zone_list;
  return grep { _is_wanted($_, \%filter) } @zones;
}

# "listtype" is the one spelling that gives XML on every version; 5.0 ignores "format".
sub _v1_zone_list {
  my ($self) = @_;
  return $self->_v1->xml('zonelist', listtype => 'xml')->children('zone');
}

# What the list and the status of a zone both say of it, in the words of the API v. 2.
sub _described {
  my ($element) = @_;

  # The list has "suspended" only on the zones that are.
  my $suspended = $element->attribute('suspended') // 'false';
  my %zone      = (
    Type      => $element->attribute('type'),
    Group     => 0 + $element->attribute('group'),
    Suspended => $suspended eq 'true' ? 1 : 0,
  );
  my $primary = $element->attribute('primaryIP');
  $zone{PrimaryIP} = $primary if defined $primary;
  return %zone;
}

sub _is_wanted {
  my ($zone, $filter) = @_;
  return 0 if defined $filter->{type}      && $zone->{Type} ne $filter->{type};
  return 0 if defined $filter->{group}     && $zone->{Group} != $filter->{group};
  return 0 if defined $filter->{suspended} && !$zone->{Suspended} != !$filter->{suspended};
  return 1;
}

sub _v1_zone {
  my ($self, $zone) = @_;
  my $element =
      $self->_server_has($FIRST_WITH_STATUS)
    ? $self->_v1->xml('zonestatus', zone => $zone)
    : $self->_v1_listed($zone);
  my %settings = _described($element);
  $settings{Type} = ucfirst $settings{Type};
  return \%settings;
}

# 5.0 has no command that tells about one zone, so the zone is looked for in the list.
sub _v1_listed {
  my ($self, $zone) = @_;
  my ($listed) = grep { lc $_->attribute('name') eq lc $zone } $self->_v1_zone_list;
  return $listed if $listed;

  # Asking for its records gets the error the server itself has for a zone it lacks.
  $self->_v1->ask('getzone', zone => $zone);
  return SimpleDNSPlus::Error::Parse->throw(
    message => "The server has a zone '$zone' and leaves it out of its list of zones");
}

sub _v1_zone_state {
  my ($self, $zone) = @_;
  my $status = $self->_v1->xml('zonestatus', zone => $zone);
  my %state  = (Serial => scalar _serial($status));

  # Only a secondary zone has these.
  my $expired = $status->attribute('expired');
  $state{Expired} = $expired eq 'true' ? 1 : 0 if defined $expired;
  my %refresh = (LastRefresh => 'lastRefresh', NextRefresh => 'nextRefresh');
  for my $name (sort keys %refresh) {
    my $time = $status->attribute($refresh{$name});
    $state{$name} = $time if defined $time;
  }
  return \%state;
}

# A secondary zone that was never transferred has no serial number. Where the API v. 2
# writes null, this one writes "-" from 6.0 on, and before that a zero for a zone that it
# says is not loaded.
sub _serial {
  my ($status) = @_;
  my $serial = $status->attribute('serial') // q{};
  return if $serial !~ /\A\d+\z/ || ($status->attribute('loaded') // 'true') ne 'true';
  return 0 + $serial;
}

sub _v1_create_zone {
  my ($self, $zone, %settings) = @_;
  $self->_v1_refuse_settings('create_zone', %settings);
  _refuse_existing($zone) if $self->_v1_has_zone($zone);
  $self->_v1_check_group($settings{Group});

  my @source =
    $settings{Type} eq 'Secondary'
    ? (masterip => $settings{PrimaryIP})
    : (data => $self->_v1_new_zone_file);
  $self->_v1->change('updatezone', zone => $zone, @source, zonegroup => $settings{Group});
  $self->_v1->change('suspendzone', zone => $zone) if $settings{Suspended};
  return;
}

# What only the other API, or a later version, can do with a zone. A zone that is not to be
# suspended is what a server that cannot suspend has anyway.
sub _v1_refuse_settings {
  my ($self, $operation, %settings) = @_;
  $self->_refuse_unsupported($operation, 'DefaultTTL', $NEEDS_V2) if defined $settings{DefaultTTL};
  $self->_refuse_unsupported($operation, 'Suspended',  $NEEDS_STATUS)
    if $settings{Suspended} && !$self->_server_has($FIRST_WITH_STATUS);
  return;
}

# This API puts a zone in the group it is told, one that is not there included, where the
# other one refuses. 5.0 cannot be asked which groups it has.
sub _v1_check_group {
  my ($self, $group) = @_;
  return if !$group || !$self->_server_has($FIRST_WITH_STATUS);
  $CHECK->refuse('Group', "There is no zone group $group")
    if !grep { $_->{ID} == $group } $self->zone_groups;
  return;
}

sub _v1_has_zone {
  my ($self, $zone) = @_;
  my $command = $self->_server_has($FIRST_WITH_STATUS) ? 'zonestatus' : 'getzone';
  return defined $self->_v1->look_up($command, zone => $zone) ? 1 : 0;
}

# This API makes a zone out of a zone file and has none of its own to start from.
sub _v1_new_zone_file {
  my ($self)   = @_;
  my ($server) = $self->_v1->ask('status')->text =~ /\ASimple DNS Plus [(]([^\s()]+)[)]/;
  SimpleDNSPlus::Error::Parse->throw(message => 'The status of the server does not say its name')
    if !defined $server;

  # The tests and the recordings they run on say which day it is.
  my $day   = defined $self->{today} ? $self->{today} : POSIX::strftime('%Y%m%d', localtime);
  my $soa   = sprintf $NEW_ZONE_SOA, $day;
  my @lines = ("\$TTL $NEW_ZONE_TTL", "\@ IN SOA $server. $soa", "\@ IN NS $server.");
  return join q{}, map { "$_\r\n" } @lines;
}

# The one command of this API that changes the group of a zone, or the address a secondary
# zone is transferred from, is the one that makes the zone: it is sent the whole zone again,
# its records when it is a primary one.
sub _v1_update_zone {
  my ($self, $zone, %changes) = @_;
  $self->_v1_refuse_settings('update_zone', %changes);
  my $current = $self->_v1_zone($zone);
  my %wanted  = (%{$current}, %changes);
  _check_primary_address(\%wanted);

  my $is_moved      = _differs($current, \%wanted, 'Group');
  my $is_sent_again = $is_moved || _differs($current, \%wanted, 'PrimaryIP');
  $self->_v1_check_group($wanted{Group}) if $is_moved;
  $self->_v1_send_again($zone, %wanted)  if $is_sent_again;

  # A zone that is sent again comes out of it resumed on some versions, and as it was on
  # others. The commands for the state it should have do no harm where it has it already.
  if ($wanted{Suspended}) {
    $self->_v1->change('suspendzone', zone => $zone) if $is_sent_again || !$current->{Suspended};
  }
  elsif ($current->{Suspended}) {
    $self->_v1->change('resumezone', zone => $zone);
  }
  return;
}

sub _differs {
  my ($current, $wanted, $setting) = @_;
  return ($current->{$setting} // q{}) ne ($wanted->{$setting} // q{});
}

# A secondary zone must be sent its group whenever it is sent its address: without it the
# server puts the zone in no group.
sub _v1_send_again {
  my ($self, $zone, %wanted) = @_;
  my @source =
    $wanted{Type} eq 'Secondary'
    ? (masterip => $wanted{PrimaryIP})
    : (data => $self->_v1_records_as_sent($zone));
  $self->_v1->change('updatezone', zone => $zone, @source, zonegroup => $wanted{Group});
  return;
}

# The file goes back as the server gave it, which keeps its serial number.
sub _v1_records_as_sent {
  my ($self, $zone) = @_;
  my $file = $self->_v1->ask('getzone', zone => $zone)->text;
  SimpleDNSPlus::Error::Parse->throw(message => "The server gave no records for the zone '$zone'")
    if $file !~ /\S/;
  return $file;
}

sub _v1_delete_zone {
  my ($self, $zone) = @_;
  $self->_v1->change('removezone', zone => $zone);
  return;
}

sub _v1_suspend_zone {
  my ($self, $zone) = @_;
  $self->_v1->change('suspendzone', zone => $zone);
  return;
}

sub _v1_resume_zone {
  my ($self, $zone) = @_;
  $self->_v1->change('resumezone', zone => $zone);
  return;
}

#
# Through the API v. 2
#

sub _v2_zones {
  my ($self, %filter) = @_;
  my %query = map { $_ => $filter{$_} } grep { defined $filter{$_} } qw(type group account);
  $query{suspended} = $filter{suspended} ? 'true' : 'false' if defined $filter{suspended};

  # The server leaves Suspended out of a zone that is not.
  my @zones = map { { Suspended => 0, %{$_} } } $self->_v2->list(['zones'], %query);
  return @zones;
}

# The server leaves out the settings that are as they are in a new zone.
sub _v2_zone {
  my ($self, $zone) = @_;
  return { Group => 0, Suspended => 0, %{ $self->_v2->object(['zones', $zone]) } };
}

sub _v2_zone_state {
  my ($self, $zone) = @_;
  return $self->_v2->object(['zones', $zone, 'state']);
}

sub _v2_create_zone {
  my ($self, $zone, %settings) = @_;
  _refuse_existing($zone) if defined $self->_v2->look_up(['zones', $zone]);
  $self->_v2->request(PUT => ['zones', $zone], json => { _as_json(%settings) });
  return;
}

# This API has one request for the settings of a zone, which replaces them all: a setting
# that is left out goes back to what it is in a new zone. So the ones the zone has are read
# first, and sent back with the changes, whatever a later server may have added to them.
sub _v2_update_zone {
  my ($self, $zone, %changes) = @_;
  my %wanted = (%{ $self->_v2->exact_object(['zones', $zone]) }, _as_json(%changes));
  _check_primary_address(\%wanted);
  $self->_v2->request(PUT => ['zones', $zone], json => \%wanted);
  return;
}

sub _as_json {
  my (%settings) = @_;
  return map { $_ => $JSON_SETTING{$_} ? $JSON_SETTING{$_}->($settings{$_}) : $settings{$_} }
    keys %settings;
}

sub _v2_delete_zone {
  my ($self, $zone) = @_;
  $self->_v2->request(DELETE => ['zones', $zone]);
  return;
}

sub _v2_suspend_zone {
  my ($self, $zone) = @_;
  $self->_v2->request(POST => ['zones', $zone, 'suspend']);
  return;
}

sub _v2_resume_zone {
  my ($self, $zone) = @_;
  $self->_v2->request(POST => ['zones', $zone, 'resume']);
  return;
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Operations::Zones - The zones of a server: listing, making, changing, removing

=head1 SYNOPSIS

  use SimpleDNSPlus;

  my $dns = SimpleDNSPlus->new(url => 'http://dns.example.net:8053');

  $dns->create_zone('example.com');
  $dns->create_zone('example.org', Type => 'Secondary', PrimaryIP => '192.0.2.53');

  for my $zone ($dns->zones(type => 'primary')) {
    say $zone->{Name}, $zone->{Suspended} ? ' (suspended)' : q{};
  }

  my $settings = $dns->zone('example.com');          # { Type => 'Primary', Group => 0, ... }
  my $serial   = $dns->zone_state('example.com')->{Serial};

  $dns->update_zone('example.com', Group => 5);
  $dns->suspend_zone('example.com');
  $dns->resume_zone('example.com');
  $dns->delete_zone('example.com');

=head1 DESCRIPTION

The methods of L<SimpleDNSPlus> that deal with zones as a whole. They are part of that
class: this is not a class to make objects of, and its methods are called on a
L<SimpleDNSPlus> object, as above.

What L<SimpleDNSPlus/OPERATIONS> says of every operation applies to these: they work the
same on every server version that has them, and say how they fail in the same way.

The name of a zone is given without a dot at its end, though one is accepted. A name with
a space or a C</> in it is refused with a L<SimpleDNSPlus::Error::Invalid>, because a
server does not refuse it: the API v. 2 drops the characters it does not like and makes a
zone out of the rest.

=head2 The settings of a zone

They are those of the API v. 2, with its names:

=over

=item Type

C<Primary> or C<Secondary>. It is written like that in the settings of a zone, and in lower
case in the list that L</zones> gives, as the API does. Either is accepted here.

=item Group

The number of the zone group the zone is in, C<0> for none.

=item PrimaryIP

The address of the server a secondary zone is transferred from, IPv4 or IPv6. A primary
zone has none.

=item Suspended

C<1> for a suspended zone, C<0> for the others.

=item DefaultTTL

The number of seconds a record of the zone is given when it comes without one. Only the
API v. 2 has it, and only tells of it when it is not what the server itself uses.

=back

=head1 OPERATIONS

=head2 zones

  my @zones = $dns->zones;
  my @zones = $dns->zones(type => 'secondary', group => 5, suspended => 0);

The zones of the server, each as a hash reference:

  { Name => 'example.com', Type => 'primary', Suspended => 0 }

C<Name>, C<Type> (C<primary> or C<secondary>) and C<Suspended> (C<1> or C<0>) are always
there. The rest is what the server's own list says about a zone, which depends on its API:
through v. 2, C<IDN> for a zone whose name has characters outside ASCII (C<Name> is then
its C<xn--> form); through v. 1, C<Group>, the number of its zone group or C<0>, and
C<PrimaryIP> for a secondary zone.

Without arguments it is every zone. Each argument given leaves only the zones that match:

=over

=item type

C<primary> or C<secondary>.

=item group

The number of a zone group, or C<0> for the zones in none.

=item suspended

True for the suspended zones only, false for the others only.

=item account

The zones of an account. Only through the API v. 2: on an earlier server it is a
L<SimpleDNSPlus::Error::Unsupported>.

=back

Every version has this operation. Versions before 5.2 cannot suspend a zone, so none is.

=head2 zone

  my $settings = $dns->zone('example.com');

L</The settings of a zone>, as a hash reference:

  { Type => 'Secondary', Group => 0, Suspended => 0, PrimaryIP => '192.0.2.53' }

C<Type>, C<Group> and C<Suspended> are always there, C<PrimaryIP> for a secondary zone, and
C<DefaultTTL> when the server says it.

A zone the server does not have is a L<SimpleDNSPlus::Error::HTTP> with status 404.

Every version has this operation. Version 5.0 has no request for one zone, so there the
whole list of zones is read to answer it.

=head2 zone_state

  my $state = $dns->zone_state('example.com');

Where the data of a zone stands, as a hash reference. For a primary zone it is its serial
number:

  { Serial => 2026121001 }

A secondary zone also has C<Expired> (C<1> or C<0>), and C<LastRefresh> and C<NextRefresh>,
the times of its last and of its next transfer as the server writes them:

  {
    Serial      => undef,
    Expired     => 1,
    LastRefresh => '1970-01-01T00:00:00',
    NextRefresh => '2026-12-10T06:15:01.1890941',
  }

C<Serial> is C<undef> for a secondary zone that was never transferred, and the times are
then whatever each version uses for "never".

Simple DNS Plus 5.2 and later.

=head2 create_zone

  $dns->create_zone('example.com');
  $dns->create_zone('example.com', Group => 5, Suspended => 1);
  $dns->create_zone('example.org', Type => 'Secondary', PrimaryIP => '192.0.2.53');

Makes a zone, with L</The settings of a zone> that are given. Without a C<Type> it is a
primary zone, and a secondary one needs its C<PrimaryIP>.

A new primary zone has the two records the server gives it: a C<SOA> and an C<NS> record,
both naming the server itself. L<SimpleDNSPlus::Operations::ZoneFiles> and
L<SimpleDNSPlus::Operations::Records> are what puts the others in.

For a zone that is there already it dies with a L<SimpleDNSPlus::Error::Invalid>, and the
zone is left alone. The server would not refuse: it takes the request for one about the
existing zone and replaces its settings or its records, so the module asks first. Between
that question and the request there is a moment in which someone else can make the same
zone.

Through the API v. 1:

=over

=item *

The API has no request that makes an empty zone, so the module sends the zone the API v. 2
would have made: the same two records with the same values, the serial number being the
day, as C<YYYYMMDD01>, on the clock of the computer this runs on.

=item *

C<DefaultTTL> is a L<SimpleDNSPlus::Error::Unsupported>, and so is a true C<Suspended> on a
server before 5.2. Nothing is made then.

=item *

A zone that is made suspended is made first and suspended next, in two requests.

=item *

The API puts a zone in any group it is told, one that does not exist included. The module
looks at the groups first and dies with a L<SimpleDNSPlus::Error::Invalid> for a C<Group>
that is not among them, where the API v. 2 itself refuses with a
L<SimpleDNSPlus::Error::HTTP>. Version 5.0 cannot be asked for its groups, so there the
number is sent as it is.

=back

=head2 update_zone

  $dns->update_zone('example.com', Group => 5);
  $dns->update_zone('example.org', PrimaryIP => '192.0.2.54', Suspended => 0);

Changes L</The settings of a zone> that are given, and leaves the others as they are.

All but one: C<Type> is a L<SimpleDNSPlus::Error::Invalid> here. A zone of the other type
is made by deleting the zone and creating it again. The API v. 1 has no way to change it,
and through the API v. 2 the request that turns a secondary zone into a primary one
stopped the whole service of an 8.0 server when it was tried, DNS included, so the module
never sends it.

The settings are read from the server first, because that is what both APIs need: v. 2
replaces all the settings at once, so the module sends back the ones the zone has along
with the changes.

Through the API v. 1:

=over

=item *

The group of a zone and the address of a secondary zone can only be set by the command
that makes a zone. To change the group of a primary zone, the module reads its records and
sends the zone again with them, in the new group. The records come back as they were, with
the same serial number. The group is checked first, as L</create_zone> does.

=item *

C<DefaultTTL> is a L<SimpleDNSPlus::Error::Unsupported>, and so is a true C<Suspended> on a
server before 5.2. Nothing is changed then.

=item *

Several settings are changed in several requests, one after the other. When one of them
fails, the ones before it stay done.

=back

=head2 delete_zone

  $dns->delete_zone('example.com');

Removes a zone and its records from the server. There is no way back.

=head2 suspend_zone

  $dns->suspend_zone('example.com');

Suspends a zone: the server keeps it and stops answering for it. Suspending a zone that is
suspended already is not an error.

Simple DNS Plus 5.2 and later.

=head2 resume_zone

  $dns->resume_zone('example.com');

Puts a suspended zone back to work. Resuming a zone that is not suspended is not an error.

Simple DNS Plus 5.2 and later.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
