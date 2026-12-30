#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
BEGIN { plan skip_all => 'karr-foundation cannot run agents on MSWin32' if $^O eq 'MSWin32' }
use lib 't/lib';
# A t/lib helper before any App::karr module (k402): the guard and the
# retry-pause override only reach code compiled after them.
use TestGit qw( require_git_c );
require_git_c();

# karr-foundation: drain, run modes and how a run is classified.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV as it found it.

# =========================================================================
# 31-foundation-drain.t
# =========================================================================
{
    package K402::T31;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use lib q{t/lib};
use TestGit qw( require_git_c );
use Path::Tiny qw( path tempdir );

use App::karr::Foundation;
use App::karr::Git;
use App::karr::BoardStore;
use TestAgent qw( mover );
use App::karr::Task;

# Isolate HOME so the default ~/.config/karr-foundation/config.yml path
# cannot resolve to a real file on the machine running the tests. Every
# subtest below constructs its own App::karr::Foundation with no --config,
# and _drain_repo reaches that default path (via _run_mode), so this covers
# the whole file rather than one subtest the way t/30-foundation.t does.
local $ENV{HOME} = tempdir( CLEANUP => 1 );

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

sub make_git_repo {
  my $dir = tempdir( CLEANUP => 1 );
  system( 'git', '-C', "$dir", 'init', '-q' ) == 0          or die "git init";
  system( 'git', '-C', "$dir", 'config', 'user.email', 'a@b.invalid' ) == 0 or die;
  system( 'git', '-C', "$dir", 'config', 'user.name', 'T' ) == 0 or die;
  return $dir;
}

# Seed a board with a list of tasks: each entry is a hashref of Task args.
sub seed_board {
  my ( $repo, @specs ) = @_;
  my $git   = App::karr::Git->new( dir => "$repo" );
  my $store = App::karr::BoardStore->new( git => $git );
  for my $spec ( @specs ) {
    my $id = $store->allocate_next_id;
    my $t  = App::karr::Task->new( id => $id, title => "task $id", %$spec );
    $store->save_task( $t );
  }
  return ( $git, $store );
}

sub task_by_id {
  my ( $repo, $id ) = @_;
  my $git = App::karr::Git->new( dir => "$repo" );
  return App::karr::BoardStore->new( git => $git )->find_task( $id );
}

# ---------------------------------------------------------------------------
# Unit: actionability
# ---------------------------------------------------------------------------

subtest '_is_actionable' => sub {
  my $f = App::karr::Foundation->new;
  ok   $f->_is_actionable({ status => 'todo' }),                 'todo actionable';
  ok   $f->_is_actionable({ status => 'in-progress' }),          'in-progress actionable';
  # Terminal and held back are the snapshot's verdicts, made by _task_states
  # against the board's own statuses (#305, k306) -- a hand-built snapshot has
  # to carry them.
  ok ! $f->_is_actionable({ status => 'backlog', held_back => 1 }),
    'backlog not actionable: held back until someone promotes it';
  ok ! $f->_is_actionable({ status => 'done', terminal => 1 }),     'done not actionable';
  ok ! $f->_is_actionable({ status => 'archived', terminal => 1 }), 'archived not actionable';
  ok   $f->_is_actionable({ status => 'in-progress', claimed_by => 'a' }),
    'a claimed card is still actionable -- actionable is not pickable';
  ok ! $f->_is_actionable({ status => 'todo', blocked => 1 }),   'blocked not actionable';
  ok ! $f->_is_actionable(undef),                                'undef not actionable';
};

subtest '_has_actionable_tasks' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, { status => 'done' }, { status => 'todo', blocked => 'x' } );
  my $f = App::karr::Foundation->new;
  ok ! $f->_has_actionable_tasks( $repo ), 'done + blocked => none actionable';
  seed_board( $repo, { status => 'todo' } );
  ok $f->_has_actionable_tasks( $repo ), 'a todo makes it actionable';
};

# ---------------------------------------------------------------------------
# Unit: stuck-task detection
# ---------------------------------------------------------------------------

subtest '_stuck_tasks' => sub {
  my $f = App::karr::Foundation->new;
  # The agent engaged 1, 2 and 3 this run, all under the claim name 'a'.
  my $eng = { seen => 0, ids => { 1 => 1, 2 => 1, 3 => 1 }, claims => { a => 1 } };
  my $before = {
    1 => { status => 'in-progress', claimed_by => 'a', updated => 'T1' },
    2 => { status => 'todo',        claimed_by => undef, updated => 'T1' },
    3 => { status => 'in-progress', claimed_by => 'a', updated => 'T1' },
  };
  my $after = {
    1 => { status => 'in-progress', claimed_by => 'a', updated => 'T1' },  # unchanged -> stuck
    2 => { status => 'todo',        claimed_by => undef, updated => 'T1' }, # not claimed -> ignore
    3 => { status => 'done',        claimed_by => 'a', updated => 'T2', terminal => 1 },  # advanced -> not stuck
  };
  is_deeply [ $f->_stuck_tasks( $before, $after, $eng ) ], [1],
    'only the unchanged claimed task is stuck';

  # blocked task is never stuck
  my $b2 = { 1 => { status => 'in-progress', claimed_by => 'a', updated => 'T1' } };
  my $a2 = { 1 => { status => 'in-progress', claimed_by => 'a', updated => 'T1', blocked => 1 } };
  is_deeply [ $f->_stuck_tasks( $b2, $a2, $eng ) ], [], 'blocked task drops out';

  # Engagement is the gate: same unchanged card, no evidence the agent ever
  # wrote to it, and no engagement record at all (#158).
  is_deeply [ $f->_stuck_tasks( $before, $after,
      { seen => 0, ids => {}, claims => {} } ) ], [],
    'a card the agent never touched is not stuck';
  is_deeply [ $f->_stuck_tasks( $before, $after ) ], [],
    'no engagement record => nothing is stuck';

  # Touched by the agent, but held by somebody else.
  is_deeply [ $f->_stuck_tasks( $before, $after,
      { seen => 0, ids => { 1 => 1 }, claims => { 'someone-else' => 1 } } ) ], [],
    "a stranger's card is not stuck even when the agent touched it";
};

# ---------------------------------------------------------------------------
# Unit: attempts counter
# ---------------------------------------------------------------------------

subtest 'attempts counter' => sub {
  my $repo = tempdir( CLEANUP => 1 );
  my $f = App::karr::Foundation->new;
  is $f->_bump_attempts( $repo, 7 ), 1, 'first bump => 1';
  is $f->_bump_attempts( $repo, 7 ), 2, 'second bump => 2';
  is $f->_state_get( $repo, 'attempts' )->{7}, 2, 'persisted in state';
  $f->_reset_attempts( $repo, 7 );
  ok ! exists $f->_state_get( $repo, 'attempts' )->{7}, 'reset removes key';
};

# ---------------------------------------------------------------------------
# Unit: exponential cooldown
# ---------------------------------------------------------------------------

subtest 'exponential cooldown' => sub {
  my $repo = tempdir( CLEANUP => 1 );
  my $f = App::karr::Foundation->new;
  my $karr = { cooldown_base => 1, cooldown_max => 4 };
  is $f->_set_cooldown( $repo, $karr ), 1, 'level0 => 1m';
  ok $f->_cooldown_active( $repo ), 'active right after set';
  is $f->_set_cooldown( $repo, $karr ), 2, 'level1 => 2m';
  is $f->_set_cooldown( $repo, $karr ), 4, 'level2 => 4m';
  is $f->_set_cooldown( $repo, $karr ), 4, 'level3 capped at 4m';
  $f->_clear_cooldown( $repo );
  is $f->_state_get( $repo, 'cooldown_level' ), 0, 'cleared level back to 0';
  $f->_state_set( $repo, cooldown_until => time - 1 );
  ok ! $f->_cooldown_active( $repo ), 'past timestamp => inactive';
};

# ---------------------------------------------------------------------------
# Unit: auto-block via BoardStore
# ---------------------------------------------------------------------------

subtest '_autoblock_task' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, { status => 'in-progress', claimed_by => 'a' } );
  my $f = App::karr::Foundation->new;
  ok $f->_autoblock_task( $repo, 1, 'auto: nope', { a => 1 } ),
    'autoblock returns true';
  my $t = task_by_id( $repo, 1 );
  ok $t->has_blocked, 'task is blocked';
  is $t->block_reason, 'auto: nope', 'block reason stored';
};

subtest '_autoblock_task refuses somebody else\'s card' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, { status => 'in-progress', claimed_by => 'human-alice' } );
  my $f = App::karr::Foundation->new;
  # The ownership test lives at the write too, not only in _stuck_tasks (#158).
  ok ! $f->_autoblock_task( $repo, 1, 'auto: nope', { 'fake-agent' => 1 } ),
    'autoblock declines a card the agent does not hold';
  ok ! task_by_id( $repo, 1 )->has_blocked, 'and the card is untouched';
  ok ! $f->_autoblock_task( $repo, 1, 'auto: nope' ),
    'no claim set at all declines as well';
  ok ! task_by_id( $repo, 1 )->has_blocked, 'still untouched';
};

# ---------------------------------------------------------------------------
# Integration: drain=false runs the command only once
# ---------------------------------------------------------------------------

subtest 'drain=false is single-shot' => sub {
  my $repo  = make_git_repo();
  seed_board( $repo, { status => 'todo' }, { status => 'todo' }, { status => 'todo' } );
  my $agent = mover($repo);

  my $f = App::karr::Foundation->new;
  $f->_drain_repo( $repo, { command => $agent, max_runtime => 60, drain => 0 } );

  my @done = grep { task_by_id( $repo, $_ )->status eq 'done' } ( 1, 2, 3 );
  is scalar @done, 1, 'only one task advanced (single run)';
};
}

