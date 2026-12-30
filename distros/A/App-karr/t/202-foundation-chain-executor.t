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

# karr-foundation: the chain executor.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV as it found it.

# =========================================================================
# 202-foundation-chain-executor.t
# =========================================================================
{
    package K402::T202;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use lib 't/lib';
use TestGit qw( require_git_c );
use Path::Tiny qw( path tempdir );
use POSIX ();
use Time::Piece;

use App::karr::Foundation;
use App::karr::Foundation::Executor;
use App::karr::Foundation::ChainStore;
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use TestAgent qw( mover );

# Ticket #202, the piece the fleet-execution epic (#194) never had: the chain
# and the run log were storage (#189), the modes were execution (#185/#186),
# and nothing joined them -- no code path chose a ready step, checked its
# precheck, ran it, wrote its state back or marked it stale.
#
# What is pinned here, and why each is a decision rather than an accident:
#
#   1. The executor is a LAYER ABOVE the repo modes, not a fourth mode beside
#      drain/single/ticket. A kind: ticket step goes into the existing ticket
#      mode in the target repo -- so the card is the one the CHAIN named, one
#      agent run happens whatever the board's own `mode:` says, and the lock,
#      the claim and the ownership guard are inherited rather than copied.
#   2. A step whose precheck no longer holds is NOT EXECUTED. That is the whole
#      point of the mechanism, so the test proves the command never ran, not
#      merely that the step ended up marked stale.
#   3. Two ticks never run one step twice. The push of the CLAIM before the work
#      starts is the first line of defence and the CAS is the second, so both
#      are measured: two ticks on one hub, and two clones of one remote where
#      the second tick must see the claim rather than the lock.
#   4. Who measures the facts: the executor, because measuring a fact means
#      reading a board and reading a board is execution. An unmeasurable fact is
#      absent, and absent makes a precheck not hold.
#   5. A failed step stops ITS OWN BRANCH by construction -- ready_steps
#      releases a step only when everything it needs is done -- and nothing
#      else. The planner is recorded as wanted; no planner runs from here.
#   6. Not every non-run is a failure: a broken agent command, a locked or
#      disabled board and a repository this machine does not have are all
#      requeues, because none of them says anything about the plan.
#   7. kind: plan is left pending on purpose -- the coordination agent it wants
#      does not exist -- and the tick says so. kind: question is no longer one
#      of those: it resolves against the mailbox, which is #200 and lives in
#      the 200-foundation-question-steps block below.

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

my $LIB = path('lib')->absolute->stringify;
my @KEEP;    # tempdirs vanish with their object

sub make_repo {
  my $dir = tempdir( CLEANUP => 1 );
  push @KEEP, $dir;
  system( 'git', '-C', "$dir", 'init', '-q' ) == 0 or die 'git init';
  system( 'git', '-C', "$dir", 'config', 'user.email', 'fleet@example.com' ) == 0 or die;
  system( 'git', '-C', "$dir", 'config', 'user.name', 'Fleet' ) == 0 or die;
  return $dir;
}

sub seed_board {
  my ( $repo, @specs ) = @_;
  my $store = App::karr::BoardStore->new( git => App::karr::Git->new( dir => "$repo" ) );
  for my $spec ( @specs ) {
    my $id = $store->allocate_next_id;
    $store->save_task( App::karr::Task->new( id => $id, title => "task $id", %$spec ) );
  }
  return $store;
}

sub board_store {
  my ( $repo ) = @_;
  return App::karr::BoardStore->new( git => App::karr::Git->new( dir => "$repo" ) );
}

sub chain_store {
  my ( $hub ) = @_;
  return App::karr::Foundation::ChainStore->new(
    git => App::karr::Git->new( dir => "$hub" ) );
}

# One line per invocation holding the id the run was given, and that card moved
# to done -- enough to prove which card the chain named and how many agent runs
# a step produced. TestAgent's mover instead of a perl agent (k402); call it
# after the cards exist.
sub agent_for {
  my ( $repo ) = @_;
  return 'echo "$KARR_TASK" >> runs.log; ' . mover( $repo, 'done', task => 1 );
}

sub write_karr {
  my ( $repo, %opt ) = @_;
  my $body = '';
  $body .= "$_: $opt{$_}\n" for sort keys %opt;
  path($repo)->child('.karr')->spew_utf8($body);
  return;
}

sub runs_of {
  my ( $repo ) = @_;
  my $log = path($repo)->child('runs.log');
  return () unless $log->exists;
  return grep { defined } split /\n/, $log->slurp_utf8;
}

sub lines_of {
  my ( $file ) = @_;
  return () unless $file->exists;
  return grep { length } split /\n/, $file->slurp_utf8;
}

# STDOUT through a real file, not an in-memory scalar: the runner forks and dups
# the child's stdout onto a pipe, and a scalar filehandle has no descriptor to
# dup onto. The encoding layer is the one F<karr-foundation> installs itself,
# so the em dashes this prints are written as UTF-8 rather than warned about.
sub capture {
  my ( $code ) = @_;
  my $file = Path::Tiny->tempfile;
  open my $save, '>&', \*STDOUT or die "dup stdout: $!";
  open STDOUT, '>', "$file"     or die "redirect stdout: $!";
  binmode STDOUT, ':encoding(UTF-8)';
  my ( $ret, $err );
  eval { $ret = $code->(); 1 } or $err = $@;
  open STDOUT, '>&', $save or die "restore stdout: $!";
  close $save;
  die $err if defined $err;
  return ( $file->slurp_utf8, $ret );
}

sub foundation_for {
  my ( $hub, %opt ) = @_;
  return App::karr::Foundation->new( _config_data => { hub => "$hub" }, %opt );
}

sub tick {
  my ( $hub, %opt ) = @_;
  return capture( sub { foundation_for( $hub, %opt )->run('chain') } );
}

sub step_of {
  my ( $hub, $id ) = @_;
  return chain_store($hub)->step($id);
}

sub log_of {
  my ( $hub ) = @_;
  my $store = chain_store($hub);
  return map { $store->run_entries($_) } $store->run_ids;
}

# ---------------------------------------------------------------------------
# Who measures the facts
# ---------------------------------------------------------------------------

subtest 'the executor measures the facts, off one board read' => sub {
  my $repo = make_repo();
  seed_board( $repo,
    { status => 'todo', priority => 'low' },
    { status => 'in-progress', claimed_by => 'someone-else',
      claimed_at => gmtime->datetime . 'Z' },
    { status => 'todo', blocked => 'waiting on a thing' },
  );
  my $hub  = make_repo();
  # The executor holds its foundation weakly, as every other collaborator here
  # does -- the foundation owns them -- so the test has to hold the other end.
  my $f    = foundation_for($hub);
  my $exec = App::karr::Foundation::Executor->new( foundation => $f );

  is_deeply $exec->facts_for(
    { kind => 'ticket', repo => "$repo", ticket => 1 } ),
    { board_actionable => 'yes', ticket_status => 'todo',
      ticket_blocked => 'no', ticket_claimed => '', ticket_links => 'settled' },
    'the vocabulary a precheck may use, for a plain open card';

  is_deeply $exec->facts_for(
    { kind => 'ticket', repo => "$repo", ticket => 2 } ),
    { board_actionable => 'yes', ticket_status => 'in-progress',
      ticket_blocked => 'no', ticket_claimed => 'someone-else',
      ticket_links => 'settled' },
    'the claim name is reported as the card carries it';

  is $exec->facts_for( { kind => 'ticket', repo => "$repo", ticket => 3 } )
    ->{ticket_blocked}, 'yes', 'and a blocked card says so';

  is_deeply $exec->facts_for( { kind => 'ticket', repo => "$repo", ticket => 99 } ),
    { board_actionable => 'yes' },
    'a ticket that is not on the board leaves its facts ABSENT rather than '
    . 'defaulting them -- absent is what makes a precheck not hold';

  is_deeply $exec->facts_for( { kind => 'shell', repo => tempdir( CLEANUP => 1 ) } ),
    {},
    'and a directory that is not a board measures nothing at all';

  my $done = make_repo();
  seed_board( $done, { status => 'done' }, { status => 'todo', blocked => 'why' } );
  is $exec->facts_for( { kind => 'shell', repo => "$done" } )->{board_actionable},
    'no', 'board_actionable uses the foundation\'s own definition of actionable';
};

# ---------------------------------------------------------------------------
# A shell step
# ---------------------------------------------------------------------------

subtest 'a shell step runs, is written back done, and is in the run log' => sub {
  my $repo   = make_repo();
  my $hub    = make_repo();
  my $marker = path($repo)->child('marker');

  chain_store($hub)->write_chain( [
    { id => 1, kind => 'shell', repo => "$repo", command => "echo one >> '$marker'" },
  ] );

  my ( $out, $exit ) = tick($hub);
  is $exit, 0, 'the tick finished';
  is_deeply [ lines_of($marker) ], ['one'], 'the command ran, exactly once';

  my $step = step_of( $hub, 1 );
  is $step->{state}, 'done', 'the step is written back as done';
  is $step->{attempts}, 1, 'with the attempt the claim counted';
  ok defined $step->{started} && defined $step->{finished},
    'and both timestamps';
  is $step->{result}{detail}, 'exit=0', 'the result says how it ended';

  my @entries = log_of($hub);
  is_deeply [ map { $_->{event} } @entries ], [qw( start step step end )],
    'the run log opens, records the step twice (running, then its outcome) '
    . 'and closes';
  is $entries[1]{state}, 'running', 'the first step entry is the claim';
  is $entries[2]{state}, 'done',    'the second is the outcome';
  like $out, qr/step 1 \(shell\)/, 'and the tick said what it did';
};

# ---------------------------------------------------------------------------
# A ticket step: the layer above the modes
# ---------------------------------------------------------------------------

subtest 'a ticket step runs the card the CHAIN named, through ticket mode' => sub {
  my $repo = make_repo();
  seed_board( $repo,
    { status => 'todo', priority => 'low' },      # 1: the chain names this one
    { status => 'todo', priority => 'critical' }, # 2: the picker would take this
  );
  # The board says drain. The chain says one card. The chain is the more
  # specific statement, and a board configured to drain must not turn one
  # planned step into a whole drain.
  write_karr( $repo, command => agent_for($repo), mode => 'drain',
    max_runtime => 60 );

  my $hub = make_repo();
  chain_store($hub)->write_chain( [
    { id => 1, kind => 'ticket', repo => "$repo", ticket => 1 },
  ] );

  my ( $out, $exit ) = tick($hub);
  is $exit, 0, 'the tick finished';

  is_deeply [ runs_of($repo) ], ['1'],
    'exactly one agent run, and it was handed the card the chain named -- not '
    . 'the one the picker ranks first, and not a drain';
  is board_store($repo)->find_task(1)->status, 'done', 'that card moved';
  is board_store($repo)->find_task(2)->status, 'todo',
    'and the rest of the board is untouched';

  is step_of( $hub, 1 )->{state}, 'done', 'the step is done';
  like path($repo)->child('.karr.log')->slurp_utf8, qr/TICKET task#1/,
    'the board log shows the run went through ticket mode';
};

# ---------------------------------------------------------------------------
# The precheck: the step is NOT EXECUTED
# ---------------------------------------------------------------------------

subtest 'a step whose precheck no longer holds is not executed at all' => sub {
  my $repo = make_repo();
  seed_board( $repo, { status => 'in-progress' } );
  write_karr( $repo, command => agent_for($repo), max_runtime => 60 );

  my $hub = make_repo();
  chain_store($hub)->write_chain( [
    { id => 1, kind => 'ticket', repo => "$repo", ticket => 1,
      precheck => 'ticket_status == todo' },
  ] );

  my ( $out ) = tick($hub);

  ok !path($repo)->child('runs.log')->exists,
    'THE COMMAND NEVER RAN -- which is the whole mechanism; a step that ends '
    . 'up marked stale after doing its work would be worthless';
  my $step = step_of( $hub, 1 );
  is $step->{state}, 'stale', 'the step is stale';
  like $step->{stale_reason}, qr/ticket_status == todo/,
    'the reason quotes the precheck';
  like $step->{stale_reason}, qr/ticket_status is 'in-progress'/,
    'and names the fact that was measured instead';
  ok !defined $step->{started}, 'it was never even claimed as running';

  my @planner = grep { $_->{event} eq 'planner' } log_of($hub);
  is scalar @planner, 1, 'the run log records that the planner is wanted';
  like $out, qr/the planner is wanted/,
    'and the tick says so out loud, because no planner runs from here yet';

  # The control: the same chain against a board where the precheck holds.
  my $ok_repo = make_repo();
  seed_board( $ok_repo, { status => 'todo' } );
  write_karr( $ok_repo, command => agent_for($ok_repo), max_runtime => 60 );
  my $ok_hub = make_repo();
  chain_store($ok_hub)->write_chain( [
    { id => 1, kind => 'ticket', repo => "$ok_repo", ticket => 1,
      precheck => 'ticket_status == todo' },
  ] );
  tick($ok_hub);
  is_deeply [ runs_of($ok_repo) ], ['1'],
    'and with the same precheck holding, the very same step does run';
};

subtest 'a ticket step whose card is not on the board is stale, not run' => sub {
  my $repo = make_repo();
  seed_board( $repo, { status => 'todo' } );
  write_karr( $repo, command => agent_for($repo), max_runtime => 60 );

  my $hub = make_repo();
  chain_store($hub)->write_chain( [
    { id => 1, kind => 'ticket', repo => "$repo", ticket => 99 },
  ] );

  tick($hub);
  ok !path($repo)->child('runs.log')->exists, 'no agent was started';
  my $step = step_of( $hub, 1 );
  is $step->{state}, 'stale', 'a plan about a card that is gone is out of date';
  like $step->{stale_reason}, qr/ticket 99 is not on the board/,
    'and says which card it could not find';
};

# ---------------------------------------------------------------------------
# What a failure does to the DAG
# ---------------------------------------------------------------------------

subtest 'a failed step stops its own branch and nothing else' => sub {
  my $repo  = make_repo();
  my $hub   = make_repo();
  my $after = path($repo)->child('after');
  my $other = path($repo)->child('other');

  chain_store($hub)->write_chain( [
    { id => 1, kind => 'shell', repo => "$repo", command => 'exit 3' },
    { id => 2, kind => 'shell', repo => "$repo", needs => [1],
      command => "echo after >> '$after'" },
    { id => 3, kind => 'shell', repo => "$repo", command => "echo other >> '$other'" },
  ] );

  my ( $out ) = tick($hub);

  is step_of( $hub, 1 )->{state}, 'failed', 'the step that exited non-zero failed';
  is step_of( $hub, 1 )->{result}{exit}, 3, 'with the exit code recorded';

  is step_of( $hub, 2 )->{state}, 'pending',
    'its dependent never became ready -- ready_steps releases a step only when '
    . 'everything it needs is DONE, so the branch prunes itself and nobody has '
    . 'to compute a cascade';
  ok !$after->exists, 'and it certainly did not run';

  is step_of( $hub, 3 )->{state}, 'done',
    'a step on another branch is unaffected: that is what the missing edge means';
  is_deeply [ lines_of($other) ], ['other'], 'and it ran';

  my ( $planner ) = grep { $_->{event} eq 'planner' } log_of($hub);
  is $planner->{step}, '1', 'the planner is wanted for the step that failed';
  is $planner->{policy}, 'plan', 'under the on_stall policy the spec writes';
  like $out, qr/the planner is wanted for step\(s\) 1/,
    'and the operator is told, since the operator is the planner until there '
    . 'is one';
};

# ---------------------------------------------------------------------------
# Not every non-run is a failure
# ---------------------------------------------------------------------------

subtest 'a broken agent command requeues its step instead of failing it' => sub {
  my $repo = make_repo();
  seed_board( $repo, { status => 'todo' } );
  write_karr( $repo, command => 'exit 7', max_runtime => 60 );

  my $hub = make_repo();
  chain_store($hub)->write_chain( [
    { id => 1, kind => 'ticket', repo => "$repo", ticket => 1 },
  ] );

  my ( $out ) = tick($hub);
  my $step = step_of( $hub, 1 );
  is $step->{state}, 'pending',
    'a rate-limited or broken agent command says nothing about the plan, so '
    . 'the step goes back rather than down';
  is $step->{attempts}, 1, 'the attempt is still counted';
  ok !defined $step->{started}, 'and the claim is cleared';
  like $out, qr/requeued/, 'the tick says it requeued it';
};

subtest 'a disabled board requeues a shell step, it does not fail it' => sub {
  my $repo   = make_repo();
  my $hub    = make_repo();
  my $marker = path($repo)->child('marker');
  seed_board( $repo, { status => 'todo' } );
  board_store($repo)->set_foundation_enabled( 0, 'parked on purpose' );

  chain_store($hub)->write_chain( [
    { id => 1, kind => 'shell', repo => "$repo", command => "echo x >> '$marker'" },
  ] );

  tick($hub);
  ok !$marker->exists,
    'the board-level disable wins over a planned step: it is synchronised '
    . 'board state, and "no automated runs here" does not get smaller because '
    . 'the run was planned in the hub';
  is step_of( $hub, 1 )->{state}, 'pending',
    'pending, not failed -- whoever disabled the board is who can enable it';
};

subtest 'a repository this machine does not have is left alone entirely' => sub {
  my $hub = make_repo();
  chain_store($hub)->write_chain( [
    { id => 1, kind => 'shell', repo => '/nonexistent/repo/for/this/test',
      command => 'true' },
  ] );

  my ( $out, $exit ) = tick($hub);
  is $exit, 0, 'not an error';
  my $step = step_of( $hub, 1 );
  is $step->{state}, 'pending', 'the step is untouched';
  ok !defined $step->{attempts},
    'and unclaimed: the chain is shared state and the working copies are not, '
    . 'so this is another machine\'s step, not a broken plan';
  is scalar( grep { $_->{event} eq 'step' } log_of($hub) ), 0,
    'nothing about it in the run log either';
};

# ---------------------------------------------------------------------------
# The seams left open on purpose
# ---------------------------------------------------------------------------

subtest 'a plan step is left pending, and the tick says so' => sub {
  my $repo = make_repo();
  my $hub  = make_repo();
  my $done = path($repo)->child('done');

  chain_store($hub)->write_chain( [
    { id => 1, kind => 'plan', note => 'what next?' },
    { id => 2, kind => 'shell', repo => "$repo", needs => [1],
      command => "echo x >> '$done'" },
  ] );

  my ( $out ) = tick($hub);
  is step_of( $hub, 1 )->{state}, 'pending',
    'a plan step waits for the coordination agent, which is not built, not '
    . 'callable from here and not a ticket yet (#194)';
  is step_of( $hub, 2 )->{state}, 'pending', 'and its dependent waits with it';
  ok !$done->exists, 'nothing downstream ran';
  like $out, qr/left pending/, 'the tick says a kind it does not run was reached';
  is scalar( grep { $_->{event} eq 'planner' } log_of($hub) ), 1,
    'and records that this needs somebody it does not have';
};

# ---------------------------------------------------------------------------
# Two ticks, one step
# ---------------------------------------------------------------------------

subtest 'two ticks on one hub run a step exactly once' => sub {
  my $repo   = make_repo();
  my $hub    = make_repo();
  my $marker = path($repo)->child('marker');
  my $go     = path($repo)->child('go');

  chain_store($hub)->write_chain( [
    { id => 1, kind => 'shell', repo => "$repo",
      command => "echo run >> '$marker'; sleep 1" },
  ] );

  my @kids;
  for my $i ( 1 .. 2 ) {
    my $pid = fork;
    die "fork: $!" unless defined $pid;
    if ( $pid ) { push @kids, $pid; next }
    select undef, undef, undef, 0.02 until $go->exists;
    my $out = eval { ( capture( sub { foundation_for($hub)->run('chain') } ) )[0] };
    path($repo)->child("out.$i")->spew_utf8( $out // "died: $@" );
    POSIX::_exit(0);
  }
  $go->spew_utf8('go');
  waitpid $_, 0 for @kids;

  is_deeply [ lines_of($marker) ], ['run'],
    'the command ran once across two simultaneous ticks (with .karr.lock '
    . 'underneath as the second guard, as it is for every other run here)';
  is step_of( $hub, 1 )->{attempts}, 1,
    'and exactly ONE tick ever claimed the step: the compare-and-swap is the '
    . 'exclusion, and it is the board\'s own machinery rather than a second '
    . 'one. Without it the loser claims the step too, is turned away by the '
    . 'board lock, and writes its own verdict over the winner\'s';
  is step_of( $hub, 1 )->{state}, 'done',
    'so the step is done, and stays done';
};

subtest 'the claim is published before the work starts, not after' => sub {
  # Two clones of one remote -- the case a compare-and-swap inside one clone
  # cannot answer: both machines read `pending` out of their own refs and both
  # win their own local CAS. What keeps one step to one machine is the ORDER:
  # pull, claim, PUSH THE CLAIM, then work.
  #
  # The interleaving is made deterministic by the step itself: its command runs
  # the other machine's tick, from inside the window the claim has to cover. If
  # the claim were pushed after the work, the second machine would see `pending`
  # and take the step -- so this asserts what the second machine SAW, which is
  # what separates "it saw the claim" from "it was stopped by the board lock".
  my $remote = tempdir( CLEANUP => 1 );
  push @KEEP, $remote;
  system( 'git', 'init', '-q', '--bare', "$remote" ) == 0 or die 'git init --bare';

  my @hub;
  for my $i ( 0, 1 ) {
    my $dir = tempdir( CLEANUP => 1 );
    push @KEEP, $dir;
    system( "git clone -q '$remote' '$dir' 2>/dev/null" ) == 0 or die 'git clone';
    system( 'git', '-C', "$dir", 'config', 'user.email', 'fleet@example.com' ) == 0 or die;
    system( 'git', '-C', "$dir", 'config', 'user.name', 'Fleet' ) == 0 or die;
    push @hub, $dir;
  }
  my $repo   = make_repo();
  my $marker = path($repo)->child('marker');
  my $seen   = path($repo)->child('seen');

  # The command of the step IS the other machine's tick.
  my $inner = path($repo)->child('inner.pl');
  $inner->spew_utf8(<<"PERL");
use strict;
use warnings;
use App::karr::Foundation;
open my \$m, '>>', "$marker" or die \$!;
print {\$m} "run\\n";
close \$m;
open my \$save, '>&', \\*STDOUT or die \$!;
open STDOUT, '>', "$seen" or die \$!;
App::karr::Foundation->new( _config_data => { hub => "$hub[1]" } )->run('chain');
open STDOUT, '>&', \$save or die \$!;
PERL

  chain_store( $hub[0] )->write_chain( [
    { id => 1, kind => 'shell', repo => "$repo", command => qq{$^X -I"$LIB" "$inner"} },
  ] );
  my $publish = App::karr::Git->new( dir => "$hub[0]" )->push_foundation;
  ok $publish, 'the chain is published so the second machine can see it';

  tick( $hub[0] );

  is_deeply [ lines_of($marker) ], ['run'],
    'the step ran exactly once across two machines';
  my $what_b_saw = $seen->exists ? $seen->slurp_utf8 : '';
  like $what_b_saw, qr/nothing ready/,
    'the second machine found NOTHING READY: the claim reached the remote '
    . 'before the work started, so the step was never readable as pending';
  unlike $what_b_saw, qr/step 1/,
    'it did not get as far as taking the step and being turned away by the '
    . 'board lock -- that would be the same outcome for the wrong reason';
};

# ---------------------------------------------------------------------------
# The command surface
# ---------------------------------------------------------------------------

subtest 'what the command does without a hub, without a chain, and dry' => sub {
  my $err = do {
    local $@;
    eval { App::karr::Foundation->new( _config_data => {} )->run('chain') };
    $@;
  };
  like $err, qr/No usable hub repository/,
    'no hub is an error, exactly as it is for the mailbox: executing a plan '
    . 'nobody else can see is not a smaller version of executing the fleet\'s';

  my $hub = make_repo();
  my ( $out, $exit ) = tick($hub);
  is $exit, 0, 'a hub with no chain written is not a failure';
  like $out, qr/No chain in/, 'it says so';

  my $bad = do {
    local $@;
    eval { foundation_for($hub)->run( 'chain', 'extra' ) };
    $@;
  };
  like $bad, qr/\AUsage:/,
    'and a surplus argument is a usage error (exit 2), not a silent tick';

  my $repo   = make_repo();
  my $marker = path($repo)->child('marker');
  chain_store($hub)->write_chain( [
    { id => 1, kind => 'shell', repo => "$repo", command => "echo x >> '$marker'" },
  ] );

  my ( $dry ) = capture(
    sub { foundation_for( $hub, dry_run => 1 )->run('chain') } );
  like $dry, qr/would run/, '--dry-run says what is ready';
  ok !$marker->exists, 'and runs nothing';
  is step_of( $hub, 1 )->{state}, 'pending', 'and writes nothing back';
  is scalar( chain_store($hub)->run_ids ), 0, 'not even a run log';
};
}

# =========================================================================
# 200-foundation-question-steps.t
# =========================================================================
{
    package K402::T200;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use lib 't/lib';
use TestGit qw( require_git_c );
use Path::Tiny qw( path tempdir );

use App::karr::Foundation;
use App::karr::Foundation::Executor;
use App::karr::Foundation::ChainStore;
use App::karr::Foundation::Questions;
use App::karr::Git;

# Ticket #200, the last executable seam of the fleet-execution epic (#194): the
# question mailbox has existed since #191 and nothing in the runner read a word
# of it. A `kind: question` step could be planned and depended on, and no tick
# ever waited on one -- it was recognised, left pending and re-planned, for ever.
#
# What is pinned here, and why each is a decision rather than an accident:
#
#   1. The step RESOLVES a question, it does not ask one. The planner asks with
#      `karr-foundation ask --step ID` before the step can become ready. A
#      self-asking step would have to carry the question text, options, policy,
#      default and deadline in the chain -- the mailbox's schema written out a
#      second time.
#   2. Which means a ready question step nothing in the mailbox names is a
#      PLANNING ERROR and must be visible as one: stale, with the reason, like
#      a ticket step whose card is not on the board. The one outcome that is
#      forbidden is waiting quietly for a question that is never coming.
#   3. `open` waits: pending, unclaimed, dependents wait with it -- and the tick
#      does not hang on it. Every other branch of the chain runs in the same
#      tick.
#   4. `answered` is done, and the answer is in the run log. It is not copied
#      into a field on the step: the step schema is the planner's vocabulary.
#   5. `overdue` does what the ASKER wrote down. block keeps waiting (that is
#      what block means), use_default takes the default resolve() hands over,
#      and escalate_to_ai can only be RECORDED here -- the coordination agent
#      that policy names is the judgement layer, and it is called once at the
#      end of a tick (#210), never from inside the resolution of one question.
#      Resolving the question on that agent's behalf would mean inventing it.
#   6. `question_state` is a fact like the board facts, measured by the
#      executor, absent when it cannot be measured -- and measured only for the
#      kind that can have a question, so no other step pays a mailbox read.
#   7. A step waits for EVERY question naming it. Letting the first answer
#      release a step somebody asked a second question about would drop an
#      unanswered question on the floor.
#
# Everything runs in throwaway repositories; no agent is ever started, and the
# only command any step runs is an echo into a file.

my @KEEP;    # tempdirs vanish with their object

sub make_repo {
  my $dir = tempdir( CLEANUP => 1 );
  push @KEEP, $dir;
  system( 'git', '-C', "$dir", 'init', '-q' ) == 0 or die 'git init';
  system( 'git', '-C', "$dir", 'config', 'user.email', 'fleet@example.com' ) == 0 or die;
  system( 'git', '-C', "$dir", 'config', 'user.name', 'Fleet' ) == 0 or die;
  return $dir;
}

sub chain_store {
  my ( $hub ) = @_;
  return App::karr::Foundation::ChainStore->new(
    git => App::karr::Git->new( dir => "$hub" ) );
}

sub mailbox {
  my ( $hub ) = @_;
  return App::karr::Foundation::Questions->new(
    git => App::karr::Git->new( dir => "$hub" ) );
}

# STDOUT through a real file rather than an in-memory scalar: a shell step
# forks and dups the child's stdout onto a pipe, and a scalar filehandle has no
# descriptor to dup onto. The encoding layer is the one F<karr-foundation>
# installs itself, so the em dashes this prints are written as UTF-8 rather
# than warned about.
sub capture {
  my ( $code ) = @_;
  my $file = Path::Tiny->tempfile;
  open my $save, '>&', \*STDOUT or die "dup stdout: $!";
  open STDOUT, '>', "$file"     or die "redirect stdout: $!";
  binmode STDOUT, ':encoding(UTF-8)';
  my ( $ret, $err );
  eval { $ret = $code->(); 1 } or $err = $@;
  open STDOUT, '>&', $save or die "restore stdout: $!";
  close $save;
  die $err if defined $err;
  return ( $file->slurp_utf8, $ret );
}

sub foundation_for {
  my ( $hub, %opt ) = @_;
  return App::karr::Foundation->new( _config_data => { hub => "$hub" }, %opt );
}

sub tick {
  my ( $hub, %opt ) = @_;
  return capture( sub { foundation_for( $hub, %opt )->run('chain') } );
}

sub step_of {
  my ( $hub, $id ) = @_;
  return chain_store($hub)->step($id);
}

sub log_of {
  my ( $hub ) = @_;
  my $store = chain_store($hub);
  return map { $store->run_entries($_) } $store->run_ids;
}

sub entries_for {
  my ( $hub, $event, $step ) = @_;
  return grep {
    $_->{event} eq $event
      && ( !defined $step || ( defined $_->{step} && $_->{step} eq "$step" ) )
  } log_of($hub);
}

# A deadline that has already passed. `ask` refuses a policy without one and
# would refuse a wait of zero seconds, so this is how a test reaches `overdue`
# without sleeping through a real deadline.
my $PAST = '2020-01-01T00:00:00Z';

# ---------------------------------------------------------------------------
# open: wait, and hold nothing else up
# ---------------------------------------------------------------------------

subtest 'an open question leaves its step pending and stops nothing else' => sub {
  my $repo = make_repo();
  my $hub  = make_repo();
  my $held = path($repo)->child('held');
  my $free = path($repo)->child('free');

  chain_store($hub)->write_chain( [
    { id => 1, kind => 'question' },
    { id => 2, kind => 'shell', repo => "$repo", needs => [1],
      command => "echo x >> '$held'" },
    { id => 3, kind => 'shell', repo => "$repo",
      command => "echo x >> '$free'" },
  ] );
  my $qid = mailbox($hub)->ask( question => 'Which registry?', step => 1 );

  my ( $out, $exit ) = tick($hub);
  is $exit, 0, 'the tick finished -- waiting on an answer is not a failure';

  my $step = step_of( $hub, 1 );
  is $step->{state}, 'pending', 'the question step waits for its answer';
  ok !defined $step->{attempts},
    'and is left UNCLAIMED: nothing ran, so there is no attempt to count and '
    . 'the next tick finds the step as the planner left it';
  ok !defined $step->{started}, 'and carries no started stamp';

  is step_of( $hub, 2 )->{state}, 'pending', 'its dependent waits with it';
  ok !$held->exists, 'and did not run';
  is step_of( $hub, 3 )->{state}, 'done',
    'while the branch that does not go through the question runs in the same '
    . 'tick -- a question holds up its own dependents, not the chain';
  ok $free->exists, 'and really ran';

  my ( $entry ) = entries_for( $hub, 'step', 1 );
  is $entry->{state}, 'pending', 'the run log records the wait';
  like $entry->{detail}, qr/question #\Q$qid\E is unanswered/,
    'naming the question that is holding the step up';
  is scalar( entries_for( $hub, 'planner' ) ), 0,
    'and does NOT call for the planner: an unanswered question is somebody '
    . 'being asked, not a plan that has broken';
  like $out, qr/left pending/, 'the tick says so out loud';
};

# ---------------------------------------------------------------------------
# answered
# ---------------------------------------------------------------------------

subtest 'an answered question finishes the step, with the answer in the log' => sub {
  my $repo = make_repo();
  my $hub  = make_repo();
  my $next = path($repo)->child('next');

  chain_store($hub)->write_chain( [
    { id => 1, kind => 'question' },
    { id => 2, kind => 'shell', repo => "$repo", needs => [1],
      command => "echo x >> '$next'" },
  ] );
  my $mb  = mailbox($hub);
  my $qid = $mb->ask( question => 'Which registry?',
    options => [ 'cpan', 'darkpan' ], step => 1 );

  tick($hub);
  is step_of( $hub, 1 )->{state}, 'pending', 'unanswered, the step waits';

  $mb->settle( $qid, 'darkpan' );
  my ( $out ) = tick($hub);

  my $step = step_of( $hub, 1 );
  is $step->{state}, 'done', 'answered, the step is done';
  is $step->{attempts}, 1, 'claimed exactly once, like any other step';
  like $step->{result}{detail}, qr/answered 'darkpan'/,
    'and its result records what the answer was';
  ok !exists $step->{answer},
    'the answer is NOT copied into a field of its own on the step: the step '
    . 'schema is the planner\'s vocabulary, and an answer in it would be the '
    . 'mailbox\'s schema kept in a second place';

  my ( $done ) = grep { $_->{state} eq 'done' } entries_for( $hub, 'step', 1 );
  like $done->{detail}, qr/question #\Q$qid\E answered 'darkpan'/,
    'the run log carries the answer, which is where anybody reading back what '
    . 'the fleet decided will look for it';
  like $done->{detail}, qr/by /, 'and who gave it';

  is step_of( $hub, 2 )->{state}, 'done',
    'the dependent is released, in the same tick: the round after the one '
    . 'that resolved the question sees it ready';
  ok $next->exists, 'and really ran';
  like $out, qr/step 1 \(question\): done/, 'the tick says what it did';
};

subtest 'an answer that arrives before the step does' => sub {
  my $repo = make_repo();
  my $hub  = make_repo();
  my $first = path($repo)->child('first');

  chain_store($hub)->write_chain( [
    { id => 1, kind => 'shell', repo => "$repo", command => "echo x >> '$first'" },
    { id => 2, kind => 'question', needs => [1] },
  ] );
  my $mb  = mailbox($hub);
  my $qid = $mb->ask( question => 'Ship it?', step => 2 );
  $mb->settle( $qid, 'yes' );

  tick($hub);
  is step_of( $hub, 2 )->{state}, 'done',
    'a question answered long before its step became ready is simply there '
    . 'when the step arrives, and the step never waits at all';
};

# ---------------------------------------------------------------------------
# overdue: what the asker wrote down
# ---------------------------------------------------------------------------

subtest 'overdue + block keeps waiting, because that is what block means' => sub {
  my $hub = make_repo();
  chain_store($hub)->write_chain( [ { id => 1, kind => 'question' } ] );
  mailbox($hub)->ask( question => 'Which registry?', step => 1,
    deadline => $PAST );

  my ( $out ) = tick($hub);
  my $step = step_of( $hub, 1 );
  is $step->{state}, 'pending', 'a passed deadline under block changes nothing';
  ok !defined $step->{attempts}, 'the step is not even claimed';
  is scalar( entries_for( $hub, 'planner' ) ), 0,
    'and nobody is called: block is the only policy that never invents an '
    . 'answer, and waiting for a person IS the plan';
  like $out, qr/block policy keeps waiting/, 'the tick says which policy it is';
};

subtest 'overdue + use_default takes the default as the answer' => sub {
  my $repo = make_repo();
  my $hub  = make_repo();
  my $next = path($repo)->child('next');

  chain_store($hub)->write_chain( [
    { id => 1, kind => 'question' },
    { id => 2, kind => 'shell', repo => "$repo", needs => [1],
      command => "echo x >> '$next'" },
  ] );
  my $qid = mailbox($hub)->ask( question => 'Which registry?',
    options => [ 'cpan', 'darkpan' ], default => 'cpan',
    policy => 'use_default', deadline => $PAST, step => 1 );

  tick($hub);
  is step_of( $hub, 1 )->{state}, 'done',
    'the deadline passed and the policy says what to do, so the step is done';
  like step_of( $hub, 1 )->{result}{detail}, qr/default 'cpan'/,
    'with the default as the answer';

  my ( $done ) = grep { $_->{state} eq 'done' } entries_for( $hub, 'step', 1 );
  like $done->{detail}, qr/question #\Q$qid\E went unanswered past its deadline/,
    'and the run log says the answer came from the deadline rather than from '
    . 'a person -- the two are not the same decision';
  is step_of( $hub, 2 )->{state}, 'done', 'the dependent is released';
  ok $next->exists, 'and ran';
};

subtest 'overdue + escalate_to_ai can only be recorded' => sub {
  my $repo = make_repo();
  my $hub  = make_repo();
  my $next = path($repo)->child('next');

  chain_store($hub)->write_chain( [
    { id => 1, kind => 'question' },
    { id => 2, kind => 'shell', repo => "$repo", needs => [1],
      command => "echo x >> '$next'" },
  ] );
  my $qid = mailbox($hub)->ask( question => 'Which registry?',
    policy => 'escalate_to_ai', deadline => $PAST, step => 1 );

  my ( $out ) = tick($hub);
  my $step = step_of( $hub, 1 );
  is $step->{state}, 'pending',
    'the coordination agent this policy names is not callable from inside the '
    . 'resolution of one question (#210 calls it once per tick), so the step '
    . 'waits';
  ok !defined $step->{attempts}, 'unclaimed, with nothing written to undo';
  ok !$next->exists, 'and nothing downstream was released on an invented answer';

  my ( $planner ) = entries_for( $hub, 'planner', 1 );
  ok $planner, 'the planner IS recorded as wanted -- a chain that cannot '
    . 'proceed must not do it quietly';
  is $planner->{policy}, 'escalate_to_ai',
    'under the policy that asked for it, not under a generic one';
  like $planner->{reason}, qr/question #\Q$qid\E/, 'naming the question';
  like $out, qr/policy wants the coordination agent/,
    'and the tick says out loud which policy left the step where it is';
};

# ---------------------------------------------------------------------------
# The planning error
# ---------------------------------------------------------------------------

subtest 'a ready question step nothing in the mailbox names is a planning error' => sub {
  my $repo = make_repo();
  my $hub  = make_repo();
  my $next = path($repo)->child('next');

  chain_store($hub)->write_chain( [
    { id => 1, kind => 'question', note => 'which registry?' },
    { id => 2, kind => 'shell', repo => "$repo", needs => [1],
      command => "echo x >> '$next'" },
  ] );
  # A question that names a different step is not this step's question, so the
  # walk has to be a match and not merely "the mailbox is not empty".
  mailbox($hub)->ask( question => 'Something else entirely?', step => 2 );

  my ( $out, $exit ) = tick($hub);
  is $exit, 0, 'the tick itself is fine';

  my $step = step_of( $hub, 1 );
  isnt $step->{state}, 'pending',
    'the step must NOT sit and wait: the question is written before the step '
    . 'can become ready, so an empty mailbox here means it never was';
  is $step->{state}, 'stale',
    'it is stale, the same answer a ticket step gets when its card is not on '
    . 'the board -- the plan is about something that is not there';
  like $step->{stale_reason}, qr/no question in the mailbox names step 1/,
    'with the reason on the step';

  my ( $entry ) = entries_for( $hub, 'step', 1 );
  is $entry->{state}, 'stale', 'the run log records the state';
  like $entry->{detail}, qr/it does not ask itself/,
    'and the reason, in the language the executor uses everywhere else';
  my ( $planner ) = entries_for( $hub, 'planner', 1 );
  ok $planner, 'the planner is recorded as wanted';
  like $out, qr/no question was ever asked about it/,
    'and the tick names the mistake in its closing report';
  ok !$next->exists, 'nothing downstream ran';
};

# ---------------------------------------------------------------------------
# More than one question on one step
# ---------------------------------------------------------------------------

subtest 'a step waits for every question naming it' => sub {
  my $hub = make_repo();
  chain_store($hub)->write_chain( [ { id => 1, kind => 'question' } ] );
  my $mb = mailbox($hub);
  my $a  = $mb->ask( question => 'Which registry?', step => 1 );
  my $b  = $mb->ask( question => 'Which branch?',   step => 1 );

  $mb->settle( $a, 'darkpan' );
  tick($hub);
  is step_of( $hub, 1 )->{state}, 'pending',
    'one answer does not release a step somebody asked a second question '
    . 'about: the unanswered one is work nobody has done yet';

  $mb->settle( $b, 'main' );
  tick($hub);
  is step_of( $hub, 1 )->{state}, 'done', 'both answered, the step is done';
  my $detail = step_of( $hub, 1 )->{result}{detail};
  like $detail, qr/question #\Q$a\E answered 'darkpan'/, 'the first answer is recorded';
  like $detail, qr/question #\Q$b\E answered 'main'/,    'and the second';
};

# ---------------------------------------------------------------------------
# The fact
# ---------------------------------------------------------------------------

subtest 'question_state is a fact, and only for the kind that has a question' => sub {
  my $hub = make_repo();
  # The executor holds its foundation weakly -- the foundation owns it -- so
  # the test has to hold the other end.
  my $f    = foundation_for($hub);
  my $exec = App::karr::Foundation::Executor->new( foundation => $f );
  my $mb   = mailbox($hub);

  my $open = $mb->ask( question => 'Which registry?', step => 1 );
  is_deeply $exec->facts_for( { id => 1, kind => 'question' } ),
    { question_state => 'open' },
    'the fact is the state resolve() gives, and a question step measures '
    . 'nothing else';

  my $late = $mb->ask( question => 'Which branch?', step => 2,
    default => 'main', policy => 'use_default', deadline => $PAST );
  is $exec->facts_for( { id => 2, kind => 'question' } )->{question_state},
    'overdue',
    'an overdue question reports overdue even where its policy will settle '
    . 'the step: the fact is about the question, the policy is a separate '
    . 'thing the plan can read';

  $mb->settle( $open, 'darkpan' );
  is $exec->facts_for( { id => 1, kind => 'question' } )->{question_state},
    'answered', 'and an answered one says so';

  is_deeply $exec->facts_for( { id => 9, kind => 'question' } ), {},
    'a question step nothing names measures NOTHING rather than defaulting to '
    . 'a state -- absent is what makes a precheck about it fail safe';

  my $repo = make_repo();
  $mb->ask( question => 'About a shell step?', step => 3 );
  ok !exists $exec->facts_for(
    { id => 3, kind => 'shell', repo => "$repo", command => 'true' } )
    ->{question_state},
    'and a step of another kind measures no question at all, even where one '
    . 'names it: gating a step is what the DAG edges are for, and every step '
    . 'would otherwise pay a mailbox read for a fact it cannot use';
};

subtest 'a precheck about the question is decided before the answer is' => sub {
  my $hub = make_repo();
  chain_store($hub)->write_chain( [
    { id => 1, kind => 'question', precheck => 'question_state == open' },
  ] );
  my $mb  = mailbox($hub);
  my $qid = $mb->ask( question => 'Which registry?', step => 1 );
  $mb->settle( $qid, 'darkpan' );

  tick($hub);
  is step_of( $hub, 1 )->{state}, 'stale',
    'the precheck is measured with the new fact and settles the step first: '
    . 'a plan that assumed nobody had answered yet is out of date, and karr '
    . 'does not get to be cleverer than the plan it was given';
};

# ---------------------------------------------------------------------------
# The dry run
# ---------------------------------------------------------------------------

subtest 'a dry run says what a question step would do, and writes nothing' => sub {
  my $hub = make_repo();
  chain_store($hub)->write_chain( [ { id => 1, kind => 'question' } ] );

  my ( $none ) = tick( $hub, dry_run => 1 );
  like $none, qr/no question in the mailbox names it/,
    'a dry run does not say "would run" about a step that is going to go '
    . 'stale -- that would be the one line of this command nobody could trust';

  mailbox($hub)->ask( question => 'Which registry?', step => 1 );
  my ( $out ) = tick( $hub, dry_run => 1 );
  like $out, qr/would wait/, 'nor about one that is going to wait';

  is step_of( $hub, 1 )->{state}, 'pending', 'and it writes nothing back';
  is scalar( chain_store($hub)->run_ids ), 0, 'not even a run log';
};
}

# =========================================================================
# 209-foundation-cross-board-facts.t
# =========================================================================
{
    package K402::T209;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use lib 't/lib';
use TestGit qw( require_git_c );
use Path::Tiny qw( path tempdir );

use App::karr::Foundation;
use App::karr::Foundation::Executor;
use App::karr::Foundation::ChainStore;
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::CrossBoard;
use App::karr::Task;

# Ticket #209, the open half of #192 and the last gap the epic (#194) still
# named: cross-board links existed as a tag on a card (#192) and as a hand
# command (`karr needs`), and NOTHING in the chain executor could see them. A
# step could not be made to wait for a card in another repository, because no
# precheck could ask about one.
#
# The answer is a fact, `ticket_links`, measured where every other fact is
# measured -- App::karr::Foundation::Executor::facts_for -- and modelled on
# `question_state` (#200), the fact that also comes from somewhere other than
# the step's own board.
#
# What is pinned here, and why each is a decision rather than an accident:
#
#   1. The fact is about the WHOLE card, in one word: `settled` only when every
#      link is, otherwise the first unsettled one in tag order. The precheck
#      grammar is `<fact> == <value>` and has nowhere to name a single link, so
#      a per-link fact could not be asked about at all.
#   2. A card carrying NO link is `settled`. Nothing elsewhere holds it -- the
#      same shape ticket_blocked has for a card nobody blocked -- and the other
#      reading would turn `karr needs --resolve` succeeding (it DROPS the tag)
#      into the thing that stops the step for ever.
#   3. What settles a link is one of the FAR board's own terminal statuses
#      (#67), never a hardcoded `done`.
#   4. A far card that does not exist settles NOTHING: `missing`, not
#      `settled`. Unblocking because the ticket somebody waited for cannot be
#      found is the silent wrong answer (#192, decision 5; #123 locally).
#   5. A far board this machine does not have makes the fact ABSENT, and an
#      absent fact makes a precheck not hold whichever operator it uses. #192
#      treats an unplaceable board as an answer rather than an error, and the
#      answer here is "not measurable here" -- so the step goes stale and the
#      machine that does have the board runs it.
#   6. The executor MEASURES and does not RESOLVE. The link is the fact,
#      `blocked` is the decision somebody took on purpose (#192, decision 4):
#      a settled link does not lift the block, does not touch the tag, and does
#      not write anything on either board. An executor that unblocked unasked
#      would be stricter than the board it coordinates -- the line Picker holds
#      by not filtering (#185) and pick by handing the card over (#123).
#   7. Nothing is fetched. The far board is read as it stands in that working
#      copy.
#   8. The directories come from the fleet config THIS RUN already read, handed
#      over parsed. Not a second file, and not a second read of the same file:
#      the argument #189 used for resolving the hub exactly once.
#
# Everything runs in throwaway repositories, HOME is redirected at a decoy for
# the whole file (see below), and no agent is ever started: the only command
# any step runs is an echo into a file.

my @KEEP;    # tempdirs vanish with their object

sub keepdir {
  my $dir = tempdir( CLEANUP => 1 );
  push @KEEP, $dir;
  return path($dir);
}

sub git_init {
  my ( $dir ) = @_;
  path($dir)->mkpath;
  system( 'git', 'init', '-q', "$dir" ) == 0 or die 'git init';
  system( 'git', '-C', "$dir", 'config', 'user.email', 'fleet@example.com' ) == 0 or die;
  system( 'git', '-C', "$dir", 'config', 'user.name', 'Fleet' ) == 0 or die;
  return path($dir);
}

sub store_of {
  my ( $repo ) = @_;
  return App::karr::BoardStore->new( git => App::karr::Git->new( dir => "$repo" ) );
}

# A board in a NAMED directory: a cross-board reference carries the board's
# name, which is its directory basename, so the names this test asserts on have
# to be real directory names rather than a tempdir's random syllables.
sub make_board {
  my ( $parent, $name, %opt ) = @_;
  my $repo  = git_init( path($parent)->child($name) );
  my $store = store_of($repo);
  $store->save_config( { %{ $store->effective_config },
    ( $opt{statuses} ? ( statuses => $opt{statuses} ) : () ) } );
  return $repo;
}

sub put_card {
  my ( $repo, %spec ) = @_;
  my $store = store_of($repo);
  my $task  = App::karr::Task->new(
    id     => $spec{id},
    title  => $spec{title} // "task $spec{id}",
    status => $spec{status} // 'todo',
    ( $spec{tags} ? ( tags => $spec{tags} ) : () ),
  );
  $task->block( $spec{block} ) if defined $spec{block};
  $store->save_task($task);
  return $task;
}

sub card_on {
  my ( $repo, $id ) = @_;
  return store_of($repo)->find_task($id);
}

# The fleet config this machine has: exactly the file karr-foundation itself
# reads, named with --config so no test ever depends on the developer's own
# ~/.config (and so the decoy below stays untouched).
sub fleet_config {
  my ( %opt ) = @_;
  my $file = keepdir()->child('config.yml');
  my $body = '';
  $body .= "hub: $opt{hub}\n" if defined $opt{hub};
  for my $key ( qw( dirs scan ) ) {
    next unless $opt{$key} && @{ $opt{$key} };
    $body .= "$key:\n";
    $body .= "  - $_\n" for @{ $opt{$key} };
  }
  $file->spew_utf8($body);
  return "$file";
}

# The executor, with its foundation held for the duration of the callback: the
# executor keeps its foundation weakly, so the test has to hold the other end.
sub with_exec {
  my ( $config, $code ) = @_;
  my $f    = App::karr::Foundation->new( config => "$config" );
  my $exec = App::karr::Foundation::Executor->new( foundation => $f );
  return $code->( $exec, $f );
}

sub links_fact {
  my ( $config, $repo, $id ) = @_;
  return with_exec( $config, sub {
    my ( $exec ) = @_;
    my $facts = $exec->facts_for(
      { id => 1, kind => 'ticket', repo => "$repo", ticket => $id } );
    return exists $facts->{ticket_links} ? $facts->{ticket_links} : undef;
  } );
}

# STDOUT through a real file rather than an in-memory scalar: a shell step forks
# and dups the child's stdout onto a pipe, and a scalar filehandle has no
# descriptor to dup onto.
sub capture {
  my ( $code ) = @_;
  my $file = Path::Tiny->tempfile;
  open my $save, '>&', \*STDOUT or die "dup stdout: $!";
  open STDOUT, '>', "$file"     or die "redirect stdout: $!";
  binmode STDOUT, ':encoding(UTF-8)';
  my ( $ret, $err );
  eval { $ret = $code->(); 1 } or $err = $@;
  open STDOUT, '>&', $save or die "restore stdout: $!";
  close $save;
  die $err if defined $err;
  return ( $file->slurp_utf8, $ret );
}

# ---------------------------------------------------------------------------
# A decoy in HOME, for the whole file.
#
# Every foundation here is built with --config, so ~/.config/karr-foundation/
# must never be consulted -- and "must never" is worth measuring rather than
# assuming. The decoy names every board this test creates, including the ones
# individual subtests deliberately leave unplaceable, so a second source
# sneaking back in does not merely go unnoticed: it turns an absent fact into a
# settled one and fails the subtest that asks for the safe direction.
# ---------------------------------------------------------------------------

my $DECOY = keepdir();
$ENV{HOME} = "$DECOY";

# ---------------------------------------------------------------------------

subtest 'a card with no cross-board link is settled, like a card nobody blocked is not blocked' => sub {
  my $work = keepdir();
  my $home = make_board( $work, 'home' );
  my $lib  = make_board( $work, 'lib' );
  put_card( $home, id => 1 );
  put_card( $lib,  id => 1, status => 'done' );
  my $cfg = fleet_config( dirs => [ "$home", "$lib" ] );

  my $facts = with_exec( $cfg, sub {
    $_[0]->facts_for( { id => 1, kind => 'ticket', repo => "$home", ticket => 1 } );
  } );

  is_deeply $facts,
    { board_actionable => 'yes', ticket_status => 'todo', ticket_blocked => 'no',
      ticket_claimed => '', ticket_links => 'settled' },
    'ticket_links joins the card facts and reads settled for a card with no '
    . 'link: nothing elsewhere is holding it, which is the same thing '
    . 'ticket_blocked => no says about a card nobody blocked';

  # The load-bearing half of that choice, measured rather than argued:
  # `karr needs --resolve` DROPS the tag when a link settles, so the card it
  # leaves behind has to satisfy the very precheck that was written for the
  # link -- otherwise resolving the link successfully is the thing that strands
  # the step.
  put_card( $home, id => 2, tags => ['needs:lib#1'] );
  is links_fact( $cfg, $home, 2 ), 'settled', 'a settled link says settled';

  my $resolved = card_on( $home, 2 );
  App::karr::CrossBoard->remove_needs( $resolved, [ { board => 'lib', id => 1 } ] );
  store_of($home)->save_task($resolved);
  is_deeply $resolved->tags, [], 'the resolution drops the tag off the card';
  is links_fact( $cfg, $home, 2 ), 'settled',
    'and the fact still says settled afterwards, so a precheck written for the '
    . 'link keeps holding instead of the resolution stranding the step';

  is_deeply [ sort keys %{ with_exec( $cfg, sub {
      $_[0]->facts_for( { id => 1, kind => 'ticket', repo => "$home", ticket => 99 } ) } ) } ],
    ['board_actionable'],
    'and a ticket that is not on the board measures no links either -- there '
    . 'is no card to carry any';
};

subtest 'an open far card holds the link open; the far board says what settles it' => sub {
  my $work = keepdir();
  my $home = make_board( $work, 'home' );

  # The far board's own final column, not `done`: a fleet member imported from
  # kanban-md may name it anything (#67), and a hardcoded terminal status here
  # would report a finished card as unfinished for ever.
  my $lib = make_board( $work, 'lib', statuses => [qw( backlog todo shipped archived )] );
  put_card( $lib, id => 1, status => 'todo' );
  put_card( $lib, id => 2, status => 'shipped' );

  my $cfg = fleet_config( dirs => [ "$home", "$lib" ] );

  put_card( $home, id => 1, tags => ['needs:lib#1'] );
  is links_fact( $cfg, $home, 1 ), 'open',
    'a far card that is not finished holds the fact open';

  put_card( $home, id => 2, tags => ['needs:lib#2'] );
  is links_fact( $cfg, $home, 2 ), 'settled',
    'and one in the far board\'s own terminal status settles it -- `shipped` '
    . 'is terminal on that board and is not the word `done`';

  # What the fact is for, at the grammar it is read through.
  my $chain = App::karr::Foundation::ChainStore->new(
    git => App::karr::Git->new( dir => "$home" ) );
  ok !$chain->precheck_holds( { precheck => 'ticket_links == settled' },
    { ticket_links => 'open' } ),
    'so a step waiting on the far card does not run while it is open';
  ok $chain->precheck_holds( { precheck => 'ticket_links == settled' },
    { ticket_links => 'settled' } ),
    'and does once it is finished';
};

subtest 'a far card that does not exist settles nothing' => sub {
  my $work = keepdir();
  my $home = make_board( $work, 'home' );
  my $lib  = make_board( $work, 'lib' );
  put_card( $lib, id => 1, status => 'done' );
  put_card( $home, id => 1, tags => ['needs:lib#404'] );

  my $cfg = fleet_config( dirs => [ "$home", "$lib" ] );
  my $got = links_fact( $cfg, $home, 1 );

  isnt $got, 'settled',
    'a link naming a card the far board does not have is NOT settled: '
    . 'unblocking because the ticket somebody waited for cannot be found is '
    . 'the silent wrong answer (#192 decision 5, #123 locally)';
  is $got, 'missing',
    'it is reported as missing, which is a different thing from open -- a '
    . 'card nobody can read is not a card somebody is working on';
};

subtest 'a far board this machine does not have takes the fact away' => sub {
  my $work = keepdir();
  my $home = make_board( $work, 'home' );

  # Both ways a board can fail to be here. `nowhere` exists as a real, settled
  # board -- but only in the decoy config in HOME, which nothing may read.
  my $nowhere = make_board( $DECOY, 'nowhere' );
  put_card( $nowhere, id => 1, status => 'done' );
  path($DECOY)->child( '.config', 'karr-foundation' )->mkpath;
  path($DECOY)->child( '.config', 'karr-foundation', 'config.yml' )
    ->spew_utf8( "dirs:\n  - $nowhere\n  - " . $work->child('empty') . "\n" );

  my $empty = git_init( $work->child('empty') );    # a repository, no board
  put_card( $home, id => 1, tags => ['needs:nowhere#1'] );
  put_card( $home, id => 2, tags => ['needs:empty#1'] );

  my $cfg = fleet_config( dirs => [ "$home", "$empty" ] );

  is links_fact( $cfg, $home, 1 ), undef,
    'a board name this machine cannot place leaves the fact ABSENT rather '
    . 'than guessing at it -- and the decoy in HOME that could place it is '
    . 'not read, because the configuration is the one this run was given';
  is links_fact( $cfg, $home, 2 ), undef,
    'a directory that is there and holds no board is the same answer';

  # Why absent is the safe direction, in the one place it is decided.
  my $chain = App::karr::Foundation::ChainStore->new(
    git => App::karr::Git->new( dir => "$home" ) );
  for my $expr ( 'ticket_links == settled', 'ticket_links != settled' ) {
    ok !$chain->precheck_holds( { precheck => $expr }, {} ),
      "an absent fact makes '$expr' not hold: there is no reading of != under "
      . 'which "I could not find out" may release a step';
  }
};

subtest 'several links: settled only when every one of them is' => sub {
  my $work = keepdir();
  my $home = make_board( $work, 'home' );
  my $lib  = make_board( $work, 'lib' );
  my $api  = make_board( $work, 'api' );
  put_card( $lib, id => 1, status => 'done' );
  put_card( $api, id => 1, status => 'todo' );
  put_card( $api, id => 2, status => 'done' );

  my $cfg = fleet_config( dirs => [ "$home", "$lib", "$api" ] );

  put_card( $home, id => 1, tags => [ 'needs:lib#1', 'needs:api#1' ] );
  is links_fact( $cfg, $home, 1 ), 'open',
    'one settled link and one open one is open: the card is still waiting on '
    . 'somebody, and the fact reports the first link in tag order that is not '
    . 'settled -- the same rule question_state follows for several questions';

  put_card( $home, id => 2, tags => [ 'needs:lib#1', 'needs:api#404' ] );
  is links_fact( $cfg, $home, 2 ), 'missing',
    'and a card whose only unsettled link is a card nobody can find says so';

  put_card( $home, id => 3, tags => [ 'needs:lib#1', 'needs:api#2' ] );
  is links_fact( $cfg, $home, 3 ), 'settled',
    'every link settled settles the card';

  put_card( $home, id => 4, tags => [ 'needs:api#1', 'needs:gone#1' ] );
  is links_fact( $cfg, $home, 4 ), undef,
    'and one link this machine cannot place takes the whole fact away, even '
    . 'beside a link it can read: "is anything elsewhere still holding this '
    . 'card" has no answer once one of the answers is missing';
};

subtest 'the executor measures the link and does not resolve it' => sub {
  my $work = keepdir();
  my $hub  = git_init( $work->child('hub') );
  my $home = make_board( $work, 'home' );
  my $lib  = make_board( $work, 'lib', statuses => [qw( backlog todo shipped archived )] );
  put_card( $lib, id => 1, status => 'shipped' );

  # The near card as the escalation protocol leaves it: linked AND blocked,
  # because those are two different acts. The link is the fact; the block is
  # the decision an agent took on purpose.
  put_card( $home, id => 1, tags => ['needs:lib#1'],
    block => 'needs lib#1: the API has to change first' );

  my $marker = $work->child('ran');
  App::karr::Foundation::ChainStore->new(
    git => App::karr::Git->new( dir => "$hub" ) )->write_chain( [
      { id => 1, kind => 'shell', repo => "$home", ticket => 1,
        precheck => 'ticket_links == settled',
        command  => "echo ran >> '$marker'" },
    ] );

  my $cfg = fleet_config( hub => "$hub", dirs => [ "$home", "$lib" ] );
  my ( $out ) = capture( sub {
    App::karr::Foundation->new( config => $cfg )->run('chain') } );

  ok $marker->exists,
    'the settled link released the step: a precheck reached a card in another '
    . 'repository, which is the whole of what this ticket was about';
  like $out, qr/done/, 'and the step is written back done';

  my $card = card_on( $home, 1 );
  ok $card->has_blocked,
    'the card is STILL BLOCKED afterwards: the executor measured the link and '
    . 'did not lift a flag somebody set on purpose -- unblocking unasked '
    . 'would make foundation stricter than the board it coordinates';
  is_deeply $card->tags, ['needs:lib#1'],
    'and the link is still on the card: dropping it is `karr needs --resolve`, '
    . 'a decision with a command of its own';
  is card_on( $lib, 1 )->status, 'shipped',
    'the far board is untouched as well -- it was read, not written';
};

subtest 'the far board is read where it stands, and nothing is fetched' => sub {
  my $work = keepdir();
  my $home = make_board( $work, 'home' );
  my $lib  = make_board( $work, 'lib' );
  put_card( $lib,  id => 1, status => 'done' );
  put_card( $home, id => 1, tags => ['needs:lib#1'] );

  # A remote that cannot be reached at all. Anything that tried to fetch the
  # far board would have to say so; nothing may, because pulling somebody
  # else's repository from inside a tick is transport nobody asked for, and a
  # fleet run syncs each repository as it reaches it anyway.
  system( 'git', '-C', "$lib", 'remote', 'add', 'origin',
    "$work/there-is-no-such-remote" ) == 0 or die 'git remote add';

  my $cfg = fleet_config( dirs => [ "$home", "$lib" ] );
  my @warnings;
  my $got = do {
    local $SIG{__WARN__} = sub { push @warnings, $_[0] };
    links_fact( $cfg, $home, 1 );
  };

  is $got, 'settled',
    'the far card is read exactly as it stands in that working copy';
  is_deeply \@warnings, [],
    'and an unreachable remote on the far board is never noticed, because '
    . 'nothing goes near it';
  ok !$lib->child('.git')->child('FETCH_HEAD')->exists,
    'no fetch happened in the far repository';
};

subtest 'the far boards come from the configuration this run already read' => sub {
  my $work = keepdir();
  my $home = make_board( $work, 'home' );

  # Reachable only as a child of a scan: parent, which is the second of the
  # two keys karr-foundation's own discovery uses. Resolving it proves the
  # executor asks the fleet config rather than a list of its own.
  my $parent = $work->child('fleet');
  $parent->mkpath;
  my $other = make_board( $parent, 'other' );
  put_card( $other, id => 1, status => 'done' );
  put_card( $home,  id => 1, tags => ['needs:other#1'] );

  is links_fact( fleet_config( dirs => ["$home"], scan => ["$parent"] ), $home, 1 ),
    'settled',
    'a board named by scan: resolves, so dirs: and scan: mean here what they '
    . 'mean everywhere else in karr-foundation';

  is links_fact( fleet_config( dirs => ["$home"] ), $home, 1 ), undef,
    'and the same card on a machine whose config does not name that board is '
    . 'absent -- the answer follows the ONE config this run was given, which '
    . 'is why --config relocates it here too';
};
}

# =========================================================================
# 391-foundation-chain-refresh.t
# =========================================================================
{
    package K402::T391;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
use lib 't/lib';
use TestSandbox;
use TestEnv;
use TestGit qw( require_git_c short_deadline );
use Path::Tiny qw( path tempdir );
use App::karr::Foundation;
use App::karr::Foundation::ChainStore;
use App::karr::Git;
use App::karr::Task;

sub sys { system(@_) == 0 or die "system @_: $?" }

my $work = tempdir( CLEANUP => 1 );
local $ENV{HOME} = "$work";
my $origin = "$work/origin.git";
my $repo = "$work/board";
my $hub = "$work/hub";
sys( 'git', 'init', '-q', '--bare', $origin );
sys( 'git', 'clone', '-q', $origin, $repo );
sys( 'git', 'init', '-q', $hub );
my $git = App::karr::Git->new( dir => $repo );
$git->write_config_ref( { board => { name => 'Board' } } );
$git->save_task_ref( App::karr::Task->new( id => 1, title => 'Ready', status => 'todo' ) );
ok $git->push, 'publish board';
my $healthy = "$work/healthy";
my $healthy_origin = "$work/healthy.git";
sys( 'git', 'init', '-q', '--bare', $healthy_origin );
sys( 'git', 'clone', '-q', $healthy_origin, $healthy );
my $healthy_git = App::karr::Git->new( dir => $healthy );
$healthy_git->write_config_ref( { board => { name => 'Healthy' } } );
$healthy_git->save_task_ref( App::karr::Task->new( id => 1, title => 'Healthy', status => 'todo' ) );
ok $healthy_git->push, 'publish independent healthy board';
my $chain = App::karr::Foundation::ChainStore->new( git => App::karr::Git->new( dir => $hub ) );
my $marker = "$work/shell-ran";
my $healthy_marker = "$work/healthy-ran";
$chain->write_chain( [
  { id => 1, kind => 'shell', repo => $repo, ticket => 1,
    precheck => 'ticket_status == todo', command => "touch $marker" },
  { id => 2, kind => 'shell', repo => $healthy, ticket => 1,
    precheck => 'ticket_status == todo', command => "touch $healthy_marker" },
] );
my $cfg = path("$work/config.yml");
$cfg->spew_utf8( "hub: $hub\ndirs:\n  - $repo\n  - $healthy\n" );
sys( 'git', '-C', $repo, 'remote', 'set-url', 'origin', "$work/missing.git" );
my $pull = eval { App::karr::Git->new( dir => $repo )->pull };
is $@, '', 'transport failure is not an exception';
ok !$pull, 'transport failure really returns false';
my @warnings;
{
  local $SIG{__WARN__} = sub { push @warnings, @_ };
  App::karr::Foundation->new( config => "$cfg" )->run('chain');
}
ok !path($marker)->exists, 'no shell step runs on a stale board';
ok path($healthy_marker)->exists, 'independent healthy board runs in the same tick';
my ( $step ) = grep { $_->{id} eq '1' } $chain->steps;
is $step->{state}, 'pending', 'the skipped step remains pending';
ok scalar( grep { index( $_, $repo ) >= 0 } @warnings ), 'failure names the board';
path($marker)->remove if path($marker)->exists;
sys( 'git', '-C', $repo, 'remote', 'set-url', 'origin', $origin );
App::karr::Foundation->new( config => "$cfg" )->run('chain');
ok path($marker)->exists, 'the pending step runs after recovery';
( $step ) = grep { $_->{id} eq '1' } $chain->steps;
is $step->{state}, 'done', 'recovered step completes';
subtest 'chain step remains pending on a real pull refusal' => sub {
  my $dir = tempdir( CLEANUP => 1 );
  my $remote = "$dir/origin.git";
  my $publisher = "$dir/publisher";
  my $stale = "$dir/stale";
  my $local_hub = "$dir/hub";
  sys( 'git', 'init', '-q', '--bare', $remote );
  sys( 'git', 'clone', '-q', $remote, $publisher );
  sys( 'git', 'clone', '-q', $remote, $stale );
  sys( 'git', 'init', '-q', $local_hub );
  my $publisher_git = App::karr::Git->new( dir => $publisher );
  $publisher_git->write_config_ref( { board => { name => 'Refusal' } } );
  $publisher_git->save_task_ref( App::karr::Task->new(
    id => 1, title => 'Before', status => 'todo' ) );
  ok $publisher_git->push, 'publish initial board';
  ok( App::karr::Git->new( dir => $stale )->pull, 'stale clone receives board' );
  my $task = $publisher_git->load_task_ref(1);
  $task->title('Remote edit');
  $publisher_git->save_task_ref($task);
  ok $publisher_git->push, 'publish the remote edit';
  my $lock = path("$stale/.git/refs/karr/tasks/1/data.lock");
  $lock->parent->mkpath;
  $lock->touch;
  my $result = eval {
    local $App::karr::Git::CAS_DEADLINE = short_deadline();
    App::karr::Git->new( dir => $stale )->pull;
  };
  ok !$result, 'the pull refuses the locked ref';
  like $@, qr/could not apply the remote's version/, 'refusal really throws';

  my $local_chain = App::karr::Foundation::ChainStore->new(
    git => App::karr::Git->new( dir => $local_hub ) );
  my $sentinel = "$dir/shell-ran";
  $local_chain->write_chain( [ { id => 1, kind => 'shell', repo => $stale,
    ticket => 1, precheck => 'ticket_status == todo', command => "touch $sentinel" } ] );
  my $config = path("$dir/config.yml");
  $config->spew_utf8( "hub: $local_hub\ndirs:\n  - $stale\n" );
  my @refusals;
  {
    local $SIG{__WARN__} = sub { push @refusals, @_ };
    local $App::karr::Git::CAS_DEADLINE = short_deadline();
    App::karr::Foundation->new( config => "$config" )->run('chain');
  }
  ok !path($sentinel)->exists, 'refusal starts no shell';
  my ( $pending ) = $local_chain->steps;
  is $pending->{state}, 'pending', 'refused step remains pending';
  ok scalar( grep { index( $_, $stale ) >= 0 } @refusals ), 'refusal names the board';
  $lock->remove;
  App::karr::Foundation->new( config => "$config" )->run('chain');
  ok path($sentinel)->exists, 'step runs when the refusal is resolved';
  ( $pending ) = $local_chain->steps;
  is $pending->{state}, 'done', 'recovered step completes';
};
}

done_testing;
