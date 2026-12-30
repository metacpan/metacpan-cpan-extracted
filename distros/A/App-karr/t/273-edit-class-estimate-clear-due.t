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
# t/273-edit-class-estimate-clear-due.t
{
package P_273_edit_class_estimate_clear_due;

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

# Ticket #273: karr edit could not change --class or --estimate and had no
# --clear-due. karr create takes all three; the only way to clear a due date
# was to rewrite the card by hand (materialize, edit the file, import).
# kanban-md's edit has --class, --estimate and --clear-due (cmd/edit.go).
#
# The class matters most: karr pick orders candidates by class of service
# before priority (expedite > fixed-date > standard > intangible, k233), so a
# card that turns out to be an expedite after creation could not be promoted,
# and a fixed-date card whose date went away could not drop back.
#
# kanban-md additionally has --started/--clear-started and
# --completed/--clear-completed; those stay out of scope (ticket #273) -- they
# are lifecycle stamps karr maintains itself (Task/update_timestamps), and
# letting a caller hand-set them would fight the lifecycle rules.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

# Fresh isolated temp repo per subtest, never the developer's real board.
sub _build_setup_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
      or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
      or die 'git config';

    is( _run_karr( $repo, 'init', '--name', 'Edit Class Board' )->{exit}, 0,
        'setup: karr init exits 0' );
    is( _run_karr( $repo, 'create', '--title', 'Card A',
            '--class', 'standard', '--estimate', '1d', '--due', '2026-09-15' )->{exit}, 0,
        'setup: card 1 created with class, estimate and due' );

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
    return App::karr::Git->new( dir => $repo )->load_task_ref( $id // 1 );
}

# Count edit entries in the activity log. The seeded card's creation is the
# only entry before any test command runs, so any extra one is a write that
# landed -- the field change has to be logged like every other edit.
sub _edit_count {
    my ($repo) = @_;
    my $log = App::karr::ActivityLog->new(
        git  => App::karr::Git->new( dir => $repo ),
        role => 'user',
    );
    return scalar grep { $_->{action} eq 'edit' } $log->entries;
}

subtest 'edit --class promotes the card and is logged' => sub {
    my $repo = _setup_repo();
    my $before_logs = _edit_count($repo);

    my $rv = _run_karr( $repo, 'edit', 1, '--class', 'expedite' );
    is( $rv->{exit}, 0, 'edit --class expedite succeeds' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stdout}, qr/Updated task 1: Card A/, 'and reports the update' );

    is( _task($repo)->class, 'expedite',
        'and the class landed in the ref' );
    like( _run_karr( $repo, 'show', 1 )->{stdout}, qr/^Class:\s+expedite$/m,
        'and show prints the new class' );
    is( _edit_count($repo), $before_logs + 1,
        'and exactly one activity-log entry was appended (a real write)' );
};

subtest 'edit --class validates against the board classes, exit 2 (#273)' => sub {
    my $repo = _setup_repo();
    my $before_logs = _edit_count($repo);

    my $rv = _run_karr( $repo, 'edit', 1, '--class', 'bogus' );
    is( $rv->{exit}, 2, 'edit --class bogus exits 2 (usage error)' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/Usage error: invalid class "bogus"/,
        '...with the same message create gives' );
    like( $rv->{stderr}, qr/valid: expedite, fixed-date, standard, intangible/,
        '...naming the board classes' );
    unlike( $rv->{stdout}, qr/Updated task/, '...and reports no update' );

    is( _task($repo)->class, 'standard', 'the class was not changed' );
    is( _edit_count($repo), $before_logs,
        'and no activity-log entry was appended' );
};

subtest 'a batch edit with an invalid class is rejected before any id is touched' => sub {
    my $repo = _setup_repo();
    is( _run_karr( $repo, 'create', 'Card B' )->{exit}, 0, 'setup: card 2 created' );
    is( _run_karr( $repo, 'create', 'Card C' )->{exit}, 0, 'setup: card 3 created' );
    my $before_logs = _edit_count($repo);

    my $rv = _run_karr( $repo, 'edit', '1,2,3', '--class', 'bogus' );
    is( $rv->{exit}, 2, 'edit 1,2,3 --class bogus exits 2' )
        or diag $rv->{stdout} . $rv->{stderr};

    is( _task( $repo, 1 )->class, 'standard', 'card 1 untouched' );
    is( _task( $repo, 2 )->class, 'standard', 'card 2 untouched' );
    is( _task( $repo, 3 )->class, 'standard', 'card 3 untouched' );
    is( _edit_count($repo), $before_logs,
        'and no activity-log entry was appended' );
};

