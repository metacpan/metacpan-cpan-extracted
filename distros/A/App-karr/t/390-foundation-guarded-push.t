#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use lib 't/lib';
# A t/lib helper before any App::karr module (k402): the guard and the
# retry-pause override only reach code compiled after them.
use TestGit qw( require_git_c );
require_git_c();

# Guarded pushes of refs/karr-foundation/ and interleaved writers.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV as it found it.

# =========================================================================
# 390-foundation-guarded-push.t
# =========================================================================
{
    package K402::T390;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestEnv;
use TestSandbox;
use TestKarr qw( run_karr run_foundation );
use TestClosures qw( require_native_transport );
use Config ();
use File::Temp ();
use Path::Tiny qw( path tempdir );
use Cwd qw( abs_path );
use IPC::Open3 qw( open3 );
use App::karr::Git;
use App::karr::Encoding qw( yaml_load );

my $root = abs_path('.');
my $work = tempdir( CLEANUP => 1 );
$ENV{HOME} = "$work/home";
$ENV{USERPROFILE} = $ENV{HOME} if $^O eq 'MSWin32';
path($ENV{HOME})->mkpath;
$ENV{GIT_CONFIG_NOSYSTEM} = 1;
$ENV{GIT_CONFIG_GLOBAL} = "$work/home/gitconfig";

sub run_cmd {
  my ( @cmd ) = @_;
  my $err = File::Temp->new;
  my $pid = open3( my $in, my $out, '>&'.fileno($err), @cmd );
  close $in;
  my $stdout = do { local $/; <$out> } // '';
  waitpid $pid, 0;
  my $exit = $? >> 8;
  seek $err, 0, 0 or die "seek stderr: $!";
  my $stderr = do { local $/; <$err> } // '';
  return { exit => $exit, out => $stdout, err => $stderr };
}

sub required {
  my ( $label, @cmd ) = @_;
  my $r = run_cmd(@cmd);
  BAIL_OUT( "$label failed: $r->{out} $r->{err}" ) if $r->{exit};
  return $r;
}

sub setup {
  my ( $name ) = @_;
  my $base = $work->child($name);
  $base->mkpath;
  my $remote = $base->child('origin.git');
  required( 'bare init', 'git', 'init', '-q', '--bare', "$remote" );
  for my $clone (qw( a b )) {
    my $dir = $base->child($clone);
    required( 'clone', 'git', 'clone', '-q', "$remote", "$dir" );
    required( 'identity', 'git', '-C', "$dir", 'config', 'user.email', "$clone\@example.test" );
    required( 'identity', 'git', '-C', "$dir", 'config', 'user.name', $clone );
    $base->child("$clone.yml")->spew_utf8("hub: $dir\ndirs:\n  - $dir\n");
  }
  my $target = $base->child('target');
  required( 'target init', 'git', 'init', '-q', "$target" );
  required( 'target identity', 'git', '-C', "$target", 'config', 'user.email', 'target@example.test' );
  required( 'target identity', 'git', '-C', "$target", 'config', 'user.name', 'target' );
  karr_ok( $base->child('a'), 'init', '--name', 'hub' );
  return ( $base, $remote );
}

# In-process (t/lib/TestKarr.pm): these are sequential calls on one clone.
sub karr {
  my ( $dir, @args ) = @_;
  my $r = run_karr( '.', '--dir', "$dir", @args );
  return { exit => $r->{exit}, out => $r->{stdout}, err => $r->{stderr} };
}
sub karr_ok {
  my ( $dir, @args ) = @_;
  my $r = karr( $dir, @args );
  BAIL_OUT( 'karr '.join(' ', @args)." failed: $r->{out} $r->{err}" ) if $r->{exit};
  return $r;
}
# In-process (t/lib/TestKarr.pm), except the run a second process races: that
# one gets its wrapper through PERL5OPT and needs a perl of its own (k402).
sub foundation {
  my ( $base, $clone, @args ) = @_;
  my $r = run_foundation( "$root", '--config', ''.$base->child("$clone.yml"), @args );
  return { exit => $r->{exit}, out => $r->{stdout}, err => $r->{stderr} };
}
sub foundation_process {
  my ( $base, $clone, @args ) = @_;
  return run_cmd( $^X, "-I$root/lib", "$root/bin/karr-foundation", '--config', ''.$base->child("$clone.yml"), @args );
}
sub foundation_ok {
  my ( $base, $clone, @args ) = @_;
  my $r = foundation( $base, $clone, @args );
  BAIL_OUT( 'foundation '.join(' ', @args)." failed: $r->{out} $r->{err}" ) if $r->{exit};
  return $r;
}
sub oid {
  my ( $repo, $ref ) = @_;
  my $r = run_cmd( 'git', '-C', "$repo", 'rev-parse', '--verify', $ref );
  return undef if $r->{exit};
  chomp $r->{out};
  return $r->{out};
}
sub payload {
  my ( $repo, $ref ) = @_;
  my $r = run_cmd( 'git', '-C', "$repo", 'show', "$ref:data" );
  return $r->{exit} ? undef : $r->{out};
}

subtest 'stale push cannot restore an old answer' => sub {
  my ( $base, $remote ) = setup('answer');
  my $a = $base->child('a');
  my $b = $base->child('b');
  my $ref = 'refs/karr-foundation/questions/1/answer';
  foundation_ok( $base, 'a', 'ask', 'Tea or coffee?', '--options', 'tea,coffee' );
  foundation_ok( $base, 'a', 'answer', '1', 'tea' );
  karr_ok( $b, 'sync', '--pull' );
  my $old = oid( $remote, $ref );
  foundation_ok( $base, 'a', 'answer', '1', 'coffee', '--force' );
  my $new = oid( $remote, $ref );
  isnt( $new, $old, 'fresh forced answer changes the remote OID' );
  is( yaml_load( payload( $remote, $ref ) )->{answer}, 'coffee', 'fresh force publishes coffee' );
  karr_ok( $b, 'sync', '--push' );
  is( oid( $remote, $ref ), $new, 'unchanged stale clone preserves answer OID' );
  is( yaml_load( payload( $remote, $ref ) )->{answer}, 'coffee', 'unchanged stale clone preserves coffee' );
};

subtest 'stale push cannot rerun a completed shell step' => sub {
  plan skip_all => 'karr-foundation cannot run agents on MSWin32' if $^O eq 'MSWin32';
  my ( $base, $remote ) = setup('chain');
  my $b = $base->child('b');
  my $target = $base->child('target');
  my $document = $base->child('chain.yml');
  $document->spew_utf8("steps:\n  - id: demo\n    kind: shell\n    repo: $target\n    command: echo ran >> demo-runs\n");
  foundation_ok( $base, 'a', 'plan', '--input', "$document" );
  karr_ok( $b, 'sync', '--pull' );
  my $ref = 'refs/karr-foundation/chain/step/demo';
  my $pending = oid( $remote, $ref );
  foundation_ok( $base, 'a', 'chain' );
  my $done = oid( $remote, $ref );
  isnt( $done, $pending, 'execution publishes a different step OID' );
  like( payload( $remote, $ref ), qr/done/, 'remote records completion' );
  karr_ok( $b, 'sync', '--push' );
  is( oid( $remote, $ref ), $done, 'stale push preserves completed step OID' );
  foundation_ok( $base, 'b', 'chain' );
  my $file = $target->child('demo-runs');
  my @runs = $file->exists ? $file->lines_utf8 : ();
  is( scalar @runs, 1, 'shell command actually executes once' );
};

subtest 'normal sync does not publish an unseen competing edit' => sub {
  my ( $base, $remote ) = setup('normal-sync');
  my $a = App::karr::Git->new( dir => ''.$base->child('a') );
  my $b = App::karr::Git->new( dir => ''.$base->child('b') );
  my $ref = 'refs/karr-foundation/log/normal-sync';
  $a->write_ref( $ref, 'initial' ) or BAIL_OUT('write sync fixture');
  karr_ok( $base->child('a'), 'sync' );
  karr_ok( $base->child('b'), 'sync' );
  $a->write_ref( $ref, 'published' ) or BAIL_OUT('write sync winner');
  $b->write_ref( $ref, 'stale edit' ) or BAIL_OUT('write stale sync edit');
  karr_ok( $base->child('a'), 'sync' );
  my $winner = oid( $remote, $ref );
  karr( $base->child('b'), 'sync' );
  is( oid( $remote, $ref ), $winner, 'normal sync keeps the published OID' );
  is( payload( $remote, $ref ), 'published', 'normal sync keeps the published payload' );
};

# Pause just before publication; the second real CLI runs in the same window.
# The wrapper forwards the push; the racing child cannot trigger it again.
my $hookdir = $work->child('hook');
$hookdir->mkpath;
$hookdir->child('FoundationRace.pm')->spew_utf8(<<'HOOK');
package FoundationRace;
use strict;
use warnings;
use App::karr::Git;
use TestShell ();
my $original = \&App::karr::Git::push_foundation;
my $fired;
{
  no warnings 'redefine';
  *App::karr::Git::push_foundation = sub {
    my ( $git ) = @_;
    if ( !$fired && $ENV{KARR_TEST_RACE_REF} ) {
      my $value = $git->read_ref( $ENV{KARR_TEST_RACE_REF} );
      if ( defined $value && $value =~ /$ENV{KARR_TEST_RACE_MATCH}/ ) {
        $fired = 1;
        local $ENV{KARR_TEST_RACE_REF};
        delete $ENV{KARR_TEST_RACE_REF};
        my $exit = system( $^X, '-I'.$ENV{KARR_TEST_ROOT}.'/lib',
          $ENV{KARR_TEST_ROOT}.'/bin/karr-foundation', '--config',
          $ENV{KARR_TEST_CONFIG}, split /\|/, $ENV{KARR_TEST_ARGS} );
        my $winning_oid = TestShell::capture( 'git', '-C', $ENV{KARR_TEST_REMOTE},
          'rev-parse', '--verify', $ENV{KARR_TEST_WIN_REF} );
        open my $oid_fh, '>', $ENV{KARR_TEST_WIN_OID} or die $!;
        print {$oid_fh} $winning_oid;
        close $oid_fh;
        open my $fh, '>', $ENV{KARR_TEST_RESULT} or die $!;
        print {$fh} $exit >> 8;
        close $fh;
      }
    }
    goto &$original;
  };
}
1;
HOOK

sub race_foundation {
  my ( $base, $ref, $match, $other, @outer ) = @_;
  local $ENV{PERL5LIB} = join $Config::Config{path_sep}, "$hookdir", $ENV{PERL5LIB};
  local $ENV{PERL5OPT} = $ENV{PERL5OPT}.' -MFoundationRace';
  local $ENV{KARR_TEST_ROOT} = $root;
  local $ENV{KARR_TEST_CONFIG} = ''.$base->child('b.yml');
  local $ENV{KARR_TEST_RESULT} = ''.$base->child('race-result');
  local $ENV{KARR_TEST_REMOTE} = ''.$base->child('origin.git');
  local $ENV{KARR_TEST_WIN_REF} = $ref;
  local $ENV{KARR_TEST_WIN_OID} = ''.$base->child('winning-oid');
  local $ENV{KARR_TEST_RACE_REF} = $ref;
  local $ENV{KARR_TEST_RACE_MATCH} = $match;
  local $ENV{KARR_TEST_ARGS} = join '|', @$other;
  my $result = foundation_process( $base, 'a', @outer );
  my $marker = $base->child('race-result');
  BAIL_OUT('racing command did not run') unless $marker->exists;
  is( $marker->slurp_utf8, '0', 'the competing CLI succeeded' );
  my $winning_oid = $base->child('winning-oid')->slurp_utf8;
  chomp $winning_oid;
  return ( $result, $winning_oid );
}

subtest 'competing answers cannot silently replace a published answer' => sub {
  my ( $base, $remote ) = setup('answer-race');
  foundation_ok( $base, 'a', 'ask', 'Tea or coffee?', '--options', 'tea,coffee' );
  karr_ok( $base->child('b'), 'sync', '--pull' );
  my $ref = 'refs/karr-foundation/questions/1/answer';
  my ( $result, $winning_oid ) = race_foundation( $base, $ref, 'answer:.*tea',
    [ 'answer', '1', 'coffee' ], 'answer', '1', 'tea' );
  isnt( $result->{exit}, 0, 'losing answer is not reported as success' );
  is( oid( $remote, $ref ), $winning_oid, 'the winning answer OID remains' );
  is( yaml_load( payload( $remote, $ref ) )->{answer}, 'coffee',
    'the first published answer remains on the remote' );
};

subtest 'competing step claims cannot both execute work' => sub {
  plan skip_all => 'karr-foundation cannot run agents on MSWin32' if $^O eq 'MSWin32';
  my ( $base, $remote ) = setup('claim-race');
  my $target = $base->child('target');
  my $document = $base->child('chain.yml');
  $document->spew_utf8("steps:\n  - id: demo\n    kind: shell\n    repo: $target\n    command: echo ran >> demo-runs\n");
  foundation_ok( $base, 'a', 'plan', '--input', "$document" );
  karr_ok( $base->child('b'), 'sync', '--pull' );
  my $ref = 'refs/karr-foundation/chain/step/demo';
  my ( $result, $winning_oid ) = race_foundation( $base, $ref, 'state:.*running', [ 'chain' ], 'chain' );
  is( oid( $remote, $ref ), $winning_oid, 'the completed winning step OID remains' );
  my $file = $target->child('demo-runs');
  my @runs = $file->exists ? $file->lines_utf8 : ();
  is( scalar @runs, 1, 'only the published claim runs the command' );
  is( yaml_load( payload( $remote, $ref ) )->{state}, 'done',
    'the winner remains completed on the remote' );
};

for my $transport (qw( default native )) {
  subtest "$transport guards competing fleet writes and tombstones" => sub {
    require_native_transport() if $transport eq 'native';
    local $ENV{KARR_NO_CLI_FALLBACK} = $transport eq 'native' ? 1 : 0;
    my ( $base, $remote ) = setup("transport-$transport");
    my $a = App::karr::Git->new( dir => ''.$base->child('a') );
    my $b = App::karr::Git->new( dir => ''.$base->child('b') );
    my $ref = 'refs/karr-foundation/log/contended';
    $a->write_ref( $ref, 'initial' ) or BAIL_OUT('write initial');
    if ( $transport eq 'native' ) {
      my $trace = $base->child('native.trace');
      local $ENV{GIT_TRACE} = "$trace";
      $a->push_foundation or BAIL_OUT('publish initial');
      my $trace_text = $trace->exists ? $trace->slurp_utf8 : '';
      unlike( $trace_text, qr/trace: built-in: git '?push'?\b/,
        'native-only push did not invoke git push CLI' );
    }
    else {
      $a->push_foundation or BAIL_OUT('publish initial');
    }
    $b->pull_foundation or BAIL_OUT('pull initial');
    $a->write_ref( $ref, 'winner' ) or BAIL_OUT('write winner');
    $b->write_ref( $ref, 'loser' ) or BAIL_OUT('write loser');
    $a->push_foundation or BAIL_OUT('publish winner');
    my $winning_oid = oid( $remote, $ref );
    ok( !$b->push_foundation, 'a stale competing update is reported' );
    is( oid( $remote, $ref ), $winning_oid, 'competing update leaves winner OID' );
    is( payload( $remote, $ref ), 'winner', 'competing update leaves winner payload' );

    ( $base, $remote ) = setup("create-$transport");
    $a = App::karr::Git->new( dir => ''.$base->child('a') );
    $b = App::karr::Git->new( dir => ''.$base->child('b') );
    my $created = 'refs/karr-foundation/log/created';
    $a->write_ref( $created, 'created by a' ) or BAIL_OUT('write creation a');
    $b->write_ref( $created, 'created by b' ) or BAIL_OUT('write creation b');
    $a->push_foundation or BAIL_OUT('publish creation a');
    my $created_oid = oid( $remote, $created );
    ok( !$b->push_foundation, 'a competing creation is reported' );
    is( oid( $remote, $created ), $created_oid, 'create-only guard preserves OID' );
    is( payload( $remote, $created ), 'created by a', 'create-only guard preserves payload' );

    ( $base, $remote ) = setup("delete-$transport");
    $a = App::karr::Git->new( dir => ''.$base->child('a') );
    $b = App::karr::Git->new( dir => ''.$base->child('b') );
    my $deleted = 'refs/karr-foundation/log/deleted';
    my $unrelated = 'refs/karr-foundation/log/unrelated';
    $a->write_ref( $unrelated, 'keep' ) or BAIL_OUT('write unrelated ref');
    $a->write_ref( $deleted, 'before' ) or BAIL_OUT('write deletion fixture');
    $a->push_foundation or BAIL_OUT('publish deletion fixture');
    $b->pull_foundation or BAIL_OUT('pull deletion fixture');
    $a->write_ref( $deleted, 'changed before delete' ) or BAIL_OUT('write changed ref');
    $b->delete_ref($deleted) or BAIL_OUT('delete stale ref');
    $a->push_foundation or BAIL_OUT('publish changed ref');
    my $changed_oid = oid( $remote, $deleted );
    ok( !$b->push_foundation, 'stale deletion is reported' );
    is( oid( $remote, $deleted ), $changed_oid, 'stale tombstone cannot delete changed ref' );
    is( payload( $remote, $deleted ), 'changed before delete', 'changed payload survives deletion race' );
    ok( scalar( $b->list_refs('refs/karr-local/foundation-deleted/') ), 'rejected tombstone is retained' );
    my $fresh = 'refs/karr-foundation/log/fresh';
    $a->write_ref( $fresh, 'remove' ) or BAIL_OUT('write fresh deletion');
    $a->push_foundation or BAIL_OUT('publish fresh deletion fixture');
    $a->delete_ref($fresh) or BAIL_OUT('fresh delete');
    ok( $a->push_foundation, 'fresh deletion publishes' );
    ok( !defined oid( $remote, $fresh ), 'fresh deletion reaches remote' );
    is( scalar( $a->list_refs('refs/karr-local/foundation-deleted/') ), 0, 'accepted tombstone clears' );
    is( payload( $remote, $unrelated ), 'keep', 'unrelated remote ref survives deletion' );
  };
}

subtest 'non-atomic partial fleet push mirrors only accepted refs' => sub {
  plan skip_all => 'requires a POSIX executable receive hook' if $^O eq 'MSWin32';
  my ( $base, $remote ) = setup('partial');
  my $dir = $base->child('a');
  my $git = App::karr::Git->new( dir => "$dir" );
  my $rootref = 'refs/karr-foundation/log/';
  my $mirror = 'refs/karr-local/foundation-remote/origin/log/';
  my $tombs = 'refs/karr-local/foundation-deleted/log/';
  for my $name (qw( good bad delok delbad )) {
    $git->write_ref( $rootref.$name, "old $name" ) or BAIL_OUT('write partial fixture');
  }
  $git->push_foundation or BAIL_OUT('publish partial fixture');
  my $bad_before = oid( $remote, $rootref.'bad' );
  my $delbad_before = oid( $remote, $rootref.'delbad' );
  required( 'disable atomic', 'git', '-C', "$remote", 'config', 'receive.advertiseAtomic', 'false' );
  my $hook = $remote->child('hooks/update');
  $hook->spew_raw(<<'HOOK');
#!/bin/sh
case "$1" in
  refs/karr-foundation/log/bad|refs/karr-foundation/log/delbad) exit 1 ;;
esac
exit 0
HOOK
  chmod 0755, "$hook" or BAIL_OUT('chmod update hook');
  $git->write_ref( $rootref.'good', 'new good' ) or BAIL_OUT('write good');
  $git->write_ref( $rootref.'bad', 'new bad' ) or BAIL_OUT('write bad');
  $git->delete_ref( $rootref.'delok' ) or BAIL_OUT('delete delok');
  $git->delete_ref( $rootref.'delbad' ) or BAIL_OUT('delete delbad');
  my $trace = $base->child('git.trace');
  local $ENV{GIT_TRACE} = "$trace";
  local $ENV{KARR_NO_CLI_FALLBACK} = 0;
  ok( !$git->push_foundation, 'a partially refused push reports failure' );
  my $trace_text = $trace->exists ? $trace->slurp_utf8 : '';
  like( $trace_text, qr/trace: built-in: git '?push'?\b/, 'default guarded push actually used git CLI' );
  my $good = oid( $dir, $rootref.'good' );
  is( oid( $remote, $rootref.'good' ), $good, 'accepted update reached remote' );
  is( oid( $dir, $mirror.'good' ), $good, 'accepted update is mirrored' );
  is( oid( $remote, $rootref.'bad' ), $bad_before, 'refused update did not land' );
  is( oid( $dir, $mirror.'bad' ), $bad_before, 'refused update is not mirrored' );
  ok( !defined oid( $remote, $rootref.'delok' ), 'accepted deletion reached remote' );
  ok( !defined oid( $dir, $mirror.'delok' ), 'accepted deletion clears mirror' );
  ok( !defined oid( $dir, $tombs.'delok' ), 'accepted deletion clears tombstone' );
  is( oid( $remote, $rootref.'delbad' ), $delbad_before, 'refused deletion did not land' );
  is( oid( $dir, $mirror.'delbad' ), $delbad_before, 'refused deletion retains mirror' );
  ok( defined oid( $dir, $tombs.'delbad' ), 'refused deletion retains tombstone' );
  unlink "$hook" or BAIL_OUT('remove test hook');
  ok( $git->push_foundation, 'retry publishes only previously refused work' );
  is( oid( $remote, $rootref.'bad' ), oid( $dir, $rootref.'bad' ), 'retry publishes refused update' );
  ok( !defined oid( $remote, $rootref.'delbad' ), 'retry publishes refused deletion' );
};
}

