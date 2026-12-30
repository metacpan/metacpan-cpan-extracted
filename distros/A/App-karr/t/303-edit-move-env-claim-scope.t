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
# t/303-edit-move-env-claim-scope.t
{
package P_303_edit_move_env_claim_scope;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

use App::karr::Git;

# Tickets #303 (edit) and #304 (move): KARR_CLAIM is written onto a card only
# when the card ends up in a require_claim column -- the rule create has
# followed since #286 (ADR 0005), now shared through
# App::karr::Role::ClaimDefault/resolved_claim_for.
#
# The house rules have every session export KARR_CLAIM first thing. Before
# this, move and edit stamped it whatever the column:
#
#   * `karr edit ID -a note` on a backlog card claimed it for the caller, so
#     every agent note took the card out of `pick` and `list --unclaimed`
#     for claim_timeout
#   * `karr move ID todo` -- promoting a card into the pool for someone else
#     -- left the promoter holding it
#   * `karr edit ID --release` cleared the claim and then stamped the env
#     name back on with a fresh claimed_at
#
# The rule now:
#
#   * KARR_CLAIM is written only when the card ends in a require_claim status
#     (the move destination; edit's --status, else the card's current one)
#   * an explicit --claim stamps on any status but backlog, which holds no
#     claim at all (ticket k306, t/306-backlog-held-back.t)
#   * --release never claims; --release with an explicit --claim is a usage
#     error (exit 2)
#   * the env name still identifies the caller for check_claim, so a card
#     the caller holds stays editable in any column
#
# The default board marks in-progress and review require_claim and leaves
# backlog and todo bare (App::karr::Config/default_config), so a plain
# `karr init` board is the fixture.

sub _run_karr {
    my ( $cwd, @argv ) = @_;
    return run_karr( $cwd, @argv );
}

sub _build_board_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo )                                     == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' )         == 0 or die 'git config';
    my $init = _run_karr( $repo, 'init', '--name', 'k303 Board' );
    is( $init->{exit}, 0, 'setup: karr init' ) or diag $init->{stderr};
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