# =========================================================================
# 34-foundation-command.t
# =========================================================================
{
    package K402::T34;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use lib 't/lib';
use TestGit qw( require_git_c );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use YAML::XS qw( Dump );

use App::karr::Git;
use App::karr::Task;
use App::karr::Foundation;

my $repo = path( tempdir( CLEANUP => 1 ) );

subtest '_agent_command resolution precedence' => sub {
  my $f = App::karr::Foundation->new( _config_data => {} );

  is $f->_agent_command( $repo, {} ), undef,
    'no agent configured -> undef';

  is $f->_agent_command( $repo, { command => 'foo' } ), 'foo',
    '.karr command used';

  is $f->_agent_command( $repo, { command => 'foo', claude => 1 } ), 'foo',
    'explicit command wins over claude: true';

  is $f->_agent_command( $repo, { claude => 1 } ),
    'claude -p "$PROMPT" --permission-mode bypassPermissions --max-turns 30',
    'claude: true synthesizes the canonical command';

  is $f->_agent_command( $repo,
    { claude => 1, claude_bin => 'claude_with_minimax', claude_max_turns => 5, claude_permission_mode => 'plan' } ),
    'claude_with_minimax -p "$PROMPT" --permission-mode plan --max-turns 5',
    'claude_bin and knobs override the defaults';
};

subtest 'config-level defaults and CLI override' => sub {
  my $fd = App::karr::Foundation->new( _config_data => { default_command => 'gd' } );
  is $fd->_agent_command( $repo, { command => 'foo' } ), 'gd',
    'config default_command beats .karr command';

  my $fc = App::karr::Foundation->new( command => 'cli', _config_data => { default_command => 'gd' } );
  is $fc->_agent_command( $repo, { command => 'foo' } ), 'cli',
    'CLI --command wins over everything';

  my $fg = App::karr::Foundation->new( _config_data => { claude => 1 } );
  like $fg->_agent_command( $repo, {} ), qr/^claude -p "\$PROMPT"/,
    'global claude: true applies when no per-repo agent';
};

subtest '_prompt_for precedence' => sub {
  my $f = App::karr::Foundation->new( _config_data => { default_prompt => 'CFG' } );
  is $f->_prompt_for( { prompt => 'KARR' } ), 'KARR', '.karr prompt wins';
  is $f->_prompt_for( {} ), 'CFG', 'config default_prompt next';

  my $f2 = App::karr::Foundation->new( _config_data => {} );
  like $f2->_prompt_for( {} ), qr/karr-coordinator skill/, 'built-in default last';
};

subtest '$PROMPT is substituted into the command at run time' => sub {
  my $rdir = path( tempdir( CLEANUP => 1 ) );
  my $f = App::karr::Foundation->new( _config_data => {} );

  my ( $code, $out ) = $f->_run_command( $rdir, {}, 'printf "%s" "$PROMPT"' );
  like $out, qr/karr-coordinator skill/, 'default prompt reaches $PROMPT';

  my ( $c2, $o2 ) = $f->_run_command( $rdir, { prompt => 'CUSTOM-PROMPT' }, 'printf "%s" "$PROMPT"' );
  is $o2, 'CUSTOM-PROMPT', 'per-repo prompt overrides';
};

subtest '_print_overview renders a board summary' => sub {
  my $rdir = path( tempdir( CLEANUP => 1 ) );
  system( 'git', 'init', '-q', "$rdir" );
  system( 'git', '-C', "$rdir", 'config', 'user.email', 'o@test.com' );
  system( 'git', '-C', "$rdir", 'config', 'user.name', 'O' );
  my $git = App::karr::Git->new( dir => "$rdir" );
  $git->write_ref( 'refs/karr/config', Dump( { version => 1 } ) );
  $git->write_ref( 'refs/karr/meta/next-id', "3\n" );
  require App::karr::BoardStore;
  my $store = App::karr::BoardStore->new( git => $git );
  $store->save_task( App::karr::Task->new( id => 1, title => 'A', status => 'in-progress', priority => 'medium', class => 'standard' ) );
  $store->save_task( App::karr::Task->new( id => 2, title => 'B', status => 'todo', priority => 'medium', class => 'standard' ) );

  my $f = App::karr::Foundation->new( _config_data => {} );
  my $out = '';
  {
    local *STDOUT;
    open STDOUT, '>', \$out or die $!;
    $f->_print_overview( [$rdir] );
  }
  like $out, qr/\Q@{[ $rdir->basename ]}\E/, 'board name shown';
  like $out, qr/2 tasks/, 'task total shown';
  like $out, qr/in-progress:1/, 'status counts shown';
  like $out, qr/in-progress: #1/, 'in-progress ids listed';
};
}

