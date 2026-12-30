#!/usr/bin/env perl
# Merged (k402) from the files named at each block; every block has its own
# package, and what it sets in the environment ends with it.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestKarr ();    # its exit override has to precede any App::karr module
require_git_c();

##############################################################################
# t/87-half-board.t
{
package P_87_half_board;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestShell ();
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

use App::karr::Git;
use App::karr::BoardStore;

# Ticket #62: a write command in a repository without a board did not refuse.
# It wrote refs/karr/meta/next-id and the task ref but never refs/karr/config,
# and board_exists accepted next-id on its own -- so `karr create` typed in the
# wrong directory left a half-board behind that `karr init` then refused to
# touch for good. The board name and the statuses could never be written, and
# `karr destroy --yes` was the only way out.

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is( $rc, 0, "@cmd" );
}

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _karr_refs {
    my ($repo) = @_;
    my @refs = split /\n/,
        TestShell::capture( 'git', '-C', $repo, 'for-each-ref', '--format=%(refname)', 'refs/karr/' );
    return sort @refs;
}

# The board's own refs, without the activity log. Every write leaves an entry
# under refs/karr/log/<role>/<identity> (#64), which says nothing about whether
# the board is whole -- and the identity in that name depends on the git
# user.email of whoever runs the suite. The half-board assertion below is about
# structure: tasks and a counter present, config absent. The two assertions
# that a repository holds *nothing* stay on _karr_refs, because there a stray
# log ref would be a real finding.
sub _board_refs {
    my ($repo) = @_;
    return grep { !m{^refs/karr/log/} } _karr_refs($repo);
}

sub _bare_repo {
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
    return $repo;
}

# A board in exactly the shape a pre-fix `karr create` left behind in an
# unrelated repository: tasks and a counter, no config.
sub _build_half_board {
    my $repo = _bare_repo();
    is( _run_karr( $repo, 'init', '--name', 'Scratch' )->{exit}, 0, 'setup: board built' );
    is( _run_karr( $repo, 'create', "seeded $_" )->{exit}, 0, "setup: task $_" ) for 1 .. 2;
    _git_ok( 'git', '-C', $repo, 'update-ref', '-d', 'refs/karr/config' );
    _git_ok( 'git', '-C', $repo, 'update-ref', '-d', 'refs/karr/meta/encoding' );
    return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_HALF_BOARD;

sub _half_board {
    return _build_half_board(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_HALF_BOARD{ join( "\0", @_ ) } //= _build_half_board(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return $copy;
}

subtest 'write commands refuse in a repository with no board' => sub {
    my $repo = _bare_repo();

    for my $argv (
        [ 'create', 'oops wrong dir' ],
        [ 'move',   '1', 'done' ],
        [ 'edit',   '1', '--append-body', 'note' ],
        [ 'delete', '1', '--yes' ],
        [ 'archive', '1' ],
        [ 'handoff', '1', '--claim', 'someone' ],
        [ 'pick',   '--claim', 'someone' ],
        [ 'config', 'set', 'board.name', 'Hijacked' ],
        ['disable'],
        ['enable'],
      )
    {
        my $rv = _run_karr( $repo, @$argv );
        is( $rv->{exit}, 1, "karr $argv->[0] exits 1 without a board" );
        like( $rv->{stderr}, qr/No karr board found/, "karr $argv->[0] says the board is missing" );
    }

    is_deeply( [ _karr_refs($repo) ], [],
        'and not one of them left a ref behind in an unrelated repository' );
};

subtest 'a half-board is named as one, not reported as no board at all' => sub {
    # Ticket #133: both states raised the same sentence, so a repository whose
    # only missing ref was refs/karr/config told every write command's user
    # "No karr board found. Run 'karr init'". An agent read that on a repository
    # holding 21 tickets, believed the tickets did not exist, and ran init --
    # which back then also broke how the tickets were read (#132).
    my $repo = _half_board();

    my $rv = _run_karr( $repo, 'create', 'anything' );
    is( $rv->{exit}, 1, 'a write command still refuses on a half-board' );
    like( $rv->{stderr}, qr/Half-initialized karr board/,
        'but it names the state it actually found' );
    like( $rv->{stderr}, qr/refs\/karr\/config is missing/,
        'and says which ref is missing' );
    like( $rv->{stderr}, qr/2 task refs/,
        'and how many task refs are at stake, so nobody writes them off' );
    like( $rv->{stderr}, qr/karr init/, 'it still points at karr init' );
    like( $rv->{stderr}, qr/keeps what is already there/,
        'and promises init does not discard them' );
    unlike( $rv->{stderr}, qr/No karr board found/,
        'and never claims the repository has no board' );
    # karr repair only migrates double-encoded UTF-8, and on a repository with
    # no refs at all it dies with the very sentence this branch replaces.
    unlike( $rv->{stderr}, qr/karr repair/, 'nor does it send anyone to karr repair' );

    is_deeply( [ _board_refs($repo) ],
        [ 'refs/karr/meta/board-id', 'refs/karr/meta/next-id',
          'refs/karr/tasks/1/data', 'refs/karr/tasks/2/data' ],
        'the refused command left the half-board exactly as it was' );
};

subtest 'init completes a half-board instead of refusing forever' => sub {
    my $repo = _half_board();

    is_deeply( [ _board_refs($repo) ],
        [ 'refs/karr/meta/board-id', 'refs/karr/meta/next-id',
          'refs/karr/tasks/1/data', 'refs/karr/tasks/2/data' ],
        'setup: the half-board has tasks, a counter and an identity but no config' );

    my $git   = App::karr::Git->new( dir => $repo );
    my $store = App::karr::BoardStore->new( git => $git );
    ok( !$store->board_exists, 'a board without refs/karr/config does not count as existing' );
    ok( $store->has_board_refs, 'but karr can still see that something is there' );

    my $rv = _run_karr( $repo, 'init', '--name', 'My Real Board' );
    is( $rv->{exit}, 0, 'init succeeds on a half-board' ) or diag $rv->{stderr};

    is( _run_karr( $repo, 'config', 'get', 'board.name' )->{stdout},
        "My Real Board\n", 'the board name can finally be set' );

    # The counter must survive: init used to write 1 unconditionally, so the
    # next create would have been handed an id that is already taken.
    my $created = _run_karr( $repo, 'create', 'brand new' );
    is( $created->{exit}, 0, 'create works on the completed board' );
    like( $created->{stdout}, qr/Created task 3:/, 'and gets a fresh id, not one of the seeded ones' );

    my $list = _run_karr( $repo, 'list' )->{stdout};
    like( $list, qr/seeded 1/, 'the task that was already there is intact' );
    like( $list, qr/seeded 2/, 'both of them, in fact' );
    like( $list, qr/brand new/, 'alongside the new one' );
};

subtest 'init still refuses a board that is actually there' => sub {
    my $repo = _bare_repo();
    is( _run_karr( $repo, 'init', '--name', 'First' )->{exit}, 0, 'first init succeeds' );

    my $rv = _run_karr( $repo, 'init', '--name', 'Second' );
    isnt( $rv->{exit}, 0, 'a second init is refused' );
    like( $rv->{stderr}, qr/Board already exists/, 'and says so' );
    is( _run_karr( $repo, 'config', 'get', 'board.name' )->{stdout},
        "First\n", 'the existing board name is not overwritten' );
};

subtest 'import bootstraps a board that is complete, not a half one' => sub {
    # Import is allowed to run without a board -- it is one of the two ways to
    # create one -- so it has to leave behind a board the writing commands will
    # then accept. A kanban-md tasks/ view with no config.yml used to produce
    # tasks and a counter and nothing else.
    my $repo  = _bare_repo();
    my $tasks = "$repo/tasks";
    mkdir $tasks or die "mkdir $tasks: $!";
    open my $fh, '>', "$tasks/1-imported.md" or die $!;
    binmode $fh;    # a task file is LF everywhere; text mode writes CRLF on MSWin32 (k328)
    print {$fh} <<'MD';
---
id: 1
title: Imported task
status: backlog
priority: medium
class: standard
created: 2026-01-01T00:00:00Z
updated: 2026-01-01T00:00:00Z
---

Imported body.
MD
    close $fh;

    is( _run_karr( $repo, 'import', '.', '--yes' )->{exit}, 0, 'import succeeds' );

    my $git = App::karr::Git->new( dir => $repo );
    ok( $git->ref_exists('refs/karr/config'),
        'import wrote a config ref, so the board counts as initialized' );

    my $created = _run_karr( $repo, 'create', 'after import' );
    is( $created->{exit}, 0, 'and a write command works straight afterwards' )
        or diag $created->{stderr};
    like( $created->{stdout}, qr/Created task 2:/, 'with an id past the imported one' );
};

subtest 'the cleanup commands still work on a half-board' => sub {
    # Without this, tightening board_exists would strand every half-board an
    # older karr already wrote: no way to back it up, no way to remove it.
    my $repo = _half_board();
    my $out  = "$repo/snapshot.yml";

    is( _run_karr( $repo, 'backup', '--output', $out )->{exit}, 0, 'backup works' );
    ok( -s $out, 'and wrote something' );
    is( _run_karr( $repo, 'materialize', '.' )->{exit}, 0, 'materialize works' );

    is( _run_karr( $repo, 'destroy', '--yes' )->{exit}, 0, 'destroy works' );
    is_deeply( [ _karr_refs($repo) ], [], 'and removed the half-board' );
};

subtest 'the cleanup commands still refuse an empty repository' => sub {
    my $repo = _bare_repo();
    for my $argv ( ['backup'], [ 'materialize', '.' ] ) {
        my $cmd = $argv->[0];
        my $rv  = _run_karr( $repo, @$argv );
        isnt( $rv->{exit}, 0, "karr $cmd refuses with nothing under refs/karr/" );
        like( $rv->{stderr}, qr/No karr board found/, "karr $cmd says why" );
    }
    my $rv = _run_karr( $repo, 'destroy', '--yes' );
    isnt( $rv->{exit}, 0, 'karr destroy refuses with nothing under refs/karr/' );
    like( $rv->{stderr}, qr/No karr board found/, 'karr destroy says why' );
};
}

##############################################################################
# t/25-init-ref-first.t
{
package P_25_init_ref_first;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use YAML::XS qw( Load );

use App::karr::Git;

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is($rc, 0, "@cmd");
}

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

subtest 'init fails outside git repositories' => sub {
    my $dir = tempdir( CLEANUP => 1 );
    my $rv = _run_karr( $dir, 'init', '--name', 'No Git' );
    isnt( $rv->{exit}, 0, 'init fails outside git repos' );
    like( $rv->{stderr}, qr/git repository/i, 'stderr explains the git requirement' );
};

subtest 'init writes refs instead of creating karr/' => sub {
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );

    my $rv = _run_karr( $repo, 'init', '--name', 'Ref Init' );
    is( $rv->{exit}, 0, 'init exits successfully in git repos' );
    like( $rv->{stdout}, qr/Initialized karr board/i, 'stdout reports successful init' );

    ok( !-d "$repo/karr", 'no persistent karr directory is created' );

    my $git = App::karr::Git->new( dir => $repo );
    my $config = Load( $git->read_ref('refs/karr/config') );
    is( $config->{board}{name}, 'Ref Init', 'board name is stored in refs' );
    is( $git->read_next_id_ref, 1, 'next-id metadata ref is initialized' );
};
}

