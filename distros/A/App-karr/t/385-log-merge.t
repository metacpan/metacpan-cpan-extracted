#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c short_deadline );
require_git_c();
use TestKarr qw( run_karr );
use TestSandbox;
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use App::karr::Git;
use App::karr::Encoding qw( json_decode );

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{USERPROFILE} = $home;
local $ENV{GIT_CONFIG_NOSYSTEM} = 1;
local $ENV{KARR_ROLE} = 'agent';
my $logref = 'refs/karr/log/agent/same%40example.test';

sub cli {
  my ( $repo, @args ) = @_;
  return run_karr( $repo, '--dir', $repo, @args );
}

sub successful {
  my ( $repo, @args ) = @_;
  my $r = cli( $repo, @args );
  BAIL_OUT( join( ' ', @args ).': '.$r->{stderr} ) if $r->{exit};
  return $r;
}

sub build_fixture {
  my $work = path( tempdir( CLEANUP => 1 ) );
  my ( $a, $b, $remote ) = map { $work->child($_)->stringify } qw( a b remote.git );
  system( 'git', 'init', '-q', '--bare', $remote ) == 0 or BAIL_OUT('bare init');
  for my $repo ( $a, $b ) {
    system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('init');
    system( 'git', '-C', $repo, 'config', 'user.email', 'same@example.test' ) == 0 or BAIL_OUT('email');
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test' ) == 0 or BAIL_OUT('name');
    system( 'git', '-C', $repo, 'remote', 'add', 'origin', $remote ) == 0 or BAIL_OUT('remote');
  }
  successful( $a, 'init', '--name', 'Log' );
  successful( $a, 'create', 'First', '--status', 'todo' );
  successful( $a, 'create', 'Second', '--status', 'todo' );
  successful( $b, 'sync', '--pull' );
  return ( $a, $b, $remote );
}

# k402: built once, copied for each subtest; MSWin32 has no cp.
my $TEMPLATE;

sub fixture {
  return build_fixture() if $^O eq 'MSWin32';
  $TEMPLATE //= path( ( build_fixture() )[0] )->parent->stringify;
  my $work = path( tempdir( CLEANUP => 1 ) );
  system( 'cp', '-Rp', "$TEMPLATE/.", "$work" ) == 0 or BAIL_OUT('copy the fixture');
  my ( $a, $b, $remote ) = map { $work->child($_)->stringify } qw( a b remote.git );
  system( 'git', '-C', $_, 'remote', 'set-url', 'origin', $remote ) == 0 or BAIL_OUT('set-url')
    for $a, $b;
  return ( $a, $b, $remote );
}

sub entries {
  my ( $repo ) = @_;
  my $r = successful( $repo, 'log', '--json', '--last', '100' );
  my $data = eval { json_decode( $r->{stdout} ) };
  BAIL_OUT( 'invalid log JSON: '.$r->{stdout} ) unless ref $data eq 'ARRAY';
  return $data;
}

subtest 'offline and online edits survive repeated reconciliation' => sub {
  my ( $a, $b ) = fixture();
  successful( $a, 'edit', '1', '--title', 'FirstOffline', '--local-only' );
  successful( $b, 'edit', '2', '--title', 'OnlineFirst' );
  my $ga = App::karr::Git->new( dir => $a );
  my $gb = App::karr::Git->new( dir => $b );
  my ( $remote_oid ) = $gb->read_ref_with_oid($logref);
  my $r = successful( $a, 'sync', '--pull' );
  unlike( $r->{stderr}, qr/conflict/i, 'append conflict is merged, not parked' );
  my ( $mirror_oid ) = $ga->read_ref_with_oid('refs/karr-remote/origin/log/agent/same%40example.test');
  is( $mirror_oid, $remote_oid, 'mirror still records the remote version before publication' );
  successful( $a, 'sync', '--pull' );

  # A second remote append, after the first merge.
  successful( $b, 'edit', '2', '--title', 'SecondOnline' );
  my $second = successful( $a, 'sync', '--pull' );
  unlike( $second->{stderr}, qr/conflict/i, 'changed remote is merged again' );
  successful( $a, 'sync' );
  successful( $b, 'sync' );
  successful( $a, 'sync' );
  successful( $b, 'sync', '--pull' );
  for my $repo ( $a, $b ) {
    like( successful( $repo, 'show', '1' )->{stdout}, qr/FirstOffline/, 'offline edit retained' );
    like( successful( $repo, 'show', '2' )->{stdout}, qr/SecondOnline/, 'online edit retained' );
    my $all = entries($repo);
    is( scalar( grep { $_->{action} eq 'create' } @$all ), 2, 'two shared creates, not duplicated' );
    is( scalar( grep { $_->{action} eq 'edit' && $_->{task_id} == 1 } @$all ), 1, 'offline edit exactly once' );
    is( scalar( grep { $_->{action} eq 'edit' && $_->{task_id} == 2 } @$all ), 2, 'both remote edits appear once each' );
  }
};