# =========================================================================
# 150-foundation-autoblock-ownership.t
# =========================================================================
{
    package K402::T150;
    use Test::More;
    local %ENV = %ENV;

# Ticket #158: karr-foundation auto-blocked cards its agent never touched.
#
# _stuck_tasks promised "tasks the agent engaged (claimed / in-progress) but
# did not move" and tested only `defined claimed_by || status eq in-progress` --
# who held the claim was never compared against anything. Every drain iteration
# in which the agent moved some *other* card therefore charged an attempt
# against every card somebody else was holding, and at max_attempts (default 2,
# both consumable inside one drain) foundation wrote
# `auto-block: no progress after N attempts (foundation)` onto a stranger's
# in-progress card and pushed it -- a destructive write to shared board state
# about work it never attempted, with a reason that is factually wrong.
#
# Engagement is now proven from the board's own activity log: foundation runs
# the agent with KARR_ROLE=agent, so the agent's karr writes land under the
# `agent` identity, and only tasks named there -- unclaimed, or held under a
# claim name the agent itself wrote with -- can be penalized. Both halves of
# that rule are pinned below, plus the trade-off it takes when the evidence is
# missing: no auto-block at all beats blocking the wrong card.

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use lib 't/lib';
use TestGit qw( require_git_c );
use Path::Tiny qw( path tempdir );

use App::karr::Foundation;
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;

# Isolate HOME so the default ~/.config/karr-foundation/config.yml path
# cannot resolve to a real file on the machine running the tests. Every
# subtest below constructs its own App::karr::Foundation with no --config,
# and _drain_repo reaches that default path (via _run_mode), so this covers
# the whole file rather than one subtest the way t/30-foundation.t does.
local $ENV{HOME} = tempdir( CLEANUP => 1 );

sub make_git_repo {
  my $dir = tempdir( CLEANUP => 1 );
  system( 'git', '-C', "$dir", 'init', '-q' ) == 0 or die "git init";
  system( 'git', '-C', "$dir", 'config', 'user.email', 'a@b.invalid' ) == 0 or die;
  system( 'git', '-C', "$dir", 'config', 'user.name', 'T' ) == 0 or die;
  return $dir;
}

sub seed_board {
  my ( $repo, @specs ) = @_;
  my $store = App::karr::BoardStore->new(
    git => App::karr::Git->new( dir => "$repo" ) );
  for my $spec ( @specs ) {
    my $id = $store->allocate_next_id;
    $store->save_task(
      App::karr::Task->new( id => $id, title => "task $id", %$spec ) );
  }
  return $store;
}

sub task_by_id {
  my ( $repo, $id ) = @_;
  return App::karr::BoardStore->new(
    git => App::karr::Git->new( dir => "$repo" ) )->find_task( $id );
}

# A fake agent acting on one fixed task id ($KARR_FAKE_TASK) -- never on
# "whatever is open", so it cannot wander onto the bystander card the test is
# watching. In the logging modes it writes what a real karr client writes: the
# card *and* the activity-log entry under the agent identity. 'silent' skips
# the log, standing in for an agent command that never calls karr.
sub write_fake_agent {
  my ( $dir ) = @_;
  my $lib    = path('lib')->absolute->stringify;
  my $script = path($dir)->child('fake-agent.pl');
  $script->spew_utf8(<<'PERL');
use strict;
use warnings;
my $repo = $ENV{KARR_REPO} or die "no KARR_REPO\n";
my $id   = $ENV{KARR_FAKE_TASK} // 1;
my $mode = $ENV{KARR_FAKE_MODE} // 'finish';
require App::karr::Git;
require App::karr::BoardStore;
require App::karr::ActivityLog;
my $store = App::karr::BoardStore->new(
  git => App::karr::Git->new( dir => $repo ) );
my $t = $store->find_task($id) or exit 0;

sub record {
  my ( $task, $action ) = @_;
  App::karr::ActivityLog->new( git => $store->git, role => 'agent' )->log_entry(
    agent   => 'fake-agent',
    action  => $action,
    task_id => $task->id + 0,
    detail  => $task->status,
  );
}

if ( $mode eq 'finish' ) {
  exit 0 if $t->status eq 'done';
  $t->status('done');
  $store->save_task($t);
  record( $t, 'move' );
  print "agent: finished task $id\n";
}
elsif ( $mode eq 'claim-stall' || $mode eq 'claim-stall-silent' ) {
  if ( $t->status ne 'in-progress' ) {
    $t->status('in-progress');
    $t->claimed_by('fake-agent');
    $store->save_task($t);
    record( $t, 'move' ) unless $mode eq 'claim-stall-silent';
  }
  else {
    print "agent: no idea how to proceed on $id\n";
  }
}
PERL
  return qq{$^X -I"$lib" "$script"};
}

sub autoblock_lines {
  my ( $repo ) = @_;
  my $log = path($repo)->child('.karr.log');
  return () unless $log->exists;
  return grep { /AUTOBLOCK/ } $log->lines_utf8( { chomp => 1 } );
}

# ---------------------------------------------------------------------------

subtest "a stranger's in-progress card survives a drain spent elsewhere" => sub {
  my $repo = make_git_repo();
  seed_board( $repo,
    { status => 'in-progress', claimed_by => 'human-alice' },   # 1: not ours
    { status => 'todo' },                                       # 2: the work
  );
  my $agent = write_fake_agent( $repo );

  my $f = App::karr::Foundation->new;
  local $ENV{KARR_FAKE_MODE} = 'finish';
  local $ENV{KARR_FAKE_TASK} = 2;
  # Defaults everywhere else: max_attempts 2, drain on, as the report had it.
  $f->_drain_repo( $repo,
    { command => $agent, max_runtime => 60, max_iterations => 6 } );

  is task_by_id( $repo, 2 )->status, 'done', 'the agent finished its own task';

  my $held = task_by_id( $repo, 1 );
  ok ! $held->has_blocked, "the human's card is not blocked"
    or diag( 'block reason: ' . $held->block_reason );
  is $held->status, 'in-progress', 'and still in-progress';
  is $held->claimed_by, 'human-alice', 'and still hers';

  is_deeply [ autoblock_lines( $repo ) ], [], 'nothing was auto-blocked at all';
  my $attempts = $f->_state_get( $repo, 'attempts' ) // {};
  ok ! exists $attempts->{1}, 'no attempt was ever charged against her card';
};

subtest "the agent's own stalled card is still auto-blocked" => sub {
  my $repo = make_git_repo();
  seed_board( $repo,
    { status => 'todo' },                                       # 1: the work
    { status => 'in-progress', claimed_by => 'human-alice' },   # 2: bystander
  );
  my $agent = write_fake_agent( $repo );

  my $f = App::karr::Foundation->new;
  local $ENV{KARR_FAKE_MODE} = 'claim-stall';
  local $ENV{KARR_FAKE_TASK} = 1;
  $f->_drain_repo( $repo,
    { command => $agent, max_runtime => 60, max_attempts => 2,
      max_iterations => 6 } );

  my $own = task_by_id( $repo, 1 );
  ok $own->has_blocked, 'the card the agent claimed and stalled on is blocked';
  like $own->block_reason, qr/^auto-block: no progress after 2 attempts/,
    'with the auto-block reason';
  is scalar( grep { /task#1:/ } autoblock_lines( $repo ) ), 1,
    'and one AUTOBLOCK line names it';

  ok ! task_by_id( $repo, 2 )->has_blocked,
    'the bystander card is untouched by that same drain';
  is scalar( grep { /task#2:/ } autoblock_lines( $repo ) ), 0,
    'and never appears in the log';
};

subtest 'no identity evidence => no auto-block' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, { status => 'todo' } );
  my $agent = write_fake_agent( $repo );

  my $f = App::karr::Foundation->new;
  # Same stall as above, from an agent that never writes through karr, so the
  # board carries no record of who engaged the card. Foundation must not guess:
  # a drain that ends without blocking costs an iteration, a wrong block costs
  # somebody their card.
  local $ENV{KARR_FAKE_MODE} = 'claim-stall-silent';
  local $ENV{KARR_FAKE_TASK} = 1;
  my $res = $f->_drain_repo( $repo,
    { command => $agent, max_runtime => 60, max_attempts => 2,
      max_iterations => 6 } );

  my $t = task_by_id( $repo, 1 );
  is $t->status, 'in-progress', 'the card was claimed and left in-progress';
  ok ! $t->has_blocked, 'but nothing is blocked without engagement evidence';
  is_deeply [ autoblock_lines( $repo ) ], [], 'and nothing is logged as blocked';
  is $res->{outcome}, 'idle', 'the drain ends idle instead';
};
}

# =========================================================================
# 152-foundation-error-scan-ordering.t
# =========================================================================
{
    package K402::T152;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use lib q{t/lib};
use TestGit qw( require_git_c );
use Path::Tiny qw( path tempdir );

use App::karr::Foundation;
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Encoding qw( json_decode );
use TestAgent qw( mover );

# Ticket #160: foundation scanned an agent's whole transcript for bare
# substrings -- network, quota, credentials, 401, 403, 429, 503 -- before it
# looked at what the run had done. An agent working a karr board prints the
# board, so a backlog line reading "retry the network fetch on 503" and a
# diffstat of 403 changed lines both classified a run that exited 0 and moved
# a card as a common error: the drain aborted, the progress was credited to
# nobody, and the cooldown climbed 1m, 2m, 4m ... 64m without ever resetting,
# because the next run printed the same words.
#
# Two rules come out of that, and this file holds both halves of each: what the
# run DID outranks what it PRINTED (a run that moved the board is never
# reclassified by its own output), and a symptom word only counts next to a
# failure word or inside a phrase an API really emits. Neither may cost the
# feature its reason to exist -- a genuine rate limit reported by an agent that
# still exits 0 has to keep triggering the backoff.

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

sub make_git_repo {
  my $dir = tempdir( CLEANUP => 1 );
  system( 'git', '-C', "$dir", 'init', '-q' ) == 0                          or die "git init";
  system( 'git', '-C', "$dir", 'config', 'user.email', 'a@b.invalid' ) == 0 or die;
  system( 'git', '-C', "$dir", 'config', 'user.name', 'T' ) == 0            or die;
  return $dir;
}

sub seed_board {
  my ( $repo, @titles ) = @_;
  my $store = App::karr::BoardStore->new(
    git => App::karr::Git->new( dir => "$repo" ) );
  for my $title ( @titles ) {
    my $id = $store->allocate_next_id;
    # todo, not backlog: a backlog card is held back and not actionable
    # (ticket k306), so the drain would stop after its first run.
    $store->save_task( App::karr::Task->new(
      id => $id, title => $title, status => 'todo' ) );
  }
}

sub tasks_of {
  my ( $repo ) = @_;
  return App::karr::BoardStore->new(
    git => App::karr::Git->new( dir => "$repo" ) )->load_tasks;
}

sub state_data {
  my ( $repo ) = @_;
  my $file = path( $repo )->child('.karr.state');
  return {} unless $file->exists;
  return json_decode( $file->slurp_utf8 );
}

sub log_of {
  my ( $repo ) = @_;
  my $file = path( $repo )->child('.karr.log');
  return $file->exists ? $file->slurp_utf8 : '';
}

# The fake agents are sh commands (k402): what one prints comes from a file in
# the repo, what it moves is prepared by TestAgent's mover -- one card per run,
# by board state only. Call these after the cards exist. No real agent ever.

# Verbatim in shape: what a rate-limited claude CLI prints before exiting 0.
my $RATE_LIMIT =
  qq(API Error: 429 {"type":"error","error":{"type":"rate_limit_error"}}\n);

# The command that prints $text.
sub printer {
  my ( $repo, $file, $text ) = @_;
  path($repo)->child($file)->spew_utf8($text);
  return "cat $file";
}

# ---------------------------------------------------------------------------
# The patterns: ordinary agent output
# ---------------------------------------------------------------------------

subtest 'ordinary agent output is not a common error' => sub {
  my $f   = App::karr::Foundation->new;
  my $pat = $f->_error_patterns( {} );

  my @mundane = (
    [ 'a backlog line about networking'    =>
      "#1 backlog retry the network fetch on 503\n#2 backlog tidy the parser\n" ],
    [ 'a diffstat with 403 changed lines'  =>
      " lib/App/karr/Foundation.pm | 403 ++++++++-----\n"
      . " 1 file changed, 403 insertions(+), 261 deletions(-)\n" ],
    [ 'a commit hash'                      => "commit 4291d403b529f401e503bc0e\n" ],
    [ 'a source line number'               => "at lib/App/karr/Foundation.pm line 403.\n" ],
    [ 'a ticket about rate limiting'       => "#12 todo add rate limiting to the api client\n" ],
    [ 'a ticket about credentials'         => "#13 todo document the credentials file format\n" ],
    [ 'a ticket about quotas'              => "#15 backlog quota accounting for the runner\n" ],
    [ 'byte and millisecond counts'        => "read 429 bytes in 503ms\n" ],
    [ 'a ref path holding a task id'       => "wrote refs/karr/tasks/403/data\n" ],
    [ 'an ordinary success line'           => "all tests passed\n" ],
  );

  for my $case ( @mundane ) {
    my ( $what, $text ) = @$case;
    is $f->_match_error( $text, $pat ), undef, "not an error: $what";
  }
  is $f->_match_error( '', $pat ), undef, 'and neither is an empty transcript';
};

# ---------------------------------------------------------------------------
# The patterns: what the scan exists for
# ---------------------------------------------------------------------------

my @GENUINE = (
    [ 'rate limit'            =>
      'API Error: 429 {"type":"error","error":{"type":"rate_limit_error"}}' ],
    [ 'rate limit'            => 'Error: rate limit exceeded, retry later' ],
    [ 'usage limit'           => 'Claude AI usage limit reached|1786560000' ],
    [ 'authentication'        =>
      'API Error: 401 {"type":"error","error":{"type":"authentication_error"}}' ],
    [ 'invalid api key'       => 'Invalid API key - Please run /login' ],
    [ 'credentials'           => 'invalid credentials for the configured account' ],
    [ '403'                   => 'Request failed with status code 403' ],
    [ 'too many requests'     => '429 Too Many Requests' ],
    [ 'service unavailable'   => 'HTTP/1.1 503 Service Unavailable' ],
    [ 'overloaded'            =>
      'API Error: 529 {"type":"error","error":{"type":"overloaded_error"}}' ],
    [ 'quota'                 => 'your quota has been exceeded, try again tomorrow' ],
    [ 'network'               => 'Error: network error while contacting the API' ],
    [ 'connection'            => 'connection reset by peer' ],
    [ 'connection'            => 'connect ECONNREFUSED 127.0.0.1:443' ],
    [ 'name resolution'       => 'could not resolve host: api.anthropic.invalid' ],
    [ 'timed out'             => 'request timed out after 30s' ],
    [ 'internal server error' => '500 Internal Server Error' ],
);

subtest 'genuine API failures are still caught' => sub {
  my $f   = App::karr::Foundation->new;
  my $pat = $f->_error_patterns( {} );

  for my $case ( @GENUINE ) {
    my ( $name, $text ) = @$case;
    is $f->_match_error( "$text\n", $pat ), $name, "caught as '$name': $text";
  }
};

subtest 'the pre-filter agrees with the patterns it skips for' => sub {
  # Each default pattern carries the lowercase literals it cannot match
  # without, and _match_error runs index() for those before the regex — a
  # transcript is megabytes and these patterns are not substrings any more. A
  # trigger that does not occur in what its own pattern matches would switch
  # that pattern off in silence, so the two are checked against each other.
  my $f   = App::karr::Foundation->new;
  my $pat = $f->_error_patterns( {} );

  for my $entry ( @$pat ) {
    my ( $name, $triggers, $re ) = @$entry;
    ok scalar @$triggers, "'$name' carries at least one trigger";
    is scalar( grep { $_ ne lc $_ } @$triggers ), 0,
      "'$name' triggers are lowercase (index() is not case-insensitive)";
    for my $case ( @GENUINE ) {
      my $text = $case->[1];
      next unless $text =~ $re;    # this pattern claims that string
      ok scalar( grep { index( lc $text, $_ ) >= 0 } @$triggers ),
        "'$name' triggers on a string its own regex matches: $text";
    }
  }
};

subtest 'custom error_patterns stay literal substrings' => sub {
  my $f  = App::karr::Foundation->new;
  my $cp = $f->_error_patterns( { error_patterns => [ 'my custom api error' ] } );
  is $f->_match_error( "blah MY CUSTOM API ERROR blah", $cp ), 'my custom api error',
    'a board-configured pattern matches as written, case-insensitively';
  is $f->_match_error( "nothing to see here\n", $cp ), undef, 'and only where it occurs';
};

# ---------------------------------------------------------------------------
# Ordering: what the run did outranks what it printed
# ---------------------------------------------------------------------------

subtest 'a chatty healthy board drains and never cools down' => sub {
  my $repo = make_git_repo();
  seed_board( $repo,
    'retry the network fetch on 503', 'tidy the parser', 'update the docs' );
  # What the agent's own `karr list --compact` prints, plus a diffstat.
  my $listing = join '', map { "#" . $_->id . " todo " . $_->title . "\n" } tasks_of( $repo );
  $listing .= " lib/App/karr/Foundation.pm | 403 ++++++++-----\n"
    . " 1 file changed, 403 insertions(+), 261 deletions(-)\n";
  my $agent = printer( $repo, 'listing.txt', $listing ) . '; ' . mover($repo);
  $repo->child('.karr')->spew_utf8( "command: $agent\nmax_runtime: 60\n" );

  my $f = App::karr::Foundation->new( _config_data => {}, force => 1 );
  $f->_process_repo( $repo );

  my $log = log_of( $repo );
  like $log, qr/retry the network fetch on 503/,
    'the agent really printed the backlog line that used to trip the scan';
  like $log, qr/\Q| 403 ++++\E/,
    'and the diffstat that used to trip it on 403';
  unlike $log, qr/COMMON-ERROR/, 'neither was classified as a common error';

  is scalar( grep { $_->status ne 'done' } tasks_of( $repo ) ), 0,
    'the whole board drained in this one run';

  my $state = state_data( $repo );
  ok ! $state->{cooldown_level}, 'no cooldown level was raised';
  ok ! $state->{cooldown_until}, 'and no cooldown is pending';
  ok ! exists $state->{last_error}, 'nothing was recorded as the last error';
};

subtest 'progress outranks an error the same run reported' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, 'tidy the parser', 'update the docs' );
  # Hits the wall after getting one card moved.
  my $agent = mover($repo) . '; ' . printer( $repo, 'limited.txt', $RATE_LIMIT );

  my $f = App::karr::Foundation->new( _config_data => {} );
  my $res = $f->_drain_repo( $repo,
    { command => $agent, max_runtime => 60, max_iterations => 3 } );

  is $res->{outcome}, 'progress',
    'a run that moved a card is progress even though it printed a real 429';
  like log_of( $repo ), qr/NOTE 'rate limit' in output, but the board moved/,
    'the suppressed match is still told to the operator';
  unlike log_of( $repo ), qr/COMMON-ERROR rate limit/,
    'but it is not charged as a common error';
  ok ! exists state_data( $repo )->{last_error},
    'and no last_error is left behind for it';
};

# ---------------------------------------------------------------------------
# The other half: a genuine failure must still back off
# ---------------------------------------------------------------------------

subtest 'a real rate limit with nothing moved is still a common error' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, 'tidy the parser' );
  # Nothing moves: the agent could not work.
  my $agent = printer( $repo, 'limited.txt', $RATE_LIMIT );

  my $f = App::karr::Foundation->new( _config_data => {} );
  my $res = $f->_drain_repo( $repo, { command => $agent, max_runtime => 60 } );

  is $res->{outcome}, 'common-error', 'outcome common-error';
  is $res->{exit}, 0, 'even though the agent exited 0';
  is state_data( $repo )->{last_error}, 'rate limit', 'last_error recorded';
  like log_of( $repo ), qr/COMMON-ERROR rate limit -- agent exited 0, run discarded/,
    'the log says why an exit-0 run did not count';
  ok ! ( grep { $_->has_blocked } tasks_of( $repo ) ), 'no task penalized for it';
};