# =========================================================================
# 390-hub-interleaving.t
# =========================================================================
{
    package K402::T390b;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c short_deadline );
use TestEnv;
use TestSandbox;
use TestClosures qw( require_native_transport );
use TestCapture qw( capture_stdout );
use TestShell ();
use Path::Tiny qw( path tempdir );
use Cwd qw( abs_path );
use App::karr::Git;
use App::karr::Encoding qw( yaml_dump yaml_load );
use App::karr::Foundation;
use App::karr::Foundation::ChainStore;

my $root = abs_path('.');
my $work = tempdir( CLEANUP => 1 );
$ENV{HOME} = ''.$work->child('home');
$ENV{USERPROFILE} = $ENV{HOME} if $^O eq 'MSWin32';
path($ENV{HOME})->mkpath;
$ENV{GIT_CONFIG_NOSYSTEM} = 1;
$ENV{GIT_CONFIG_GLOBAL} = ''.$work->child('home/gitconfig');

sub command_ok {
  my ( @cmd ) = @_;
  system(@cmd) == 0 or BAIL_OUT('fixture command failed: '.join(' ', @cmd));
  return;
}

sub scene {
  my ( $name ) = @_;
  my $base = $work->child($name);
  $base->mkpath;
  my $remote = $base->child('origin.git');
  command_ok( 'git', 'init', '-q', '--bare', "$remote" );
  for my $name (qw( a b )) {
    my $repo = $base->child($name);
    command_ok( 'git', 'clone', '-q', "$remote", "$repo" );
    command_ok( 'git', '-C', "$repo", 'config', 'user.name', $name );
    command_ok( 'git', '-C', "$repo", 'config', 'user.email', $name.'@example.test' );
  }
  my $target = $base->child('target');
  command_ok( 'git', 'init', '-q', "$target" );
  command_ok( 'git', '-C', "$target", 'config', 'user.name', 'target' );
  command_ok( 'git', '-C', "$target", 'config', 'user.email', 'target@example.test' );
  return ( $base->child('a'), $base->child('b'), $remote, $target );
}