subtest 'a rotated segment merges same-second events from different actors' => sub {
  my ( $a, $b ) = fixture();
  my $segment = $logref.'+000001';
  my $ga = App::karr::Git->new( dir => $a );
  my $gb = App::karr::Git->new( dir => $b );
  my $common = '{"ts":"2026-01-01T00:00:00Z","agent":"common","action":"edit","task_id":1}';
  my $left = '{"ts":"2026-01-01T00:00:01Z","agent":"left","action":"edit","task_id":1}';
  my $right = '{"ts":"2026-01-01T00:00:01Z","agent":"right","action":"edit","task_id":2}';
  $ga->write_ref( $segment, $common );
  successful( $a, 'sync' );
  successful( $b, 'sync', '--pull' );
  $ga->write_ref( $segment, $common."\n".$left );
  $gb->write_ref( $segment, $common."\n".$right );
  successful( $b, 'sync' );
  my $r = successful( $a, 'sync' );
  unlike( $r->{stderr}, qr/conflict/i, 'rotated append is merged' );
  successful( $b, 'sync' );
  successful( $a, 'sync' );
  for my $repo ( $a, $b ) {
    my $all = entries($repo);
    for my $actor ( qw( common left right ) ) {
      is( scalar( grep { ($_->{agent} || '') eq $actor } @$all ), 1, "$actor event appears once" );
    }
  }
};