sub _task {
    my ( $repo, $id ) = @_;
    return App::karr::Git->new( dir => $repo )->load_task_ref( $id // 1 );
}

# A backlog card created with KARR_CLAIM unset, so whatever claim it ends up
# with came from the command under test.
sub _backlog_card {
    my ( $repo, $title ) = @_;
    local $ENV{KARR_CLAIM};
    delete $ENV{KARR_CLAIM};
    my $rv = _run_karr( $repo, 'create', $title );
    is( $rv->{exit}, 0, "setup: create '$title'" ) or diag $rv->{stderr};
}

#### edit (ticket #303)

subtest 'edit -a on a backlog card: the note is written, no claim' => sub {
    my $repo = _board_repo();
    _backlog_card( $repo, 'Sorting' );
    local $ENV{KARR_CLAIM} = 'me';

    my $rv = _run_karr( $repo, 'edit', '1', '-a', 'a note' );
    is( $rv->{exit}, 0, 'edit -a succeeds' ) or diag $rv->{stderr};

    my $task = _task($repo);
    like( $task->body, qr/a note/, 'the note landed' );
    is( $task->status, 'backlog', 'still in the backlog' );
    ok( !$task->has_claimed_by, 'no claimed_by from the environment' )
        or diag 'claimed_by: ' . $task->claimed_by;
    ok( !$task->has_claimed_at, 'and no claimed_at either' );
};

subtest 'edit --status todo: the card lands in todo unclaimed' => sub {
    my $repo = _board_repo();
    _backlog_card( $repo, 'Promote me' );
    local $ENV{KARR_CLAIM} = 'me';

    my $rv = _run_karr( $repo, 'edit', '1', '--status', 'todo' );
    is( $rv->{exit}, 0, 'edit --status todo succeeds' ) or diag $rv->{stderr};

    my $task = _task($repo);
    is( $task->status, 'todo', 'card is in todo' );
    ok( !$task->has_claimed_by, 'a column that needs no claim gets none from the env' )
        or diag 'claimed_by: ' . $task->claimed_by;
};

subtest 'edit --release releases, and the env does not claim it back' => sub {
    my $repo = _board_repo();
    _backlog_card( $repo, 'Held' );
    local $ENV{KARR_CLAIM} = 'me';

    my $mv = _run_karr( $repo, 'move', '1', 'in-progress' );
    is( $mv->{exit}, 0, 'setup: move in-progress via the env' ) or diag $mv->{stderr};
    is( _task($repo)->claimed_by, 'me', 'setup: held under the env name' );

    my $rv = _run_karr( $repo, 'edit', '1', '--release' );
    is( $rv->{exit}, 0, 'edit --release succeeds' ) or diag $rv->{stderr};

    my $task = _task($repo);
    is( $task->status, 'in-progress', 'status untouched' );
    ok( !$task->has_claimed_by, 'claimed_by is gone' )
        or diag 'claimed_by: ' . $task->claimed_by;
    ok( !$task->has_claimed_at, 'claimed_at is gone too' );
};

subtest 'edit --release --claim X is a usage error, and nothing is written' => sub {
    my $repo = _board_repo();
    _backlog_card( $repo, 'Held' );
    local $ENV{KARR_CLAIM} = 'me';

    _run_karr( $repo, 'move', '1', 'in-progress' );
    my $before = _task($repo);
    is( $before->claimed_by, 'me', 'setup: held under the env name' );

    my $rv = _run_karr( $repo, 'edit', '1', '--release', '--claim', 'X',
        '--status', 'in-progress' );
    is( $rv->{exit}, 2, 'exit 2, a usage error (ADR 0002)' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/cannot use --claim and --release together/,
        'the error names the contradiction' );

    my $after = _task($repo);
    is( $after->claimed_by, 'me', 'the claim is unchanged' );
    is( $after->claimed_at, $before->claimed_at, 'and so is its timestamp' );
};

subtest 'edit --release --status in-progress: the env does not satisfy require_claim' => sub {
    # The #150 refusal, which the env name used to walk around: --release
    # clears the claim, and a release does not claim, so a require_claim
    # destination has no owner and is refused.
    my $repo = _board_repo();
    _backlog_card( $repo, 'Not like this' );
    local $ENV{KARR_CLAIM} = 'me';

    my $rv = _run_karr( $repo, 'edit', '1', '--release', '--status', 'in-progress' );
    is( $rv->{exit}, 1, 'refused, exit 1' ) or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/^Status 'in-progress' requires a claim/m,
        'with the require_claim refusal' );

    my $task = _task($repo);
    is( $task->status, 'backlog', 'the card did not move' );
    ok( !$task->has_claimed_by, 'and is not claimed' );
};

subtest 'edit -a on a card the caller holds: allowed, and the claim stays' => sub {
    # The env name is still who the caller is: check_claim compares it with
    # the card, and a require_claim column keeps being held under it.
    my $repo = _board_repo();
    _backlog_card( $repo, 'Mine' );
    local $ENV{KARR_CLAIM} = 'me';

    _run_karr( $repo, 'move', '1', 'in-progress' );

    my $rv = _run_karr( $repo, 'edit', '1', '-a', 'progress' );
    is( $rv->{exit}, 0, 'edit -a on my own card succeeds' ) or diag $rv->{stderr};

    my $task = _task($repo);
    like( $task->body, qr/progress/, 'the note landed' );
    is( $task->claimed_by, 'me', 'still held under the env name' );
};

subtest 'edit with an explicit --claim stamps on a todo card, not on a backlog one' => sub {
    my $repo = _board_repo();
    _backlog_card( $repo, 'Reserved' );
    local $ENV{KARR_CLAIM} = 'me';

    # backlog holds no claim at all (ticket k306), explicit or not.
    my $rv = _run_karr( $repo, 'edit', '1', '--claim', 'other' );
    is( $rv->{exit}, 1, 'edit --claim on the backlog card is refused' );
    ok( !_task($repo)->has_claimed_by, 'and nothing was stamped' );

    is( _run_karr( $repo, 'move', '1', 'todo' )->{exit}, 0, 'setup: promoted to todo' );
    $rv = _run_karr( $repo, 'edit', '1', '--claim', 'other' );
    is( $rv->{exit}, 0, 'edit --claim succeeds in todo' ) or diag $rv->{stderr};
    is( _task($repo)->claimed_by, 'other',
        'the explicit flag stamps on a status that needs no claim' );
};

#### move (ticket #304)