subtest 'edit --estimate replaces the estimate and is logged' => sub {
    my $repo = _setup_repo();
    my $before_logs = _edit_count($repo);

    my $rv = _run_karr( $repo, 'edit', 1, '--estimate', '3d' );
    is( $rv->{exit}, 0, 'edit --estimate 3d succeeds' )
        or diag $rv->{stdout} . $rv->{stderr};

    is( _task($repo)->estimate, '3d', 'and the estimate landed in the ref' );
    like( _run_karr( $repo, 'show', 1 )->{stdout}, qr/^Estimate:\s+3d$/m,
        'and show prints the new estimate' );
    is( _edit_count($repo), $before_logs + 1,
        'and exactly one activity-log entry was appended' );
};

subtest 'edit --estimate 0 lands the literal "0" (#153 rule)' => sub {
    my $repo = _setup_repo();

    # The #78/#153 rule: a literal "0" is one character long and a meaningful
    # estimate, so the guard has to be `defined && length`, not truth.
    my $rv = _run_karr( $repo, 'edit', 1, '--estimate', '0' );
    is( $rv->{exit}, 0, 'edit --estimate 0 succeeds' )
        or diag $rv->{stdout} . $rv->{stderr};

    is( _task($repo)->estimate, '0',
        'and the literal "0" landed as the estimate' );
};

subtest 'edit --clear-due removes the due date and is logged' => sub {
    my $repo = _setup_repo();
    my $before_logs = _edit_count($repo);
    ok( _task($repo)->has_due, 'setup: the card has a due date' );

    my $rv = _run_karr( $repo, 'edit', 1, '--clear-due' );
    is( $rv->{exit}, 0, 'edit --clear-due succeeds' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stdout}, qr/Updated task 1: Card A/, 'and reports the update' );

    my $task = _task($repo);
    ok( !$task->has_due, 'and the due date is gone from the ref' );
    unlike( _run_karr( $repo, 'show', 1 )->{stdout}, qr/^Due:/m,
        'and show no longer prints a due line' );
    is( _edit_count($repo), $before_logs + 1,
        'and exactly one activity-log entry was appended' );
};

subtest 'edit --due with --clear-due is a usage error, nothing written' => sub {
    my $repo = _setup_repo();
    my $before      = _task($repo);
    my $before_logs = _edit_count($repo);

    my $rv = _run_karr( $repo, 'edit', 1, '--due', '2026-10-01', '--clear-due' );
    is( $rv->{exit}, 2, '--due with --clear-due exits 2 (ADR 0002 usage error)' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/cannot use --due and --clear-due together/,
        '...and says which pair it refused' );
    unlike( $rv->{stdout}, qr/Updated task/, '...and reports no update' );

    my $after = _task($repo);
    is( $after->due, '2026-09-15', 'the due date is the one it had before' );
    is( $after->updated, $before->updated, 'and `updated` was not stamped' );
    is( _edit_count($repo), $before_logs,
        'and no activity-log entry was appended' );
};

subtest 'the batch form edits every id and logs each one' => sub {
    my $repo = _setup_repo();
    is( _run_karr( $repo, 'create', 'Card B' )->{exit}, 0, 'setup: card 2 created' );
    is( _run_karr( $repo, 'create', 'Card C' )->{exit}, 0, 'setup: card 3 created' );
    my $before_logs = _edit_count($repo);

    my $rv = _run_karr( $repo, 'edit', '1,2,3', '--class', 'expedite' );
    is( $rv->{exit}, 0, 'edit 1,2,3 --class expedite succeeds' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stdout}, qr/Updated task 3: Card C/, 'and reports the last id' );

    is( _task( $repo, 1 )->class, 'expedite', 'card 1 promoted' );
    is( _task( $repo, 2 )->class, 'expedite', 'card 2 promoted' );
    is( _task( $repo, 3 )->class, 'expedite', 'card 3 promoted' );
    is( _edit_count($repo), $before_logs + 3,
        'and each of the three writes has its own activity-log entry' );
};
}