##############################################################################
# t/24-ref-first-board-access.t
{
package P_24_ref_first_board_access;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use YAML::XS qw( Dump );

use App::karr::Git;
use App::karr::Role::BoardAccess;

{
    package TestBoard;
    use Moo;
    use MooX::Options;
    with 'App::karr::Role::BoardAccess';
    # dir / has_dir now come from Role::BoardDiscovery's `option dir`, just as
    # every real command gets them by composing BoardAccess.
}

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is($rc, 0, "@cmd");
}

sub _init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
    return $repo;
}

subtest 'board access discovers a ref-backed board via store' => sub {
    my $repo = _init_repo();
    my $git = App::karr::Git->new( dir => $repo );
    $git->write_ref( 'refs/karr/config', Dump({ version => 1, board => { name => 'Ref Board' } }) );
    $git->write_ref( 'refs/karr/meta/next-id', "3\n" );

    my $board = TestBoard->new( dir => $repo );

    # Store access works
    ok( $board->store->board_exists, 'board exists via store' );
    ok( $board->git_root->is_dir, 'git_root resolves to repo' );

    # No persistent karr directory in repo root
    ok( !$board->git_root->child('karr')->exists, 'no persistent karr directory' );
    ok( !$board->git_root->child('tasks')->exists, 'no tasks directory at repo root' );

    # Config accessible via role
    my $config = $board->config;
    ok( $config->data->{board}{name} eq 'Ref Board', 'config via role' );

    # Store provides effective_config with defaults merged
    my $ec = $board->store->effective_config;
    ok( exists $ec->{statuses}, 'effective_config has statuses' );
    ok( exists $ec->{priorities}, 'effective_config has priorities' );
};

