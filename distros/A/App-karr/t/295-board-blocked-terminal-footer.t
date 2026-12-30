#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Cwd ();
use lib Cwd::abs_path('lib');
use TestGit qw( require_git_c );
# First, so that its exit override is in place before any App::karr module
# compiles.
use TestKarr ();
require_git_c();

# What the board footer and `list --status` say about blocked cards.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV (HOME included) and the
# pending-write count as it found them.

# =========================================================================
# 295-board-blocked-terminal-footer.t
# =========================================================================
{
    package K402::T295;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

# Ticket #295, direction (B): a task can sit in a terminal status (done) while
# still carrying the blocked flag -- the #223/#224 convention keeps block_reason
# on the card as provenance and never clears it. Before this fix the `karr board`
# footer counted every blocked card, terminal ones included, so a done+blocked
# card was counted-but-invisible ("2 blocked" while the board listed one). The
# footer now counts only live (non-terminal) blocked cards as active -- the same
# is_terminal_status test the claimed count uses -- and breaks the hidden ones
# out as "(M in <final>)" so they cannot stay invisible. Rendering only: the
# flag and its reason are untouched.

sub _git_ok {
    my (@cmd) = @_;
    is( system(@cmd), 0, "@cmd" );
}

sub _setup_repo {
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );

    my $init = run_karr( $repo, 'init', '--name', 'Blocked Board' );
    is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

    # id 1: live blocked (stays in todo)   -- an active blocker
    # id 2: blocked, then moved to done    -- provenance kept, but not active
    # id 3: plain todo                      -- neither
    for my $spec (
        [ 'Live blocked', 'todo' ],
        [ 'Done blocked', 'todo' ],
        [ 'Plain todo',   'todo' ],
    ) {
        my ( $title, $status ) = @$spec;
        my $rv = run_karr( $repo, 'create', '--title', $title, '--status', $status );
        is( $rv->{exit}, 0, "create '$title' succeeds" ) or diag $rv->{stderr};
    }

    for my $id ( 1, 2 ) {
        my $rv = run_karr( $repo, 'edit', $id, '--block', "reason for $id" );
        is( $rv->{exit}, 0, "edit $id --block succeeds" ) or diag $rv->{stderr};
    }

    my $mv = run_karr( $repo, 'move', 2, 'done' );
    is( $mv->{exit}, 0, 'move 2 done succeeds' ) or diag $mv->{stderr};

    return $repo;
}

# Every subtest only reads, so they share one board (k402).
my $repo = _setup_repo();

subtest 'karr board footer: terminal blocked card is broken out, not counted active' => sub {
    my $rv   = run_karr( $repo, 'board' );
    is( $rv->{exit}, 0, 'karr board exits 0' ) or diag $rv->{stderr};

    like( $rv->{stdout}, qr/^3 tasks \(1 done hidden\)\s+1 blocked \(1 in done\)/m,
        'footer counts one active blocker and breaks out the one hidden in done' );

    # The bug: the terminal blocked card was counted as active ("2 blocked").
    unlike( $rv->{stdout}, qr/\b2 blocked\b/,
        'the done+blocked card is NOT counted as an active blocker' );

    # Done column withheld by default, so its blocked card is invisible as a row
    # -- which is exactly why the footer breakout has to name it.
    unlike( $rv->{stdout}, qr/Done blocked/,
        'the done card itself is hidden from the default board' );
};

subtest 'karr board --done: done card visible, annotation suppressed, still not active' => sub {
    my $rv   = run_karr( $repo, 'board', '--done' );
    is( $rv->{exit}, 0, 'karr board --done exits 0' ) or diag $rv->{stderr};

    like( $rv->{stdout}, qr/Done blocked/, 'done card is shown with --done' );
    like( $rv->{stdout}, qr/\b1 blocked\b/, 'still only one active blocker' );
    unlike( $rv->{stdout}, qr/in done\)/,
        'no "(N in done)" annotation once the done column is shown' );
    unlike( $rv->{stdout}, qr/\b2 blocked\b/,
        'the done+blocked card is still not counted as active' );
};

subtest 'karr list --blocked (default) does not register the terminal card' => sub {
    my $rv   = run_karr( $repo, 'list', '--blocked' );
    is( $rv->{exit}, 0, 'karr list --blocked exits 0' ) or diag $rv->{stderr};

    like( $rv->{stdout}, qr/Live blocked/, 'the live blocked card is listed' );
    unlike( $rv->{stdout}, qr/Done blocked/,
        'the done+blocked card is not in the default blocked listing' );
};

subtest 'block_reason survives on the terminal card and is reachable with --status done' => sub {
    my $rv   = run_karr( $repo, 'list', '--blocked', '--status', 'done' );
    is( $rv->{exit}, 0, 'karr list --blocked --status done exits 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/Done blocked/,
        'the done+blocked card is still reachable (provenance kept, #223/#224)' );
};