##############################################################################
# t/238-append-body-blank-line.t
{
package P_238_append_body_blank_line;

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

# Ticket #238: appending to a task body joined the new text to the old one with
# a single newline, so Markdown -- which folds a single newline into a space --
# rendered every appended note into the paragraph above it. On a card that
# collects notes over a working session (the normal case for `handoff --note`
# and `edit -a`) the whole history became one block.
#
# kanban-md's AppendBody (internal/board/mutate.go:571) trims the trailing
# newlines off the existing body and joins with "\n\n"; an empty existing body
# gets no separator at all, so nothing ever starts with a blank line. karr now
# does the same, in App::karr::Task::append_body -- one implementation for both
# call sites, which had been copies of each other.
#
# The second half of the ticket: `edit -a` had no way to date a note while
# `handoff --note` did. It has one now -- the same opt-in -t/--timestamp flag,
# in the same UTC form -- rather than a stamp forced on every append, which
# would rewrite structured Markdown (`-a "## Findings"` is a heading only as
# long as nothing is prefixed to that line).

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

# Fresh isolated temp repo per subtest, never the developer's real board.
sub _build_setup_repo {
    my (%arg) = @_;
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo )                                     == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' )         == 0 or die 'git config';

    my $init = _run_karr( $repo, 'init', '--name', 'Append Board' );
    is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

    my @create = ( 'create', '--title', 'Card A', '--status', 'backlog' );
    push @create, '--body', $arg{body} if defined $arg{body};
    my $create = _run_karr( $repo, @create );
    is( $create->{exit}, 0, 'seed task created' ) or diag $create->{stderr};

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
    return App::karr::Git->new( dir => $repo )->load_task_ref( $id // 1 );
}

subtest 'edit -a separates the appended text with a blank line' => sub {
    my $repo = _setup_repo( body => 'a' );

    my $rv = _run_karr( $repo, 'edit', 1, '-a', 'b' );
    is( $rv->{exit}, 0, 'edit -a succeeds' ) or diag $rv->{stdout} . $rv->{stderr};

    is( _task($repo)->body, "a\n\nb",
        'the note is a paragraph of its own, not a continuation line' )
        or diag 'got: ' . _task($repo)->body;
};

subtest 'edit -a on an empty body starts no blank line' => sub {
    my $repo = _setup_repo();
    is( _task($repo)->body, '', 'seed: the card has no body' );

    my $rv = _run_karr( $repo, 'edit', 1, '-a', 'first note' );
    is( $rv->{exit}, 0, 'edit -a succeeds' ) or diag $rv->{stdout} . $rv->{stderr};

    is( _task($repo)->body, 'first note',
        'the body is the note itself, with no leading separator' )
        or diag 'got: ' . _task($repo)->body;
};

subtest 'repeated appends stay separate paragraphs' => sub {
    my $repo = _setup_repo( body => 'a' );

    for my $note (qw( b c )) {
        my $rv = _run_karr( $repo, 'edit', 1, '-a', $note );
        is( $rv->{exit}, 0, "edit -a $note succeeds" )
            or diag $rv->{stdout} . $rv->{stderr};
    }

    is( _task($repo)->body, "a\n\nb\n\nc",
        'each append adds exactly one blank line, and they do not accumulate' )
        or diag 'got: ' . _task($repo)->body;
};

subtest 'handoff --note separates the note with a blank line' => sub {
    my $repo = _setup_repo( body => 'a' );

    my $move = _run_karr( $repo, 'move', 1, 'in-progress', '--claim', 'alice' );
    is( $move->{exit}, 0, 'seed: task claimed and in progress' ) or diag $move->{stderr};

    my $rv = _run_karr( $repo, 'handoff', 1, '--claim', 'alice', '--note', 'b' );
    is( $rv->{exit}, 0, 'handoff --note succeeds' ) or diag $rv->{stdout} . $rv->{stderr};

    is( _task($repo)->body, "a\n\nb",
        'the handoff note is a paragraph of its own' )
        or diag 'got: ' . _task($repo)->body;
};

subtest 'handoff --note on an empty body starts no blank line' => sub {
    my $repo = _setup_repo();

    my $move = _run_karr( $repo, 'move', 1, 'in-progress', '--claim', 'alice' );
    is( $move->{exit}, 0, 'seed: task claimed and in progress' ) or diag $move->{stderr};

    my $rv = _run_karr( $repo, 'handoff', 1, '--claim', 'alice', '--note', 'b' );
    is( $rv->{exit}, 0, 'handoff --note succeeds' ) or diag $rv->{stdout} . $rv->{stderr};

    is( _task($repo)->body, 'b',
        'the body is the note itself, with no leading separator' )
        or diag 'got: ' . _task($repo)->body;
};

subtest 'edit -a --timestamp dates the note the way handoff does' => sub {
    my $repo = _setup_repo( body => 'a' );

    my $rv = _run_karr( $repo, 'edit', 1, '-a', 'stamped note', '--timestamp' );
    is( $rv->{exit}, 0, 'edit -a --timestamp succeeds' )
        or diag $rv->{stdout} . $rv->{stderr};

    my $body = _task($repo)->body;
    like( $body, qr/\Aa\n\n\d{4}-\d{2}-\d{2} \d{2}:\d{2} stamped note\z/,
        'the UTC stamp prefixes the note inline, behind the blank-line separator' )
        or diag 'got: ' . $body;

    # The same shape handoff writes, character for character up to the clock:
    # one implementation, not two formats for the same idea.
    my $hrepo = _setup_repo( body => 'a' );
    my $move = _run_karr( $hrepo, 'move', 1, 'in-progress', '--claim', 'alice' );
    is( $move->{exit}, 0, 'seed: task claimed and in progress' ) or diag $move->{stderr};
    my $ho = _run_karr( $hrepo, 'handoff', 1, '--claim', 'alice',
        '--note', 'stamped note', '-t' );
    is( $ho->{exit}, 0, 'handoff --note -t succeeds' ) or diag $ho->{stderr};

    ( my $edit_shape = $body ) =~ s/\d/0/g;
    ( my $handoff_shape = _task($hrepo)->body ) =~ s/\d/0/g;
    is( $edit_shape, $handoff_shape,
        'edit -a -t and handoff --note -t write the same stamp format' );
};

subtest 'edit --timestamp alone names no change' => sub {
    my $repo = _setup_repo( body => 'a' );

    my $rv = _run_karr( $repo, 'edit', 1, '--timestamp' );
    is( $rv->{exit}, 2, '--timestamp on its own is a usage error (exit 2)' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/no changes specified/,
        '...and says so: a stamp decorates an append, it is not one' );
    is( _task($repo)->body, 'a', 'the body is untouched' );
};

# The trailing-newline case cannot be reached through the CLI: Task::_parse_content
# strips every trailing newline off a body it reads, so a stored body never has
# any (the normal form ticket #78 established). It is reachable in process, and
# it is the case kanban-md's strings.TrimRight guards, so it is pinned where it
# lives.
subtest 'Task::append_body trims the trailing newlines off the existing body' => sub {
    my %case = (
        'plain body'            => [ 'first',       "first\n\nsecond" ],
        'one trailing newline'  => [ "first\n",     "first\n\nsecond" ],
        'blank lines at the end'=> [ "first\n\n\n", "first\n\nsecond" ],
        'empty body'            => [ '',            'second' ],
        'newlines only'         => [ "\n\n",        'second' ],
        'body of "0"'           => [ '0',           "0\n\nsecond" ],
    );

    for my $name ( sort keys %case ) {
        my ( $existing, $want ) = @{ $case{$name} };
        my $task = App::karr::Task->new(
            id => 1, title => 'T', status => 'backlog', body => $existing,
        );
        $task->append_body('second');
        is( $task->body, $want, $name );
    }

    # Whitespace that is not a newline is content, not padding: kanban-md trims
    # newlines only, and so do we.
    my $task = App::karr::Task->new(
        id => 1, title => 'T', status => 'backlog', body => "first  \n",
    );
    $task->append_body('second');
    is( $task->body, "first  \n\nsecond", 'only newlines are trimmed' );
};
}