subtest 'move ID todo: promoted into the pool unclaimed' => sub {
    my $repo = _board_repo();
    _backlog_card( $repo, 'Promoted' );

    {
        local $ENV{KARR_CLAIM} = 'promoter';
        my $rv = _run_karr( $repo, 'move', '1', 'todo' );
        is( $rv->{exit}, 0, 'move todo succeeds' ) or diag $rv->{stderr};
    }

    my $task = _task($repo);
    is( $task->status, 'todo', 'card is in todo' );
    ok( !$task->has_claimed_by, 'the promoter did not claim it' )
        or diag 'claimed_by: ' . $task->claimed_by;
    ok( !$task->has_claimed_at, 'no claimed_at either' );

    {
        local $ENV{KARR_CLAIM} = 'worker';
        my $un = _run_karr( $repo, 'list', '--unclaimed', '--status', 'todo', '--compact' );
        is( $un->{exit}, 0, 'another agent lists unclaimed todo' ) or diag $un->{stderr};
        like( $un->{stdout}, qr/Promoted/, 'and sees the promoted card' );
    }
};

subtest 'move --next into todo: unclaimed as well' => sub {
    # The destination is only known once the card has been read, so the
    # decision has to be taken there and not from the command line.
    my $repo = _board_repo();
    _backlog_card( $repo, 'Next' );
    local $ENV{KARR_CLAIM} = 'promoter';

    my $rv = _run_karr( $repo, 'move', '1', '--next' );
    is( $rv->{exit}, 0, 'move --next succeeds' ) or diag $rv->{stderr};

    my $task = _task($repo);
    is( $task->status, 'todo', 'backlog -> todo' );
    ok( !$task->has_claimed_by, 'no claim from the environment' );
};

subtest 'move ID in-progress: claimed from KARR_CLAIM' => sub {
    my $repo = _board_repo();
    _backlog_card( $repo, 'Start' );
    local $ENV{KARR_CLAIM} = 'starter';

    my $rv = _run_karr( $repo, 'move', '1', 'in-progress' );
    is( $rv->{exit}, 0, 'move in-progress is satisfied by the env' ) or diag $rv->{stderr};

    my $task = _task($repo);
    is( $task->status,     'in-progress', 'card is in progress' );
    is( $task->claimed_by, 'starter',     'claimed_by is the env name' );
    like( $task->claimed_at, qr/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/,
        'claimed_at is stamped' );
};

subtest 'move ID todo --claim X: an explicit claim stamps on todo' => sub {
    my $repo = _board_repo();
    _backlog_card( $repo, 'Reserved' );
    local $ENV{KARR_CLAIM} = 'promoter';

    my $rv = _run_karr( $repo, 'move', '1', 'todo', '--claim', 'X' );
    is( $rv->{exit}, 0, 'move todo --claim succeeds' ) or diag $rv->{stderr};

    my $task = _task($repo);
    is( $task->status,     'todo', 'card is in todo' );
    is( $task->claimed_by, 'X',    'the explicit flag wins on any status' );
    ok( $task->has_claimed_at, 'and claimed_at is stamped with it' );
};

subtest 'move to the status the card has, env only: nothing to write' => sub {
    # Only an explicit --claim turns a same-status move into a write (#231);
    # an env name that would not be written on todo cannot either.
    my $repo = _board_repo();
    _backlog_card( $repo, 'Already there' );
    {
        local $ENV{KARR_CLAIM};
        delete $ENV{KARR_CLAIM};
        _run_karr( $repo, 'move', '1', 'todo' );
    }
    local $ENV{KARR_CLAIM} = 'me';

    my $rv = _run_karr( $repo, 'move', '1', 'todo' );
    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/already at todo/, 'reported as already there' );
    ok( !_task($repo)->has_claimed_by, 'and not claimed' );
};