subtest 'the cooldown grows on a real error and resets after a good run' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, 'tidy the parser', 'update the docs' );
  # Rate limited while the flag file is there, one card moved per run after.
  my $agent = 'if [ -e RATE-LIMITED ]; then '
    . printer( $repo, 'limited.txt', $RATE_LIMIT ) . '; else ' . mover($repo) . '; fi';
  $repo->child('.karr')->spew_utf8(
    "command: $agent\nmax_runtime: 60\ncooldown_base: 1\ncooldown_max: 8\n" );

  my $flag = $repo->child('RATE-LIMITED');
  $flag->spew_utf8('1');

  my $f = App::karr::Foundation->new( _config_data => {}, force => 1 );

  $f->_process_repo( $repo );
  is state_data( $repo )->{cooldown_level}, 1, 'first failure => level 1';
  is state_data( $repo )->{last_error}, 'rate limit', 'and last_error names it';
  ok $f->_cooldown_active( $repo ), 'the board is now in cooldown';

  # The one place a human looks at a parked board says why it is parked.
  my $out = '';
  {
    local *STDOUT;
    open STDOUT, '>', \$out or die $!;
    $f->_print_overview( [ $repo ] );
  }
  like $out, qr/cooldown \d+s \(rate limit\)/,
    'the overview names the error that parked the board, not just the wait';

  # A second failing run once that cooldown has expired (no waiting: the
  # deadline is state, so move it into the past).
  $f->_state_set( $repo, cooldown_until => 1 );
  $f->_process_repo( $repo );
  is state_data( $repo )->{cooldown_level}, 2, 'second failure => level 2';

  # Rate limit lifted.
  $flag->remove;
  $f->_state_set( $repo, cooldown_until => 1 );
  $f->_process_repo( $repo );

  my $state = state_data( $repo );
  is $state->{cooldown_level}, 0, 'a good run resets the level to 0';
  is $state->{cooldown_until}, 0, 'and clears the pending cooldown';
  ok ! exists $state->{last_error},
    'the stale last_error is gone, so last_exit: 0 no longer contradicts it';
  is scalar( grep { $_->status ne 'done' } tasks_of( $repo ) ), 0,
    'and the board drained once the agent could work again';
};
}

# =========================================================================
# 165-max-runtime-zero-drain.t
# =========================================================================
{
    package K402::T165;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use lib q{t/lib};
use TestGit qw( require_git_c );
use Path::Tiny qw( path tempdir );

use App::karr::Foundation;
use App::karr::Git;
use App::karr::BoardStore;
use TestAgent qw( mover );

# Isolate HOME so the default ~/.config/karr-foundation/config.yml path
# cannot resolve to a real file on the machine running the tests. Every
# subtest below constructs its own App::karr::Foundation with no --config,
# and _drain_repo reaches that default path (via _run_mode), so this covers
# the whole file rather than one subtest the way t/30-foundation.t does.
local $ENV{HOME} = tempdir( CLEANUP => 1 );

# ---------------------------------------------------------------------------
# Helpers (mirrors t/31-foundation-drain.t)
# ---------------------------------------------------------------------------

sub make_git_repo {
  my $dir = tempdir( CLEANUP => 1 );
  system( 'git', '-C', "$dir", 'init', '-q' ) == 0          or die "git init";
  system( 'git', '-C', "$dir", 'config', 'user.email', 'a@b.invalid' ) == 0 or die;
  system( 'git', '-C', "$dir", 'config', 'user.name', 'T' ) == 0 or die;
  return $dir;
}

sub seed_board {
  my ( $repo, @specs ) = @_;
  my $git   = App::karr::Git->new( dir => "$repo" );
  my $store = App::karr::BoardStore->new( git => $git );
  for my $spec ( @specs ) {
    my $id = $store->allocate_next_id;
    my $t  = App::karr::Task->new( id => $id, title => "task $id", %$spec );
    $store->save_task( $t );
  }
  return ( $git, $store );
}

sub task_by_id {
  my ( $repo, $id ) = @_;
  my $git = App::karr::Git->new( dir => "$repo" );
  return App::karr::BoardStore->new( git => $git )->find_task( $id );
}

# ---------------------------------------------------------------------------
# Ticket #165
#
# `max_runtime: 0` is documented to disable the per-run timeout entirely, but
# the same knob was also the drain's wall-clock budget. The drain check
# `( time - $loop_start ) >= $max_runtime` is `>= 0` then — always true — so
# the drain ends after a single agent invocation even when `drain: true`
# (default) and the board still has actionable work to do.
# ---------------------------------------------------------------------------

subtest 'max_runtime: 0 does not bound the drain' => sub {
  my $repo  = make_git_repo();
  seed_board( $repo,
    { status => 'todo' }, { status => 'todo' }, { status => 'todo' } );
  my $agent = mover($repo);

  my $f = App::karr::Foundation->new;

  # Same shape as the bug hunt's reproduction: drain: true (default),
  # max_iterations: 3, agent that moves the board on every call. With the bug
  # only one task advances; with the fix all three do.
  my $res = $f->_drain_repo( $repo,
    { command => $agent, max_runtime => 0, max_iterations => 3 } );

  is $res->{outcome}, 'progress', 'outcome progress';
  ok ! $f->_has_actionable_tasks( $repo ),
    'board fully drained (all three tasks advanced) under max_runtime: 0';

  my $done = 0;
  $done++ for grep { task_by_id( $repo, $_ )->status eq 'done' } ( 1, 2, 3 );
  is $done, 3, 'three agent invocations this drain (not one)';
};

subtest 'a max_runtime above zero still bounds the drain' => sub {
  # The other half of the knob: the drain's wall-clock budget. Every run sleeps
  # one second and moves one of six cards -- a run that moves nothing would end
  # the drain by itself -- so the budget is spent with cards still open and
  # max_iterations far off. How many runs fit depends on the machine, never more
  # than four. The same value is each run's own timeout, so it is four seconds:
  # one run has three of them to spare on a slow host.
  my $repo = make_git_repo();
  seed_board( $repo, ( { status => 'todo' } ) x 6 );

  my $f = App::karr::Foundation->new;
  my $res = $f->_drain_repo( $repo,
    { command => 'sleep 1; ' . mover($repo), max_runtime => 4,
      max_iterations => 50 } );

  is $res->{exit},    0,          'no run was cut off by the timeout';
  is $res->{outcome}, 'progress', 'every run moved a card';
  my $done = grep { task_by_id( $repo, $_ )->status eq 'done' } 1 .. 6;
  cmp_ok $done, '>=', 1, 'at least one run finished its card';
  cmp_ok $done, '<',  6, 'the drain stopped on the wall clock, with cards still open';
};
}