##############################################################################
# t/235-contradicting-invocations.t
{
package P_235_contradicting_invocations;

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

# Ticket #235: four invocations in which the caller contradicts themselves were
# accepted, and karr silently decided for one side.
#
#   edit ID --block "why" --unblock      -> exit 0, card ends up unblocked
#   edit ID --body neu --append-body x   -> body becomes "neu\nx"
#   create TITLE --title OTHER           -> --title wins, positional dropped
#   move ID STATUS --next                -> --next wins, positional dropped
#   move ID --next --prev                -> --next wins, --prev dropped
#
# karr already answered one such pair -- `--claim` with `--release` -- with a
# usage error (Cmd/Edit.pm, "kanban-md rejects the pair at the flag layer too").
# All five now take that same answer: exit 2 per ADR 0002, and nothing written.
#
# The last two deviate from kanban-md, which picks a winner silently for both
# (resolveTargetStatus, cmd/move.go) -- and picks the opposite winner from the
# karr this test replaces. The reasoning lives in Cmd/Move.pm at the guard.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

# Fresh isolated temp repo per subtest, never the developer's real board.
sub _build_setup_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo )                                     == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' )         == 0 or die 'git config';

    my $init = _run_karr( $repo, 'init', '--name', 'Contradiction Board' );
    is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

    my $create = _run_karr( $repo, 'create', '--title', 'Card A', '--status', 'backlog' );
    is( $create->{exit}, 0, 'seed task created' ) or diag $create->{stderr};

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
    return App::karr::Git->new( dir => $repo )->load_task_ref( $id // 1 );
}

# Activity-log entries for one action. A rejected invocation must add none: the
# write is what appends here, and appending for a change that never happened was
# half of what this ticket is about.
sub _log_count {
    my ( $repo, $action ) = @_;
    my $log = App::karr::ActivityLog->new(
        git  => App::karr::Git->new( dir => $repo ),
        role => 'user',
    );
    return scalar grep { $_->{action} eq $action } $log->entries;
}