subtest 'reopening a finished card into todo releases its claim despite the env' => sub {
    # The #224 release fires when the reopening command names no claimant.
    # KARR_CLAIM used to count as naming one, so the finished card came back
    # to todo held -- by the env name, not even the one that finished it.
    my $repo = _board_repo();
    {
        local $ENV{KARR_CLAIM};
        delete $ENV{KARR_CLAIM};
        my $c = _run_karr( $repo, 'create', 'Finished', '--status', 'in-progress',
            '--claim', 'finisher' );
        is( $c->{exit}, 0, 'setup: create in-progress' ) or diag $c->{stderr};
        my $d = _run_karr( $repo, 'move', '1', 'done', '--claim', 'finisher' );
        is( $d->{exit}, 0, 'setup: move done' ) or diag $d->{stderr};
    }
    local $ENV{KARR_CLAIM} = 'me';

    my $rv = _run_karr( $repo, 'move', '1', 'todo' );
    is( $rv->{exit}, 0, 'reopen succeeds' ) or diag $rv->{stderr};

    my $task = _task($repo);
    is( $task->status, 'todo', 'card is back in todo' );
    ok( !$task->has_claimed_by, 'unheld, free for anyone to pick' )
        or diag 'claimed_by: ' . $task->claimed_by;
};
}

##############################################################################
# t/286-create-env-claim-scope.t
{
package P_286_create_env_claim_scope;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

use App::karr::Git;

# Ticket #286: create takes KARR_CLAIM only for a card it is starting.
#
# Since ADR 0005 every claiming command defaults --claim from KARR_CLAIM, and
# the skill has each agent export it first thing. Cmd::Create stamped that
# remembered claim on EVERY card it made, so an agent filing a bug it found --
# `karr create "Bug found"`, into the backlog, for whoever picks it next --
# held that card until claim_timeout (1h): other agents' `pick` and
# `list --unclaimed` skipped it. A Claim is a lease held while working a card
# (CONTEXT.md); a card filed for someone else is not being worked.
#
# The rule now:
#
#   * an explicit --claim NAME stamps the claim on any status (k270, unchanged)
#   * KARR_CLAIM is used only when --status names a require_claim column --
#     the card is being started right now, and that is exactly the case the
#     k270 guard consults the env for, so guard and stamp agree
#   * no --status, or a --status that needs no claim: nothing from the env
#   * without --claim and with KARR_CLAIM unset, --status in-progress is still
#     refused the k270 way (exit 1, the --claim hint as the last line)
#
# The default board config marks in-progress and review require_claim and
# leaves backlog and todo bare (App::karr::Config/default_config), so a plain
# `karr init` board is the fixture.

sub _run_karr {
    my ( $cwd, @argv ) = @_;
    return run_karr( $cwd, @argv );
}

sub _build_board_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo )                                     == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' )         == 0 or die 'git config';
    my $init = _run_karr( $repo, 'init', '--name', 'k286 Board' );
    is( $init->{exit}, 0, 'setup: karr init' ) or diag $init->{stderr};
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