# =========================================================================
# 185-foundation-ticket-mode.t
# =========================================================================
{
    package K402::T185;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use lib q{t/lib};
use TestGit qw( require_git_c );
use Path::Tiny qw( path tempdir );
use Time::Piece;

use App::karr::Foundation;
use App::karr::Foundation::Picker;
use App::karr::AgentName qw( agent_name );
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use TestAgent qw( mover );

# Ticket #185: `mode: ticket` runs the agent once, about one card foundation
# names, and comes back. What is tested here is the difference to `drain:
# false`, which also runs once: the run is *about* a ticket. So every assertion
# below is about which card was chosen, how the agent was told, and what the
# result says about that card -- not about the number of runs alone.

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

sub make_git_repo {
  my $dir = tempdir( CLEANUP => 1 );
  system( 'git', '-C', "$dir", 'init', '-q' ) == 0 or die "git init";
  system( 'git', '-C', "$dir", 'config', 'user.email', 'a@b.invalid' ) == 0 or die;
  system( 'git', '-C', "$dir", 'config', 'user.name', 'T' ) == 0 or die;
  return $dir;
}

sub seed_board {
  my ( $repo, @specs ) = @_;
  my $git   = App::karr::Git->new( dir => "$repo" );
  my $store = App::karr::BoardStore->new( git => $git );
  for my $spec ( @specs ) {
    my $id = $store->allocate_next_id;
    $store->save_task( App::karr::Task->new( id => $id, title => "task $id", %$spec ) );
  }
  return $store;
}

sub task_by_id {
  my ( $repo, $id ) = @_;
  my $git = App::karr::Git->new( dir => "$repo" );
  return App::karr::BoardStore->new( git => $git )->find_task( $id );
}

# One line per invocation holding the id the run was given, so a test can prove
# both which card was named and how many agent runs happened -- and the prompt
# of the last run, which is the other half of how the assignment travels.
# $opt{idle}: an agent that only records the run and comes back. It opens no
# repository, so it starts without the karr guard's compile (k402).
sub write_fake_agent {
  my ( $dir, %opt ) = @_;
  my $lib    = path('lib')->absolute->stringify;
  my $script = path($dir)->child('fake-agent.pl');
  $script->spew_utf8(<<'PERL');
use strict;
use warnings;
my $repo = $ENV{KARR_REPO} or die "no KARR_REPO\n";
my $mode = $ENV{KARR_FAKE_MODE} // 'assigned';
path_append( "$repo/runs.log", ( $ENV{KARR_TASK} // '' ) . "\n" );
path_write( "$repo/prompt.txt", $ENV{PROMPT} // '' );
exit 0 if $mode eq 'idle';

require App::karr::Git;
require App::karr::BoardStore;
require App::karr::ActivityLog;
my $store = App::karr::BoardStore->new(
  git => App::karr::Git->new( dir => $repo ) );

my $target;
if ( $mode eq 'assigned' ) {
  my $id = $ENV{KARR_TASK} or die "no KARR_TASK\n";
  $target = $store->find_task($id) or die "no task $id\n";
}
else {
  # 'other': do a card that is not the one this run was given. A board that
  # moved is not a ticket that moved.
  my @open = grep {
    $_ && !$_->has_blocked && $_->status ne 'done' && $_->status ne 'archived'
      && $_->id ne ( $ENV{KARR_TASK} // '' )
  } $store->load_tasks;
  $target = $open[0] or die "nothing else to do\n";
}

$target->status('done');
$store->save_task($target);
App::karr::ActivityLog->new( git => $store->git, role => 'agent' )->log_entry(
  agent   => 'fake-agent',
  action  => 'move',
  task_id => $target->id + 0,
  detail  => 'done',
);

sub path_append { my ( $f, $t ) = @_; open my $fh, '>>', $f or die $!; print {$fh} $t; close $fh }
sub path_write  { my ( $f, $t ) = @_; open my $fh, '>',  $f or die $!; print {$fh} $t; close $fh }
PERL
  return ( $opt{idle} ? 'PERL5OPT=-MTestNoRepo ' : '' ) . qq{$^X -I"$lib" "$script"};
}

sub runs_of {
  my ( $repo ) = @_;
  my $log = path( $repo )->child('runs.log');
  return () unless $log->exists;
  return grep { defined } split /\n/, $log->slurp_utf8;
}

# What a --verbose run printed. A dry run writes no .karr.log -- the terminal is
# the only place its log lines go -- so that is where a test has to read them.
sub capture_stdout {
  my ( $code ) = @_;
  my $file = Path::Tiny->tempfile;
  open my $save, '>&', \*STDOUT or die "dup stdout: $!";
  open STDOUT, '>', "$file"      or die "redirect stdout: $!";
  my $err;
  eval { $code->(); 1 } or $err = $@;
  open STDOUT, '>&', $save or die "restore stdout: $!";
  close $save;
  die $err if defined $err;
  return $file->slurp_utf8;
}

# ---------------------------------------------------------------------------
# Unit: run mode, and the one key it has to share with the old one
# ---------------------------------------------------------------------------

subtest 'mode resolution, with drain: as the older spelling' => sub {
  my $f = App::karr::Foundation->new( _config_data => {} );

  is $f->_run_mode( {} ),                  'drain',  'default is drain';
  is $f->_run_mode( { drain => 1 } ),      'drain',  'drain: true  => drain';
  is $f->_run_mode( { drain => 0 } ),      'single', 'drain: false => single';
  is $f->_run_mode( { mode => 'ticket' } ), 'ticket', 'mode: ticket';
  is $f->_run_mode( { mode => 'drain', drain => 0 } ), 'drain',
    'mode wins over the older drain key in the same file';

  my $g = App::karr::Foundation->new( _config_data => { mode => 'ticket' } );
  is $g->_run_mode( {} ), 'ticket', 'config-wide mode reaches a repo of its own';
  is $g->_run_mode( { drain => 0 } ), 'single',
    'per-repo drain: false beats a config-wide mode';

  my $err = do { local $@; eval { $f->_run_mode( { mode => 'ticekt' } ) }; $@ };
  like $err, qr/Unknown mode 'ticekt'/,
    'a typo is an error, never a silent fall back to draining the board';
};

# ---------------------------------------------------------------------------
# Unit: which card a ticket-mode run is about
# ---------------------------------------------------------------------------

subtest 'ticket selection uses pick eligibility and pick ranking' => sub {
  my $repo = make_git_repo();
  my $f    = App::karr::Foundation->new( _config_data => {} );

  is $f->_select_ticket( $repo ), undef, 'empty board assigns nothing';

  seed_board( $repo,
    { status => 'todo',  priority => 'low' },                        # 1
    { status => 'done',  priority => 'critical' },                   # 2
    { status => 'todo',  priority => 'critical', blocked => 'why' }, # 3
    { status => 'todo',  priority => 'high' },                       # 4
    { status => 'todo',  priority => 'critical',                     # 5
      claimed_by => 'somebody', claimed_at => gmtime->datetime . 'Z' },
  );

  is $f->_select_ticket( $repo ), 4,
    'terminal, blocked and live-claimed cards are all passed over';

  # The crashed-agent case the mode exists for: a claim older than the board's
  # claim_timeout no longer holds the card, or a board whose last open ticket
  # carries one would go quiet for ever -- nothing would run, so nothing would
  # ever reap the claim.
  my $store = App::karr::BoardStore->new(
    git => App::karr::Git->new( dir => "$repo" ) );
  my $stale = $store->find_task( 5 );
  $stale->claimed_at( gmtime( time - 7200 )->datetime . 'Z' );
  $store->save_task( $stale );

  is $f->_select_ticket( $repo ), 5,
    'an expired claim is taken over, and critical outranks high';
};

# ---------------------------------------------------------------------------
# Unit: how the assignment reaches the agent
# ---------------------------------------------------------------------------

subtest 'the ticket travels in $PROMPT and $KARR_TASK' => sub {
  my $f = App::karr::Foundation->new( _config_data => {} );

  my $plain = $f->_prompt_for( {} );
  unlike $plain, qr/task for this run/, 'no assignment without a ticket';

  my $assigned = $f->_prompt_for( {}, 42 );
  like $assigned, qr/task for this run is #42/, 'the id is in the prompt';
  unlike $assigned, qr/pick the next actionable task/,
    'the built-in default no longer tells the agent to choose its own work';

  my $custom = $f->_prompt_for( { prompt => 'CUSTOM' }, 42 );
  like $custom, qr/\ACUSTOM\n\nThe task for this run is #42/,
    'a configured prompt is kept, with the assignment appended after it';

  my $rdir = tempdir( CLEANUP => 1 );
  my ( undef, $out ) = $f->_run_command( $rdir, {}, 'printf "[%s]" "$KARR_TASK"' );
  is $out, '[]', 'KARR_TASK is empty outside ticket mode';
  my ( undef, $out2 ) = $f->_run_command( $rdir, {}, 'printf "[%s]" "$KARR_TASK"', 7 );
  is $out2, '[7]', 'and carries the id in it';
};

# Ticket #281 / ADR 0005: the runner exports KARR_CLAIM into the child, so
# every nested `karr` the agent spawns defaults its claim to the same name.
# The value is `karr agent-name --unique` for this checkout -- the checkout's
# own directory name plus a per-run suffix, minted once and stable for the run.
subtest 'the claim name travels in $KARR_CLAIM' => sub {
  my $f = App::karr::Foundation->new( _config_data => {} );

  my $rdir = tempdir( CLEANUP => 1 );
  my $base = agent_name( dir => "$rdir" );   # same checkout, no suffix
  ok length $base, 'the checkout has a claim-safe base name';

  my ( undef, $out ) = $f->_run_command( $rdir, {}, 'printf "[%s]" "$KARR_CLAIM"' );
  like $out, qr/\A\[\Q$base\E-[a-z0-9]{3}\]\z/,
    'KARR_CLAIM is the checkout name with a per-run suffix';

  # Minted once per child and inherited by every nested call: the two reads a
  # single run makes see one value, not a fresh one each time.
  my ( undef, $twice ) =
    $f->_run_command( $rdir, {}, 'printf "[%s][%s]" "$KARR_CLAIM" "$KARR_CLAIM"' );
  like $twice, qr/\A\[(\Q$base\E-[a-z0-9]{3})\]\[\g{1}\]\z/,
    'the same value within one run, not re-minted per reference';
};

# ---------------------------------------------------------------------------
# Integration: one run, one ticket, and back
# ---------------------------------------------------------------------------

subtest 'ticket mode runs the agent once, on the card it named' => sub {
  my $repo = make_git_repo();
  seed_board( $repo,
    { status => 'todo', priority => 'low' },
    { status => 'todo', priority => 'high' },
    { status => 'todo', priority => 'low' },
  );
  # Records the run and the prompt, then moves the card it was handed.
  my $agent = 'echo "$KARR_TASK" >> runs.log; printf %s "$PROMPT" > prompt.txt; '
    . mover( $repo, 'done', task => 1 );

  my $f = App::karr::Foundation->new( _config_data => {} );
  my $res = $f->_drain_repo( $repo,
    { command => $agent, max_runtime => 60, mode => 'ticket' } );

  is $res->{ticket},  2,          'the run reports which ticket it was about';
  is $res->{outcome}, 'progress', 'the ticket moved';

  my @runs = runs_of( $repo );
  is scalar @runs, 1, 'exactly one agent run, board still actionable or not';
  is $runs[0], '2', 'the agent was handed the id foundation picked';

  is task_by_id( $repo, 2 )->status, 'done', 'the assigned card is done';
  is task_by_id( $repo, 1 )->status, 'todo', 'the rest of the board is untouched';
  is task_by_id( $repo, 3 )->status, 'todo', 'no drain happened';

  like path( $repo )->child('prompt.txt')->slurp_utf8, qr/task for this run is #2/,
    'the prompt the agent saw named the card';
};

# ---------------------------------------------------------------------------
# Integration: nothing to assign is not a reason to start an agent
# ---------------------------------------------------------------------------

subtest 'no assignable card means no agent run at all' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, { status => 'done' }, { status => 'todo', blocked => 'why' } );
  my $agent = write_fake_agent( $repo, idle => 1 );

  my $f = App::karr::Foundation->new( _config_data => {} );
  local $ENV{KARR_FAKE_MODE} = 'idle';
  my $res = $f->_drain_repo( $repo,
    { command => $agent, max_runtime => 60, mode => 'ticket' } );

  is $res->{outcome}, 'idle',  'idle, not an error';
  is $res->{ticket},  undef,   'and no ticket to report';
  ok !path( $repo )->child('runs.log')->exists, 'the agent was never started';
  like path( $repo )->child('.karr.log')->slurp_utf8, qr/TICKET none assignable/,
    'the log says why nothing ran';
};

# ---------------------------------------------------------------------------
# Integration: the run is judged by its own card
# ---------------------------------------------------------------------------

subtest 'a board that moved is not a ticket that moved' => sub {
  my $repo = make_git_repo();
  seed_board( $repo,
    { status => 'todo', priority => 'high' },
    { status => 'todo', priority => 'low' },
  );
  my $agent = write_fake_agent( $repo );

  my $f = App::karr::Foundation->new( _config_data => {} );
  local $ENV{KARR_FAKE_MODE} = 'other';
  my $res = $f->_drain_repo( $repo,
    { command => $agent, max_runtime => 60, mode => 'ticket', max_attempts => 2 } );

  is $res->{ticket}, 1, 'ticket 1 was assigned';
  is task_by_id( $repo, 2 )->status, 'done', 'the agent did move the board';
  is $res->{outcome}, 'stall',
    'but its own ticket did not move, so the run stalled';
  is $f->_state_get( $repo, 'attempts' )->{1}, 1,
    'the assigned card is the one that loses the attempt';
};

# ---------------------------------------------------------------------------
# Integration: an agent that comes back with nothing costs one attempt
# ---------------------------------------------------------------------------

subtest 'a stalled ticket is auto-blocked at max_attempts' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, { status => 'todo' } );
  my $agent = write_fake_agent( $repo, idle => 1 );

  my $f = App::karr::Foundation->new( _config_data => {} );
  local $ENV{KARR_FAKE_MODE} = 'idle';
  my $karr = { command => $agent, max_runtime => 60, mode => 'ticket', max_attempts => 2 };

  my $first = $f->_drain_repo( $repo, $karr );
  is $first->{outcome}, 'stall', 'first run: stall, not idle';
  is $f->_state_get( $repo, 'attempts' )->{1}, 1, 'one attempt spent';
  ok !task_by_id( $repo, 1 )->has_blocked, 'not blocked yet';

  my $second = $f->_drain_repo( $repo, $karr );
  is $second->{ticket}, 1, 'the same card is assigned again';
  ok task_by_id( $repo, 1 )->has_blocked, 'blocked at max_attempts';
  like task_by_id( $repo, 1 )->block_reason, qr/auto-block: no progress/,
    'with the auto-block reason';

  my @runs = runs_of( $repo );
  is scalar @runs, 2, 'one agent run per call, never two';
  is $f->_select_ticket( $repo ), undef,
    'and the blocked card is out of the assignable set';
};

# ---------------------------------------------------------------------------
# Integration: #158's guard survives ticket mode
# ---------------------------------------------------------------------------

subtest 'a card still carrying somebody else\'s name is not auto-blocked' => sub {
  my $repo = make_git_repo();
  # An expired claim no longer keeps the card out of the assignable set, so
  # foundation may hand it to an agent -- but the name on it is still not this
  # run's to penalize. That is #158's guard, reached through ticket mode.
  seed_board( $repo, {
    status     => 'todo',
    claimed_by => 'a-human',
    claimed_at => gmtime( time - 7200 )->datetime . 'Z',
  } );
  my $agent = write_fake_agent( $repo, idle => 1 );

  my $f = App::karr::Foundation->new( _config_data => {} );
  local $ENV{KARR_FAKE_MODE} = 'idle';
  my $karr = { command => $agent, max_runtime => 60, mode => 'ticket', max_attempts => 1 };

  my $res = $f->_drain_repo( $repo, $karr );
  is $res->{ticket}, 1, 'the expired claim did not hide the card';
  is $res->{outcome}, 'stall', 'still a stall';
  ok !task_by_id( $repo, 1 )->has_blocked,
    'but the claim holder keeps their card';
  ok !exists( ( $f->_state_get( $repo, 'attempts' ) // {} )->{1} ),
    'and no attempt is charged against it';
};

# ---------------------------------------------------------------------------
# Integration: a dry run judges no run it did not start (#314)
# ---------------------------------------------------------------------------

# A dry run names the card and prints the START it would make, then starts
# nothing -- and the unmoved card used to be judged anyway, so --dry-run
# --verbose printed "STALL task#N -- no report from the agent" for an agent
# that never ran. The card is one nobody would move (KARR_FAKE_MODE=idle), so
# the only way to get no STALL line here is not to judge the skipped run at
# all; max_attempts 1 means a judged run would reach the auto-block on the
# first stall.
subtest 'a dry run reports no stall for the run it skipped' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, { status => 'todo' } );
  my $agent = write_fake_agent( $repo, idle => 1 );

  my $f = App::karr::Foundation->new(
    _config_data => {}, dry_run => 1, verbose => 1 );
  local $ENV{KARR_FAKE_MODE} = 'idle';
  my $res;
  my $shown = capture_stdout( sub {
    $res = $f->_drain_repo( $repo,
      { command => $agent, max_runtime => 60, mode => 'ticket', max_attempts => 1 } );
  } );

  like $shown, qr/TICKET task#1/,
    'the dry run still names the card it would assign';
  like $shown, qr/START command=/, 'and the start it would make';
  like $shown, qr/DRY-RUN \(skipped\)/, 'and says it skipped it';
  unlike $shown, qr/STALL/,
    'but reports no stall for a run that never happened';
  is $res->{ticket}, 1, 'the result still says which card the run was about';
  isnt $res->{outcome}, 'stall', 'and does not call the skipped run a stall';

  ok !path( $repo )->child('runs.log')->exists, 'the agent was never started';
  ok !path( $repo )->child('.karr.log')->exists,   'no .karr.log was written';
  ok !path( $repo )->child('.karr.state')->exists, 'no .karr.state was written';
  ok !task_by_id( $repo, 1 )->has_blocked, 'and the card is not blocked';
};

# The same pass in drain mode, which never printed a STALL line -- a drain
# judges engagement, and a run that never started engages nothing. It is here
# because the guard for the ticket-mode line sits in the loop both modes share:
# a dry drain must still stop after the one START it would make, not spin to
# max_iterations on a board a skipped run cannot drain.
subtest 'a dry drain shows one would-be run and judges none' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, { status => 'todo' }, { status => 'todo' } );
  my $agent = write_fake_agent( $repo, idle => 1 );

  my $f = App::karr::Foundation->new(
    _config_data => {}, dry_run => 1, verbose => 1 );
  local $ENV{KARR_FAKE_MODE} = 'idle';
  my $res;
  my $shown = capture_stdout( sub {
    $res = $f->_drain_repo( $repo,
      { command => $agent, max_runtime => 60, mode => 'drain', max_attempts => 1 } );
  } );

  my @starts = $shown =~ /START command=/g;
  is scalar @starts, 1, 'one would-be START, not a loop of them';
  unlike $shown, qr/STALL|AUTOBLOCK/, 'and nothing judged';
  is $res->{outcome}, 'idle', 'a skipped run made no progress';
  ok !path( $repo )->child('runs.log')->exists,    'the agent was never started';
  ok !path( $repo )->child('.karr.log')->exists,   'no .karr.log was written';
  ok !path( $repo )->child('.karr.state')->exists, 'no .karr.state was written';
};
}

