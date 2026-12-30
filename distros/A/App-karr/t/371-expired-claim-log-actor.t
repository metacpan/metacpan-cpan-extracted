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
# t/371-expired-claim-log-actor.t
{
package P_371_expired_claim_log_actor;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use App::karr::Git;
use Time::Piece;
use App::karr::ActivityLog;
use JSON::MaybeXS qw( decode_json );

# Ticket k371. On a card whose claim has expired, `karr edit ID -a note` run
# with no --claim and no KARR_CLAIM printed "overriding the expired claim held
# by HOLDER", left claimed_by/claimed_at on HOLDER -- and wrote the activity-log
# entry under HOLDER as well, a name that did not make the edit.
#
# The semantics this pins:
#
#   * the claim on the card changes hands only when the command writes a claim
#     name of its own (--claim, or KARR_CLAIM where it applies, ADR 0005). With
#     no name there is nothing to take it over under, so the expired claim
#     stays where it is -- the same thing `move ID done` and `archive` do;
#
#   * the warning says which of the two happened: a takeover is "overriding the
#     expired claim held by HOLDER", a step-over that leaves the claim in place
#     says that as well, "...; the claim stays on the card";
#
#   * the activity log names the caller -- --claim, else KARR_CLAIM, else the
#     git identity -- and never the card's holder
#     (App::karr::Role::BoardAccess/log_agent).

my $HOLDER   = 'agent-holder';
my $TAKEOVER = 'agent-takeover';
my $GIT_NAME = 'Test User';

sub _run_karr { return run_karr(@_) }

# Always a throwaway repo; never the developer's real board.
sub _build_setup_repo {
  my (%opt) = @_;
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or die 'git config failed';
  system( 'git', '-C', $repo, 'config', 'user.name', $GIT_NAME ) == 0
    or die 'git config failed';

  my $init = _run_karr( $repo, 'init', '--name', 'Ticket371 Board' );
  is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

  my $cfg = _run_karr( $repo, 'config', 'set', 'claim_timeout', '1s' );
  is( $cfg->{exit}, 0, 'claim_timeout set to 1s' ) or diag $cfg->{stderr};

  for my $n ( 1 .. $opt{tasks} ) {
    my $rv = _run_karr( $repo, 'create', "Task $n" );
    is( $rv->{exit}, 0, "task $n created" ) or diag $rv->{stderr};
  }
  return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_SETUP_REPO;

sub _setup_repo {
    return _build_setup_repo(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_SETUP_REPO{ join( "\0", @_ ) } //= _build_setup_repo(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return $copy;
}

# k402: age the claims in the ref instead of sleeping past the timeout.
sub _backdate_claims {
  my ( $repo, $secs_ago, @ids ) = @_;
  my $git = App::karr::Git->new( dir => $repo );
  for my $id (@ids) {
    my $task = $git->load_task_ref($id);
    next unless $task && $task->has_claimed_by;
    $task->claimed_at( gmtime( time - $secs_ago )->datetime . 'Z' );
    $git->save_task_ref($task);
  }
  return;
}

sub _task {
  my ( $repo, $id ) = @_;
  return App::karr::Git->new( dir => $repo )->load_task_ref($id);
}

# The agent field of the last entry for ($action, $id).
sub _logged_agent {
  my ( $repo, $action, $id ) = @_;
  my $log = App::karr::ActivityLog->new(
    git  => App::karr::Git->new( dir => $repo ),
    role => 'user',
  );
  my @hits = grep { $_->{action} eq $action && $_->{task_id} == $id }
    $log->entries;
  return @hits ? $hits[-1]{agent} : undef;
}

my $OVERRIDE = qr/task (\d+): overriding the expired claim held by \Q$HOLDER\E/;
my $STAYS    = qr/the claim stays on the card/;

delete local $ENV{KARR_ROLE};

my $repo = _setup_repo( tasks => 6 );

# 1-4 and 6 are being worked, 5 sits in todo; all six held by the holder.
my $claim = _run_karr( $repo, 'move', '1,2,3,4,6', 'in-progress', '--claim',
  $HOLDER );
is( $claim->{exit}, 0, 'tasks 1-4 and 6 claimed in in-progress' )
  or diag $claim->{stderr};
my $todo = _run_karr( $repo, 'move', '5', 'todo', '--claim', $HOLDER );
is( $todo->{exit}, 0, 'task 5 claimed in todo' ) or diag $todo->{stderr};

# Every claim above is older than the 1s timeout from here on.
_backdate_claims( $repo, 10, 1 .. 7 );
my %stamp = map { $_ => _task( $repo, $_ )->claimed_at } 1 .. 5;

subtest 'edit -t -a with no claimant: claim kept, said so, logged as the caller' => sub {
  my $r = _run_karr( $repo, 'edit', '1', '-t', '-a', 'a note' );
  is( $r->{exit}, 0, 'the edit goes through' ) or diag $r->{stderr};

  like( $r->{stderr}, $OVERRIDE, 'the step-over is still announced (#177)' );
  like( $r->{stderr}, $STAYS,
    '...and says the claim was left in place, not taken over' );

  my $task = _task( $repo, 1 );
  is( $task->claimed_by, $HOLDER, 'claimed_by is still the holder' );
  is( $task->claimed_at, $stamp{1}, 'claimed_at is untouched' );

  is( _logged_agent( $repo, 'edit', 1 ), $GIT_NAME,
    'the log names the git identity that made the edit, not the holder' );
};

subtest 'edit --block with no claimant: the same three answers' => sub {
  my $r = _run_karr( $repo, 'edit', '2', '--block', 'waiting' );
  is( $r->{exit}, 0, 'the edit goes through' ) or diag $r->{stderr};
  like( $r->{stderr}, $OVERRIDE, 'the step-over is announced' );
  like( $r->{stderr}, $STAYS, '...as one that leaves the claim in place' );

  my $task = _task( $repo, 2 );
  is( $task->claimed_by, $HOLDER, 'claimed_by is still the holder' );
  is( $task->claimed_at, $stamp{2}, 'claimed_at is untouched' );
  is( _logged_agent( $repo, 'edit', 2 ), $GIT_NAME,
    'the log names the git identity, not the holder' );
};

subtest 'edit under KARR_CLAIM in a require_claim column takes the claim over' => sub {
  local $ENV{KARR_CLAIM} = $TAKEOVER;
  my $r = _run_karr( $repo, 'edit', '3', '-a', 'taking over' );
  is( $r->{exit}, 0, 'the edit goes through' ) or diag $r->{stderr};
  like( $r->{stderr}, $OVERRIDE, 'the takeover is announced' );
  unlike( $r->{stderr}, $STAYS, '...as a takeover: the claim did change hands' );

  is( _task( $repo, 3 )->claimed_by, $TAKEOVER, 'the card changed hands' );
  is( _logged_agent( $repo, 'edit', 3 ), $TAKEOVER,
    'the log names the new holder, the name that made the edit' );
};

subtest 'edit under KARR_CLAIM in todo: claim kept (k303), logged as the caller' => sub {
  local $ENV{KARR_CLAIM} = $TAKEOVER;
  my $r = _run_karr( $repo, 'edit', '5', '-a', 'a note in todo' );
  is( $r->{exit}, 0, 'the edit goes through' ) or diag $r->{stderr};
  like( $r->{stderr}, $STAYS,
    'todo takes no claim from the environment, and the warning says so' );

  is( _task( $repo, 5 )->claimed_by, $HOLDER, 'claimed_by is still the holder' );
  is( _logged_agent( $repo, 'edit', 5 ), $TAKEOVER,
    'the log names the caller by its KARR_CLAIM, not the holder' );
};

subtest 'move into the terminal status with no claimant: same rule as edit' => sub {
  my $r = _run_karr( $repo, 'move', '4', 'done' );
  is( $r->{exit}, 0, 'the move goes through' ) or diag $r->{stderr};
  like( $r->{stderr}, $OVERRIDE, 'the step-over is announced' );
  like( $r->{stderr}, $STAYS, '...as one that leaves the claim in place' );

  is( _task( $repo, 4 )->claimed_by, $HOLDER,
    'claimed_by stays, as provenance on a finished card' );
  is( _logged_agent( $repo, 'move', 4 ), $GIT_NAME,
    'the log names the git identity that moved it, not the holder' );
};

subtest '--json carries which outcome it was' => sub {
  my $kept = _run_karr( $repo, 'edit', '6', '-a', 'note', '--json' );
  is( $kept->{exit}, 0, 'the edit goes through' ) or diag $kept->{stderr};
  unlike( $kept->{stderr}, qr/expired claim/, 'nothing on STDERR under --json' );
  my $data = decode_json( $kept->{stdout} );
  is( $data->{expired_claim}{held_by}, $HOLDER, 'the pair names the holder' );
  ok( $data->{expired_claim}{kept}, 'kept is true: the claim stayed' );

  local $ENV{KARR_CLAIM} = $TAKEOVER;
  my $taken = _run_karr( $repo, 'edit', '6', '-a', 'mine now', '--json' );
  is( $taken->{exit}, 0, 'the takeover goes through' ) or diag $taken->{stderr};
  my $took = decode_json( $taken->{stdout} );
  ok( !$took->{expired_claim}{kept}, 'kept is false: the claim changed hands' );
  ok( exists $took->{expired_claim}{kept}, '...and present, not just absent' );
};
}

##############################################################################
# t/372-expired-claim-require-claim.t
{
package P_372_expired_claim_require_claim;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use App::karr::Git;
use Time::Piece;
use JSON::MaybeXS qw( decode_json );

# Ticket k372. On a default board, `karr move ID review` with neither --claim
# nor KARR_CLAIM let the card's *expired* claim satisfy require_claim: the card
# landed in a column the board says needs an owner, held by a lease that had
# already run out.
#
# The semantics this pins:
#
#   * an expired claim does not satisfy require_claim. A move (or edit
#     --status) into a require_claim column that names nobody is refused, exit
#     1, with the require_claim refusal's first words, the expired holder named
#     and both ways to claim under one's own name;
#
#   * the refused card is not touched: status, claimed_by and claimed_at stay;
#
#   * a name of one's own -- --claim, or KARR_CLAIM -- takes the expired claim
#     over and the move goes through, as before;
#
#   * staying in the column is not landing in it: a note on such a card with
#     no name still goes through and keeps the claim (k371).

my $HOLDER   = 'agent-holder';
my $TAKEOVER = 'agent-takeover';

sub _run_karr { return run_karr(@_) }

# Always a throwaway repo; never the developer's real board.
sub _build_setup_repo {
  my (%opt) = @_;
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or die 'git config failed';
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or die 'git config failed';

  my $init = _run_karr( $repo, 'init', '--name', 'Ticket372 Board' );
  is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

  my $cfg = _run_karr( $repo, 'config', 'set', 'claim_timeout', '1s' );
  is( $cfg->{exit}, 0, 'claim_timeout set to 1s' ) or diag $cfg->{stderr};

  for my $n ( 1 .. $opt{tasks} ) {
    my $rv = _run_karr( $repo, 'create', "Task $n" );
    is( $rv->{exit}, 0, "task $n created" ) or diag $rv->{stderr};
  }
  return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_SETUP_REPO;

sub _setup_repo {
    return _build_setup_repo(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_SETUP_REPO{ join( "\0", @_ ) } //= _build_setup_repo(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return $copy;
}

# k402: age the claims in the ref instead of sleeping past the timeout.
sub _backdate_claims {
  my ( $repo, $secs_ago, @ids ) = @_;
  my $git = App::karr::Git->new( dir => $repo );
  for my $id (@ids) {
    my $task = $git->load_task_ref($id);
    next unless $task && $task->has_claimed_by;
    $task->claimed_at( gmtime( time - $secs_ago )->datetime . 'Z' );
    $git->save_task_ref($task);
  }
  return;
}

sub _task {
  my ( $repo, $id ) = @_;
  return App::karr::Git->new( dir => $repo )->load_task_ref($id);
}

delete local $ENV{KARR_CLAIM};

my $repo = _setup_repo( tasks => 7 );

# 1, 3, 4, 5, 6, 7 are being worked; 2 sits in todo. All held by the holder.
my $claim = _run_karr( $repo, 'move', '1,3,4,5,6,7', 'in-progress', '--claim',
  $HOLDER );
is( $claim->{exit}, 0, 'tasks claimed in in-progress' ) or diag $claim->{stderr};
my $todo = _run_karr( $repo, 'move', '2', 'todo', '--claim', $HOLDER );
is( $todo->{exit}, 0, 'task 2 claimed in todo' ) or diag $todo->{stderr};

# Every claim above is older than the 1s timeout from here on.
_backdate_claims( $repo, 10, 1 .. 7 );
my %stamp = map { $_ => _task( $repo, $_ )->claimed_at } 1 .. 7;

# The refusal's shape, shared by every no-name case below.
sub _refused_like {
  my ( $r, $id, $status, $hint ) = @_;
  is( $r->{exit}, 1, 'refused with exit 1, like the require_claim refusal' )
    or diag $r->{stdout} . $r->{stderr};
  like( $r->{stderr}, qr/Status '\Q$status\E' requires a claim/,
    '...in the require_claim refusal\'s words' );
  like( $r->{stderr}, qr/held by \Q$HOLDER\E has expired/,
    '...naming the expired holder' );
  like( $r->{stderr}, qr/KARR_CLAIM is unset/, '...and the unset KARR_CLAIM' );
  like( $r->{stderr}, qr/^  export KARR_CLAIM=\$\(karr agent-name\)/m,
    '...with the once-per-session way to claim' );
  # Under the export line, as in the require_claim refusal; the batch summary
  # ("1 of 1 ids failed") follows it.
  like( $r->{stderr}, qr/^  export KARR_CLAIM=[^\n]*\n\Q  karr $hint\E$/m,
    '...and the invocation that would have worked right under it' );

  my $task = _task( $repo, $id );
  is( $task->claimed_by, $HOLDER,      'claimed_by is untouched' );
  is( $task->claimed_at, $stamp{$id},  'claimed_at is untouched' );
  return $task;
}

subtest 'move into review with no name: refused, card untouched' => sub {
  my $r = _run_karr( $repo, 'move', '1', 'review' );
  my $task = _refused_like( $r, 1, 'review', 'move 1 review --claim NAME' );
  is( $task->status, 'in-progress', 'the card did not move' );
};

subtest 'move from todo into in-progress with no name: refused' => sub {
  my $r = _run_karr( $repo, 'move', '2', 'in-progress' );
  my $task = _refused_like( $r, 2, 'in-progress',
    'move 2 in-progress --claim NAME' );
  is( $task->status, 'todo', 'the card did not move' );
};

subtest 'edit --status review with no name: the same refusal' => sub {
  my $r = _run_karr( $repo, 'edit', '3', '--status', 'review' );
  my $task = _refused_like( $r, 3, 'review',
    'edit 3 --status review --claim NAME' );
  is( $task->status, 'in-progress', 'the card did not move' );
};

subtest '--json: one error line naming the holder' => sub {
  my $r = _run_karr( $repo, 'move', '4', 'review', '--json' );
  is( $r->{exit}, 1, 'refused with exit 1' ) or diag $r->{stderr};
  my $data = decode_json( $r->{stdout} );
  my ($entry) = ref $data eq 'ARRAY' ? @$data : ($data);
  is( $entry->{id}, 4, 'the failure names the card' );
  like( $entry->{error}, qr/\AStatus 'review' requires a claim; .*\Q$HOLDER\E has expired/,
    'the error field is the first line, holder included' );
  unlike( $entry->{error}, qr/\n/, '...and stays one line' );
  is( _task( $repo, 4 )->status, 'in-progress', 'the card did not move' );
};

subtest 'move into review with --claim: takes the expired claim over' => sub {
  my $r = _run_karr( $repo, 'move', '5', 'review', '--claim', $TAKEOVER );
  is( $r->{exit}, 0, 'the move goes through' ) or diag $r->{stderr};
  like( $r->{stderr}, qr/overriding the expired claim held by \Q$HOLDER\E/,
    'the takeover is announced (#177)' );
  unlike( $r->{stderr}, qr/the claim stays on the card/, '...as a takeover' );
  my $task = _task( $repo, 5 );
  is( $task->status,     'review',  'the card is in review' );
  is( $task->claimed_by, $TAKEOVER, '...held by the name that moved it' );
};

subtest 'move into review under KARR_CLAIM: takes the expired claim over' => sub {
  local $ENV{KARR_CLAIM} = $TAKEOVER;
  my $r = _run_karr( $repo, 'move', '6', 'review' );
  is( $r->{exit}, 0, 'the move goes through' ) or diag $r->{stderr};
  my $task = _task( $repo, 6 );
  is( $task->status,     'review',  'the card is in review' );
  is( $task->claimed_by, $TAKEOVER, '...held by the KARR_CLAIM name' );
};

subtest 'a note with no name stays allowed: the card is not landing anywhere' => sub {
  my $r = _run_karr( $repo, 'edit', '7', '-a', 'a note' );
  is( $r->{exit}, 0, 'the edit goes through (k371)' ) or diag $r->{stderr};
  is( _task( $repo, 7 )->claimed_by, $HOLDER, 'the expired claim stays' );
};
}

##############################################################################
# t/232-claim-timeout-zero-never-expires.t
{
package P_232_claim_timeout_zero_never_expires;

# t/232-claim-timeout-zero-never-expires.t
#
# Ticket #232. `claim_timeout: 0s` is documented as "claims never expire" --
# in App::karr::Role::ClaimTimeout/claim_timeout_secs, in the comment over
# _parse_timeout, and by the implementation it is parity with (kanban-md's
# internal/board/filter.go, whose IsUnclaimed asks `timeout > 0 && ClaimedAt !=
# nil` and falls through to "still claimed" on a zero timeout).
#
# It did the exact opposite. _parse_timeout handed the zero through verbatim,
# which is right, and _claim_expired then asked `(now - claimed_at) > 0` -- true
# of every claim more than a second old. So the one setting a board uses to say
# "claims are binding here" was the setting that made every card free for the
# taking, seconds after it was claimed, with nothing said anywhere:
#
#     karr config set claim_timeout 0s
#     karr move 1 in-progress --claim agent-a
#     karr pick --claim agent-b
#     -> Picked task 1: A (claimed by agent-b)
#
# Four things are pinned here, and the last three matter as much as the first:
#
#   * zero means never: pick, edit and move all leave a claimed card alone, and
#     expired_claim_report has nothing to report because nothing expired;
#   * a real timeout still expires, and taking the claim over is still
#     announced (#177) -- the fix must not be "no claim ever expires again";
#   * a negative or unparseable claim_timeout still falls back to one hour
#     rather than reaching the new guard and reading as "never";
#   * the same zero on the lock side -- App::karr::Lock/expired, reached from
#     `lock_timeout: 0s` -- answers the same way. Those are two separate
#     guards that have to agree, and drifting apart is what produced this
#     ticket: the lock side read its zero correctly for as long as the claim
#     side read it backwards, because they only look alike. Both answers are
#     asserted in this one file so losing either of them goes red here.
#
# Never the developer's own board: every repository below is a tempdir.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use MockStore;
use File::Temp qw( tempdir );
use Time::Piece;

use App::karr::Config;
use App::karr::Git;
use App::karr::Lock;
use App::karr::Task;

my $HOLDER   = 'agent-holder';
my $TAKEOVER = 'agent-takeover';

{
  package ZeroTimeoutConsumer;
  use Moo;
  # The three names the role requires. store is the real question here: unlike
  # t/223's stub, check_claim below has to read a board's claim_timeout back out
  # of it, so this one is a MockStore carrying the value under test.
  has store => ( is => 'ro' );
  sub json  { 0 }
  sub quiet { 0 }
  with 'App::karr::Role::ClaimTimeout';
}

sub _consumer_for {
  my ($timeout) = @_;
  my $ec = App::karr::Config->default_config;
  $ec->{claim_timeout} = $timeout;
  return ZeroTimeoutConsumer->new( store => MockStore->new( ec => $ec ) );
}

sub _claimed_secs_ago {
  my ($secs) = @_;
  return App::karr::Task->new(
    id         => 1,
    title      => 'Held card',
    status     => 'in-progress',
    claimed_by => $HOLDER,
    claimed_at => gmtime( time - $secs )->datetime . 'Z',
  );
}

subtest 'the comparison itself: zero is not a very short window' => sub {
  my $c   = _consumer_for('1h');
  my $old = _claimed_secs_ago(7200);

  # The counter-probe first, so "nothing ever expires" cannot pass this file:
  # a two-hour-old claim under the default one-hour window is expired, and
  # every assertion below is the same task judged against a different number.
  ok( $c->_claim_expired( $old, 3600 ),
    'a two-hour-old claim has expired under a 1h timeout' );

  ok( !$c->_claim_expired( $old, 0 ),
    'the same claim has NOT expired under a timeout of 0 -- zero disables expiry' );
  ok( !$c->_claim_expired( _claimed_secs_ago(86400 * 30), 0 ),
    'and neither has one a month old: zero is never, not sooner' );

  # Answered like zero rather than like a duration, exactly as
  # App::karr::Lock/expired answers a negative ttl. No board can produce this
  # (see the _parse_timeout subtest), but "not a positive window" is the whole
  # question the guard asks.
  ok( !$c->_claim_expired( $old, -1 ),
    'a negative timeout disables expiry too' );

  ok( !$c->_claim_expired( _claimed_secs_ago(60), 3600 ),
    'a fresh claim under a real window is still live' );
};

subtest 'the parse: which values ever reach that comparison' => sub {
  my $c = _consumer_for('1h');

  is( $c->_parse_timeout('0s'), 0,
    '0s is honoured verbatim -- it must reach the comparison as a zero' );
  is( $c->claim_timeout_secs, 3600, 'a board saying 1h reads back as 3600' );
  is( _consumer_for('0s')->claim_timeout_secs, 0,
    'a board saying 0s reads back as 0, not as the fallback' );

  # The fallback still catches everything that is not a duration, so the new
  # guard is never reached by an accident. A negative one especially: it parses
  # and would otherwise be read as "claims never expire" on a board that meant
  # nothing of the sort.
  is( $c->_parse_timeout('-5m'), 3600, 'a negative duration falls back to 1h' );
  is( _consumer_for('-5m')->claim_timeout_secs, 3600,
    '...on the board level too, so it never lands on the zero guard' );
  is( $c->_parse_timeout('7d'),    3600, 'an unsupported unit falls back to 1h' );
  is( $c->_parse_timeout('later'), 3600, 'a non-duration falls back to 1h' );
  is( $c->_parse_timeout(undef),   3600, 'an absent value falls back to 1h' );
  is( $c->_parse_timeout(''),      3600, 'and so does an empty one' );

  # k323: `karr config set claim_timeout 0` is accepted and stored as it was
  # typed, and a hand-edited config carries the YAML integer. Both are the
  # zero above, not an absent value -- "0" is merely false in Perl.
  is( $c->_parse_timeout('0'),  0, 'a bare 0 with no unit is zero too' );
  is( $c->_parse_timeout(0),    0, '...as is the integer a YAML config holds' );
  is( $c->_parse_timeout('00'), 0, '...and 00' );
  is( $c->_parse_timeout( '0', 300 ), 0,
    'with a lock-side fallback as well: lock_timeout 0 disables expiry' );
  is( _consumer_for('0')->claim_timeout_secs, 0,
    'a board saying 0 reads back as 0, not as the fallback' );
  is( _consumer_for(0)->claim_timeout_secs, 0,
    '...and so does one holding the integer' );
};

# The consumers above neither --json nor --quiet, so expired_claim_report
# writes its human copy to STDERR. Captured rather than let through, both to
# keep the run's output clean and because "reports nothing" is half of what
# this ticket is about: the return value and the line have to agree.
sub _report_from {
  my ( $consumer, $id ) = @_;
  my $captured = '';
  my @pairs;
  {
    open my $fh, '>', \$captured or die "in-memory STDERR: $!";
    local *STDERR = $fh;
    @pairs = $consumer->expired_claim_report($id);
  }
  return ( \@pairs, $captured );
}

subtest 'check_claim and expired_claim_report under 0s' => sub {
  my $old = _claimed_secs_ago(7200);

  my $zero = _consumer_for('0s');
  my $ok   = eval { $zero->check_claim( $old, $TAKEOVER ); 1 };
  ok( !$ok, 'a foreign name is refused however old the claim is' );
  like( $@, qr/\QTask 1 is claimed by $HOLDER\E/,
    '...with the wording that names the holder' );

  my ( $pairs, $said ) = _report_from( $zero, 1 );
  is_deeply( $pairs, [],
    'nothing is reported as overridden, because nothing was' );
  is( $said, '', '...and nothing is said on STDERR either' );

  ok( $zero->check_claim( $old, $HOLDER ),
    'the holder itself still proceeds under 0s' );

  # The same call on a board with a real window: still a takeover, still
  # recorded (#177). The two consumers differ in exactly one config value.
  my $hour = _consumer_for('1h');
  ok( $hour->check_claim( $old, $TAKEOVER ),
    'the same two-hour-old claim is stepped over on a 1h board' );
  ( $pairs, $said ) = _report_from( $hour, 1 );
  is( $pairs->[0], 'expired_claim', 'the override is reported as a pair' );
  is( $pairs->[1]{held_by}, $HOLDER, '...naming the previous holder' );
  like( $said, qr/\Qoverriding the expired claim held by $HOLDER\E/,
    '...and said out loud as well' );
};

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _build_setup_board {
  my (%opt) = @_;
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or BAIL_OUT('git config failed');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or BAIL_OUT('git config failed');

  my $init = _run_karr( $repo, 'init', '--name', 'Ticket232 Board' );
  is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

  my $cfg = _run_karr( $repo, 'config', 'set', 'claim_timeout', $opt{claim_timeout} );
  is( $cfg->{exit}, 0, "claim_timeout set to $opt{claim_timeout}" )
    or diag $cfg->{stderr};

  for my $n ( 1 .. $opt{tasks} ) {
    my $rv = _run_karr( $repo, 'create', "Task $n" );
    is( $rv->{exit}, 0, "task $n created" ) or diag $rv->{stderr};
  }
  return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_SETUP_BOARD;

sub _setup_board {
    return _build_setup_board(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_SETUP_BOARD{ join( "\0", @_ ) } //= _build_setup_board(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return $copy;
}

# k402: age the claims in the ref instead of sleeping past the timeout.
sub _backdate_claims {
  my ( $repo, $secs_ago, @ids ) = @_;
  my $git = App::karr::Git->new( dir => $repo );
  for my $id (@ids) {
    my $task = $git->load_task_ref($id);
    next unless $task && $task->has_claimed_by;
    $task->claimed_at( gmtime( time - $secs_ago )->datetime . 'Z' );
    $git->save_task_ref($task);
  }
  return;
}

subtest 'end to end: 0s keeps a claimed card off every other agent' => sub {
  my $repo = _setup_board( claim_timeout => '0s', tasks => 3 );

  my $claim = _run_karr( $repo, 'move', '1,2,3', 'in-progress', '--claim', $HOLDER );
  is( $claim->{exit}, 0, 'the holder claims all three cards' )
    or diag $claim->{stderr};

  # Old enough that the broken comparison called every one of them expired,
  # and no board age at all under a timeout that means "never".
  _backdate_claims( $repo, 7200, 1 .. 3 );

  my $pick = _run_karr( $repo, 'pick', '--claim', $TAKEOVER );
  like( $pick->{stdout}, qr/No available tasks to pick/,
    'pick finds nothing: a live claim under 0s is not pickable' )
    or diag $pick->{stdout};
  unlike( $pick->{stdout}, qr/Picked task/, '...and hands out no card at all' );

  my $edit = _run_karr( $repo, 'edit', '1', '-a', 'stolen note',
    '--claim', $TAKEOVER );
  isnt( $edit->{exit}, 0, 'edit under another name is refused' );
  like( $edit->{stderr}, qr/\QTask 1 is claimed by $HOLDER\E/,
    '...naming the holder' );

  my $move = _run_karr( $repo, 'move', '2', 'review', '--claim', $TAKEOVER );
  isnt( $move->{exit}, 0, 'move under another name is refused' );
  like( $move->{stderr}, qr/\QTask 2 is claimed by $HOLDER\E/,
    '...naming the holder' );

  unlike( "$pick->{stderr}$edit->{stderr}$move->{stderr}", qr/expired claim/,
    'nothing anywhere reports an expired claim: under 0s none can expire' );

  my $show = _run_karr( $repo, 'show', '1' );
  like( $show->{stdout}, qr/^Claimed:\s+\Q$HOLDER\E$/m,
    'the card still belongs to the agent that claimed it' );

  my $own = _run_karr( $repo, 'move', '1', 'review', '--claim', $HOLDER );
  is( $own->{exit}, 0, 'the holder still works its own card' )
    or diag $own->{stderr};

  # 0s must not wedge the board: releasing is still the way out, and the card
  # is pickable the moment it is unclaimed.
  my $release = _run_karr( $repo, 'edit', '3', '--release' );
  is( $release->{exit}, 0, 'the claim can still be released' )
    or diag $release->{stderr};
  my $after = _run_karr( $repo, 'pick', '--claim', $TAKEOVER );
  like( $after->{stdout}, qr/Picked task 3/,
    'and the released card is picked by the next agent' )
    or diag $after->{stdout};
};

subtest 'end to end: a real timeout still expires and still says so' => sub {
  my $repo = _setup_board( claim_timeout => '1s', tasks => 1 );

  my $claim = _run_karr( $repo, 'move', '1', 'in-progress', '--claim', $HOLDER );
  is( $claim->{exit}, 0, 'the holder claims the card' ) or diag $claim->{stderr};

  _backdate_claims( $repo, 10, 1 );

  my $handoff = _run_karr( $repo, 'handoff', '1', '--claim', $TAKEOVER,
    '--note', 'taking over' );
  is( $handoff->{exit}, 0, 'the takeover of an expired claim still succeeds' )
    or diag $handoff->{stderr};
  like( $handoff->{stderr},
    qr/task 1: overriding the expired claim held by \Q$HOLDER\E/,
    '...and is still announced (#177)' );

  my $show = _run_karr( $repo, 'show', '1' );
  like( $show->{stdout}, qr/^Claimed:\s+\Q$TAKEOVER\E$/m,
    'the card really did change hands' );
};

subtest 'the lock side answers its own zero the same way' => sub {
  # Not App::karr::Lock's own test -- that is t/83 -- but the pin that keeps
  # the two guards from drifting again. `lock_timeout: 0s` and
  # `claim_timeout: 0s` are the same sentence about two different refs, and
  # they are enforced by two separate lines of code.
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or BAIL_OUT('git config failed');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or BAIL_OUT('git config failed');

  my $git = App::karr::Git->new( dir => $repo );
  my ($ok) = App::karr::Lock->new( git => $git, ttl => 300 )
    ->acquire( 1, 'ghost@example.com' );
  ok( $ok, 'a lock is taken' );

  # A lock's age is the committer time of its commit, so the only honest way
  # to put it behind a one-second ttl is to wait past it.
  sleep 2;
  my ($oid) = $git->read_ref_with_oid( App::karr::Lock->LOCK_ROOT . '1/lock' );

  ok( App::karr::Lock->new( git => $git, ttl => 1 )->expired($oid),
    'the lock is past a 1s ttl' );
  ok( !App::karr::Lock->new( git => $git, ttl => 0 )->expired($oid),
    'a ttl of 0 disables lock expiry, the same answer the claim side now gives' );
  ok( !App::karr::Lock->new( git => $git, ttl => -1 )->expired($oid),
    'and so does a negative ttl' );
};
}

##############################################################################
# t/269-claim-refusal-hint.t
{
package P_269_claim_refusal_hint;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

# Ticket #269. The claim refusal used to name the holder and stop:
#
#   karr delete 1 --yes        -> Task 1 is claimed by bob
#                                1 of 1 ids failed
#
# ... with no way out named, and `karr delete` had no --claim to take, so the
# only path through was `karr edit 1 --release` then `karr delete 1 --yes` --
# and nothing said so. Now every command that applies the rule takes --claim
# (delete and archive gained it), and the refusal ends on the caller's own
# command line with --claim HOLDER added, the shape ticket k263 settled on:
#
#   Task 1 is claimed by bob:
#     karr edit 1 --release
#     karr delete 1 --yes --claim bob
#
# The release line is the honest door for a caller who is not the holder; the
# working-command line is the door for the holder (or an agent acting for it).
# Both are asserted for all five commands that apply the rule -- move, edit,
# handoff, delete, archive -- together with the exit codes (ADR 0002, 1) and
# the --json single-line error field.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper, dispatched through the
# shared App::karr::Dispatch path -- which is also what records the caller's
# argv for the working-command line.
sub _run_karr { return run_karr(@_) }

# Always a throwaway repo; never the developer's real board.
sub _build_setup_repo {
    my (%opt) = @_;
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
      or die 'git config failed';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
      or die 'git config failed';

    is( _run_karr( $repo, 'init', '--name', 'Ticket269 Board' )->{exit}, 0,
        'setup: karr init exits 0' );

    for my $n ( 1 .. ( $opt{tasks} || 1 ) ) {
        is( _run_karr( $repo, 'create', "Card $n" )->{exit}, 0,
            "setup: card $n created" );
    }

    return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_SETUP_REPO;

sub _setup_repo {
    return _build_setup_repo(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_SETUP_REPO{ join( "\0", @_ ) } //= _build_setup_repo(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return $copy;
}

# The lines a caller actually sees, trailing blanks dropped, so "last line"
# means the last line with anything on it.
sub _lines {
    my ($text) = @_;
    my @lines = split /\n/, $text;
    pop @lines while @lines && $lines[-1] !~ /\S/;
    return @lines;
}

# The working-command line is the last line, except that a batch command still
# owes its "N of M ids failed" summary after the per-id output -- the same
# adjustment t/263 makes for the same reason.
sub _hint_is_last {
    my ( $text, $want, $name ) = @_;
    my @lines = _lines($text);
    my $at    = $lines[-1] =~ /\A\d+ of \d+ ids failed\z/ ? -2 : -1;
    is( $lines[$at], $want, $name ) or diag "full output was:\n$text";
    return;
}

my $HOLDER = 'agent-holder';
my $OTHER  = 'agent-other';

# One refusal, asserted for the parts every command shares: exit 1, the holder
# named, and the release door offered. The working-command line is asserted by
# the caller, whose argv differs per command.
sub _refusal_of {
    my ( $repo, $id, @argv ) = @_;
    my $rv = _run_karr( $repo, @argv );
    is( $rv->{exit}, 1, "karr @argv: exit 1, unchanged (ADR 0002)" )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/\ATask $id is claimed by \Q$HOLDER\E:/,
        '...names the holder' );
    like( $rv->{stderr}, qr/^  karr edit $id --release$/m,
        '...and the release door, which needs no claim knowledge' );
    return $rv;
}

subtest 'every command that applies the rule names both doors' => sub {
    my $repo = _setup_repo( tasks => 5 );

    is( _run_karr( $repo, 'move', '1,2,3,4,5', 'in-progress',
            '--claim', $HOLDER )->{exit}, 0, 'setup: the holder claims all five cards' );

    my %cases = (
        'move'    => [ 'move',    '1', 'review' ],
        'edit'    => [ 'edit',    '2', '--block', 'waiting' ],
        'handoff' => [ 'handoff', '3', '--claim', $OTHER, '--note', 'back for another look' ],
        'delete'  => [ 'delete',  '4', '--yes' ],
        'archive' => [ 'archive', '5' ],
    );

    my %hint = (
        'move'    => "  karr move 1 review --claim $HOLDER",
        'edit'    => "  karr edit 2 --block waiting --claim $HOLDER",
        'handoff' => "  karr handoff 3 --claim $HOLDER --note 'back for another look'",
        'delete'  => "  karr delete 4 --yes --claim $HOLDER",
        'archive' => "  karr archive 5 --claim $HOLDER",
    );

    for my $cmd ( sort keys %cases ) {
        my $rv = _refusal_of( $repo, ( $cases{$cmd}[1] ), @{ $cases{$cmd} } );
        _hint_is_last( $rv->{stderr}, $hint{$cmd},
            "karr @{ $cases{$cmd} }: the caller's own line, with --claim $HOLDER, is last" );
    }

    # k402, from the archive/handoff guard tests: a refused handoff or archive left the card alone.
    for my $id ( 3, 5 ) {
        my $card = App::karr::Git->new( dir => $repo )->load_task_ref($id);
        is( $card->status, 'in-progress', "card $id kept its status" );
        is( $card->claimed_by, $HOLDER, "card $id kept its claim" );
    }
};

subtest 'the suggested line is the invocation that works' => sub {
    my $repo = _setup_repo( tasks => 5 );

    is( _run_karr( $repo, 'move', '1,2,3,4,5', 'in-progress',
            '--claim', $HOLDER )->{exit}, 0, 'setup: the holder claims all five cards' );

    is( _run_karr( $repo, 'move', '1', 'review', '--claim', $HOLDER )->{exit}, 0,
        'karr move 1 review --claim HOLDER works' ) or diag 'move failed';
    is( _run_karr( $repo, 'edit', '2', '--block', 'waiting',
            '--claim', $HOLDER )->{exit}, 0, 'karr edit 2 --block waiting --claim HOLDER works' )
        or diag 'edit failed';
    is( _run_karr( $repo, 'handoff', '3', '--claim', $HOLDER,
            '--note', 'back for another look' )->{exit}, 0,
        'karr handoff 3 --claim HOLDER --note ... works' ) or diag 'handoff failed';
    is( _run_karr( $repo, 'delete', '4', '--yes', '--claim', $HOLDER )->{exit}, 0,
        'karr delete 4 --yes --claim HOLDER works' ) or diag 'delete failed';
    is( _run_karr( $repo, 'archive', '5', '--claim', $HOLDER )->{exit}, 0,
        'karr archive 5 --claim HOLDER works' ) or diag 'archive failed';
};

subtest '--json keeps the error field one line, hint and all' => sub {
    my $repo = _setup_repo();

    is( _run_karr( $repo, 'move', '1', 'in-progress', '--claim', $HOLDER )->{exit},
        0, 'setup: the holder claims the card' );

    my $rv = _run_karr( $repo, 'delete', '1', '--yes', '--json' );
    is( $rv->{exit}, 1, 'exit 1' ) or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stdout}, qr/\Q"error":"Task 1 is claimed by $HOLDER"\E/,
        'the error field is the one line, with no colon where the suggestion was cut' );
    unlike( $rv->{stdout}, qr/karr /, 'no shell line in the JSON payload' );
    like( $rv->{stderr}, qr/\A1 of 1 ids failed\n\z/, 'the batch summary is still on stderr' );
};

subtest 'a batch carries the caller\'s full id list into the hint' => sub {
    my $repo = _setup_repo( tasks => 2 );

    is( _run_karr( $repo, 'move', '1,2', 'in-progress', '--claim', $HOLDER )->{exit},
        0, 'setup: both cards claimed' );
    is( _run_karr( $repo, 'edit', '2', '--release' )->{exit}, 0,
        'setup: card 2 released, so the batch has a success to report' );

    my $rv = _run_karr( $repo, 'delete', '1,2', '--yes' );
    is( $rv->{exit}, 1, 'exit 1' ) or diag $rv->{stdout} . $rv->{stderr};
    _hint_is_last( $rv->{stderr}, "  karr delete 1,2 --yes --claim $HOLDER",
        'the hint quotes the whole id list the caller typed' );
    like( $rv->{stdout}, qr/Deleted task 2: Card 2/,
        'the free card is still deleted' );
    is( ( _lines( $rv->{stderr} ) )[-1], '1 of 2 ids failed',
        'and the summary reports the one failure, last' );
};

subtest 'the = spelling is answered in the = spelling' => sub {
    my $repo = _setup_repo();

    is( _run_karr( $repo, 'move', '1', 'in-progress', '--claim', $HOLDER )->{exit},
        0, 'setup: the holder claims the card' );

    my $rv = _run_karr( $repo, 'edit', '1', "--claim=$OTHER" );
    is( $rv->{exit}, 1, 'exit 1' ) or diag $rv->{stderr};
    _hint_is_last( $rv->{stderr}, "  karr edit 1 --claim=$HOLDER",
        'the hint keeps the spelling the caller typed' );
};

subtest 'release stays the door that needs no claim knowledge' => sub {
    my $repo = _setup_repo();

    is( _run_karr( $repo, 'move', '1', 'in-progress', '--claim', $HOLDER )->{exit},
        0, 'setup: the holder claims the card' );

    my $rv = _run_karr( $repo, 'edit', '1', '--release' );
    is( $rv->{exit}, 0, 'karr edit 1 --release succeeds with no --claim at all' )
        or diag $rv->{stderr};
    is( _run_karr( $repo, 'move', '1', 'review', '--claim', $OTHER )->{exit}, 0,
        'and another agent can now take the card' );
};
}

done_testing;