subtest 'board access fails outside git repositories' => sub {
    my $dir = tempdir( CLEANUP => 1 );
    my $ok = eval { TestBoard->new( dir => $dir )->git_root; 1 };
    ok( !$ok, 'board access dies outside git repos' );
    like( $@, qr/git repository/i, 'error mentions git repository requirement' );
};

subtest 'load_tasks and find_task via store' => sub {
    my $repo = _init_repo();
    my $git = App::karr::Git->new( dir => $repo );

    # Write a task directly to refs
    $git->write_ref( 'refs/karr/config', Dump({ version => 1 }) );
    $git->write_ref( 'refs/karr/meta/next-id', "1\n" );
    my $task_yaml = Dump({
        id => 1,
        title => 'Test task',
        status => 'backlog',
        priority => 'high',
        class => 'standard',
        created => '2026-05-15T10:00:00Z',
        updated => '2026-05-15T10:00:00Z',
    });
    $git->write_ref( 'refs/karr/tasks/1/data', "---\n$task_yaml\n---\n\nTest body" );

    my $board = TestBoard->new( dir => $repo );

    my @tasks = $board->load_tasks;
    is( scalar @tasks, 1, 'load_tasks returns one task' );
    is( $tasks[0]->id, 1, 'task id is correct' );
    is( $tasks[0]->title, 'Test task', 'task title is correct' );

    my $found = $board->find_task(1);
    ok( $found, 'find_task finds task' );
    is( $found->status, 'backlog', 'task status correct' );

    my $missing = $board->find_task(999);
    ok( !$missing, 'find_task returns undef for missing id' );
};

subtest 'sync_before and sync_after exist on role' => sub {
    my $repo = _init_repo();
    my $git = App::karr::Git->new( dir => $repo );
    $git->write_ref( 'refs/karr/config', Dump({ version => 1 }) );

    my $board = TestBoard->new( dir => $repo );

    ok( $board->can('sync_before'), 'sync_before method exists' );
    ok( $board->can('sync_after'), 'sync_after method exists' );
};
}

##############################################################################
# t/23-board-store.t
{
package P_23_board_store;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use YAML::XS qw( Dump Load );

use App::karr::Git;
use App::karr::Task;

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is($rc, 0, "@cmd");
}

sub _init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
    return $repo;
}

subtest 'board store merges sparse config overrides from refs' => sub {
    my $repo = _init_repo();
    my $git = App::karr::Git->new( dir => $repo );

    $git->write_ref(
        'refs/karr/config',
        Dump({
            version => 1,
            board   => { name => 'Ref Board' },
            defaults => { priority => 'high' },
        }),
    );
    $git->write_ref( 'refs/karr/meta/next-id', "7\n" );

    require App::karr::BoardStore;
    my $store = App::karr::BoardStore->new( git => $git );

    my $config = $store->load_config;
    is( $config->{board}{name}, 'Ref Board', 'stored board name overrides default' );
    is( $config->{defaults}{priority}, 'high', 'stored default priority overrides default' );
    is( $config->{defaults}{status}, 'backlog', 'missing default values come from code defaults' );
    is( $store->peek_next_id, 7, 'next-id metadata is read from its own ref' );
};

subtest 'board store persists only config overrides and task refs' => sub {
    my $repo = _init_repo();
    my $git = App::karr::Git->new( dir => $repo );

    require App::karr::BoardStore;
    my $store = App::karr::BoardStore->new( git => $git );

    my $config = $store->load_config;
    $config->{board}{name} = 'Custom Name';
    $config->{claim_timeout} = '30m';
    $store->save_config($config);

    my $raw = Load( $git->read_ref('refs/karr/config') );
    is_deeply(
        $raw,
        {
            version => 1,
            board => { name => 'Custom Name' },
            claim_timeout => '30m',
        },
        'config ref stores only overrides plus version'
    );

    my $task = App::karr::Task->new(
        id => 3,
        title => 'Ref-backed task',
        status => 'todo',
        priority => 'high',
        class => 'standard',
        body => 'Stored in refs',
    );
    $store->save_task($task);

    my $loaded = $store->find_task(3);
    isa_ok( $loaded, 'App::karr::Task' );
    is( $loaded->title, 'Ref-backed task', 'task roundtrips through refs' );

    my @refs = $store->list_karr_refs;
    ok( grep( $_ eq 'refs/karr/config', @refs ), 'config ref is listed' );
    ok( grep( $_ eq 'refs/karr/tasks/3/data', @refs ), 'task ref is listed' );
};

subtest 'next-id allocation and namespace deletion work via refs' => sub {
    my $repo = _init_repo();
    my $git = App::karr::Git->new( dir => $repo );

    require App::karr::BoardStore;
    my $store = App::karr::BoardStore->new( git => $git );

    is( $store->allocate_next_id, 1, 'first allocated id is 1' );
    is( $store->allocate_next_id, 2, 'second allocated id is 2' );
    is( $store->peek_next_id, 3, 'next-id ref tracks the next free id' );

    $git->write_ref( 'refs/karr/log/test', qq({"action":"create"}) );
    my @before = $store->list_karr_refs;
    ok( @before >= 2, 'refs exist before deletion' );

    $store->delete_all_karr_refs;
    is_deeply( [ $store->list_karr_refs ], [], 'delete_all_karr_refs removes the whole namespace' );
};
}

##############################################################################
# t/39-updated-timestamp-bump.t
{
package P_39_updated_timestamp_bump;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use YAML::XS qw( Dump );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Move;

# Regression for karr board ticket #8:
#   The `updated` timestamp is only bumped inside Task::save (Task.pm:148).
#   All ref-backed mutations (Move, Edit, Pick, Handoff, Archive) persist via
#   BoardStore::save_task, which never touches `updated` -- so every
#   mutating command leaves a stale timestamp behind.
#
# Planned fix (not part of this change): bump `updated` centrally in
# BoardStore::save_task; stop bumping in Task::save (so materialize_to no
# longer corrupts the view); serialize_from (restore path) must keep the
# original timestamps intact.
#
# This file pins that target behaviour. Subtests 1, 2 and 4 are expected to
# fail (red) before the fix; subtest 3 already passes today and must keep
# passing after the fix.

my $BACKDATED = '2020-01-01T00:00:00Z';

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
  return $repo;
}

sub _new_store {
  my $repo = _init_repo();
  my $git  = App::karr::Git->new( dir => $repo );
  $git->write_ref( 'refs/karr/config', Dump( { version => 1, board => { name => 'T' } } ) );
  $git->write_ref( 'refs/karr/meta/next-id', "2\n" );
  return App::karr::BoardStore->new( git => $git );
}

sub _run_execute {
  my ($cmd, @args) = @_;
  my $out;
  my $err = do {
    local $@;
    eval {
      local *STDOUT;
      open STDOUT, '>', \$out or die $!;
      $cmd->execute( \@args, [] );
    };
    $@;
  };
  return ( $err, $out );
}