sub _task {
    my ( $repo, $id ) = @_;
    return App::karr::Git->new( dir => $repo )->load_task_ref( $id // 1 );
}

# The lines a caller actually sees, trailing blanks dropped, so "last line"
# means the last line with anything on it.
sub _lines {
    my ($text) = @_;
    my @lines = split /\n/, $text;
    pop @lines while @lines && $lines[-1] !~ /\S/;
    return @lines;
}

subtest 'KARR_CLAIM set, no --status: the backlog card is filed unclaimed' => sub {
    my $repo = _board_repo();
    local $ENV{KARR_CLAIM} = 'filer';

    my $rv = _run_karr( $repo, 'create', 'Bug found' );
    is( $rv->{exit}, 0, 'create succeeds' ) or diag $rv->{stderr};

    my $task = _task($repo);
    is( $task->status, 'backlog', 'default status' );
    ok( !$task->has_claimed_by, 'no claimed_by from the environment' );
    ok( !$task->has_claimed_at, 'and no claimed_at either' );
};

subtest 'KARR_CLAIM set, --status todo (no require_claim): still unclaimed' => sub {
    my $repo = _board_repo();
    local $ENV{KARR_CLAIM} = 'filer';

    my $rv = _run_karr( $repo, 'create', 'Ready to go', '--status', 'todo' );
    is( $rv->{exit}, 0, 'create --status todo succeeds' ) or diag $rv->{stderr};

    my $task = _task($repo);
    is( $task->status, 'todo', 'card landed in todo' );
    ok( !$task->has_claimed_by, 'a column that needs no claim gets none from the env' );
};

subtest 'KARR_CLAIM set, --status in-progress: the env claim is written' => sub {
    my $repo = _board_repo();
    local $ENV{KARR_CLAIM} = 'starter';

    my $rv = _run_karr( $repo, 'create', 'Starting now', '--status', 'in-progress' );
    is( $rv->{exit}, 0, 'create --status in-progress is satisfied by the env' )
        or diag $rv->{stderr};

    my $task = _task($repo);
    is( $task->status,     'in-progress', 'card landed in the require_claim column' );
    is( $task->claimed_by, 'starter',     'claimed_by is the env name' );
    like( $task->claimed_at, qr/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/,
        'claimed_at is the same UTC instant shape `karr move --claim` writes' );
};

subtest 'an explicit --claim stamps a column that needs none; backlog refuses it' => sub {
    my $repo = _board_repo();
    local $ENV{KARR_CLAIM} = 'filer';

    my $rv = _run_karr( $repo, 'create', 'Held on purpose', '--status', 'todo',
        '--claim', 'other' );
    is( $rv->{exit}, 0, 'create --status todo --claim succeeds' ) or diag $rv->{stderr};

    my $task = _task($repo);
    is( $task->status,     'todo',  'in todo, a column with no require_claim' );
    is( $task->claimed_by, 'other', 'the explicit flag is stamped there, over the env' );
    ok( $task->has_claimed_at, 'and claimed_at is stamped with it' );

    # The default status is backlog, which holds no claim at all (ticket
    # k306): there the explicit flag is refused instead of stamped.
    $rv = _run_karr( $repo, 'create', 'Parked', '--claim', 'other' );
    is( $rv->{exit}, 1, 'on the default status the explicit claim is refused' );
    like( $rv->{stderr}, qr/\AStatus 'backlog' holds no claim/, 'with the held-back message' );
};

subtest 'the symptom: another agent sees the filed card in list --unclaimed' => sub {
    my $repo = _board_repo();

    {
        local $ENV{KARR_CLAIM} = 'agent-x';
        my $rv = _run_karr( $repo, 'create', 'Bug found' );
        is( $rv->{exit}, 0, 'agent-x files a card' ) or diag $rv->{stderr};
    }
    {
        local $ENV{KARR_CLAIM} = 'agent-y';
        my $un = _run_karr( $repo, 'list', '--unclaimed', '--compact' );
        is( $un->{exit}, 0, 'agent-y lists the unclaimed cards' ) or diag $un->{stderr};
        like( $un->{stdout}, qr/Bug found/,
            'the card agent-x filed is free for agent-y, not held until claim_timeout' );
    }
};
}

##############################################################################
# t/270-create-claim-require-claim.t
{
package P_270_create_claim_require_claim;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

use App::karr::Git;
use App::karr::ActivityLog;

# Ticket #270: create gets the claim half of the lifecycle.
#
#   karr create "x" --claim NAME
#       stamps claimed_by/claimed_at exactly as `karr move --claim` does, and
#       the activity-log entry for the create carries the claim name as its
#       agent field (Role::BoardAccess/log_agent prefers a command's own
#       --claim over the git identity).
#
#   karr create "x" --status in-progress   (a require_claim status, no --claim)
#       is refused with the k263-shaped message -- "Status 'in-progress'
#       requires a claim:" and the invocation that would have worked as the
#       LAST line -- instead of creating an unclaimed card in a column that
#       demands one. Before the ticket this succeeded silently.
#
# The default status (backlog) is deliberately not consulted, and a board
# whose statuses carry no require_claim behaves exactly as before. The claimed
# creates below go to todo: backlog holds no claim at all (ticket k306).

sub _run_karr {
    my ( $cwd, @argv ) = @_;
    return run_karr( $cwd, @argv );
}

sub _bare_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo )                                     == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' )         == 0 or die 'git config';
    return $repo;
}