subtest 'edit --block with --unblock is refused, the block survives (#235)' => sub {
    my $repo = _setup_repo();

    is( _run_karr( $repo, 'edit', 1, '--block', 'waiting on API' )->{exit}, 0,
        'setup: the card is blocked with a reason' );
    my $before      = _task($repo);
    my $before_logs = _log_count( $repo, 'edit' );

    # The bug: both branches ran in order and the second won, so the card came
    # out unblocked, `updated` was stamped and an edit entry was logged -- for
    # an invocation that named blocking and unblocking at once.
    my $rv = _run_karr( $repo, 'edit', 1, '--block', 'and again', '--unblock' );
    is( $rv->{exit}, 2, '--block with --unblock exits 2 (ADR 0002 usage error)' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/cannot use --block and --unblock together/,
        '...and says which pair it refused' );
    unlike( $rv->{stdout}, qr/Updated task/,
        '...and does not report an update' );

    my $after = _task($repo);
    ok( $after->blocked, 'the card is still blocked' );
    is( $after->block_reason, 'waiting on API',
        '...with the reason it had before' );
    is( $after->updated, $before->updated, 'and `updated` was not stamped' );
    is( _log_count( $repo, 'edit' ), $before_logs,
        'and no activity-log entry was appended' );
};

subtest 'edit --body with --append-body is refused, the body is untouched (#235)' => sub {
    my $repo = _setup_repo();

    is( _run_karr( $repo, 'edit', 1, '--body', 'original body' )->{exit}, 0,
        'setup: the card has a body' );
    my $before      = _task($repo);
    my $before_logs = _log_count( $repo, 'edit' );

    # The bug: --body set the body and --append-body then appended to what it
    # had just set, leaving "neu\nnote" -- a body neither half asked for.
    my $rv = _run_karr( $repo, 'edit', 1, '--body', 'neu', '--append-body', 'note' );
    is( $rv->{exit}, 2, '--body with --append-body exits 2 (ADR 0002 usage error)' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/cannot use --body and --append-body together/,
        '...and says which pair it refused' );

    my $after = _task($repo);
    is( $after->body, 'original body', 'the body is neither replaced nor appended to' );
    unlike( $after->body, qr/neu\nnote/, '...and in particular is not the concatenation' );
    is( $after->updated, $before->updated, 'and `updated` was not stamped' );
    is( _log_count( $repo, 'edit' ), $before_logs,
        'and no activity-log entry was appended' );
};

subtest 'create with a positional title and --title is refused, no id burned (#235)' => sub {
    my $repo = _setup_repo();
    my $before_logs = _log_count( $repo, 'create' );

    # The bug: `$self->title // $pos[0]` took --title and dropped the positional
    # without a word, so the card was created under a title the caller had also
    # spelled differently one argument earlier.
    my $rv = _run_karr( $repo, 'create', 'TITEL', '--title', 'ANDERER' );
    is( $rv->{exit}, 2, 'two titles exit 2 (ADR 0002 usage error)' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/title provided both as an argument and with --title/,
        '...and names the contradiction' );
    unlike( $rv->{stdout}, qr/Created task/, '...and reports no creation' );

    is( _log_count( $repo, 'create' ), $before_logs,
        'no activity-log entry was appended' );

    # Rejected before the id is allocated (the #54 rule), so the next create
    # gets the id the refused one would have taken.
    my $next = _run_karr( $repo, 'create', 'Next card' );
    is( $next->{exit}, 0, 'a following create succeeds' ) or diag $next->{stderr};
    like( $next->{stdout}, qr/Created task 2: Next card/,
        '...and gets id 2, so the refused create burned nothing' );

    # Each spelling on its own is still a title.
    my $positional = _run_karr( $repo, 'create', 'Positional only' );
    is( $positional->{exit}, 0, 'a positional title alone still creates' )
        or diag $positional->{stderr};
    my $flag = _run_karr( $repo, 'create', '--title', 'Flag only' );
    is( $flag->{exit}, 0, '--title alone still creates' ) or diag $flag->{stderr};
};

subtest 'move with a target status and --next is refused, the card stays (#235)' => sub {
    my $repo = _setup_repo();
    my $before      = _task($repo);
    my $before_logs = _log_count( $repo, 'move' );
    is( $before->status, 'backlog', 'setup: the card sits on backlog' );

    # The bug: --next overwrote the positional target unconditionally, so this
    # landed the card on todo -- not on archived, and not with a word about it.
    my $rv = _run_karr( $repo, 'move', 1, 'archived', '--next' );
    is( $rv->{exit}, 2, 'a target status with --next exits 2 (ADR 0002 usage error)' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/cannot use a target status and --next\/--prev together/,
        '...and names the contradiction' );
    unlike( $rv->{stdout}, qr/Moved task/, '...and reports no move' );

    my $after = _task($repo);
    is( $after->status, 'backlog', 'the card did not move' );
    is( $after->updated, $before->updated, 'and `updated` was not stamped' );
    is( _log_count( $repo, 'move' ), $before_logs,
        'and no activity-log entry was appended' );

    # Same guard for --prev, which is the other half of the same option.
    my $prev = _run_karr( $repo, 'move', 1, 'archived', '--prev' );
    is( $prev->{exit}, 2, 'a target status with --prev exits 2 as well' )
        or diag $prev->{stdout} . $prev->{stderr};
    is( _task($repo)->status, 'backlog', '...and the card still did not move' );
};