subtest 'save_task bumps updated on a mutating save' => sub {
  my $store = _new_store();

  $store->save_task(
    App::karr::Task->new(
      id       => 1,
      title    => 'Persisted task',
      status   => 'todo',
      priority => 'medium',
      class    => 'standard',
      created  => $BACKDATED,
      updated  => $BACKDATED,
    )
  );

  my $loaded = $store->find_task(1);
  $loaded->status('in-progress');
  $store->save_task($loaded);

  my $reloaded = $store->find_task(1);
  isnt( $reloaded->updated, $BACKDATED, 'updated changed after mutate + save_task' )
    or diag( "updated is still the backdated value: " . $reloaded->updated );
  ok( $reloaded->updated gt $BACKDATED, 'bumped updated sorts after the backdated original' )
    or diag( "reloaded updated: " . $reloaded->updated );
};

subtest 'Cmd::Move bumps updated' => sub {
  my $store = _new_store();

  $store->save_task(
    App::karr::Task->new(
      id       => 1,
      title    => 'Move me',
      status   => 'todo',
      priority => 'medium',
      class    => 'standard',
      created  => $BACKDATED,
      updated  => $BACKDATED,
    )
  );

  my $cmd = App::karr::Cmd::Move->new( store => $store, claim => 'test-agent' );
  my ( $err, $out ) = _run_execute( $cmd, '1', 'in-progress' );
  is( $err, '', 'move does not die' ) or diag("died with: $err");

  my $after = $store->find_task(1);
  is( $after->status, 'in-progress', 'sanity: task actually moved' );
  isnt( $after->updated, $BACKDATED, 'move bumps updated timestamp' )
    or diag( "updated is still the backdated value: " . $after->updated );
};

subtest 'materialize_to does not bump updated in the written view' => sub {
  my $store = _new_store();

  $store->save_task(
    App::karr::Task->new(
      id       => 1,
      title    => 'Materialize me',
      status   => 'todo',
      priority => 'medium',
      class    => 'standard',
      created  => $BACKDATED,
      updated  => $BACKDATED,
    )
  );

  my $dir = path( tempdir( CLEANUP => 1 ) );
  $store->materialize_to($dir);

  my ($file) = $dir->child('tasks')->children(qr/\.md$/);
  ok( $file, 'materialize_to wrote a task file' );

  my $written = App::karr::Task->from_file($file);
  is( $written->updated, $BACKDATED, 'materialize_to does not bump updated in the materialized copy' )
    or diag( "materialized updated: " . $written->updated );
};
}

##############################################################################
# t/321-create-never-reuses-an-id.t
{
package P_321_create_never_reuses_an_id;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use App::karr::Git;
use App::karr::Task;

# k321: `karr create` trusted the id counter blindly. With
# refs/karr/meta/next-id behind the highest task id -- a remote whose counter
# an older push wrote back while a newer card stayed, a hand-repaired ref --
# the next create was handed an id a card already held and wrote over it, at
# exit 0, with "Created task N".
#
# Three guarantees are pinned, each of which would have been enough alone:
#
#   * the allocator never hands out an id at or below the highest task ref;
#   * create writes its ref create-only, so an id that turns out to be taken
#     costs a second allocation and not a card;
#   * a pull that leaves the counter at or below the highest task id moves it
#     past it.
#
# Never the developer's own board: every repository below is a tempdir.

sub repo {
    my $dir = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $dir );
    system( 'git', '-C', $dir, 'config', 'user.email', 'k321@karr.test' );
    system( 'git', '-C', $dir, 'config', 'user.name',  'k321' );
    system( 'git', '-C', $dir, 'commit', '-q', '--allow-empty', '-m', 'init' );
    return $dir;
}

sub karr_ok {
    my ( $dir, $what, @argv ) = @_;
    my $r = run_karr( $dir, @argv );
    is( $r->{exit}, 0, $what )
        or diag "stdout: $r->{stdout}\nstderr: $r->{stderr}";
    return $r;
}

sub rev {
    my ( $dir, $ref ) = @_;
    my $oid = `git -C '$dir' rev-parse '$ref'`;
    chomp $oid;
    return $oid;
}

# ---------------------------------------------------------------------
subtest 'a counter set back under an existing card' => sub {
    my $dir = repo();
    karr_ok( $dir, 'init', 'init', '--name', 'k321' );
    karr_ok( $dir, 'create first',  'create', 'first' );
    karr_ok( $dir, 'create second', 'create', 'second' );
    my $old = rev( $dir, 'refs/karr/meta/next-id' );
    karr_ok( $dir, 'create third', 'create', 'third original', '--body',
        'precious' );
    system( 'git', '-C', $dir, 'update-ref', 'refs/karr/meta/next-id', $old );

    my $git = App::karr::Git->new( dir => $dir );
    is $git->read_next_id_ref, 3, 'the counter says 3, and card 3 exists';

    my $r = karr_ok( $dir, 'create newcomer', 'create', 'newcomer' );
    like $r->{stdout}, qr/Created task 4: newcomer/,
        'the newcomer gets a fresh id';

    my $third = $git->load_task_ref(3);
    is $third->title, 'third original', 'card 3 is still the original';
    is $third->body,  'precious',       'body and all';
    is $git->load_task_ref(4)->title, 'newcomer', 'and the newcomer is card 4';
    is $git->read_next_id_ref, 5, 'the counter is past both';
};

# ---------------------------------------------------------------------
subtest 'an id that turns out to be taken is not written over' => sub {
    my $dir = repo();
    karr_ok( $dir, 'init', 'init', '--name', 'k321' );
    karr_ok( $dir, 'create first', 'create', 'first', '--body', 'precious' );

    # An allocator that is wrong once: what any future door around the
    # counter would look like to create.
    my $r;
    {
        no warnings 'redefine';
        my $real  = \&App::karr::Git::allocate_next_id_ref;
        my $calls = 0;
        local *App::karr::Git::allocate_next_id_ref = sub {
            return 1 unless $calls++;
            return $real->(@_);
        };
        $r = karr_ok( $dir, 'create second', 'create', 'second' );
    }
    like $r->{stdout}, qr/Created task 2: second/, 'create allocated again';

    my $git = App::karr::Git->new( dir => $dir );
    is $git->load_task_ref(1)->title, 'first',    'card 1 is untouched';
    is $git->load_task_ref(1)->body,  'precious', 'body and all';
    is $git->load_task_ref(2)->title, 'second',   'and the new card is card 2';

    my $log = run_karr( $dir, 'log' );
    my @creates = $log->{stdout} =~ /create/g;
    is scalar(@creates), 2, 'one log entry per card, none for the lost write'
        or diag $log->{stdout};
};