# The default board config marks in-progress and review require_claim
# (App::karr::Config/default_config), so a plain `karr init` board is the
# fixture for the refusal.
sub _build_board_repo {
    my $repo = _bare_repo();
    my $init = _run_karr( $repo, 'init', '--name', 'Claim Board' );
    is( $init->{exit}, 0, 'setup: karr init' ) or diag $init->{stderr};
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

sub _task {
    my ( $repo, $id ) = @_;
    return App::karr::Git->new( dir => $repo )->load_task_ref( $id // 1 );
}

sub _log_agents {
    my ($repo) = @_;
    my $log = App::karr::ActivityLog->new(
        git  => App::karr::Git->new( dir => $repo ),
        role => 'user',
    );
    return map { $_->{agent} } $log->entries;
}

# The lines a caller actually sees, trailing blanks dropped, so "last line"
# means the last line with anything on it.
sub _lines {
    my ($text) = @_;
    my @lines = split /\n/, $text;
    pop @lines while @lines && $lines[-1] !~ /\S/;
    return @lines;
}

subtest 'create --claim stamps claimed_by and claimed_at' => sub {
    my $repo = _board_repo();

    # --status todo: the default backlog holds no claim (ticket k306).
    my $rv = _run_karr( $repo, 'create', 'Claimed at birth', '--status', 'todo',
        '--claim', 'swift-fox' );
    is( $rv->{exit}, 0, 'create --claim succeeds' ) or diag $rv->{stderr};

    my $task = _task($repo);
    is( $task->claimed_by, 'swift-fox', 'claimed_by stamped' );
    like( $task->claimed_at, qr/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/,
        'claimed_at is the same UTC instant shape `karr move --claim` writes' );
};

subtest 'the activity-log entry for a claimed create carries the claim name' => sub {
    my $repo = _board_repo();

    _run_karr( $repo, 'create', 'Claimed', '--status', 'todo', '--claim', 'swift-fox' );
    my @agents = _log_agents($repo);

    is( scalar @agents, 1, 'one log entry for the one create' );
    is( $agents[0], 'swift-fox',
        'the agent field is the claim name, not the git identity' );
};

subtest 'create --status in-progress without --claim is refused, k263 shape' => sub {
    my $repo = _board_repo();

    my $rv = _run_karr( $repo, 'create', 'No claim', '--status', 'in-progress' );
    is( $rv->{exit}, 1, 'exit 1, a runtime refusal (ADR 0002)' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr},
        qr/^Status 'in-progress' requires a claim, and KARR_CLAIM is unset:$/m,
        'the wording names the status, the missing value, and the empty env (ADR 0005)' );
    like( $rv->{stderr}, qr/^  export KARR_CLAIM=\$\(karr agent-name\)/m,
        'and the once-per-session export is named too' );

    my @lines = _lines( $rv->{stderr} );
    is( $lines[-1], "  karr create 'No claim' --status in-progress --claim NAME",
        'the invocation that would have worked is still the last line' )
        or diag $rv->{stderr};

    # Nothing was created: the refusal happens before an id is allocated.
    my $list = _run_karr( $repo, 'list', '--compact' );
    unlike( $list->{stdout}, qr/No claim/, 'no card was burned by the refusal' );
};

subtest 'the suggested line really works' => sub {
    my $repo = _board_repo();

    my $rv = _run_karr( $repo, 'create', 'No claim', '--status', 'in-progress',
        '--claim', 'NAME' );
    is( $rv->{exit}, 0, 'create --status in-progress --claim NAME succeeds' )
        or diag $rv->{stderr};

    my $task = _task($repo);
    is( $task->status,     'in-progress', 'card landed in the require_claim column' );
    is( $task->claimed_by, 'NAME',        'and is claimed' );
};

subtest 'a board with no require_claim statuses behaves as before' => sub {
    # init --statuses writes bare status names, which carry no require_claim
    # (App::karr::Config/status_config synthesizes { name => $s } for a bare
    # string, and that entry has no require_claim key).
    my $repo = _bare_repo();
    my $init = _run_karr( $repo, 'init', '--statuses', 'backlog,todo,in-progress,done' );
    is( $init->{exit}, 0, 'setup: init with bare statuses' ) or diag $init->{stderr};

    my $rv = _run_karr( $repo, 'create', 'No claim needed', '--status', 'in-progress' );
    is( $rv->{exit}, 0, 'create --status in-progress succeeds on a board that does not require it' )
        or diag $rv->{stdout} . $rv->{stderr};

    my $task = _task($repo);
    is( $task->status, 'in-progress', 'card landed' );
    ok( !$task->has_claimed_by, 'and no claim was demanded' );
};
}

##############################################################################
# t/154-edit-release-require-claim.t
{
package P_154_edit_release_require_claim;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr run_karr_stdin );
use File::Temp qw( tempdir );
use Time::Piece;

use App::karr::Git;