# =========================================================================
# 187-foundation-result-json.t
# =========================================================================
{
    package K402::T187;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use lib q{t/lib};
use TestGit qw( require_git_c );
use Path::Tiny qw( path tempdir );

use App::karr::Foundation;
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Encoding qw( json_decode json_encode );
use TestAgent qw( mover );

# Ticket #187: a run is classified from its result JSON, not by matching
# patterns against its transcript.
#
# The text scan exists because there was nothing better to read, and #160 is
# the standing record of what that costs: an agent working a karr board prints
# the board, so a backlog title and a diffstat both classified a healthy run as
# a rate limit. #160 bought that back by asking what the run DID before what it
# PRINTED -- but only where the run did something. A run that moved nothing is
# still judged by a word search over megabytes of the agent's own prose.
#
# A claude-code agent invoked with --output-format json ends its output with
# one line: a JSON object saying whether the run failed, how it ended, how many
# turns it took, how long it ran and what it cost. This file pins three things
# about reading it:
#
#   1. how foundation finds out there is one at all (the tail of the output,
#      not a config key and not a flag sniffed out of the command string),
#   2. that a mixture of prose and JSON cannot be misread as a report,
#   3. that where there is a report it replaces the scan, and where there is
#      none the scan is untouched.

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

sub make_git_repo {
  my $dir = tempdir( CLEANUP => 1 );
  system( 'git', '-C', "$dir", 'init', '-q' ) == 0                          or die "git init";
  system( 'git', '-C', "$dir", 'config', 'user.email', 'a@b.invalid' ) == 0 or die;
  system( 'git', '-C', "$dir", 'config', 'user.name', 'T' ) == 0            or die;
  return $dir;
}

sub seed_board {
  my ( $repo, @specs ) = @_;
  my $store = App::karr::BoardStore->new(
    git => App::karr::Git->new( dir => "$repo" ) );
  for my $spec ( @specs ) {
    my $id = $store->allocate_next_id;
    # todo, not backlog: the board has to hold open work, and backlog is held
    # back and not actionable (ticket k306).
    $store->save_task( App::karr::Task->new(
      id => $id, status => 'todo', title => "task $id",
      ref $spec ? %$spec : ( title => $spec ) ) );
  }
}

sub tasks_of {
  my ( $repo ) = @_;
  return App::karr::BoardStore->new(
    git => App::karr::Git->new( dir => "$repo" ) )->load_tasks;
}

sub task_by_id {
  my ( $repo, $id ) = @_;
  return App::karr::BoardStore->new(
    git => App::karr::Git->new( dir => "$repo" ) )->find_task( $id );
}

sub state_data {
  my ( $repo ) = @_;
  my $file = path( $repo )->child('.karr.state');
  return {} unless $file->exists;
  return json_decode( $file->slurp_utf8 );
}

sub log_of {
  my ( $repo ) = @_;
  my $file = path( $repo )->child('.karr.log');
  return $file->exists ? $file->slurp_utf8 : '';
}

# A result object in the shape `claude -p --output-format json` really emits
# (2.1.233): the fields this classification reads, with the rest of the real
# payload's bulk left out. Written as one line, which is how it arrives.
sub result_json {
  my ( %over ) = @_;
  return json_encode( {
    type             => 'result',
    subtype          => 'success',
    is_error         => \0,
    num_turns        => 7,
    duration_ms      => 1490,
    total_cost_usd   => 0.04704,
    session_id       => '10efe29e-1fad-4dce-8026-b4086b5c37f5',
    stop_reason      => 'end_turn',
    terminal_reason  => 'completed',
    api_error_status => undef,
    result           => 'done',
    %over,
  } );
}

# What #160's corpus proves an ordinary agent prints: its own board, including
# a backlog title with a symptom word in it, and a genuine-looking API error
# line. Neither may reach the classifier once the run has reported for itself.
my $NOISE = <<'NOISE';
#3 backlog retry the network fetch on 503
#4 backlog invalid credentials in the auth path
API Error: 429 {"type":"error","error":{"type":"rate_limit_error"}}
NOISE

# A harmless fake agent: it prints what the mode tells it to and exits. It
# opens no repository (k402), so the runs that have to move a card use
# moving_agent below instead. It never calls anything real.
sub write_fake_agent {
  my ( $dir ) = @_;
  my $script = path($dir)->child('fake-agent.pl');
  $script->spew_utf8(<<'PERL');
use strict;
use warnings;
my $noise  = $ENV{KARR_FAKE_NOISE}  // '';
my $result = $ENV{KARR_FAKE_RESULT} // '';
my $where  = $ENV{KARR_FAKE_WHERE}  // 'last';   # last | middle | none
my $code   = $ENV{KARR_FAKE_EXIT}   // 0;

print "$result\n" if $result && $where eq 'middle';
print $noise if length $noise;
print "$result\n" if $result && $where eq 'last';
exit $code;
PERL
  return qq{PERL5OPT=-MTestNoRepo $^X "$script"};
}

# Moves one card per run and prints result.json from the repo where there is
# one. Call it after the cards exist.
sub moving_agent {
  my ( $repo ) = @_;
  return 'cat result.json 2>/dev/null; ' . mover($repo);
}

# ---------------------------------------------------------------------------
# Unit: finding the report
# ---------------------------------------------------------------------------

subtest 'a result object is found at the tail of the output, and only there' => sub {
  my $f  = App::karr::Foundation->new( _config_data => {} );
  my $js = result_json();

  is $f->_run_result( undef ), undef, 'no output, no report';
  is $f->_run_result( '' ),    undef, 'empty output, no report';

  my $bare = $f->_run_result( "$js\n" );
  is ref $bare, 'HASH', 'the object on its own is read';
  is $bare->{num_turns}, 7, 'and its fields come through';

  my $after_prose = $f->_run_result( "${NOISE}$js\n" );
  is ref $after_prose, 'HASH',
    'prose before the object does not hide it -- a wrapper banner, a warning '
    . 'that reached the shared pipe earlier';

  is $f->_run_result( "$js\n$NOISE" ), undef,
    'the same object quoted mid-transcript is not a report: an agent that '
    . 'prints a result it read somewhere must not classify its own run';

  is $f->_run_result( "$js\nall done, bye\n" ), undef,
    'and anything printed after it makes the run unstructured again';

  is $f->_run_result( $NOISE ), undef, 'prose alone: no report';
  is $f->_run_result( qq({"type":"stream_event","event":{}}\n) ), undef,
    'a JSON object that is not a result is not a report';
  is $f->_run_result( qq(["type","result"]\n) ), undef,
    'and neither is a JSON array';
  is $f->_run_result( "{ not json at all }\n" ), undef, 'nor broken JSON';

  is ref $f->_run_result( "$js\n\n  \n" ), 'HASH',
    'trailing blank lines are not output';
};

# ---------------------------------------------------------------------------
# Unit: reading the report
# ---------------------------------------------------------------------------

subtest 'the report says how the run ended, and whether that is a common error' => sub {
  my $f = App::karr::Foundation->new( _config_data => {} );

  my ( $err, $ended ) = $f->_result_error( json_decode( result_json() ) );
  is $err,   undef,     'a successful run is not an error';
  is $ended, 'success', 'and is logged as one';

  ( $err, $ended ) = $f->_result_error( json_decode( result_json(
    is_error => \1, subtype => 'error_max_turns', terminal_reason => 'max_turns',
  ) ) );
  is $ended, 'max turns', 'a spent turn budget is named';
  is $err, undef,
    'but it is not a common error: the agent worked and the provider '
    . 'answered, so parking the whole board for an hour is the wrong answer';

  ( $err, $ended ) = $f->_result_error( json_decode( result_json(
    is_error => \1, subtype => 'error_during_execution', api_error_status => 429,
  ) ) );
  is $err,   'api 429', 'a provider status is the case the scan existed for';
  is $ended, 'api 429', 'and reads the same in the log';

  ( $err, $ended ) = $f->_result_error( json_decode( result_json(
    is_error => \1, subtype => 'error_during_execution',
  ) ) );
  is $err, 'error_during_execution', 'any other reported error keeps its name';
};

# ---------------------------------------------------------------------------
# The headline: a report outranks the scan
# ---------------------------------------------------------------------------

subtest 'an agent that reports success is not reclassified by its own prose' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, 'retry the network fetch on 503' );
  my $agent = write_fake_agent( $repo );

  # Nothing moved, so #160's guard does not apply and the scan is all that
  # used to be left: this run printed a verbatim 429 and used to be charged
  # as a rate limit, cooldown and all.
  local $ENV{KARR_FAKE_NOISE}  = $NOISE;
  local $ENV{KARR_FAKE_RESULT} = result_json();

  my $f = App::karr::Foundation->new( _config_data => {} );
  my $res = $f->_drain_repo( $repo, { command => $agent, max_runtime => 60 } );

  isnt $res->{outcome}, 'common-error',
    'the run reported success, so the words in its transcript do not count';
  is $res->{outcome}, 'idle', 'it moved nothing, which is idle';
  ok ! exists state_data( $repo )->{last_error}, 'no last_error recorded';
  unlike log_of( $repo ), qr/COMMON-ERROR/, 'and nothing in the log says otherwise';
  like log_of( $repo ), qr/RESULT success/, 'the report is logged';
  like log_of( $repo ), qr/RESULT success \(7 turns, 1\.5s, \$0\.0470\)/,
    'with the turns, the duration and the cost the report carried';
};