# ---------------------------------------------------------------------
subtest 'a pull that brings in a counter behind the cards repairs it' => sub {
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    my %git;
    for my $name (qw( a b )) {
        system("git clone -q '$work/origin.git' '$work/$name' 2>/dev/null");
        system( 'git', '-C', "$work/$name", 'config', 'user.email',
            "$name\@karr.test" );
        system( 'git', '-C', "$work/$name", 'config', 'user.name', $name );
        $git{$name} = App::karr::Git->new( dir => "$work/$name" );
    }
    my ( $a, $b ) = @git{qw( a b )};

    $a->write_ref( 'refs/karr/config', "board:\n  name: demo\n" );
    $a->save_task_ref(
        App::karr::Task->new(
            id => $_, title => "card $_", status => 'todo',
            priority => 'medium', class => 'standard',
        )
    ) for 1 .. 3;
    # The remote the comment over _adopt_next_id_ref describes: three cards,
    # and a counter an older push left at 2.
    $a->write_ref( 'refs/karr/meta/next-id', "2\n" );
    ok $a->push, 'A publishes three cards and a counter of 2';

    ok $b->pull, 'B pulls';
    is_deeply [ $b->list_task_refs ], [ 1, 2, 3 ], 'B has the three cards';
    is $b->read_next_id_ref, 4, 'and a counter past them';
    is $b->allocate_next_id_ref, 4, 'so the next id is free';
};
}

##############################################################################
# t/130-read-commands-no-board.t
{
package P_130_read_commands_no_board;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );

# Ticket #135: board, list, show, log and context called neither sync_before
# nor require_board, so they rendered the code defaults over an empty task list
# and a repository holding no board printed exactly what a board holding no
# cards prints -- down to the byte, once the board is called "Kanban Board".
# `git clone` does not fetch refs/karr/*, so that is the normal state of every
# fresh clone, where the user's tickets are all still on the remote. A user who
# trusted the output concluded the tickets were gone.
#
# The fix keeps the reads offline (no sync round trip in front of every `karr
# show`) and makes them ask what require_board asks after its pull, through
# App::karr::Role::BoardDiscovery::require_local_board:
#
#   nothing under refs/karr/  -> refuse, exit 1, say so, and where there is a
#                                remote lead with `karr sync` rather than
#                                `karr init` -- the board is unfetched, not
#                                absent, and init would start a second one.
#   half-board (#133)         -> read it; the tasks are demonstrably there.
#                                The note that the config ref is missing goes
#                                to STDERR so --json stays parsable.
#   initialized, no tasks     -> unchanged: an empty board is a real answer.
#
# Ticket #136 is the sibling that was deliberately left out of #135: `karr
# config get`/`config show` were in the same position, calling neither
# sync_before nor require_board -- Cmd/Config.pm did both only in the `set`
# branch. They answered from the code defaults instead, which the command
# documented as a deliberate choice. For most keys that really is a useful
# answer; for `board.name` it is not an answer at all, only karr's placeholder,
# and in the fresh clone above the board it belongs to is sitting on the remote
# with a name of its own. Measured before the fix: `karr config get board.name`
# in that clone printed "Kanban Board" at exit 0 and left the clone holding 0
# karr refs; `karr sync` fetched 6 and the same command then said "Remote
# Board". So the two states were byte-identical here as well.
#
# Ticket #173 later moved the fresh-clone half of this: refusing was right
# about the local state and needlessly final about the world, since the remote
# is configured and `git ls-remote origin 'refs/karr/*'` answers in
# milliseconds. A read that finds nothing under refs/karr/ now asks the remote
# and pulls the board if it is there, so the refusal below is reached through
# KARR_NO_AUTO_FETCH -- the message and its ordering are unchanged, and are
# still what a repository with no remote, or a remote with no board, gets.
# t/173-fresh-clone-auto-fetch.t owns that behaviour and its guards.
#
# The resolution keeps both answers but stops them sharing one command
# invocation: `show`/`get` answer for this board and refuse like every other
# read, and `--defaults` asks for karr's built-in values on purpose. That makes
# the distinction the ticket asks for -- "the board's value" vs "what karr would
# use if you made one" -- readable from the exit code alone, with no STDERR
# parsing, and it holds for every key rather than for a hand-maintained list of
# keys deemed identity-bearing. See the #136 subtests at the bottom.

# Every read command in the ticket, in both renderings, plus the bare `karr`
# default summary (lib/App/karr.pm), which wraps Cmd::Board -- and the two
# config reads #136 added to the same contract.
my @READ_ARGV = (
    ['board'], [ 'board', '--json' ],
    ['list'],  [ 'list',  '--json' ],
    ['show'],  [ 'show',  '--json' ],
    ['log'],   [ 'log',   '--json' ],
    ['context'], [ 'context', '--json' ],
    [],
    [ 'config', 'show' ], [ 'config', 'show', '--json' ],
    [ 'config', 'get', 'board.name' ],
    [ 'config', 'get', 'board.name', '--json' ],
    [ 'config', 'get', 'claim_timeout' ],
    [ 'config', 'get', 'statuses', '--json' ],
);

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. The sync/clone
# auto-fetch subtest runs in-process too -- App::karr::Git captures its git-CLI
# subprocess output internally, so nothing leaks past the scalar capture.
# KARR_TEST_SUBPROC=1 restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _label { my @a = @_; return @a ? "karr @a" : 'karr (bare)' }

sub _repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or BAIL_OUT('git config failed');
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or BAIL_OUT('git config failed');
    return $repo;
}