subtest 'move --next with --prev is refused (#235)' => sub {
    my $repo = _setup_repo();
    my $before      = _task($repo);
    my $before_logs = _log_count( $repo, 'move' );

    # The bug: the if/elsif let --next win and dropped --prev, so this advanced
    # the card one column while the caller had also asked to rewind it.
    my $rv = _run_karr( $repo, 'move', 1, '--next', '--prev' );
    is( $rv->{exit}, 2, '--next with --prev exits 2 (ADR 0002 usage error)' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/cannot use --next and --prev together/,
        '...and names the contradiction' );

    my $after = _task($repo);
    is( $after->status, $before->status, 'the card did not move' );
    is( _log_count( $repo, 'move' ), $before_logs,
        'and no activity-log entry was appended' );
};

subtest 'the legal spellings of a move still work (#235 control)' => sub {
    my $repo = _setup_repo();

    # --next alone is the whole point of the option and must keep working: the
    # guards above must reject the contradiction, not the relative move.
    my $next = _run_karr( $repo, 'move', 1, '--next' );
    is( $next->{exit}, 0, 'move ID --next still exits 0' ) or diag $next->{stderr};
    like( $next->{stdout}, qr/Moved task 1: backlog -> todo/,
        '...and advances the card one column' );
    is( _task($repo)->status, 'todo', '...which is where the card now sits' );

    # And so does --prev alone, from there back.
    my $prev = _run_karr( $repo, 'move', 1, '--prev' );
    is( $prev->{exit}, 0, 'move ID --prev still exits 0' ) or diag $prev->{stderr};
    is( _task($repo)->status, 'backlog', '...and rewinds the card one column' );

    # A positional target alone is untouched too.
    my $explicit = _run_karr( $repo, 'move', 1, 'archived' );
    is( $explicit->{exit}, 0, 'move ID STATUS still exits 0' ) or diag $explicit->{stderr};
    is( _task($repo)->status, 'archived', '...and puts the card where it was told' );
};
}

##############################################################################
# t/153-falsy-option-values.t
{
package P_153_falsy_option_values;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr run_karr_stdin );
use File::Temp qw( tempdir );

use App::karr::Git;
use App::karr::ActivityLog;

# Ticket #153: the truthiness guards around option values in Cmd/Edit,
# Cmd/Create and Cmd/Handoff silently dropped "0" -- writing the task, bumping
# `updated`, appending to the activity log, and printing success. The #78 rule
# (`defined && length`) is what --body was changed to; this ticket extends it
# to the siblings that did not get the conversion.
#
# The fix lands "0" as a real value rather than rejecting it: a literal "0" is
# one character long and is a meaningful title/block-reason/tag/assignee/estimate
# -- exactly the same argument ticket #78 made for --body "0". Two characters
# ("00") have always been truthy; the bug was that one was not.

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

# Fresh isolated temp repo per subtest, never the developer's real board.
sub _build_setup_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo )                                     == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' )         == 0 or die 'git config';

    my $init = _run_karr( $repo, undef, 'init', '--name', 'Falsy Board' );
    is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

    my $create = _run_karr( $repo, undef, 'create',
        '--title', 'original title', '--status', 'todo' );
    is( $create->{exit}, 0, 'seed task created' ) or diag $create->{stderr};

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
    return App::karr::Git->new( dir => $repo )
        ->load_task_ref( $id // 1 );
}

# Count edit entries in the activity log for this repo. The seeded task's
# creation is the only entry before any test command runs, so any extra one is
# a write that landed.
sub _edit_count {
    my ($repo) = @_;
    my $log = App::karr::ActivityLog->new(
        git => App::karr::Git->new( dir => $repo ),
        role => 'user',
    );
    return scalar grep { $_->{action} eq 'edit' } $log->entries;
}

subtest 'edit --title 0 lands as the literal title "0" (#153)' => sub {
    my $repo = _setup_repo();
    my $before_logs = _edit_count($repo);

    # The bug: this used to print "Updated task 1: original title" and exit 0
    # with the title still "original title" -- a silent write that bumped
    # `updated` and appended to the activity log for a change that never
    # happened. The fix lands "0" as the title (ticket #78's rule applied to
    # --title's siblings).
    my $rv = _run_karr( $repo, undef, 'edit', 1, '--title', '0' );
    is( $rv->{exit}, 0, 'edit --title 0 succeeds' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stdout}, qr/Updated task 1: 0/,
        '...and stdout reports the new title "0", not the old one' );

    my $after = _task($repo);
    is( $after->title, '0',
        'and the literal "0" landed as the new title' );
    is( _edit_count($repo), $before_logs + 1,
        'and exactly one activity-log entry was appended (a real write)' );
};