subtest 'a report quoted mid-transcript classifies nothing' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, 'tidy the parser' );
  my $agent = write_fake_agent( $repo );

  # The object is printed first and the prose after it, which is what an agent
  # pasting a result into its report looks like. It must not turn a genuine
  # rate limit into a success.
  local $ENV{KARR_FAKE_NOISE}  = $NOISE;
  local $ENV{KARR_FAKE_RESULT} = result_json();
  local $ENV{KARR_FAKE_WHERE}  = 'middle';

  my $f = App::karr::Foundation->new( _config_data => {} );
  my $res = $f->_drain_repo( $repo, { command => $agent, max_runtime => 60 } );

  is $res->{outcome}, 'common-error',
    'no report was made, so the scan decides and the 429 still counts';
  unlike log_of( $repo ), qr/RESULT /, 'and nothing was read as a report';
};

# ---------------------------------------------------------------------------
# A reported error is a hard signal, and its kind decides the cooldown
# ---------------------------------------------------------------------------

subtest 'a reported provider error backs the board off' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, 'tidy the parser' );
  my $agent = write_fake_agent( $repo );

  # Exit 0 and a transcript with nothing quotable in it: without the report
  # this run is indistinguishable from an agent that found nothing to do.
  local $ENV{KARR_FAKE_NOISE}  = "working\n";
  local $ENV{KARR_FAKE_RESULT} = result_json(
    is_error => \1, subtype => 'error_during_execution', api_error_status => 429,
    result => undef );

  my $f = App::karr::Foundation->new( _config_data => {} );
  my $res = $f->_drain_repo( $repo, { command => $agent, max_runtime => 60 } );

  is $res->{outcome}, 'common-error', 'the report is believed';
  is state_data( $repo )->{last_error}, 'api 429', 'and names the status';
  ok ! ( grep { $_->has_blocked } tasks_of( $repo ) ), 'no task penalized for it';
};

subtest 'a spent turn budget is not a reason to park the board' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, 'tidy the parser', 'update the docs' );
  path($repo)->child('result.json')->spew_utf8( result_json(
    is_error => \1, subtype => 'error_max_turns', terminal_reason => 'max_turns',
    result => undef ) . "\n" );
  my $agent = moving_agent($repo) . '; exit 1';

  # claude exits 1 on error_max_turns. Before the report was read that exit
  # code was the whole story and the board went into an exponential cooldown
  # for running out of turns -- which the next run has no reason to repeat.
  my $f = App::karr::Foundation->new( _config_data => {} );
  my $res = $f->_drain_repo( $repo,
    { command => $agent, max_runtime => 60, max_iterations => 2 } );

  is $res->{outcome}, 'progress', 'the run did move a card, so it is progress';
  is $res->{exit}, 1, 'even though the agent exited non-zero';
  ok ! exists state_data( $repo )->{last_error},
    'and nothing was recorded as an error';
  like log_of( $repo ), qr/RESULT max turns/, 'the log says how it ended';
};

subtest 'an exit the report does not explain is still a common error' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, 'tidy the parser' );
  my $agent = write_fake_agent( $repo );

  # A wrapper that failed after claude succeeded: the report says the run was
  # fine, the exit code says the pipeline was not, and the exit code is about
  # something the report has no opinion on.
  local $ENV{KARR_FAKE_EXIT}   = 3;
  local $ENV{KARR_FAKE_RESULT} = result_json();

  my $f = App::karr::Foundation->new( _config_data => {} );
  my $res = $f->_drain_repo( $repo, { command => $agent, max_runtime => 60 } );

  is $res->{outcome}, 'common-error', 'the exit code is not swallowed';
  is state_data( $repo )->{last_error}, 'exit=3', 'and it is what gets recorded';
};

# ---------------------------------------------------------------------------
# Ticket mode: what a stall was
# ---------------------------------------------------------------------------

subtest 'a ticket-mode stall says which stall it was' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, { status => 'todo' } );
  my $agent = write_fake_agent( $repo );
  my $karr  = { command => $agent, max_runtime => 60, mode => 'ticket',
                max_attempts => 99 };

  local $ENV{KARR_FAKE_RESULT} = result_json( num_turns => 1 );
  my $f = App::karr::Foundation->new( _config_data => {} );
  my $first = $f->_drain_repo( $repo, $karr );
  is $first->{outcome}, 'stall', 'the card did not move';
  like log_of( $repo ),
    qr/STALL task#1 -- the agent reported success but the card did not move/,
    'an agent that thinks it is finished is one kind of stall';

  path( $repo )->child('.karr.log')->remove;
  local $ENV{KARR_FAKE_RESULT} = result_json(
    is_error => \1, subtype => 'error_max_turns', terminal_reason => 'max_turns',
    result => undef );
  local $ENV{KARR_FAKE_EXIT} = 1;
  my $second = $f->_drain_repo( $repo, $karr );
  is $second->{outcome}, 'stall', 'so is an agent that ran out of room';
  like log_of( $repo ), qr/STALL task#1 -- the agent ran out of turns/,
    'but the coordinator can tell the two apart';

  path( $repo )->child('.karr.log')->remove;
  local $ENV{KARR_FAKE_RESULT} = '';
  local $ENV{KARR_FAKE_EXIT}   = 0;
  my $third = $f->_drain_repo( $repo, $karr );
  is $third->{outcome}, 'stall', 'and an agent that reported nothing still stalls';
  like log_of( $repo ), qr/STALL task#1 -- no report from the agent/,
    'said as the absence it is, not guessed at';
};