sub _build_board_repo {
    my ( $name, @titles ) = @_;
    my $repo = _repo();
    _run_karr( $repo, 'init', '--name', $name )->{exit} == 0
        or BAIL_OUT('karr init failed');
    for my $title (@titles) {
        _run_karr( $repo, 'create', $title )->{exit} == 0
            or BAIL_OUT("karr create failed for $title");
    }
    return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_BOARD_REPO;

sub _board_repo {
    return _build_board_repo(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_BOARD_REPO{ join( "\0", @_ ) } //= _build_board_repo(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return $copy;
}

subtest 'a repository with no board refuses to answer as if it were empty' => sub {
    my $repo = _repo();

    for my $argv (@READ_ARGV) {
        my $label = _label(@$argv);
        my $rv    = _run_karr( $repo, @$argv );

        is( $rv->{exit}, 1, "$label exits 1 where there is no board" );
        # Nothing on stdout at all: a --json consumer gets no payload to
        # mistake for a board, and a human gets no board-shaped output either.
        is( $rv->{stdout}, '', "$label prints nothing on stdout" );
        like( $rv->{stderr}, qr{nothing is stored under refs/karr/},
            "$label says what was actually looked at" );
        like( $rv->{stderr}, qr{not an empty board},
            "$label denies the reading that cost the tickets" );
        like( $rv->{stderr}, qr{karr init}, "$label says how to get a board" );
        # No remote here, so `karr sync` has nothing to fetch from and must not
        # be offered as the first thing to try.
        unlike( $rv->{stderr}, qr{karr sync},
            "$label does not send a remote-less repository to sync" );
        # #136: where the built-in values are still available.
        like( $rv->{stderr}, qr{karr config show --defaults},
            "$label points at --defaults" )
            if @$argv && $argv->[0] eq 'config';
    }
};

subtest 'an initialized board with no tasks still reads as an empty board' => sub {
    # The other half of the distinction, and the assertion that fails if anyone
    # ever "fixes" #135 by refusing whenever the task list comes back empty.
    my $repo = _board_repo('Empty Board');

    my $board = _run_karr( $repo, 'board' );
    is( $board->{exit}, 0, 'karr board still renders an empty board' );
    like( $board->{stdout}, qr{# Empty Board}, 'with the board name it was given' );
    like( $board->{stdout}, qr{^0 tasks}m, 'and its honest zero' );

    my $json = _run_karr( $repo, 'board', '--json' );
    is( $json->{exit}, 0, 'karr board --json too' );
    my $data = eval { decode_json( $json->{stdout} ) };
    is( $data->{total}, 0, 'reporting a total of 0' ) or diag $json->{stderr};
    is( $data->{name}, 'Empty Board', 'under the real board name' );

    is( _run_karr( $repo, 'list' )->{exit},    0, 'karr list works' );
    is( _run_karr( $repo, 'list', '--json' )->{stdout}, "[]\n", 'and answers []' );
    like( _run_karr( $repo, 'show' )->{stdout}, qr{No tasks found}, 'karr show works' );
    like( _run_karr( $repo, 'log' )->{stdout},  qr{No log entries}, 'karr log works' );
    like( _run_karr( $repo, 'context' )->{stdout}, qr{BEGIN kanban-md context},
        'karr context works' );

    # #136: a board with no tasks still has a config, and it is the board's.
    my $name = _run_karr( $repo, 'config', 'get', 'board.name' );
    is( $name->{exit},   0,               'karr config get works' );
    is( $name->{stdout}, "Empty Board\n", 'and answers the board its own name' );
    is( _run_karr( $repo, 'config', 'show' )->{exit}, 0, 'karr config show works' );
};

subtest 'a fresh clone is told the board is unfetched, not missing' => sub {
    my $work   = tempdir( CLEANUP => 1 );
    my $origin = "$work/origin.git";
    system( 'git', 'init', '-q', '--bare', $origin ) == 0
        or BAIL_OUT('git init --bare failed');

    my $source = _board_repo( 'Remote Board', 'a ticket that exists' );
    system( 'git', '-C', $source, 'remote', 'add', 'origin', $origin ) == 0
        or BAIL_OUT('git remote add failed');
    is( _run_karr( $source, 'sync' )->{exit}, 0, 'setup: the board reaches the remote' );

    my $clone = "$work/clone";
    system("git clone -q '$origin' '$clone' 2>/dev/null");
    system( 'git', '-C', $clone, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $clone, 'config', 'user.name',  'Test User' );

    my @refs = `git -C '$clone' for-each-ref --format='%(refname)' 'refs/karr/'`;
    is( scalar @refs, 0, 'setup: git clone fetched none of refs/karr/*' );

    # #173 fetches this state instead of refusing it, so the message #135 wrote
    # for it is now reached through the opt-out. The wording is still the
    # contract: it is what a repository whose remote has no board gets, and
    # what any fresh clone gets where karr must not touch the network.
    {
        local $ENV{KARR_NO_AUTO_FETCH} = 1;

        # The clone advice is one function for every command, and the loop over
        # a board-less repository above covers each command's door (k402).
        for my $argv ( ['board'], [ 'board', '--json' ], [],
            [ 'config', 'get', 'board.name' ] )
        {
            my $label = _label(@$argv);
            my $rv    = _run_karr( $clone, @$argv );

            is( $rv->{exit}, 1, "$label refuses in a fresh clone" );
            is( $rv->{stdout}, '', "$label prints nothing on stdout" );
            like( $rv->{stderr}, qr{git clone.*does not fetch}s,
                "$label explains why a clone starts out board-less" );
            like( $rv->{stderr}, qr{karr sync}, "$label offers the fetch first" );
            # init stays in the message, but after sync: it is the answer for a
            # repository that never had a board, not for one whose board is on
            # the remote -- running it here would start a second, empty board.
            like( $rv->{stderr}, qr{karr sync.*karr init}s,
                "$label puts sync before init, not the other way round" );
        }

        # #136's measurement, in the state it was measured in: before the sync
        # the clone must not answer the placeholder name for a board that has
        # one.
        my $before = _run_karr( $clone, 'config', 'get', 'board.name' );
        unlike( $before->{stdout}, qr{Kanban Board},
            'config get board.name does not answer the placeholder in a fresh clone' );

        is( _run_karr( $clone, 'sync' )->{exit}, 0, 'the advice runs' );
        my $after = _run_karr( $clone, 'board' );
        is( $after->{exit}, 0, 'and the board reads afterwards' ) or diag $after->{stderr};
        like( $after->{stdout}, qr{# Remote Board}, 'as the board it always was' );
        like( $after->{stdout}, qr{a ticket that exists}, 'with the ticket that was never gone' );

        my $name = _run_karr( $clone, 'config', 'get', 'board.name' );
        is( $name->{exit},   0,                'config get board.name works after the sync' );
        is( $name->{stdout}, "Remote Board\n", 'and answers the name the board really has' );
    }

    # And what a fresh clone gets by default: the same board, without the
    # second command (#173). t/173 is where that behaviour and its guards are
    # pinned; here it is the other half of this subtest's own claim -- the
    # refusal above is a state karr chose, not the only thing it could do.
    my $fresh = "$work/clone2";
    system("git clone -q '$origin' '$fresh' 2>/dev/null");
    system( 'git', '-C', $fresh, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $fresh, 'config', 'user.name',  'Test User' );

    my $rv = _run_karr( $fresh, 'board' );
    is( $rv->{exit}, 0, 'a fresh clone reads the board without being told to sync' )
        or diag $rv->{stderr};
    like( $rv->{stdout}, qr{# Remote Board}, 'and it is the remote board' );
    like( $rv->{stderr}, qr{fetched the board},
        'with the one line that says where it came from -- on STDERR' );
};

subtest 'a half-board is read, not refused' => sub {
    # #133's state: task refs present, refs/karr/config gone. require_board
    # refuses a write here; a read must not, because refusing would hide tasks
    # that are demonstrably there -- the exact mistake that ticket was about.
    my $repo = _board_repo( 'Doomed', 'seeded 1', 'seeded 2' );
    system( 'git', '-C', $repo, 'update-ref', '-d', 'refs/karr/config' ) == 0
        or BAIL_OUT('update-ref -d failed');
    system( 'git', '-C', $repo, 'update-ref', '-d', 'refs/karr/meta/encoding' ) == 0
        or BAIL_OUT('update-ref -d failed');

    my $list = _run_karr( $repo, 'list' );
    is( $list->{exit}, 0, 'karr list still reads a half-board' ) or diag $list->{stderr};
    like( $list->{stdout}, qr{seeded 1}, 'and shows the tasks that are there' );
    like( $list->{stdout}, qr{seeded 2}, 'both of them' );
    like( $list->{stderr}, qr{half-initialized}, 'while naming the state on STDERR' );
    like( $list->{stderr}, qr{refs/karr/config is missing}, 'and which ref is gone' );
    like( $list->{stderr}, qr{karr init}, 'and how to complete it' );

    my $json = _run_karr( $repo, 'board', '--json' );
    is( $json->{exit}, 0, 'karr board --json too' );
    # The note is on STDERR precisely so this still decodes.
    my $data = eval { decode_json( $json->{stdout} ) };
    is( $data->{total}, 2, 'stdout stays parsable JSON, with both tasks in it' )
        or diag $json->{stdout};
    like( $json->{stderr}, qr{half-initialized}, 'and the note reaches STDERR under --json' );

    # #136: config lands here too, and this is the one state where the note's
    # own words -- "the name, statuses and defaults shown are karr's own, not
    # the board's" -- describe the whole of what the command prints. There is no
    # refs/karr/config to read, so every value is a default; refusing would
    # still be wrong, because two task refs say a board is here.
    my $show = _run_karr( $repo, 'config', 'show' );
    is( $show->{exit}, 0, 'karr config show reads a half-board' ) or diag $show->{stderr};
    like( $show->{stdout}, qr{^claim_timeout\s+1h$}m, 'printing what karr would use' );
    like( $show->{stderr}, qr{name, statuses and defaults shown are},
        'while STDERR says whose values those are' );

    my $cjson = _run_karr( $repo, 'config', 'show', '--json' );
    is( $cjson->{exit}, 0, 'karr config show --json too' );
    is( eval { decode_json( $cjson->{stdout} ) }->{board}{name},
        'Kanban Board', 'stdout stays parsable JSON' ) or diag $cjson->{stdout};
    like( $cjson->{stderr}, qr{half-initialized}, 'with the note on STDERR' );
};

subtest 'reads stay offline: an unreachable remote does not stop them' => sub {
    # The other constraint #135 has to respect. Refusing to render a board that
    # is not there must not turn into pulling before every read: `karr show` is
    # on the hot path for agents, and a stale read is recoverable where a stale
    # write is not. A remote that cannot be reached is the cheapest proof that
    # no read command touches the network.
    my $work = tempdir( CLEANUP => 1 );
    my $repo = _board_repo( 'Offline Board', 'local only' );
    system( 'git', '-C', $repo, 'remote', 'add', 'origin', "$work/nowhere.git" ) == 0
        or BAIL_OUT('git remote add failed');

    my %out;
    for my $argv (
        ['board'], ['list'], ['show'], ['log'], ['context'], [],
        # #136 explicitly kept this constraint: the config read path may not
        # gain a sync_before either. An unreachable remote is the proof.
        [ 'config', 'show' ], [ 'config', 'get', 'board.name' ],
        )
    {
        my $rv = _run_karr( $repo, @$argv );
        is( $rv->{exit}, 0, _label(@$argv) . ' reads without reaching the remote' )
            or diag $rv->{stderr};
        $out{"@$argv"} = $rv->{stdout};
    }
    like( $out{list}, qr{local only}, 'and answers from the local refs' );
    is( $out{'config get board.name'}, "Offline Board\n", 'config included' );
};

subtest '--defaults answers the other question, in every state (#136)' => sub {
    # The defaults were a real answer to "what would a board created here look
    # like?" -- they were just answering it in place of a question about this
    # board. Asked on purpose they are true by construction, so they must hold
    # in all three states and outside a repository entirely.
    my $none = _repo();
    my $real = _board_repo('Echtes Board');
    my $bare = tempdir( CLEANUP => 1 );   # not a git repository at all

    for my $spec ( [ 'no board', $none ], [ 'a real board', $real ],
        [ 'no repository', $bare ] )
    {
        my ( $what, $dir ) = @$spec;

        my $show = _run_karr( $dir, 'config', 'show', '--defaults' );
        is( $show->{exit}, 0, "--defaults answers with $what" ) or diag $show->{stderr};
        like( $show->{stdout}, qr{^board\.name\s+Kanban Board$}m,
            "and says so with karr's placeholder name ($what)" );
        like( $show->{stdout}, qr{^claim_timeout\s+1h$}m, "and karr's timeout ($what)" );
        is( $show->{stderr}, '', "no note is needed: nothing was implied ($what)" );

        my $json = _run_karr( $dir, 'config', 'show', '--defaults', '--json' );
        is( eval { decode_json( $json->{stdout} ) }->{board}{name},
            'Kanban Board', "--defaults --json is machine-usable ($what)" )
            or diag $json->{stdout};

        my $get = _run_karr( $dir, 'config', 'get', 'claim_timeout', '--defaults' );
        is( $get->{exit},   0,     "get --defaults answers with $what" );
        is( $get->{stdout}, "1h\n", "with the built-in value ($what)" );
    }

    # The distinction the ticket asked for, stated as one comparison: on a real
    # board the two forms disagree about board.name, and each is right about the
    # question it was asked. Before the fix a board-less repository could not
    # produce this disagreement at all -- both forms were the same call.
    my $board = _run_karr( $real, 'config', 'get', 'board.name' );
    is( $board->{stdout}, "Echtes Board\n", "config get board.name is the board's" );
    is( _run_karr( $real, 'config', 'get', 'board.name', '--defaults' )->{stdout},
        "Kanban Board\n", 'config get board.name --defaults is karr\'s' );

    # --defaults has nothing to write to, and saying so is a usage error (2),
    # not a runtime failure (1) -- ADR 0002.
    my $set = _run_karr( $real, 'config', 'set', 'board.name', 'X', '--defaults' );
    is( $set->{exit}, 2, 'config set --defaults is a usage error' );
    like( $set->{stderr}, qr{nothing to set}, 'and says why' );
    is( _run_karr( $real, 'config', 'get', 'board.name' )->{stdout},
        "Echtes Board\n", 'and wrote nothing' );

    # The board check must not swallow a plain misuse: `karr config bogus` in a
    # board-less repository still gets the answer that is about the typo.
    my $bogus = _run_karr( $none, 'config', 'bogus' );
    like( $bogus->{stderr}, qr{Unknown action: bogus},
        'an unknown action is still reported as one, board or no board' );
};
}

##############################################################################
# t/29-worktree.t
{
package P_29_worktree;

# ABSTRACT: karr must work inside git worktrees, not only in the main work-tree
#
# A git worktree shares the object database and refs with the main repo but
# lives in a different directory and uses a `.git` *file* (not directory)
# pointing at `.git/worktrees/<name>` inside the main repo. karr stores its
# state in `refs/karr/*` which are shared refs, so all operations should work
# transparently from inside a worktree.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c git_at_least );
require_git_c();
SKIP: {
skip 'git worktree needs git 2.5', 1 if !git_at_least( 2, 5 );

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use YAML::XS qw( Load );

use App::karr::Git;

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is( $rc, 0, "@cmd" );
}

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _build_setup_main_repo {
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'symbolic-ref', 'HEAD', 'refs/heads/main' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );

    # Worktrees require at least one commit to branch from.
    open my $fh, '>', "$repo/README.md" or die "open: $!";
    print {$fh} "main\n";
    close $fh;
    _git_ok( 'git', '-C', $repo, 'add',    'README.md' );
    _git_ok( 'git', '-C', $repo, 'commit', '-q', '-m', 'initial' );
    return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_SETUP_MAIN_REPO;

sub _setup_main_repo {
    return _build_setup_main_repo(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_SETUP_MAIN_REPO{ join( "\0", @_ ) } //= _build_setup_main_repo(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return $copy;
}

subtest 'karr init works inside a worktree' => sub {
    my $main = _setup_main_repo();
    my $wt   = tempdir( CLEANUP => 1 );
    # Add a worktree on a new branch off main.
    _git_ok( 'git', '-C', $main, 'worktree', 'add', '-b', 'feature', $wt );

    # Sanity: .git in the worktree is a *file* pointing at gitdir.
    ok( -f "$wt/.git", '.git in worktree is a file, not a directory' );

    my $rv = _run_karr( $wt, 'init', '--name', 'Worktree Board' );
    is( $rv->{exit}, 0, 'init exits 0 inside worktree' )
        or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
    like( $rv->{stdout}, qr/Initialized karr board/i, 'init reports success' );
};

subtest 'refs written in worktree are visible from main work-tree' => sub {
    my $main = _setup_main_repo();
    my $wt   = tempdir( CLEANUP => 1 );
    _git_ok( 'git', '-C', $main, 'worktree', 'add', '-b', 'feature', $wt );

    my $rv = _run_karr( $wt, 'init', '--name', 'Shared Refs' );
    is( $rv->{exit}, 0, 'init in worktree exits 0' )
        or diag "stderr: $rv->{stderr}";

    # Read the config ref from the *main* repo — refs/karr/* are shared.
    my $git_main = App::karr::Git->new( dir => $main );
    ok( $git_main->ref_exists('refs/karr/config'),
        'refs/karr/config visible from main repo' );

    my $config = Load( $git_main->read_ref('refs/karr/config') );
    is(
        $config->{board}{name}, 'Shared Refs',
        'config written from worktree is readable from main repo'
    );
};

subtest 'create + list work inside a worktree' => sub {
    my $main = _setup_main_repo();
    my $wt   = tempdir( CLEANUP => 1 );
    _git_ok( 'git', '-C', $main, 'worktree', 'add', '-b', 'feature', $wt );

    my $init = _run_karr( $wt, 'init', '--name', 'CRUD in WT' );
    is( $init->{exit}, 0, 'init OK' ) or diag $init->{stderr};

    my $create
        = _run_karr( $wt, 'create', 'Fix worktree bug', '--priority', 'high' );
    is( $create->{exit}, 0, 'create OK in worktree' )
        or diag "stderr: $create->{stderr}\nstdout: $create->{stdout}";

    my $list = _run_karr( $wt, 'list' );
    is( $list->{exit}, 0, 'list OK in worktree' )
        or diag "stderr: $list->{stderr}";
    like(
        $list->{stdout}, qr/Fix worktree bug/,
        'task created in worktree shows up in worktree list'
    );

    my $list_main = _run_karr( $main, 'list' );
    is( $list_main->{exit}, 0, 'list OK in main work-tree' )
        or diag "stderr: $list_main->{stderr}";
    like(
        $list_main->{stdout}, qr/Fix worktree bug/,
        'task created in worktree is visible from main work-tree (shared refs)'
    );
};

subtest 'create in main work-tree is visible from worktree' => sub {
    my $main = _setup_main_repo();

    my $init = _run_karr( $main, 'init', '--name', 'Main First' );
    is( $init->{exit}, 0, 'init in main OK' ) or diag $init->{stderr};
    my $create = _run_karr( $main, 'create', 'Task from main' );
    is( $create->{exit}, 0, 'create in main OK' ) or diag $create->{stderr};

    my $wt = tempdir( CLEANUP => 1 );
    _git_ok( 'git', '-C', $main, 'worktree', 'add', '-b', 'feature', $wt );

    my $list = _run_karr( $wt, 'list' );
    is( $list->{exit}, 0, 'list in worktree OK' )
        or diag "stderr: $list->{stderr}";
    like(
        $list->{stdout}, qr/Task from main/,
        'task created in main repo visible from worktree'
    );
};

subtest 'commands work in a subdirectory of a worktree' => sub {
    my $main = _setup_main_repo();
    my $wt   = tempdir( CLEANUP => 1 );
    _git_ok( 'git', '-C', $main, 'worktree', 'add', '-b', 'feature', $wt );

    mkdir "$wt/sub"      or die "mkdir: $!";
    mkdir "$wt/sub/deep" or die "mkdir: $!";

    my $init = _run_karr( "$wt/sub/deep", 'init', '--name', 'Sub Worktree' );
    is( $init->{exit}, 0, 'init OK in worktree subdir' )
        or diag "stderr: $init->{stderr}\nstdout: $init->{stdout}";

    my $list = _run_karr( "$wt/sub/deep", 'list' );
    is( $list->{exit}, 0, 'list OK in worktree subdir' )
        or diag "stderr: $list->{stderr}";
};
}
}

done_testing;