# End-to-end companion to t/108 (which drives Cmd::Context directly): `karr
# context` applies the same terminal-blocked exclusion through the real
# dispatch path, so its default briefing does not count or list a done+blocked
# card as an active blocker (ticket #295, deliberately diverging from kanban-md
# -- see docs/adr/0006).
subtest 'karr context excludes the terminal blocked card from the blocked surfaces' => sub {
    my $rv   = run_karr( $repo, 'context' );
    is( $rv->{exit}, 0, 'karr context exits 0' ) or diag $rv->{stderr};

    like( $rv->{stdout}, qr/\| 1 blocked \|/,
        'header counts one active blocker, not two' );
    like( $rv->{stdout}, qr/^### Blocked$/m, 'the Blocked section renders' );
    like( $rv->{stdout}, qr/Live blocked/, 'with the live blocked card' );
    unlike( $rv->{stdout}, qr/^- \*\*#2\*\* Done blocked.*blocked:/m,
        'but the done+blocked card is not listed as blocked' );
    like( $rv->{stdout}, qr/### Recently Completed.*Done blocked/s,
        'the done card is still present on the board (recently completed)' );
};

subtest 'karr context --json and --compact agree: one active blocker' => sub {
    my $json = run_karr( $repo, 'context', '--json' );
    is( $json->{exit}, 0, 'karr context --json exits 0' ) or diag $json->{stderr};
    like( $json->{stdout}, qr/"blocked":1\b/, 'json summary blocked is 1' );
    # Canonical JSON sorts keys, so a blocked-section item reads note before
    # title: this fails iff the done card is carried as a blocker.
    unlike( $json->{stdout}, qr/"note":"blocked[^}]*Done blocked/,
        'the done card is not carried in the blocked section' );

    my $compact = run_karr( $repo, 'context', '--compact' );
    is( $compact->{exit}, 0, 'karr context --compact exits 0' ) or diag $compact->{stderr};
    like( $compact->{stdout}, qr/^blocked=1$/m, 'compact blocked count is 1' );
};
}

# =========================================================================
# 290-list-status-blocked-hint.t
# =========================================================================
{
    package K402::T290;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

# Regression tests for ticket k290 -- `list --status blocked` is correctly
# rejected (blocked is a filter flag, not a status), but agents type it
# reproducibly reaching for `list --blocked`. The rejection now names the flag
# that was meant for `blocked`/`not-blocked`; every other invalid value keeps
# the plain `(valid: ...)` message. Exit code stays 2 either way (ADR 0002).

sub _git_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
    return $repo;
}

sub _board {
    my $repo = _git_repo();
    is( run_karr( $repo, 'init', '--name', 'Blocked Hint' )->{exit},
        0, 'setup: karr init succeeds' );
    is( run_karr( $repo, 'create', '--title', 'A task' )->{exit},
        0, 'setup: karr create' );
    return $repo;
}

# A rejected call writes nothing, so the four share one board (k402).
my $repo = _board();

subtest 'list --status blocked keeps exit 2 and hints at --blocked' => sub {
    my $rv = run_karr( $repo, 'list', '--status', 'blocked' );
    is( $rv->{exit}, 2, 'list --status blocked is still a usage error (2)' )
        or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
    like( $rv->{stderr}, qr/invalid status "blocked"/,
        'the rejection still names the offending value' );
    like( $rv->{stderr}, qr/karr list --blocked\b/,
        'the message points at the --blocked filter' );
    unlike( $rv->{stderr}, qr/karr list --not-blocked/,
        'the blocked hint does not name --not-blocked' );
};

subtest 'list --status not-blocked hints at --not-blocked' => sub {
    my $rv = run_karr( $repo, 'list', '--status', 'not-blocked' );
    is( $rv->{exit}, 2, 'list --status not-blocked is still a usage error (2)' )
        or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
    like( $rv->{stderr}, qr/invalid status "not-blocked"/,
        'the rejection names the offending value' );
    like( $rv->{stderr}, qr/karr list --not-blocked\b/,
        'the message points at the --not-blocked filter' );
};

subtest 'blocked buried in a comma list still gets the hint' => sub {
    my $rv = run_karr( $repo, 'list', '--status', 'todo,blocked' );
    is( $rv->{exit}, 2, 'list --status todo,blocked is a usage error (2)' )
        or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
    like( $rv->{stderr}, qr/karr list --blocked\b/,
        'a blocked element anywhere in the list triggers the hint' );
};

subtest 'a genuinely-nonsense status gets no filter-flag hint' => sub {
    my $rv = run_karr( $repo, 'list', '--status', 'wibble' );
    is( $rv->{exit}, 2, 'list --status wibble is still a usage error (2)' )
        or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
    like( $rv->{stderr}, qr/invalid status "wibble"/,
        'the rejection names the offending value' );
    unlike( $rv->{stderr}, qr/karr list --/,
        'no filter-flag hint is appended for an unrelated typo' );
    unlike( $rv->{stderr}, qr/filter flag/,
        'no filter-flag prose is appended for an unrelated typo' );
};
}

done_testing;