# Regression for karr board ticket #150:
#   `karr edit --status X --release` walked straight through require_claim:
#   the require_claim guard in apply_status_change was satisfied by a claim
#   the same command was about to throw away, so a card landed in a
#   require_claim column with no claim on it -- a state karr move and
#   karr edit --status both refuse to create by any other route.
#
#   kanban-md rejects --claim + --release outright (cmd/edit.go:128-130) and
#   runs the require_claim guard in a place --release cannot skip
#   (internal/board/mutate.go:442). karr now does both: --claim + --release is
#   a usage error, and --release clears the claim before the guard runs.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, $stdin, @argv) signature
# and { exit, stdout, stderr } return as the open3 helper this file used to
# carry, dispatched through the shared App::karr::Dispatch path.
# KARR_TEST_SUBPROC=1 restores the old open3 path.
sub _run_karr {
    my ( $cwd, $stdin, @argv ) = @_;
    return defined $stdin
        ? run_karr_stdin( $cwd, $stdin, @argv )
        : run_karr( $cwd, @argv );
}

sub _build_setup_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0                                     or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0         or die 'git config';

    my $init = _run_karr( $repo, undef, 'init', '--name', 'Require Claim Board' );
    is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

    my $create = _run_karr( $repo, undef, 'create', '--title', 'Task 1', '--status', 'todo' );
    is( $create->{exit}, 0, 'seed task 1 created' ) or diag $create->{stderr};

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