subtest 'edit --block 0 records block reason "0" (#153 sharp edge)' => sub {
    my $repo = _setup_repo();

    # The ticket's sharp edge: the card was reported updated but was NOT
    # blocked, and pick would hand it straight out. The fix lands "0" as a
    # block reason rather than silently dropping it.
    my $rv = _run_karr( $repo, undef, 'edit', 1, '--block', '0' );
    is( $rv->{exit}, 0, 'edit --block 0 succeeds' )
        or diag $rv->{stdout} . $rv->{stderr};

    my $task = _task($repo);
    ok( $task->has_blocked,
        'and the card IS blocked (not silently left unblocked)' );
    is( $task->block_reason, '0',
        'and the literal "0" is the recorded block reason' );
};

subtest 'edit --title 00 still works: truthiness, not numeric validation' => sub {
    # The giveaway for the bug: --title 00 (two characters, truthy) has always
    # worked. The fix has to keep it working -- and the difference between "0"
    # and "00" being meaningful is the proof that the fix is definedness, not
    # numeric validation.
    my $repo = _setup_repo();

    my $rv = _run_karr( $repo, undef, 'edit', 1, '--title', '00' );
    is( $rv->{exit}, 0, 'edit --title 00 succeeds' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stdout}, qr/Updated task 1: 00/,
        '...and reports the new title' );
    is( _task($repo)->title, '00',
        '...and the new title landed in the ref' );
};

subtest 'edit --append-body 0 appends, never replaces (#153 self-contradicting guard)' => sub {
    # The comment immediately inside the guard reads:
    #     "length, not truth: appending to a body of "0" must not replace it
    #     (ticket #78)"
    # The guard was `if ($self->append_body)`, which is truth, not length --
    # and the body it appended to was set by --body, the place where #78 was
    # actually fixed. So `karr edit 1 -a 0` against a task whose body is "0"
    # used to silently do nothing while still claiming to have updated the
    # task. The fix makes --append_body honour the same comment.
    my $repo = _setup_repo();

    # Seed a body of "0" by writing through the board directly; --body "0"
    # already lands thanks to ticket #78.
    my $seed = _run_karr( $repo, undef, 'edit', 1, '--body', '0' );
    is( $seed->{exit}, 0, 'seed: --body 0 lands as the literal "0"' )
        or diag $seed->{stderr};
    is( _task($repo)->body, '0', 'and the body is now "0"' );

    my $rv = _run_karr( $repo, undef, 'edit', 1, '-a', 'appended' );
    is( $rv->{exit}, 0, 'edit -a appended succeeds' )
        or diag $rv->{stdout} . $rv->{stderr};

    # "appending to a body of "0" must not replace it" -- #78. The blank line
    # between the two is #238's separator: a body of "0" is a body, so it takes
    # the separator like any other.
    is( _task($repo)->body, "0\n\nappended",
        'and the existing body of "0" was preserved and the new text appended' )
        or diag "got: " . _task($repo)->body;
};

subtest 'create --title 0 and the bare positional 0 land the title "0" (#153)' => sub {
    my $repo = _setup_repo();

    # The one guard in Cmd::Create that #153 left deciding by truth:
    #     my $title = $self->title // $pos[0]
    #       or die "Title is required. Use --title or pass as argument.\n";
    # The assignment yields "0", which is false in Perl, so BOTH call forms
    # were rejected with "Title is required" while every other option in the
    # very same file had already been converted to `defined && length`.
    # kanban-md's resolveCreateTitle tests the flag against "" and the args
    # against length, so it takes "0" as a title.
    my $flag = _run_karr( $repo, undef, 'create', '--title', '0' );
    is( $flag->{exit}, 0, 'create --title 0 succeeds' )
        or diag $flag->{stdout} . $flag->{stderr};
    like( $flag->{stdout}, qr/Created task 2: 0/,
        '...and stdout reports the created title "0"' );
    my $created = _task( $repo, 2 );
    is( $created ? $created->title : undef, '0',
        'and the literal "0" landed as the title in the ref' );

    my $positional = _run_karr( $repo, undef, 'create', '0' );
    is( $positional->{exit}, 0, 'create 0 (positional form) succeeds' )
        or diag $positional->{stdout} . $positional->{stderr};
    my $from_positional = _task( $repo, 3 );
    is( $from_positional ? $from_positional->title : undef, '0',
        'and the positional "0" landed as the title too' );

    # Truthiness, not numeric validation: "00" (two characters) has always
    # worked, and that difference is what identifies the bug rather than a
    # rule about numbers.
    my $two = _run_karr( $repo, undef, 'create', '--title', '00' );
    is( $two->{exit}, 0, 'create --title 00 still succeeds' )
        or diag $two->{stderr};
    my $two_chars = _task( $repo, 4 );
    is( $two_chars ? $two_chars->title : undef, '00',
        '...with the title "00"' );

    # And the guard is still a guard: length, not deleted. A create with no
    # title at all stays a failure, exactly as before.
    my $none = _run_karr( $repo, undef, 'create' );
    isnt( $none->{exit}, 0, 'a create with no title at all is still rejected' );
    like( $none->{stderr}, qr/Title is required/,
        '...with the title-required message' );
};