# ---------------------------------------------------------------------------
# The report reaches .karr.state
# ---------------------------------------------------------------------------

subtest 'the last run report is kept in .karr.state, and dropped again' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, 'tidy the parser', 'update the docs' );
  my $agent = moving_agent($repo);
  $repo->child('.karr')->spew_utf8( "command: $agent\nmax_runtime: 60\ndrain: false\n" );

  my $f = App::karr::Foundation->new( _config_data => {}, force => 1 );

  $repo->child('result.json')->spew_utf8( result_json() . "\n" );
  $f->_process_repo( $repo );
  my $kept = state_data( $repo )->{last_result};
  is ref $kept, 'HASH', 'the report is recorded';
  is $kept->{ended},    'success', 'how the run ended';
  is $kept->{turns},    7,         'how many turns it took';
  is $kept->{duration}, 1490,      'how long it ran';
  # k359: a JSON-decoded float can sit 1 ULP off the literal on old perls;
  # a wrong cost is still off by far more than 1e-9.
  cmp_ok abs( $kept->{cost_usd} - 0.04704 ), '<', 1e-9, 'and what it cost';

  $repo->child('result.json')->remove;
  $f->_process_repo( $repo );
  ok ! exists state_data( $repo )->{last_result},
    'a run that reported nothing leaves no report behind describing an '
    . 'older one (#160: a stale key is a contradiction nobody can resolve)';
};
}

# =========================================================================
# 305-foundation-custom-terminal-status.t
# =========================================================================
{
    package K402::T305;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use lib q{t/lib};
use TestGit qw( require_git_c );
use Path::Tiny qw( path tempdir );

use App::karr::Foundation;
use App::karr::Foundation::Executor;
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use TestAgent qw( mover );

# Ticket #305: foundation decided "terminal" by the literal names `done` and
# `archived`, while karr's rule (ticket #67, followed by `karr pick`) is the
# board's own final configured status plus `archived`. On a board whose columns
# end in `shipped` -- an imported kanban-md board, say -- every shipped card
# stayed actionable for ever: the tick never took its "no board change and no
# actionable tasks" skip, a drain never saw the board as drained, the on_drained
# hook never ran, and a chain precheck read board_actionable=yes off a board
# with nothing left on it.
#
# What "actionable" still does not ask is the claim: it is not "pickable". The
# drain needs its own agent's claimed in-progress card to stay actionable, or it
# could never notice that card stalling.

# Isolate HOME so the default ~/.config/karr-foundation/config.yml cannot
# resolve to a real file on the machine running the tests.
local $ENV{HOME} = tempdir( CLEANUP => 1 );

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

sub make_git_repo {
  my $dir = tempdir( CLEANUP => 1 );
  system( 'git', '-C', "$dir", 'init', '-q' ) == 0 or die "git init";
  system( 'git', '-C', "$dir", 'config', 'user.email', 'a@b.invalid' ) == 0 or die;
  system( 'git', '-C', "$dir", 'config', 'user.name', 'T' ) == 0 or die;
  return $dir;
}

sub store_of {
  my ( $repo ) = @_;
  return App::karr::BoardStore->new( git => App::karr::Git->new( dir => "$repo" ) );
}

# A board whose final column is `shipped`; there is no `done` on it at all.
sub shipped_board {
  my ( @specs ) = @_;
  my $repo  = make_git_repo();
  my $store = store_of( $repo );
  $store->save_config( { statuses => [
    'backlog',
    'todo',
    { name => 'in-progress', require_claim => 1 },
    { name => 'review',      require_claim => 1 },
    'shipped',
    'archived',
  ] } );
  add_cards( $repo, @specs );
  return $repo;
}

sub add_cards {
  my ( $repo, @specs ) = @_;
  my $store = store_of( $repo );
  for my $spec ( @specs ) {
    my $id = $store->allocate_next_id;
    $store->save_task(
      App::karr::Task->new( id => $id, title => "task $id", %$spec ) );
  }
}

# The agent: ships the first card that is not terminal *by the board's own
# rule*, one per run, and leaves an activity-log entry behind so foundation can
# see it engaged the board. It records every run, including the ones that find
# nothing to do -- the run count is what the drain tests below are about.
sub write_fake_agent {
  my ( $dir ) = @_;
  my $lib    = path('lib')->absolute->stringify;
  my $script = path($dir)->child('fake-agent.pl');
  $script->spew_utf8(<<'PERL');
use strict;
use warnings;
require App::karr::Git;
require App::karr::BoardStore;
require App::karr::ActivityLog;
my $repo = $ENV{KARR_REPO} or die "no KARR_REPO\n";
open my $fh, '>>', "$repo/agent-runs.log" or die $!;
print {$fh} "run\n";
close $fh;
my $store = App::karr::BoardStore->new(
  git => App::karr::Git->new( dir => $repo ) );
my ( $t ) = grep {
  $_ && !$_->has_blocked && !$store->is_terminal_status( $_->status )
} $store->load_tasks;
exit 0 unless $t;
$t->status('shipped');
$store->save_task($t);
App::karr::ActivityLog->new( git => $store->git, role => 'agent' )->log_entry(
  agent => 'fake-agent', action => 'move', task_id => $t->id + 0,
  detail => 'shipped' );
PERL
  return qq{$^X -I"$lib" "$script"};
}

sub write_fake_hook {
  my ( $dir ) = @_;
  my $script = path($dir)->child('fake-hook.pl');
  $script->spew_utf8(<<'PERL');
use strict;
use warnings;
my $repo = $ENV{KARR_REPO} or die "no KARR_REPO\n";
open my $fh, '>>', "$repo/hook-runs.log" or die $!;
print {$fh} "hook\n";
close $fh;
PERL
  return qq{PERL5OPT=-MTestNoRepo $^X "$script"};
}

sub runs_in {
  my ( $repo, $file ) = @_;
  my $log = path( $repo )->child( $file );
  my @lines = $log->exists ? ( grep { length } split /\n/, $log->slurp_utf8 ) : ();
  return @lines;
}

sub agent_runs { return runs_in( $_[0], 'agent-runs.log' ) }
sub hook_runs  { return runs_in( $_[0], 'hook-runs.log' ) }

# ---------------------------------------------------------------------------
# The predicate
# ---------------------------------------------------------------------------

subtest 'a board of shipped and archived cards has nothing actionable' => sub {
  my $repo = shipped_board( { status => 'shipped' }, { status => 'archived' } );
  my $f = App::karr::Foundation->new( _config_data => {} );

  my %states = $f->_task_states( $repo );
  ok ! $f->_is_actionable( $states{1} ),
    'a card in the board\'s final column is terminal, whatever that column is called';
  ok ! $f->_is_actionable( $states{2} ), 'archived is terminal as well';
  ok ! $f->_has_actionable_tasks( $repo ), 'so the board is drained';

  add_cards( $repo,
    { status => 'todo' },
    { status => 'in-progress', claimed_by => 'fake-agent' } );
  %states = $f->_task_states( $repo );
  ok $f->_is_actionable( $states{3} ), 'a todo card on the same board is actionable';
  ok $f->_is_actionable( $states{4} ),
    'and so is a claimed in-progress card: actionable is not pickable';
  ok $f->_has_actionable_tasks( $repo ), 'and the board is no longer drained';
};

subtest 'the default board keeps done as its terminal column' => sub {
  my $repo = make_git_repo();
  add_cards( $repo, { status => 'done' }, { status => 'archived' } );
  my $f = App::karr::Foundation->new( _config_data => {} );
  ok ! $f->_has_actionable_tasks( $repo ), 'done + archived => drained';
};

# ---------------------------------------------------------------------------
# What it decides
# ---------------------------------------------------------------------------

subtest 'an unchanged shipped board is skipped, the agent is not started' => sub {
  my $repo  = shipped_board( { status => 'shipped' }, { status => 'archived' } );
  my $agent = write_fake_agent( $repo );
  path( $repo )->child('.karr')->spew_utf8(
    "command: $agent\nmax_runtime: 60\n" );

  my $f = App::karr::Foundation->new( _config_data => {} );
  # The board has not moved since the last tick looked at it.
  $f->_state_set( $repo, hash => $f->_ref_hash( $repo ) );

  my $res = $f->_process_repo( path( $repo ) );
  is $res->{outcome}, 'skipped', 'the tick skips the board';
  is $res->{reason}, 'no board change and no actionable tasks', 'for that reason';
  is scalar agent_runs( $repo ), 0, 'and no agent ran';
};

subtest 'a drain on a shipped board stops once the board is drained' => sub {
  my $repo  = shipped_board(
    { status => 'shipped' }, { status => 'todo' }, { status => 'archived' } );
  # One card per run by the board's own terminal rule, each run recorded.
  my $agent = 'echo run >> agent-runs.log; ' . mover( $repo, 'shipped' );
  my $hook  = write_fake_hook( $repo );
  path( $repo )->child('.karr')->spew_utf8(
    "command: $agent\nmax_runtime: 60\non_drained: $hook\n" );

  my $f = App::karr::Foundation->new( _config_data => {} );
  my $res = $f->_process_repo( path( $repo ) );

  is store_of( $repo )->find_task(2)->status, 'shipped', 'the open card got shipped';
  is scalar agent_runs( $repo ), 1,
    'one agent run: the board had nothing left after it, so there is no second one';
  is $res->{outcome}, 'progress', 'the drain reports the progress it made';
  is scalar hook_runs( $repo ), 1, 'and the on_drained hook ran on the drained board';
};

subtest 'a chain precheck reads board_actionable off the board\'s own rule' => sub {
  my $repo = shipped_board( { status => 'shipped' }, { status => 'archived' } );
  my $f    = App::karr::Foundation->new( _config_data => {} );
  my $exec = App::karr::Foundation::Executor->new( foundation => $f );

  is $exec->facts_for( { kind => 'shell', repo => "$repo" } )->{board_actionable},
    'no', 'a shipped board has nothing actionable';
  add_cards( $repo, { status => 'todo' } );
  is $exec->facts_for( { kind => 'shell', repo => "$repo" } )->{board_actionable},
    'yes', 'until a card is opened on it';
};
}

done_testing;