sub _task { App::karr::Git->new( dir => $_[0] )->load_task_ref( $_[1] // 1 ) }

subtest 'the ticket reproduction: --status X --release no longer slips through require_claim (#150)' => sub {
    my $repo = _setup_repo();

    # Set up the pre-fix reproduction path: claim the task first, then try to
    # land it in a require_claim column while stripping the claim.
    my $claim = _run_karr( $repo, undef, 'edit', 1, '--claim', 'agent-a' );
    is( $claim->{exit}, 0, 'agent-a claims task 1' ) or diag $claim->{stderr};

    # The pre-fix run was exit=0 with the task in in-progress and no claim.
    # The fix: --release now clears the claim before the require_claim guard
    # runs, so apply_status_change sees no claim and refuses the move into
    # in-progress. The exit is 1 (runtime failure), not 2, because the refusal
    # comes from the guard against a status change, the same shape as
    # `karr move 1 in-progress` without --claim.
    my $bug = _run_karr( $repo, undef,
        'edit', 1, '--status', 'in-progress', '--release' );
    is( $bug->{exit}, 1, 'edit --status in-progress --release is now refused' )
        or diag $bug->{stdout} . $bug->{stderr};
    like( $bug->{stderr}, qr/Status 'in-progress' requires a claim/,
        '...with the require_claim message' );

    my $task = _task($repo);
    is( $task->status,     'todo', 'the status did not move into in-progress' );
    is( $task->claimed_by, 'agent-a', 'and the pre-existing claim is still there' );
};
}

##############################################################################
# t/373-archive-delete-env-claim.t
{
package P_373_archive_delete_env_claim;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use App::karr::Git;
use App::karr::ActivityLog;

# Ticket k373. archive and delete took --claim (#269) but did not compose
# App::karr::Role::ClaimDefault, so they were the two claim-checking commands
# that ignored KARR_CLAIM: a holder working under KARR_CLAIM had to repeat its
# name with --claim to archive or delete its own card -- although `karr move ID
# archived` under the same KARR_CLAIM went through -- and since k371 their
# activity-log entries fell back to the git identity instead of the claim name.
#
# What this pins (ADR 0005, amended by k373):
#
#   * KARR_CLAIM naming the holder lets archive/delete through without --claim,
#     and the log entry names the caller by that claim name;
#   * KARR_CLAIM naming someone else is refused as before;
#   * an explicit --claim still wins over KARR_CLAIM, both ways.

my $HOLDER   = 'agent-holder';
my $OTHER    = 'agent-other';
my $GIT_NAME = 'Test User';

sub _run_karr { return run_karr(@_) }

# Always a throwaway repo; never the developer's real board.
sub _build_setup_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or die 'git config failed';
  system( 'git', '-C', $repo, 'config', 'user.name', $GIT_NAME ) == 0
    or die 'git config failed';

  my $init = _run_karr( $repo, 'init', '--name', 'Ticket373 Board' );
  is( $init->{exit}, 0, 'setup: karr init' ) or diag $init->{stderr};

  for my $n ( 1 .. 6 ) {
    my $rv = _run_karr( $repo, 'create', "Card $n" );
    is( $rv->{exit}, 0, "setup: card $n created" ) or diag $rv->{stderr};
  }
  my $mv = _run_karr( $repo, 'move', '1,2,3,4,5,6', 'in-progress', '--claim',
    $HOLDER );
  is( $mv->{exit}, 0, 'setup: all six held by the holder' ) or diag $mv->{stderr};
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

my $REFUSED = qr/Task \d+ is claimed by \Q$HOLDER\E/;

delete local $ENV{KARR_ROLE};

my $repo = _setup_repo();

subtest 'KARR_CLAIM names someone else: archive and delete refused' => sub {
  local $ENV{KARR_CLAIM} = $OTHER;

  my $a = _run_karr( $repo, 'archive', '1' );
  is( $a->{exit}, 1, 'archive is refused' );
  like( $a->{stderr}, $REFUSED, '...naming the holder' );
  is( _task( $repo, 1 )->status, 'in-progress', 'card 1 is not archived' );

  my $d = _run_karr( $repo, 'delete', '2', '--yes' );
  is( $d->{exit}, 1, 'delete is refused' );
  like( $d->{stderr}, $REFUSED, '...naming the holder' );
  ok( _task( $repo, 2 ), 'card 2 still exists' );
};

subtest 'KARR_CLAIM names the holder: archive goes through, logged as it' => sub {
  local $ENV{KARR_CLAIM} = $HOLDER;

  my $a = _run_karr( $repo, 'archive', '1' );
  is( $a->{exit}, 0, 'archive succeeds without --claim' ) or diag $a->{stderr};
  is( _task( $repo, 1 )->status, 'archived', 'card 1 is archived' );
  is( _task( $repo, 1 )->claimed_by, $HOLDER,
    'the claim is not re-stamped, it stays as provenance' );
  is( _logged_agent( $repo, 'archive', 1 ), $HOLDER,
    'the log names the caller by its KARR_CLAIM, not the git identity' );
};

subtest 'KARR_CLAIM names the holder: delete goes through, logged as it' => sub {
  local $ENV{KARR_CLAIM} = $HOLDER;

  my $d = _run_karr( $repo, 'delete', '2', '--yes' );
  is( $d->{exit}, 0, 'delete succeeds without --claim' ) or diag $d->{stderr};
  ok( !_task( $repo, 2 ), 'card 2 is gone' );
  is( _logged_agent( $repo, 'delete', 2 ), $HOLDER,
    'the log names the caller by its KARR_CLAIM, not the git identity' );
};

subtest 'an explicit --claim wins over KARR_CLAIM' => sub {
  {
    local $ENV{KARR_CLAIM} = $HOLDER;
    my $a = _run_karr( $repo, 'archive', '3', '--claim', $OTHER );
    is( $a->{exit}, 1, 'archive --claim OTHER under KARR_CLAIM=HOLDER refused' );
    like( $a->{stderr}, $REFUSED, '...naming the holder' );
    my $d = _run_karr( $repo, 'delete', '4', '--yes', '--claim', $OTHER );
    is( $d->{exit}, 1, 'delete --claim OTHER under KARR_CLAIM=HOLDER refused' );
    ok( _task( $repo, 4 ), 'card 4 still exists' );
  }
  {
    local $ENV{KARR_CLAIM} = $OTHER;
    my $a = _run_karr( $repo, 'archive', '5', '--claim', $HOLDER );
    is( $a->{exit}, 0, 'archive --claim HOLDER under KARR_CLAIM=OTHER succeeds' )
      or diag $a->{stderr};
    is( _logged_agent( $repo, 'archive', 5 ), $HOLDER,
      'the log names the explicit --claim' );
    my $d = _run_karr( $repo, 'delete', '6', '--yes', '--claim', $HOLDER );
    is( $d->{exit}, 0, 'delete --claim HOLDER under KARR_CLAIM=OTHER succeeds' )
      or diag $d->{stderr};
    is( _logged_agent( $repo, 'delete', 6 ), $HOLDER,
      'the log names the explicit --claim' );
  }
};
}

done_testing;
