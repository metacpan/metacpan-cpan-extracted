use 5.014;
use warnings;
use utf8;

use lib 't/lib';

use JSON::PP ();
use Local::Replay;
use Test::More;

# Adding, renaming and removing zone groups, against what each server answered when the
# module itself did all of this to it. tools/lib/Capture/Module/ZoneGroups.pm made the
# recording, and this makes the same calls in the same order: a step added, removed or
# moved there has to be here too.

my $ZONE          = 'capture-module-ingroup.test';
my $NAME          = 'Capture module first';
my $SECOND_NAME   = 'Capture module second';
my $RENAMED       = 'Capture module renamed';
my $OTHER_LETTERS = 'Grupo de señales';
my $NO_SUCH_GROUP = 99_999;

# The day the recording says a new zone was made on, whatever day this runs.
my $DAY = '20260101';

# How each API is asked for the same things, and what it is sent for a change: the API
# v. 1 has a command for each one and is sent the change alone, and the API v. 2 has one
# request that replaces every group, so it is sent them all as they are to be.
my %WAY = (
  v1 => {
    file   => 54,
    detect => ['GET /v2/statistics'],
    list   => 'GET /zonegrouplist?format=xml',
    zones  => sub { return 'GET /zonelist?listtype=xml' },
    add    => 'POST /addzonegroup',
    rename => 'POST /renamezonegroup',
    remove => 'POST /removezonegroup',
    sent   => sub { return { Local::Replay::pairs($_[0]->content) } },
    wanted => sub { return $_[0] },
  },
  v2 => {
    file   => 55,
    detect => [],
    list   => 'GET /v2/zonegroups',
    zones  => sub { return "GET /v2/zones?group=$_[0]" },
    add    => 'PUT /v2/zonegroups',
    rename => 'PUT /v2/zonegroups',
    remove => 'PUT /v2/zonegroups',
    sent   => sub { return JSON::PP->new->utf8->decode($_[0]->content) },
    wanted => sub { return $_[1] },
  },
);

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

sub groups {
  my (%name_of) = @_;
  return [map { { ID => $_, Name => $name_of{$_} } } sort { $a <=> $b } keys %name_of];
}