subtest 'create with --tags 0 --assignee 0 --estimate 0 lands all three (#153)' => sub {
    my $repo = _setup_repo();

    # The bug used to create the task and silently drop all three options.
    # --tags is comma-split, so "0" splits to ['0']; --assignee and
    # --estimate are scalar. With the #78 rule (`defined && length`) applied
    # to the siblings, all three land instead of being silently dropped.
    my $rv = _run_karr( $repo, undef, 'create',
        '--title', 'all-three',
        '--tags', '0', '--assignee', '0', '--estimate', '0' );
    is( $rv->{exit}, 0, 'create ... --tags 0 --assignee 0 --estimate 0 succeeds' )
        or diag $rv->{stdout} . $rv->{stderr};

    my $task = _task( $repo, 2 );
    is_deeply( $task->tags, ['0'],
        'and --tags 0 landed as the literal tag "0" (one comma-split element)' );
    is( $task->assignee, '0',
        'and --assignee 0 landed as the literal "0"' );
    is( $task->estimate, '0',
        'and --estimate 0 landed as the literal "0"' );
};

subtest 'handoff --block 0 records block reason "0" (#153)' => sub {
    my $repo = _setup_repo();

    # Move the task into a require_claim column so handoff has somewhere to
    # land it and --claim has something to satisfy.
    my $move = _run_karr( $repo, undef, 'move', 1, 'in-progress',
        '--claim', 'alice' );
    is( $move->{exit}, 0, 'seed task moved into in-progress' )
        or diag $move->{stderr};

    # --block 0 lands as a block reason rather than being silently dropped.
    my $rv = _run_karr( $repo, undef, 'handoff', 1,
        '--claim', 'alice', '--block', '0' );
    is( $rv->{exit}, 0, 'handoff --block 0 succeeds' )
        or diag $rv->{stdout} . $rv->{stderr};

    my $task = _task($repo);
    ok( $task->has_blocked,
        'and the card is blocked' );
    is( $task->block_reason, '0',
        'and the literal "0" is the recorded block reason' );
};

subtest 'handoff --block 0 says so in its success line (#153 message half)' => sub {
    my $repo = _setup_repo();

    my $move = _run_karr( $repo, undef, 'move', 1, 'in-progress',
        '--claim', 'alice' );
    is( $move->{exit}, 0, 'seed task moved into in-progress' )
        or diag $move->{stderr};

    # The reporting half of the guard above. #153 converted the guard that
    # blocks the card but not the one that composes the success line, which
    # still read `if $self->block` -- so the card came back blocked while the
    # output denied it. "00" always printed its "(blocked: 00)".
    my $rv = _run_karr( $repo, undef, 'handoff', 1,
        '--claim', 'alice', '--block', '0' );
    is( $rv->{exit}, 0, 'handoff --block 0 succeeds' )
        or diag $rv->{stdout} . $rv->{stderr};
    ok( _task($repo)->has_blocked, 'and the card really is blocked' );
    like( $rv->{stdout}, qr/\(blocked: 0\)/,
        'and the success line reports the block it just recorded' );
};

subtest 'handoff --note 0 appends the literal "0" to the body (#153)' => sub {
    my $repo = _setup_repo();

    my $move = _run_karr( $repo, undef, 'move', 1, 'in-progress',
        '--claim', 'alice' );
    is( $move->{exit}, 0, 'seed task moved into in-progress' )
        or diag $move->{stderr};

    # --note 0 is the same kind of truthiness guard as --append_body: it
    # appends text to the body, and "0" is meaningful text.
    my $rv = _run_karr( $repo, undef, 'handoff', 1,
        '--claim', 'alice', '--note', '0' );
    is( $rv->{exit}, 0, 'handoff --note 0 succeeds' )
        or diag $rv->{stdout} . $rv->{stderr};

    is( _task($repo)->body, '0',
        'and the literal "0" was appended to the body' );
};
}

done_testing;