subtest 'identical new events are not silently deduplicated' => sub {
  my ( $a, $b ) = fixture();
  my $ga = App::karr::Git->new( dir => $a );
  my $gb = App::karr::Git->new( dir => $b );
  my $base = $ga->read_ref($logref);
  my $event = '{"ts":"2026-01-01T00:00:01Z","agent":"same","action":"edit","task_id":1}';
  my $left = '{"ts":"2026-01-01T00:00:02Z","agent":"left","action":"edit","task_id":1}';
  my $right = '{"ts":"2026-01-01T00:00:03Z","agent":"right","action":"edit","task_id":2}';
  my $local = join "\n", $base, $event, $left;
  my $remote = join "\n", $base, $event, $right;
  $ga->write_ref( $logref, $local );
  $gb->write_ref( $logref, $remote );
  successful( $b, 'sync' );
  my $r = cli( $a, 'sync', '--pull' );
  my $live = $ga->read_ref($logref) // '';
  my $parked = $ga->read_ref('refs/karr-conflict/origin/log/agent/same%40example.test') // '';
  my @lines = split /\n/, $live;
  my $merged = !$r->{exit}
    && ( scalar grep { $_ eq $event } @lines ) == 2
    && ( scalar grep { $_ eq $left } @lines ) == 1
    && ( scalar grep { $_ eq $right } @lines ) == 1;
  my $protected = $r->{stderr} =~ /conflict|both changed/i && $parked eq $local && $live eq $remote;
  ok( $merged || $protected,
    'both indistinguishable events survive, or a reported conflict preserves the local log' )
    or diag( $r->{stderr}."\nlive: $live\nparked: $parked" );
  if ($merged) {
    successful( $a, 'sync' );
    successful( $b, 'sync' );
    my @published = split /\n/, ( $gb->read_ref($logref) // '' );
    is( scalar( grep { $_ eq $event } @published ), 2, 'both events survive publication' );
    is( scalar( grep { $_ eq $left } @published ), 1, 'local suffix survives once' );
    is( scalar( grep { $_ eq $right } @published ), 1, 'remote suffix survives once' );
  }
};

subtest 'a locked mirror cannot lose events on the next sync' => sub {
  my ( $a, $b, $remote_dir ) = fixture();
  my $ga = App::karr::Git->new( dir => $a );
  my $gb = App::karr::Git->new( dir => $b );
  my $origin = App::karr::Git->new( dir => $remote_dir );
  my $mirror = 'refs/karr-remote/origin/log/agent/same%40example.test';
  my $park = 'refs/karr-conflict/origin/log/agent/same%40example.test';
  my $base = $ga->read_ref($logref);
  my $left = '{"ts":"2026-01-01T00:00:01Z","agent":"locked-local","action":"edit","task_id":1}';
  my $right = '{"ts":"2026-01-01T00:00:02Z","agent":"locked-remote","action":"edit","task_id":2}';
  $ga->write_ref( $logref, $base."\n".$left );
  $gb->write_ref( $logref, $base."\n".$right );
  successful( $b, 'sync' );
  my ( $before ) = $ga->read_ref_with_oid($mirror);
  my $remote_before = $origin->read_ref($logref);
  my $lock = path($a)->child('.git')->child($mirror.'.lock');
  $lock->parent->mkpath;
  $lock->spew_utf8('');
  my $blocked;
  {
    # Nobody releases this lock: the wait for it can be short (k402).
    local $App::karr::Git::CAS_DEADLINE = short_deadline();
    $blocked = cli( $a, 'sync', '--pull' );
  }
  isnt( $blocked->{exit}, 0, 'locked mirror fails loudly' );
  like( $blocked->{stderr}, qr/mirror|lock/i, 'failure identifies the mirror or its lock' );
  my ( $after ) = $ga->read_ref_with_oid($mirror);
  is( $after, $before, 'failed mirror update did not advance it' );
  is( $origin->read_ref($logref), $remote_before, 'failed pull did not change the remote' );
  $lock->remove;
  my $retry = cli( $a, 'sync' );
  my $live = $ga->read_ref($logref) // '';
  my $parked = $ga->read_ref($park) // '';
  my $published = $origin->read_ref($logref) // '';
  my @local_lines = split /\n/, $live;
  my @remote_lines = split /\n/, $published;
  my $merged = !$retry->{exit}
    && ( scalar grep { $_ eq $left } @local_lines ) == 1
    && ( scalar grep { $_ eq $right } @local_lines ) == 1
    && ( scalar grep { $_ eq $left } @remote_lines ) == 1
    && ( scalar grep { $_ eq $right } @remote_lines ) == 1;
  my $safe = ( $retry->{exit} || $retry->{stderr} =~ /conflict|both changed/i )
    && ( $live =~ /\Q$left\E/ || $parked =~ /\Q$left\E/ )
    && ( scalar grep { $_ eq $left } @local_lines ) <= 1
    && ( scalar grep { $_ eq $right } @local_lines ) <= 1
    && ( scalar grep { $_ eq $left } @remote_lines ) <= 1
    && ( scalar grep { $_ eq $right } @remote_lines ) == 1;
  ok( $merged || $safe, 'retry merges each event once or stops safely with both versions recoverable' )
    or diag( $retry->{stderr}."\nlive: $live\nparked: $parked\nremote: $published" );
};

for my $case ( 'malformed', 'rewrite' ) {
  subtest "$case data retains conflict protection" => sub {
    my ( $a, $b ) = fixture();
    my $ga = App::karr::Git->new( dir => $a );
    my $gb = App::karr::Git->new( dir => $b );
    my $base = $ga->read_ref($logref);
    my $local = $case eq 'malformed' ? $base."\nnot-json" : '{"ts":"2026-01-01T00:00:00Z","agent":"replacement","action":"edit","task_id":1}';
    my $remote = $base."\n".'{"ts":"2026-01-01T00:00:01Z","agent":"remote","action":"edit","task_id":2}';
    $ga->write_ref( $logref, $local );
    $gb->write_ref( $logref, $remote );
    successful( $b, 'sync' );
    my $r = successful( $a, 'sync', '--pull' );
    like( $r->{stderr}, qr/conflict/i, 'ambiguity is reported' );
    is( $ga->read_ref($logref), $remote, 'remote version remains live' );
    is( $ga->read_ref('refs/karr-conflict/origin/log/agent/same%40example.test'), $local,
      'displaced local version remains recoverable' );
  };
}

done_testing;