sub git_for {
  my ( $dir ) = @_;
  return App::karr::Git->new( dir => "$dir" );
}

sub store_for {
  my ( $dir ) = @_;
  return App::karr::Foundation::ChainStore->new(
    git => git_for($dir), auto_prune => 0,
  );
}

sub remote_oid {
  my ( $remote, $ref ) = @_;
  my $oid = TestShell::capture( 'git', '-C', "$remote", 'rev-parse', '--verify', $ref );
  BAIL_OUT("cannot read remote ref $ref") if $?;
  chomp $oid;
  return $oid;
}

sub run_chain {
  my ( $hub ) = @_;
  my $f = App::karr::Foundation->new( _config_data => { hub => "$hub" } );
  my ( $out, $exit );
  capture_stdout( sub { $exit = $f->run('chain') }, \$out, 1 );
  return ( $out, $exit );
}

sub no_planner_events {
  my ( $hub ) = @_;
  my $store = store_for($hub);
  my @events = map { $store->run_entries($_) } $store->run_ids;
  return !grep { ( $_->{event} // '' ) eq 'planner' } @events;
}

subtest 'a concurrent pull cannot turn an older snapshot into a new write' => sub {
  my ( $a, $b, $remote ) = scene('mirror-race');
  my $ref = 'refs/karr-foundation/questions/1/answer';
  my $git_a = git_for($a);
  my $git_b = git_for($b);
  $git_a->write_ref( $ref, yaml_dump( { answer => 'tea' } ) ) or BAIL_OUT('write tea');
  $git_a->push_foundation or BAIL_OUT('publish tea');
  $git_b->pull_foundation or BAIL_OUT('pull tea');

  # A separate process publishes coffee and pulls it into this same B clone
  # after B captured its local snapshot, but before B reads its mirror.
  my $other = <<'PERL';
use strict;
use warnings;
use App::karr::Git;
use App::karr::Encoding qw( yaml_dump );
my ( $a, $b, $ref ) = @ARGV;
my $ga = App::karr::Git->new( dir => $a );
$ga->write_ref( $ref, yaml_dump( { answer => 'coffee' } ) ) or die 'write coffee';
$ga->push_foundation or die 'publish coffee';
App::karr::Git->new( dir => $b )->pull_foundation or die 'pull coffee';
PERL
  my $original = \&App::karr::Git::ref_oids;
  my ( $fired, $coffee_oid );
  {
    no warnings 'redefine';
    local *App::karr::Git::ref_oids = sub {
      my ( $git, $prefix ) = @_;
      my $snapshot = $original->(@_);
      if ( !$fired && ''.$git->dir eq "$b" && $prefix eq 'refs/karr-foundation/' ) {
        $fired = 1;
        command_ok( $^X, '-I'.$root.'/lib', '-e', $other, "$a", "$b", $ref );
        $coffee_oid = remote_oid( $remote, $ref );
      }
      return $snapshot;
    };
    $git_b->push_foundation;
  }
  ok( $fired, 'interleaving happened after the local fleet snapshot' );
  ok( defined $coffee_oid, 'the other process published coffee' );
  is( remote_oid( $remote, $ref ), $coffee_oid, 'stale local snapshot did not rewind remote OID' );
  is( yaml_load( git_for($b)->read_ref($ref) )->{answer}, 'coffee',
    'the concurrent pull left coffee in B' );
  my $payload = TestShell::capture( 'git', '-C', "$remote", 'show', "$ref:data" );
  is( yaml_load($payload)->{answer}, 'coffee', 'the remote still contains coffee' );
};

for my $outcome (qw( completed replaced )) {
  subtest "an old ready list cannot mark a $outcome step stale" => sub {
    plan skip_all => 'karr-foundation cannot run agents on MSWin32' if $^O eq 'MSWin32';
    my ( $a, $b, $remote, $target ) = scene('stale-'.$outcome);
    my $store_a = store_for($a);
    $store_a->write_chain( [ {
      id => 'demo', kind => 'shell', repo => "$target",
      command => 'echo ran >> should-not-run', precheck => 'board_actionable == yes',
    } ] );
    $store_a->git->push_foundation or BAIL_OUT('publish pending chain');
    git_for($b)->pull_foundation or BAIL_OUT('pull pending chain');
    my $ref = 'refs/karr-foundation/chain/step/demo';
    my $original = \&App::karr::Foundation::ChainStore::ready_steps;
    my ( $fired, $winner_oid, $winner_chain );
    my ( $out, $exit );
    {
      no warnings 'redefine';
      local *App::karr::Foundation::ChainStore::ready_steps = sub {
        my ( $store ) = @_;
        my @ready = $original->(@_);
        if ( !$fired && @ready && ''.$store->git->dir eq "$b" ) {
          $fired = 1;
          if ( $outcome eq 'completed' ) {
            $store_a->update_step( 'demo', sub {
              my ( $step ) = @_;
              $step->{state} = 'done';
              $step->{result} = { detail => 'completed elsewhere' };
              return $step;
            } ) or BAIL_OUT('complete other step');
          }
          else {
            $store_a->write_chain( [ {
              id => 'demo', kind => 'shell', repo => ''.$target->child('not-here'),
              command => 'echo not-run',
            } ] );
          }
          $winner_chain = $store_a->step('demo')->{chain};
          $store_a->git->push_foundation or BAIL_OUT('publish competing change');
          $winner_oid = remote_oid( $remote, $ref );
          git_for($b)->pull_foundation or BAIL_OUT('pull competing change');
        }
        return @ready;
      };
      ( $out, $exit ) = run_chain($b);
    }
    ok( $fired, 'competing change arrived after the old ready list was read' );
    is( remote_oid( $remote, $ref ), $winner_oid, 'the competing step OID stays on remote' );
    my $step = store_for($b)->step('demo');
    is( $step->{chain}, $winner_chain, 'the competing chain identity remains' );
    is( $step->{state}, $outcome eq 'completed' ? 'done' : 'pending',
      'the competing step is not marked stale' );
    ok( no_planner_events($b), 'the obsolete decision did not request a planner in the run log' );
    unlike( $out, qr/the planner is wanted/, 'the tick did not request a planner' );
    ok( !$target->child('should-not-run')->exists, 'the old step did not run' );
  };
}

subtest 'a stale atomic claim with a failed pull is released locally' => sub {
  plan skip_all => 'karr-foundation cannot run agents on MSWin32' if $^O eq 'MSWin32';
  require_native_transport();
  local $ENV{KARR_NO_CLI_FALLBACK} = 1;
  my ( $a, $b, $remote, $target ) = scene('stale-claim-pull-fails');
  my $store = store_for($a);
  my $answer = 'refs/karr-foundation/questions/1/answer';
  my $step_ref = 'refs/karr-foundation/chain/step/demo';
  $store->write_chain( [ {
    id => 'demo', kind => 'shell', repo => "$target", command => 'echo ran >> runs',
  } ] );
  $store->git->write_ref( $answer, yaml_dump( { answer => 'tea' } ) ) or BAIL_OUT('write answer');
  $store->git->push_foundation or BAIL_OUT('publish chain and answer');
  git_for($b)->pull_foundation or BAIL_OUT('pull chain and answer');
  my $pending_oid = remote_oid( $remote, $step_ref );
  my $lock = $b->child('.git/refs/karr-foundation/questions/1/answer.lock');
  my $original_log = \&App::karr::Foundation::ChainStore::log_run;
  my $original_push = \&App::karr::Git::push_foundation;
  my ( $fired, $failed_push, @stale, $coffee_oid, $error );
  {
    no warnings 'redefine';
    local *App::karr::Foundation::ChainStore::log_run = sub {
      my ( $chain_store, $run, %entry ) = @_;
      if ( !$fired && ''.$chain_store->git->dir eq "$b"
        && ( $entry{event} // '' ) eq 'step' && ( $entry{state} // '' ) eq 'running' ) {
        $fired = 1;
        my $other = git_for($a);
        $other->write_ref( $answer, yaml_dump( { answer => 'coffee' } ) ) or BAIL_OUT('write coffee');
        $original_push->( $other, 'origin' ) or BAIL_OUT('publish coffee');
        $coffee_oid = remote_oid( $remote, $answer );
        git_for($b)->write_ref( $answer, yaml_dump( { answer => 'milk' } ) )
          or BAIL_OUT('write competing answer');
        $lock->parent->mkpath;
        $lock->spew_utf8('busy');
      }
      return $original_log->(@_);
    };
    local *App::karr::Git::push_foundation = sub {
      my ( $git ) = @_;
      my $ok = $original_push->(@_);
      if ( $fired && ''.$git->dir eq "$b" && !defined $failed_push ) {
        $failed_push = !$ok;
        @stale = @{ $git->push_stale };
      }
      return $ok;
    };
    # The lock planted above is never released: the pull's refusal is the
    # outcome, so do not retry it for the full deadline.
    local $App::karr::Git::CAS_DEADLINE = short_deadline();
    eval { run_chain($b); 1 } or $error = $@;
  }
  unlink "$lock" if $lock->exists;
  ok( $fired, 'the competing answer and lock appeared after the step claim' );
  ok( $failed_push, 'the atomic claim push was rejected' );
  ok( scalar grep( { $_ eq $answer } @stale ), 'the answer ref was stale' );
  like( $error // '', qr/(?:Cannot refresh|could not apply|refusing to execute)/i,
    'the stale pull failure stopped the tick' );
  is( remote_oid( $remote, $answer ), $coffee_oid, 'the competing answer remains on the remote' );
  is( remote_oid( $remote, $step_ref ), $pending_oid, 'the atomic push did not publish the claim' );
  is( store_for($b)->step('demo')->{state}, 'pending', 'the unpublished local claim returns to pending' );
  ok( !$target->child('runs')->exists, 'no shell work started' );
};

for my $timing (qw( before-push before-running-log before-running-log-reject )) {
  subtest "a same-clone claim published $timing still runs once" => sub {
    plan skip_all => 'karr-foundation cannot run agents on MSWin32' if $^O eq 'MSWin32';
    my $reject_log = $timing eq 'before-running-log-reject';
    local $ENV{KARR_NO_CLI_FALLBACK} = 0 if $reject_log;
    my $before_log = $timing ne 'before-push';
    my ( $a, $b, $remote, $target ) = scene('own-claim-'.$timing);
    my $store = store_for($a);
    $store->write_chain( [ {
      id => 'demo', kind => 'shell', repo => "$target", command => 'echo ran >> runs',
    } ] );
    $store->git->push_foundation or BAIL_OUT('publish chain');
    git_for($b)->pull_foundation or BAIL_OUT('pull chain');
    my $ref = 'refs/karr-foundation/chain/step/demo';
    my $original_push = \&App::karr::Git::push_foundation;
    my $original_pull = \&App::karr::Git::pull_foundation;
    my $original_log = \&App::karr::Foundation::ChainStore::log_run;
    my $hook = $remote->child('hooks/update');
    my ( $executor_push_ok, $fresh_before_work );
    my ( $fired, $published, $run_id, $claim_oid, $claim_run, $claim_state );
    my ( $log_before, $log_after, $running_log, $out, $exit );
    my $publish_claim = sub {
      my $step = store_for($b)->step('demo');
      return unless $step && ( $step->{state} // '' ) eq 'running';
      $fired = 1;
      $run_id = $step->{result}{run} if ref $step->{result} eq 'HASH';
      $published = $original_push->( git_for($b), 'origin' );
      $claim_oid = remote_oid( $remote, $ref );
      my $payload = TestShell::capture( 'git', '-C', "$remote", 'show', "$ref:data" );
      my $remote_claim = yaml_load($payload);
      $claim_state = $remote_claim->{state};
      $claim_run = $remote_claim->{result}{run}
        if ref $remote_claim->{result} eq 'HASH';
      $log_before = remote_oid( $remote, 'refs/karr-foundation/log/'.$run_id )
        if $before_log && defined $run_id;
      if ( $reject_log ) {
        $hook->spew_raw(<<'HOOK');
#!/bin/sh
case "$1" in refs/karr-foundation/log/*) exit 1 ;; esac
exit 0
HOOK
        chmod 0755, "$hook" or BAIL_OUT('chmod update hook');
      }
    };
    {
      no warnings 'redefine';
      local *App::karr::Foundation::ChainStore::log_run = sub {
        my ( $chain_store, $run, %entry ) = @_;
        if ( $before_log && !$fired
          && ''.$chain_store->git->dir eq "$b"
          && ( $entry{event} // '' ) eq 'step' && ( $entry{state} // '' ) eq 'running' ) {
          $publish_claim->();
        }
        return $original_log->(@_);
      };
      local *App::karr::Git::push_foundation = sub {
        my ( $git ) = @_;
        $publish_claim->() if $timing eq 'before-push' && !$fired && ''.$git->dir eq "$b";
        my $ok = $original_push->(@_);
        if ( $before_log && $fired && !defined $log_after
          && ''.$git->dir eq "$b" && defined $run_id ) {
          $executor_push_ok = $ok;
          my $log_ref = 'refs/karr-foundation/log/'.$run_id;
          $log_after = remote_oid( $remote, $log_ref );
          $running_log = TestShell::capture( 'git', '-C', "$remote", 'show', "$log_ref:data" );
        }
        return $ok;
      };
      local *App::karr::Git::pull_foundation = sub {
        my ( $git ) = @_;
        my $ok = $original_pull->(@_);
        $fresh_before_work = 1 if $reject_log && defined $executor_push_ok
          && !$executor_push_ok && $ok && ''.$git->dir eq "$b"
          && !$target->child('runs')->exists;
        return $ok;
      };
      ( $out, $exit ) = run_chain($b);
    }
    ok( $fired, 'the intervening push saw the local running claim' );
    ok( defined $run_id && length $run_id, 'the running claim identifies its run' );
    ok( $published, 'the ordinary intervening push published the claim' );
    ok( defined $claim_oid && length $claim_oid, 'the remote held the claim before execution' );
    is( $claim_state, 'running', 'the published step was a running claim' );
    is( $claim_run, $run_id, 'the published claim names this run' );
    if ( $reject_log ) {
      ok( defined $executor_push_ok && !$executor_push_ok, 'the later log update was rejected' );
      is( $log_after, $log_before, 'the rejected running log did not reach the remote' );
      ok( $fresh_before_work, 'a successful fresh pull confirmed the claim before work' );
    }
    elsif ( $before_log ) {
      isnt( $log_after, $log_before, 'the executor push published the newer run log' );
      like( $running_log // '', qr/"state"\s*:\s*"running"/,
        'the running log entry reached the remote before execution' );
    }
    my $runs_file = $target->child('runs');
    my @runs = $runs_file->exists ? $runs_file->lines_utf8 : ();
    is( scalar @runs, 1, 'the owner actually executes its shell step exactly once' );
    is( store_for($b)->step('demo')->{state}, 'done', 'the step is not left running' );
    if ( $reject_log ) {
      unlink "$hook" or BAIL_OUT('remove test update hook');
      ok( git_for($b)->push_foundation, 'pending results publish after the rejection is removed' );
      run_chain($b);
      my @after = $runs_file->exists ? $runs_file->lines_utf8 : ();
      is( scalar @after, 1, 'a later tick does not repeat the step' );
    }
    my $remote_data = TestShell::capture( 'git', '-C', "$remote", 'show', "$ref:data" );
    is( yaml_load($remote_data)->{state}, 'done', 'completion reached the remote' );
  };
}

subtest 'a concurrent same-clone publish and delete keeps its tombstone' => sub {
  my ( $a, $b, $remote ) = scene('mirror-delete');
  my $store = store_for($a);
  my $run = $store->new_run_id;
  $store->log_run( $run, event => 'start' ) or BAIL_OUT('write unpublished run log');
  my $ref = 'refs/karr-foundation/log/'.$run;
  my $tombstone = 'refs/karr-local/foundation-deleted/log/'.$run;
  my $mirror = 'refs/karr-local/foundation-remote/origin/';
  my $original = \&App::karr::Git::ref_oids;
  my ( $fired, $snapshot_empty, $published, $deleted, $published_oid );
  {
    no warnings 'redefine';
    local *App::karr::Git::ref_oids = sub {
      my ( $git, $prefix ) = @_;
      my $snapshot = $original->(@_);
      if ( !$fired && ''.$git->dir eq "$a" && $prefix eq $mirror ) {
        $fired = 1;
        $snapshot_empty = !exists $snapshot->{ $mirror.'log/'.$run };
        my $other = git_for($a);
        $published = $other->push_foundation;
        $published_oid = remote_oid( $remote, $ref ) if $published;
        $deleted = $other->delete_ref($ref);
      }
      return $snapshot;
    };
    $store->git->push_foundation;
  }
  ok( $fired && $snapshot_empty, 'the first publisher captured an empty fleet mirror' );
  ok( $published && defined $published_oid, 'the second context published the new log' );
  ok( $deleted, 'the second context deleted the local log after publishing it' );
  my $still_remote = system( 'git', '-C', "$remote", 'show-ref', '--verify', '--quiet', $ref ) == 0;
  ok( !$still_remote || defined git_for($a)->read_ref($tombstone),
    'an outstanding remote deletion keeps its tombstone' );
  ok( git_for($a)->push_foundation, 'a later ordinary push can settle the deletion' );
  is( system( 'git', '-C', "$remote", 'show-ref', '--verify', '--quiet', $ref ), 256,
    'the remote log is gone after the later push' );
};

subtest 'settling an old deletion does not clear a newer tombstone' => sub {
  my ( $a, $b, $remote ) = scene('newer-tombstone');
  my $store = store_for($a);
  my $run = $store->new_run_id;
  $store->log_run( $run, event => 'start' ) or BAIL_OUT('write first log');
  my $ref = 'refs/karr-foundation/log/'.$run;
  my $tombstone = 'refs/karr-local/foundation-deleted/log/'.$run;
  my $mirror = 'refs/karr-local/foundation-remote/origin/log/'.$run;
  my $git = $store->git;
  $git->push_foundation or BAIL_OUT('publish first log');
  $git->delete_ref($ref) or BAIL_OUT('delete first log');
  my ( $old_oid ) = $git->read_ref_with_oid($tombstone);
  my $original = \&App::karr::Git::_clear_pending_deletes;
  my ( $fired, $first_gone, $mirror_gone, $new_oid, $second_deleted, $outer_ok );
  {
    no warnings 'redefine';
    local *App::karr::Git::_clear_pending_deletes = sub {
      my ( $current, $tombstones, $settled ) = @_;
      if ( !$fired && ''.$current->dir eq "$a" && exists $tombstones->{$ref}
        && grep { $_ eq $ref } @{ $settled || [] } ) {
        $fired = 1;
        $first_gone = system( 'git', '-C', "$remote", 'show-ref', '--verify', '--quiet', $ref ) == 256;
        $mirror_gone = !defined( ( $current->read_ref_with_oid($mirror) )[0] );
        my $other = git_for($a);
        $other->write_ref( $ref, '{"event":"replacement"}' ) or BAIL_OUT('write replacement log');
        $other->push_foundation or BAIL_OUT('publish replacement log');
        $new_oid = remote_oid( $remote, $ref );
        $second_deleted = $other->delete_ref($ref);
      }
      return $original->(@_);
    };
    $outer_ok = $git->push_foundation;
  }
  ok( $fired && $outer_ok, 'the first deletion landed before its tombstone was settled' );
  ok( $first_gone && $mirror_gone, 'remote and mirror recorded the first deletion' );
  ok( $second_deleted, 'the replacement log was published and deleted locally' );
  isnt( $new_oid, $old_oid, 'the replacement has a different OID' );
  is( remote_oid( $remote, $ref ), $new_oid, 'the remote still has the replacement log' );
  my ( $remaining_oid ) = git_for($a)->read_ref_with_oid($tombstone);
  is( $remaining_oid, $new_oid, 'the newer tombstone survives the old settlement' );
  ok( git_for($a)->push_foundation, 'a later push settles the replacement deletion' );
  is( system( 'git', '-C', "$remote", 'show-ref', '--verify', '--quiet', $ref ), 256,
    'the replacement log is eventually deleted from the remote' );
};
}

done_testing;