# What was asked of the server since the last time this was called.
sub asked_since {
  my ($replay, $mark) = @_;
  my @requests = $replay->requests;
  my @new      = @requests[${$mark} .. $#requests];
  ${$mark} = @requests;
  return [map { $_->method . q{ } . $_->uri->path_query } @new];
}

# The last request has the change in the way of its API: $change for the one that is sent
# the change alone, $groups for the one that is sent every group.
sub is_sent {
  my ($with, $change, $groups, $what) = @_;
  my $way = $with->{way};
  is_deeply($way->{sent}->(($with->{replay}->requests)[-1]),
    $way->{wanted}->($change, $groups), $what);
  return;
}

sub is_refused {
  my ($with, $code, $argument, $message, $what) = @_;
  my $error = error_of($code);
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', $what);
  is($error->argument, $argument, "$what: names the argument");
  is($error->message,  $message,  "$what: says why");
  return;
}

sub groups_are_added {
  my ($with) = @_;
  my ($dns, $way, $asked) = @{$with}{qw(dns way asked)};

  is_deeply([$dns->zone_groups], [], 'a server with no zone groups');
  is_deeply($asked->(),          [@{ $way->{detect} }, $way->{list}], 'is asked for them');

  my $first = $dns->add_zone_group($NAME);
  like($first, qr/\A[1-9]\d*\z/, 'a zone group that is added has a number, which is returned');
  is_deeply($asked->(), [$way->{list}, $way->{add}], 'after a look at the groups there are');
  is_sent($with, { name => $NAME }, groups($first => $NAME), 'it is sent in the way of the API');

  my $other = $dns->add_zone_group($SECOND_NAME);
  cmp_ok($other, '>', $first, 'another one has a higher number');
  is_sent(
    $with,
    { name => $SECOND_NAME },
    groups($first => $NAME, $other => $SECOND_NAME),
    'and leaves the first as it was'
  );
  is_deeply(
    [$dns->zone_groups],
    groups($first => $NAME, $other => $SECOND_NAME),
    'the server has both'
  );

  $asked->();
  is_refused(
    $with, sub { $dns->add_zone_group(uc $NAME) },
    'name',
    "There is a zone group called '$NAME' already: $first",
    'a name that is taken, in other letters'
  );
  is_deeply($asked->(), [$way->{list}], 'is not sent after the look at the groups');
  return ($first, $other);
}

sub group_is_renamed {
  my ($with, $first, $other) = @_;
  my ($dns,  $way,   $asked) = @{$with}{qw(dns way asked)};

  is($dns->rename_zone_group($other, $RENAMED), undef, 'a zone group is renamed');
  is_deeply($asked->(), [$way->{list}, $way->{rename}], 'after a look at the groups there are');
  is_sent(
    $with,
    { id => $other, name => $RENAMED },
    groups($first => $NAME, $other => $RENAMED),
    'by its number'
  );

  is_refused(
    $with, sub { $dns->rename_zone_group($other, lc $NAME) },
    'name',
    "There is a zone group called '$NAME' already: $first",
    'the name of another group'
  );
  is_deeply($asked->(), [$way->{list}], 'is not sent');

  is($dns->rename_zone_group($other, $RENAMED), undef, 'the name the group has is fine');
  is_deeply($asked->(), [$way->{list}], 'and is not sent either, with nothing to change');

  is($dns->rename_zone_group($other, uc $RENAMED),
    undef, 'its name in other letters is a new name');
  is_deeply($asked->(), [$way->{list}, $way->{rename}], 'which is sent');

  is_refused(
    $with, sub { $dns->rename_zone_group($NO_SUCH_GROUP, $SECOND_NAME) },
    'id',
    "There is no zone group $NO_SUCH_GROUP",
    'a group that is not there'
  );
  is_deeply($asked->(), [$way->{list}], 'is found missing in the list, and nothing is sent');
  is_deeply(
    [$dns->zone_groups],
    groups($first => $NAME, $other => uc $RENAMED),
    'the server has the names as they were written'
  );
  return;
}

sub name_outside_ascii {
  my ($with, $first, $other) = @_;
  my ($dns,  $way,   $asked) = @{$with}{qw(dns way asked)};
  my %others = ($first => $NAME, $other => uc $RENAMED);

  my $third = $dns->add_zone_group($OTHER_LETTERS);
  is_sent(
    $with,
    { name => $OTHER_LETTERS },
    groups(%others, $third => $OTHER_LETTERS),
    'a name with letters outside ASCII is sent in UTF-8'
  );
  is_deeply(
    [$dns->zone_groups],
    groups(%others, $third => $OTHER_LETTERS),
    'and kept by the server'
  );

  $asked->();
  is($dns->remove_zone_group($third), undef, 'a zone group is removed');
  is_deeply(
    $asked->(),
    [$way->{list}, $way->{zones}->($third), $way->{remove}],
    'after a look at the groups, and one for zones in it'
  );
  is_sent($with, { id => $third }, groups(%others), 'by its number');
  return;
}

sub group_with_a_zone {
  my ($with, $first) = @_;
  my ($dns, $way, $asked) = @{$with}{qw(dns way asked)};

  $dns->create_zone($ZONE, Group => $first);
  $asked->();
  is_refused(
    $with, sub { $dns->remove_zone_group($first) },
    'id',
    "The zone group $first has zones in it (1): delete them or move them out of it first",
    'a group that has a zone'
  );
  is_deeply($asked->(), [$way->{list}, $way->{zones}->($first)], 'is not removed');
  is($dns->zone($ZONE)->{Group}, $first, 'so the zone is there, and in it');
  $dns->delete_zone($ZONE);
  return;
}

sub groups_are_removed {
  my ($with, $first, $other) = @_;
  my ($dns,  $way,   $asked) = @{$with}{qw(dns way asked)};

  $asked->();
  is($dns->remove_zone_group($first), undef, 'the group is removed once it has no zones');
  is_deeply($asked->(), [$way->{list}, $way->{zones}->($first), $way->{remove}], 'with a request');
  is_sent($with, { id => $first }, groups($other => uc $RENAMED), 'that leaves the other');

  is_refused(
    $with, sub { $dns->remove_zone_group($first) },
    'id',
    "There is no zone group $first",
    'the group, once it is removed'
  );
  is_deeply($asked->(), [$way->{list}], 'is not asked to be removed again');

  $dns->remove_zone_group($other);
  is_deeply([$dns->zone_groups], [], 'the server is left with no zone groups');
  return;
}

sub run {
  my ($name, $api) = @_;
  my $replay = Local::Replay->new(server => $name, group => "module-zone-groups-$api");
  my $mark   = 0;
  my %with   = (
    dns    => $replay->client(api => $api),
    replay => $replay,
    way    => $WAY{$api},
    asked  => sub { return asked_since($replay, \$mark) },
  );

  $with{dns}{today} = $DAY;
  my ($first, $other) = groups_are_added(\%with);
  group_is_renamed(\%with, $first, $other);
  name_outside_ascii(\%with, $first, $other);
  group_with_a_zone(\%with, $first);
  groups_are_removed(\%with, $first, $other);
  is_deeply([$replay->unanswered], [], 'every request was one the server was recorded answering');
  return;
}

# 5.0 has no zone groups, and 8.0 has both APIs and a recording of each.
for my $api (qw(v1 v2)) {
  my $recording = "$WAY{$api}{file}-module-zone-groups-$api.json";
  for my $name (grep { -e "t/fixtures/capture/$_/$recording" } Local::Replay->servers) {
    subtest "through the API $api of $name" => sub { run($name, $api) };
  }
}

done_testing;
