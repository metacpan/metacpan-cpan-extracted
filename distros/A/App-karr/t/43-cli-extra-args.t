#!/usr/bin/env perl
# How the command line is read: surplus positionals (k11), options around them
# (k13), abbreviated options (k247), empty arguments (k243), filter values
# (k271), not-found and unknown-command hints (k264), --dir (k14/k15), the view
# alias, and `skill` with options first (k17). Each was a file of its own (k402).
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();

#### from t/43-cli-extra-args.t + t/45-options-before-positionals.t ####
{
  package T43;
  use Test::More;

# Regression tests for karr board ticket #11.
#
# BUG: overzealous positional args are silently swallowed. `karr archive 4
#     99` archives only 4 (exit 0, no diagnostic about the dropped 99);
#     `karr show 1 2` shows only 1. An agent typing `karr archive 4 5 6`
#     believes all three were archived when only 4 was.
#
# DESIGN (parity check against ../kanban-md, recorded on ticket #11): the
#     Go reference also accepts only one comma-separated batch positional
#     per id-taking command (cobra ExactArgs(1)/RangeArgs(1,2)/
#     MaximumNArgs(1)) and rejects extra positionals loudly, before any
#     work happens (cobra's Args validator runs ahead of RunE). karr's fix
#     must match that: the comma list stays the one-and-only batch syntax;
#     no space-separated batch feature. Arg-count contracts:
#       - show:               0 or 1 positional (0 = --last/--me/--agent)
#       - archive/delete/edit/handoff: exactly 1
#       - move:               1 or 2 (id-list, optional status;
#                              --next/--prev make the status positional
#                              optional but do not raise the max)
#       - create:             at most 1 (title positional or --title)
#     2+ positionals beyond that contract must produce a non-zero exit and
#     a STDERR diagnostic (naming the extra args and/or the expected
#     usage), with NO operation performed at all -- not even against the
#     first/valid id in the list, matching cobra's reject-before-run
#     semantics.
#
# None of this is implemented yet (no lib/ changes accompany this test).
# Every "(RED, ticket #11)" subtest below is therefore expected to FAIL
# until #11 is fixed; every "(GREEN pin)" subtest documents a legitimate
# call shape that must keep working once the guard is added.
#
# STDERR assertions use `qr/\bTOKEN\b|usage/i` (mentions the offending
# extra token, OR a usage-style message) to accommodate either of the two
# acceptable diagnostics named on the ticket, while still being false
# against today's silence. Extra numeric tokens are chosen as "99" (never
# "1"/"2"/"3") to avoid false-positive collisions with the sync-lifecycle
# retry noise ("Pull retry 2 of 3.../Push retry 2 of 3...", ticket #27) that
# can appear on STDERR when a command's sync has to retry.
#
# Also recorded here (not pinned -- follow-up candidates for the
# orchestrator to file, per the ticket's own "proben, ggf. Follow-up"
# scope note):
#   - `karr list foo` / `karr board foo` / `karr context foo`: a stray
#     positional is silently ignored on all three (exit 0), same shape of
#     bug as #11 but explicitly out of scope for this ticket (list/board/
#     context are not id-taking commands).
#   - `karr delete ID --yes` on an EXISTING id is unconditionally broken
#     today, independent of #11: it dies "Can't call method \"remove\" on
#     an undefined value" at lib/App/karr/Cmd/Delete.pm line 75, because
#     find_task() returns ref-backed Task objects that never had
#     file_path set (only App::karr::Task::write / ::from_file set it),
#     so $task->file_path->remove dies on undef. Reproduces even for a
#     single legitimate id on a brand-new board/task -- delete is
#     currently unable to delete anything that actually exists. This is
#     orthogonal to #11 (it also happens with exactly one id) and is
#     surfaced here only as a probing note; it is not fixed or pinned by
#     this file.

# Regression tests for karr board ticket #13.
#
# BUG: options placed before (or interleaved around) positional arguments
#     break arg parsing, sometimes opaquely: `karr archive --json 1` crashes
#     ($args_ref->[0] is "--json", parse_ids/find_task choke on it), `karr
#     handoff --claim X 1` treats "--claim" itself as the ID. MooX::Cmd
#     echoes parsed option flags AND their consumed values back into argv, so
#     every id-taking command that reads $args_ref->[0]/[1] directly (rather
#     than through an extractor that understands which tokens are option
#     values) is exposed to this.
#
# DESIGN (recorded on ticket #13 after sondation, `karr show 13`): cobra
#     parity instead of reject -- flags may appear before, between, or after
#     positionals. A central extractor (landing in Role::BoardAccess, using
#     MooX::Options' _options_data: format=s options consume the following
#     token as a value unless given as --opt=value; flag-only options consume
#     nothing) yields the real positionals. The seven #11 commands (show,
#     archive, delete, edit, handoff, move, create) read positionals only via
#     that extractor; check_positional_args (also from #11/t43) then counts
#     real positionals instead of the leading dash-free run. Config/SetRefs/
#     GetRefs keep their own arg shapes and are out of scope.
#
# None of this is implemented yet (no lib/ changes accompany this test).
#
# Expected colour map, confirmed by hand against the current tree (VERSION
# 0.304, pre-#13-fix) before writing the assertions below:
#
#   RED  (must turn GREEN once #13 lands):
#     - all five "options-first" subtests in section (a)
#     - the "--opt=value" subtest in section (b) -- `handoff --claim=tester 1`
#       *also* currently dies ("Task --claim=tester not found"): MooX::Cmd
#       echoes the unsplit "--claim=tester" token verbatim, it is never
#       recognised as an option at all today.
#     - two of the four "Bestandsgarantien" bullets named on the ticket are
#       NOT actually green on the current tree, contrary to the ticket text
#       (verified by direct CLI probing, see subtests below for detail):
#         * `show --last 2` dies today ("Task --last not found") -- Show
#           unconditionally reads $args_ref->[0] as the id positional even
#           though there are zero real positionals here.
#         * `archive --json 1 99` does not reject 99 today (no
#           "unexpected extra argument" diagnostic fires at all -- it never
#           reaches check_positional_args' reject path); AND
#           `archive 1 --json 99` actively regresses -- it exits 0 and
#           archives task 1, *silently dropping* the extra "99", because
#           today's leading-dash-free-run count stops at "--json" and never
#           sees the trailing "99". Both are pinned here as the desired
#           post-#13 contract (reject, no side effect), not as already-green.
#     These are reported honestly below rather than soft-pedalled to match
#     the ticket's colour claims; only `move 1 --next --claim tester` and
#     `create --title T` / `create T Extra` were confirmed genuinely green
#     on the current tree.
#
#   GREEN today (must stay green -- true "Bestandspins"):
#     - `edit 1 --append-body "--weird"` (value that looks like a flag)
#     - `move 1 --next --claim tester`
#     - `create --title T` / `create T Extra`
#
# STDERR assertions for the extra-args-rejection subtests use the same
# `qr/\bTOKEN\b|usage/i` shape as t/43 (mentions the offending token, or a
# usage-style message).

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );

sub _run_karr { return run_karr(@_) }

# One board for the block (k402): twelve todo cards. A refused call writes
# nothing; each call that does write gets a card of its own.
my $repo = tempdir( CLEANUP => 1 );
system( 'git', 'init', '-q', $repo ) == 0                                     or die 'git init';
system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0         or die 'git config';
is( _run_karr( $repo, 'init', '--name', 'Extra-Args Board' )->{exit}, 0, 'karr init succeeds' );
for my $i ( 1 .. 12 ) {
    my $rv = _run_karr( $repo, 'create', '--title', "Task $i", '--status', 'todo' );
    is( $rv->{exit}, 0, "seed task $i created" ) or diag $rv->{stderr};
}

sub _field {
    my ( $id, $re ) = @_;
    my $rv = _run_karr( $repo, 'show', $id );
    return undef unless $rv->{exit} == 0;
    return $rv->{stdout} =~ $re ? $1 : undef;
}
sub _status_of  { _field( $_[0], qr/^Status:\s+(\S+)$/m ) }
sub _title_of   { _field( $_[0], qr/^Task #\d+: (.+)$/m ) }
sub _claimed_of { _field( $_[0], qr/^Claimed:\s+(\S+)/m ) }

# ---------------------------------------------------- too many positionals:
# STDERR names the extra token (or the usage), non-zero exit, nothing done --
# not even on the first, valid id.

subtest 'surplus positionals are rejected before anything runs' => sub {
    my @refused = (
        [ '2',         'show', 1, 2 ],
        [ '99',        'archive', 1, 99 ],
        [ '5',         'archive', '1,', '5' ],   # `archive 1, 5` at a shell
        [ '99',        'delete', 1, 99, '--yes' ],
        [ '99',        'edit', 1, 99, '--title', 'New Title' ],
        [ '99',        'handoff', 1, 99, '--claim', 'tester' ],
        [ 'extra',     'move', 1, 'done', 'extra' ],
        [ 'Extra Arg', 'create', 'New Task Title', 'Extra Arg' ],
        [ '99',        'archive', '--json', 1, 99 ],
        [ '99',        'archive', 1, '--json', 99 ],
    );
    my %ran;
    for my $case (@refused) {
        my ( $token, @argv ) = @$case;
        my $name = "@argv";
        my $rv = $ran{$name} = _run_karr( $repo, @argv );
        isnt( $rv->{exit}, 0, "$name exits non-zero" );
        like( $rv->{stderr}, qr/\b\Q$token\E\b|usage/i,
            "$name: STDERR names the extra arg or the expected usage" );
        unlike( $rv->{stdout}, qr/Task 1\b/, "$name: no partial result on STDOUT" );
    }
    # #247: a positional behind an option is still counted, and it is a usage
    # error that names it.
    my $late = $ran{'archive 1 --json 99'};
    is( $late->{exit}, 2, 'archive 1 --json 99 exits 2' );
    like( $late->{stderr}, qr/unexpected extra argument: '99'/,
        'the trailing positional is named' );
    is( _status_of(1), 'todo',   'card 1 was not moved, archived or handed off' );
    is( _title_of(1),  'Task 1', 'card 1 was not edited (or deleted)' );
    isnt( _run_karr( $repo, 'show', 13 )->{exit}, 0, 'and no card was created' );
};

# ---------------------------------------------------- legitimate shapes, and
# options before (or around) the positionals (k13).

subtest 'show with no args (recent-task mode): stays green (GREEN pin)' => sub {
    my $rv = _run_karr( $repo, 'show' );
    is( $rv->{exit}, 0, 'bare show exits 0' ) or diag $rv->{stderr};
    my @headings = ( $rv->{stdout} =~ /^Task #\d+:/mg );
    is( scalar @headings, 1, 'shows one (the most recently updated) task' );
};

subtest 'archive --json ID: archives the task, valid JSON, exit 0 (ticket #13)' => sub {
    my $rv = _run_karr( $repo, 'archive', '--json', 2 );
    is( $rv->{exit}, 0, 'archive --json 2 exits 0' ) or diag $rv->{stderr};
    my $data = eval { decode_json( $rv->{stdout} ) };
    ok( $data, 'stdout is valid JSON' ) or diag "stdout was: $rv->{stdout}";
    if ($data) {
        is( $data->{id}, 2, 'JSON reports the id' );
        is( $data->{status}, 'archived', 'JSON reports status archived' );
    }
    is( _status_of(2), 'archived', 'the task is actually archived' );
};

subtest 'handoff --claim tester ID, and the --claim=tester form (ticket #13)' => sub {
    for my $case ( [ 3, '--claim', 'tester' ], [ 4, '--claim=tester' ] ) {
        my ( $id, @opt ) = @$case;
        my $rv = _run_karr( $repo, 'handoff', @opt, $id );
        is( $rv->{exit}, 0, "handoff @opt $id exits 0" ) or diag $rv->{stderr};
        is( _status_of($id), 'review', "task $id moved to review" );
        is( _claimed_of($id), 'tester', "task $id claimed by tester" );
    }
};

subtest 'edit --title Neu ID: title changed (ticket #13)' => sub {
    my $rv = _run_karr( $repo, 'edit', '--title', 'Neu', 5 );
    is( $rv->{exit}, 0, 'edit --title Neu 5 exits 0' ) or diag $rv->{stderr};
    is( _title_of(5), 'Neu', 'title changed to Neu' );
};

subtest 'move --claim tester ID in-progress: moved and claimed (ticket #13)' => sub {
    my $rv = _run_karr( $repo, 'move', '--claim', 'tester', 6, 'in-progress' );
    is( $rv->{exit}, 0, 'exits 0' ) or diag $rv->{stderr};
    is( _status_of(6), 'in-progress', 'task moved to in-progress' );
    is( _claimed_of(6), 'tester', 'task claimed by tester' );
};

subtest 'move ID --next --claim (id + relative flag, no status positional): stays green' => sub {
    my $rv = _run_karr( $repo, 'move', 7, '--next', '--claim', 'tester' );
    is( $rv->{exit}, 0, 'move 7 --next exits 0' ) or diag $rv->{stderr};
    is( _status_of(7), 'in-progress', 'task advanced to in-progress' );
};

subtest 'delete --yes ID: task deleted (ticket #13)' => sub {
    my $rv = _run_karr( $repo, 'delete', '--yes', 8 );
    is( $rv->{exit}, 0, 'delete --yes 8 exits 0' ) or diag $rv->{stderr};
    isnt( _run_karr( $repo, 'show', 8 )->{exit}, 0, 'task no longer exists' );
};

subtest 'create --title T works (GREEN pin)' => sub {
    my $rv = _run_karr( $repo, 'create', '--title', 'T' );
    is( $rv->{exit}, 0, 'create --title T exits 0' ) or diag $rv->{stderr};
    is( _title_of(13), 'T', 'task created with title T' );
};
}

#### from t/247-abbreviated-option-value.t ####
{
  package T247;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );

# Regression tests for karr board ticket #247.
#
# BUG: an abbreviated option that takes a value loses that value to the
#     positionals, and the resulting message blames the value:
#
#       karr edit 1 --unbl          -> Updated task 1        (boolean: fine)
#       karr edit 1 --prio=high     -> Updated task 1        (inline value: fine)
#       karr edit 1 --prio high     -> unexpected extra argument: 'high'  (2)
#       karr edit 1 --tit "Renamed" -> unexpected extra argument: 'Renamed' (2)
#
#     Exactly one shape is affected: an abbreviated option that consumes a
#     value, given in space form. The option itself parses -- an abbreviation
#     that did not would say "Unknown option" -- but
#     App::karr::Role::CliArgs matched the token against %{_options_data} by
#     its full name only, found nothing, and fell through to the branch that
#     treats an unrecognised dash token as non-consuming. The following token
#     was therefore counted as a positional, and check_positional_args named
#     it as the surplus one -- pointing the caller at their value while the
#     mistake sat in the abbreviation in front of it.
#
# WHERE ABBREVIATIONS ARE RESOLVED (probed before writing this file, because
#     the fix has to sit downstream of it rather than duplicate it):
#     MooX::Options::Role::_options_fix_argv rewrites a prefix that matches
#     exactly one option to that option's full name BEFORE Getopt::Long is
#     called; Getopt::Long sees only what MooX::Options could not resolve, and
#     is what reports "Option ti is ambiguous (timestamp, title)". Both engines
#     match on a plain, case-sensitive prefix (--PRIORITY is "Unknown option"
#     here, so ignore_case is off). Either way, an abbreviation that survives
#     option parsing resolved to exactly one option, and an ambiguous one exits
#     2 before execute() ever runs -- which is why CliArgs never has to pick a
#     winner and must not pre-empt the ambiguity path.
#
# Section (a) is RED on the pre-fix tree, section (b) is GREEN there and has to
# stay that way -- in particular the boolean abbreviation in front of a
# positional (`archive --jso 1`), which a fix that simply flipped the
# unrecognised-token default to "consuming" would break.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is( $rc, 0, "@cmd" );
}

# An isolated temp repo, never the developer's real board.
sub _fresh_setup_repo {
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );

    my $init = _run_karr( $repo, 'init', '--name', 'Abbreviated-Option Board' );
    is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

    return $repo;
}

# One board for the block (k402): the refused and reading calls leave it as it is.
my $SHARED_REPO;
sub _setup_repo {
    return $SHARED_REPO //= _fresh_setup_repo(@_);
}

sub _seed_tasks {
    my ( $repo, $n, %opts ) = @_;
    my $status = $opts{status} // 'todo';
    for my $i ( 1 .. $n ) {
        my $rv = _run_karr( $repo, 'create', '--title', "Task $i", '--status', $status );
        is( $rv->{exit}, 0, "seed task $i created" ) or diag $rv->{stderr};
    }
}

sub _field_of {
    my ( $repo, $id, $label ) = @_;
    my $rv = _run_karr( $repo, 'show', $id );
    return undef unless $rv->{exit} == 0;
    return $1 if $rv->{stdout} =~ /^\Q$label\E:\s+(.+?)\s*$/m;
    return undef;
}

sub _title_of    { my ( $r, $i ) = @_; my $rv = _run_karr( $r, 'show', $i );
                   return undef unless $rv->{exit} == 0;
                   return $1 if $rv->{stdout} =~ /^Task #\d+: (.+)$/m; return undef }
sub _status_of   { _field_of( @_[ 0, 1 ], 'Status' ) }
sub _priority_of { _field_of( @_[ 0, 1 ], 'Priority' ) }
sub _claimed_of  { _field_of( @_[ 0, 1 ], 'Claimed' ) }

# One board for the block (k402): a card per subtest.
_seed_tasks( _setup_repo(), 9 );

# --------------------------------------------------------- (a) RED, #247:
# an abbreviated option keeps the value it consumes, and the value never
# reaches the positionals.

subtest 'edit 1 --prio high: the exact ticket repro (RED, ticket #247)' => sub {
    my $repo = _setup_repo();

    my $rv = _run_karr( $repo, 'edit', 1, '--prio', 'high' );

    is( $rv->{exit}, 0, 'edit 1 --prio high exits 0' ) or diag $rv->{stderr};
    unlike( $rv->{stderr}, qr/unexpected extra argument/,
        'the value is never reported as a surplus positional' );
    is( _priority_of( $repo, 1 ), 'high', 'priority is high, as with --priority' );
};

subtest 'edit 1 --tit "Renamed": abbreviation with a text value (RED, ticket #247)' => sub {
    my $repo = _setup_repo();

    my $rv = _run_karr( $repo, 'edit', 2, '--tit', 'Renamed' );

    is( $rv->{exit}, 0, 'edit 1 --tit Renamed exits 0' ) or diag $rv->{stderr};
    is( _title_of( $repo, 2 ), 'Renamed', 'title is Renamed, as with --title' );
};

subtest 'edit --prio critical 1: abbreviation before the id (RED, ticket #247)' => sub {
    my $repo = _setup_repo();

    # The worst spelling of the bug: here the surplus positional the pre-fix
    # tree names is the id itself ("unexpected extra argument: '1'"), because
    # the swallowed value took the id's place in the count.
    my $rv = _run_karr( $repo, 'edit', '--prio', 'critical', 3 );

    is( $rv->{exit}, 0, 'edit --prio critical 1 exits 0' ) or diag $rv->{stderr};
    is( _priority_of( $repo, 3 ), 'critical', 'priority is critical' );
};

subtest 'move 1 --cla tester in-progress: abbreviation between positionals (RED, ticket #247)' => sub {
    my $repo = _setup_repo();

    my $rv = _run_karr( $repo, 'move', 4, '--cla', 'tester', 'in-progress' );

    is( $rv->{exit}, 0, 'move 1 --cla tester in-progress exits 0' ) or diag $rv->{stderr};
    is( _status_of( $repo, 4 ), 'in-progress', 'task 1 moved to in-progress' );
    is( _claimed_of( $repo, 4 ), 'tester', 'task 1 claimed by tester' );
};

subtest 'show --la 2: abbreviation whose value is a count (RED, ticket #247)' => sub {
    my $repo = _setup_repo();

    my $short = _run_karr( $repo, 'show', '--la', 2 );
    my $long  = _run_karr( $repo, 'show', '--last', 2 );

    is( $short->{exit}, 0, 'show --la 2 exits 0' ) or diag $short->{stderr};
    is( $short->{stdout}, $long->{stdout}, 'show --la 2 renders exactly what --last 2 renders' );

    my @headings = ( $short->{stdout} =~ /^Task #\d+:/mg );
    is( scalar @headings, 2,
        'two tasks are rendered -- the 2 was the value of --last, not an id positional' );
};

# The two below compose App::karr::Role::CliArgs directly rather than through
# App::karr::Role::BoardAccess, which is the other build shape in the
# distribution. get-refs is also the one that answers wrongly instead of
# refusing: it reads positional_args()[0] as the ref name without an arity
# check, so on the pre-fix tree the swallowed --dir value became the ref.

subtest 'skill check --ag claude-code: direct CliArgs consumer (RED, ticket #247)' => sub {
    my $repo = _setup_repo();

    my $short = _run_karr( $repo, 'skill', 'check', '--ag', 'claude-code' );
    my $long  = _run_karr( $repo, 'skill', 'check', '--agent', 'claude-code' );

    is( $short->{exit}, 0, 'skill check --ag claude-code exits 0' ) or diag $short->{stderr};
    is( $short->{stdout}, $long->{stdout}, '--ag reports exactly what --agent reports' );
};

subtest 'get-refs --di . REF: wrong answer, not a refusal (RED, ticket #247)' => sub {
    my $repo = _setup_repo();

    my $set = _run_karr( $repo, 'set-refs', 'probe/ref', 'hello' );
    is( $set->{exit}, 0, 'set-refs probe/ref hello exits 0' ) or diag $set->{stderr};

    my $rv = _run_karr( $repo, 'get-refs', '--di', '.', 'probe/ref' );

    is( $rv->{exit}, 0, 'get-refs --di . probe/ref exits 0' ) or diag $rv->{stderr};
    is( $rv->{stdout}, "hello\n", 'stdout is the payload, not an error about the ref name' );
};

# ---------------------------------------------------- (b) GREEN pins, #247:
# everything that already worked has to keep working, byte for byte where the
# ticket names the wording.

subtest 'edit 1 --unbl: a boolean abbreviation still consumes nothing (GREEN pin)' => sub {
    my $repo = _setup_repo();

    my $blocked = _run_karr( $repo, 'edit', 5, '--block', 'waiting' );
    is( $blocked->{exit}, 0, 'edit 1 --block waiting exits 0' ) or diag $blocked->{stderr};

    my $rv = _run_karr( $repo, 'edit', 5, '--unbl' );

    is( $rv->{exit}, 0, 'edit 1 --unbl exits 0' ) or diag $rv->{stderr};
    unlike( _run_karr( $repo, 'show', 5 )->{stdout}, qr/^Blocked:/m,
        'task 1 is no longer blocked' );
};

subtest 'archive --jso 1: a boolean abbreviation must not eat the positional (GREEN pin)' => sub {
    my $repo = _setup_repo();

    my $rv = _run_karr( $repo, 'archive', '--jso', 6 );

    is( $rv->{exit}, 0, 'archive --jso 1 exits 0' ) or diag $rv->{stderr};

    my $data = eval { decode_json( $rv->{stdout} ) };
    ok( $data, 'stdout is valid JSON -- --jso was honoured as --json' )
        or diag "stdout was: $rv->{stdout}";
    is( $data->{id}, 6, 'JSON reports the id' ) if $data;

    is( _status_of( $repo, 6 ), 'archived', 'task 1 is archived -- the id survived --jso' );
};

subtest 'edit 1 --prio=high: the inline-value form is unchanged (GREEN pin)' => sub {
    my $repo = _setup_repo();

    my $rv = _run_karr( $repo, 'edit', 7, '--prio=high' );

    is( $rv->{exit}, 0, 'edit 1 --prio=high exits 0' ) or diag $rv->{stderr};
    is( _priority_of( $repo, 7 ), 'high', 'priority is high' );
};

subtest 'edit 1 --ti X: the ambiguity path stays Getopt::Long\'s (GREEN pin)' => sub {
    my $repo = _setup_repo();

    # --timestamp (ticket #238) made --ti ambiguous with --title. That message
    # comes from Getopt::Long, before execute() runs at all, and the fix must
    # not pre-empt it with a guess of its own.
    my $rv = _run_karr( $repo, 'edit', 8, '--ti', 'X' );

    is( $rv->{exit}, 2, 'edit 1 --ti X exits 2' );
    like( $rv->{stderr}, qr/Option ti is ambiguous \(timestamp, title\)/,
        'the ambiguity is still reported verbatim by Getopt::Long' );
    is( _title_of( $repo, 8 ), 'Task 8', 'nothing was written' );
};

subtest 'edit 1 99 --prio high: surplus positionals still rejected, and only they are named (RED+GREEN, ticket #247)' => sub {
    my $repo = _setup_repo();

    my $rv = _run_karr( $repo, 'edit', 8, 99, '--prio', 'high' );

    is( $rv->{exit}, 2, 'edit 1 99 --prio high exits 2' );
    like( $rv->{stderr}, qr/unexpected extra argument: '99'/,
        'the message names the surplus id' );
    unlike( $rv->{stderr}, qr/'high'/,
        'the message no longer accuses the option value as well' );
    is( _priority_of( $repo, 8 ), 'medium', 'nothing was written' );
};

subtest 'value-carrying short and long forms are unchanged (GREEN pin)' => sub {
    my $repo = _setup_repo();

    my $short = _run_karr( $repo, 'edit', 9, '-a', 'from the short form' );
    is( $short->{exit}, 0, 'edit 1 -a TEXT exits 0' ) or diag $short->{stderr};

    my $abbrev = _run_karr( $repo, 'edit', 9, '--appen', 'from the abbreviation' );
    is( $abbrev->{exit}, 0, 'edit 1 --appen TEXT exits 0' ) or diag $abbrev->{stderr};

    my $show = _run_karr( $repo, 'show', 9 );
    like( $show->{stdout}, qr/from the short form/,   'the -a text is in the body' );
    like( $show->{stdout}, qr/from the abbreviation/, 'the --appen text is in the body' );
};
}

#### from t/243-empty-argument.t ####
{
  package T243;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

# Regression for karr board ticket #243:
#   IDS=""; karr move "$IDS" todo  ->  "Task todo not found", exit 1.
#
#   At the time MooX::Cmd dropped empty arguments before any karr code ran, so
#   `todo` was read as the id. MooX::Cmd 1.002 hands them on as given (k383).
#   karr still refuses them in the dispatch path, before any command sees them,
#   because an empty argument is almost always an unset shell variable: the
#   caller is pointed at their variable rather than at a card.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _fresh_setup_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0                                     or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0         or die 'git config';

    my $init = _run_karr( $repo, 'init', '--name', 'Empty Argument Board' );
    is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

    for my $title ( 'First card', 'Second card' ) {
        my $create = _run_karr( $repo, 'create', '--title', $title, '--status', 'todo' );
        is( $create->{exit}, 0, "seed card '$title' created" ) or diag $create->{stderr};
    }

    return $repo;
}

# One board for the block (k402): the refused and reading calls leave it as it is.
my $SHARED_REPO;
sub _setup_repo {
    return $SHARED_REPO //= _fresh_setup_repo(@_);
}

# The ticket's own reproduction. The old answer named a card ("Task todo not
# found"); the new one has to name the argument, because the mistake is in the
# caller's variable and nowhere near the board.
subtest 'move "" todo names the empty argument, not a card called todo (#243)' => sub {
    my $repo = _setup_repo();

    my $rv = _run_karr( $repo, 'move', '', 'todo' );

    is( $rv->{exit}, 2, 'exit 2 -- a usage error, not a runtime failure (ADR 0002)' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/argument 2 is empty/,
        '...saying which argument was empty' );
    like( $rv->{stderr}, qr/\Qkarr move '' todo\E/,
        '...showing the command line with the empty slot visible' );
    like( $rv->{stderr}, qr/variable/,
        '...pointing the caller at their shell variable' );
    like( $rv->{stderr}, qr/karr\s+does\s+not\s+accept\s+an\s+empty\s+argument/,
        '...saying that an empty argument is not accepted' );
    unlike( $rv->{stderr}, qr/dropped|moves\s+one\s+place/,
        '...and not claiming the argument was dropped or the rest moved' );
    unlike( $rv->{stderr}, qr/Task todo not found/,
        '...and never blaming a card named after the next argument' );
    is( $rv->{stdout}, '', 'nothing on stdout' );
};

# A trailing empty argument, with nothing after it, is refused the same way.
subtest 'a trailing empty argument is refused too (#243)' => sub {
    my $repo = _setup_repo();

    my $rv = _run_karr( $repo, 'move', '1', '' );

    is( $rv->{exit}, 2, 'exit 2' ) or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/argument 3 is empty/, 'the third argument is named' );
    unlike( $rv->{stderr}, qr/New status required/,
        'not the old message about a status that was in fact typed' );
};

# The worst case in the survey: `karr show ""`, if it gets through, prints a
# card nobody asked for and exits 0, so an agent reading `karr show "$ID"` gets
# a success code to go with it.
subtest 'show "" is refused instead of printing an arbitrary card (#243)' => sub {
    my $repo = _setup_repo();

    my $rv = _run_karr( $repo, 'show', '' );

    is( $rv->{exit}, 2, 'exit 2, not the old silent success' )
        or diag $rv->{stdout} . $rv->{stderr};
    is( $rv->{stdout}, '', 'no card is printed' );
    like( $rv->{stderr}, qr/argument 2 is empty/, 'the empty argument is named' );
};

# And the one that had a side effect: `karr skill ""` once fell through to the
# default action and installed skill files for every detected agent.
subtest 'skill "" is refused before it installs anything (#243)' => sub {
    my $repo = _setup_repo();

    my $rv = _run_karr( $repo, 'skill', '' );

    is( $rv->{exit}, 2, 'exit 2' ) or diag $rv->{stdout} . $rv->{stderr};
    ok( !path($repo)->child('.claude/skills')->exists,
        'and no skill was installed as a side effect' );
};

# In front of the command name too: `karr "" list` would otherwise run as plain
# `karr list`.
subtest 'an empty argument before the command name is refused (#243)' => sub {
    my $repo = _setup_repo();

    my $rv = _run_karr( $repo, '', 'list' );

    is( $rv->{exit}, 2, 'exit 2' ) or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/argument 1 is empty/, 'the first argument is named' );
    is( $rv->{stdout}, '', 'the task list is not printed' );
};

# Two empty variables are two mistakes, and the caller should learn about both
# rather than fix one and come back for the other.
subtest 'every empty argument is reported, not just the first (#243)' => sub {
    my $repo = _setup_repo();

    my $rv = _run_karr( $repo, 'move', '', '' );

    is( $rv->{exit}, 2, 'exit 2' ) or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/arguments 2, 3 are empty/, 'both positions are named' );
};

# The guard must be invisible to every invocation that has no empty argument,
# including the ones whose arguments contain spaces or look option-shaped.
subtest 'ordinary invocations are untouched (#243)' => sub {
    my $repo = _setup_repo();

    my $move = _run_karr( $repo, 'move', '1', 'in-progress', '--claim', 'test-agent' );
    is( $move->{exit}, 0, 'karr move 1 in-progress --claim test-agent still succeeds' )
        or diag $move->{stdout} . $move->{stderr};

    my $create = _run_karr( $repo, 'create', 'A title with spaces in it' );
    is( $create->{exit}, 0, 'a quoted multi-word title still succeeds' )
        or diag $create->{stdout} . $create->{stderr};

    my $escaped = _run_karr( $repo, 'create', '--', '--not-an-option' );
    is( $escaped->{exit}, 0, 'a -- escaped option-shaped title still succeeds' )
        or diag $escaped->{stdout} . $escaped->{stderr};

    my $list = _run_karr( $repo, 'list' );
    is( $list->{exit}, 0, 'karr list still succeeds' ) or diag $list->{stderr};
    like( $list->{stdout}, qr/A title with spaces in it/, 'and shows the card it created' );
};
}

#### from t/271-list-pick-filter-validation.t ####
{
  package T271;
  use Test::More;

use TestKarr qw( run_karr );
use Cwd qw( abs_path );
use File::Temp qw( tempdir );

# Regression tests for ticket #271 -- `list --status bogus` and
# `list --priority bogus` printed an empty list and exited 0, which reads as
# "no such work" when the truth is "no such status/priority". Every element of
# the comma-separated lists is now validated against the board's config before
# any filtering, and `pick --status` gets the same check (its --move already
# had one, ticket #54). ADR 0002 classifies an invalid option value as a usage
# error (2).

my $ROOT = abs_path('.');

sub _run_karr { return run_karr(@_) }

sub _git_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
    return $repo;
}

sub _fresh_board_with_tasks {
    my ($label) = @_;
    my $repo = _git_repo();
    is( _run_karr( $repo, 'init', '--name', "Board $label" )->{exit},
        0, "setup: karr init succeeds for board $label" );
    for my $title ( 'First task', 'Second task' ) {
        is( _run_karr( $repo, 'create', '--title', $title )->{exit},
            0, "setup: karr create '$title'" );
    }
    return $repo;
}

# One board for the block (k402): the refused and reading calls leave it as it is.
my $SHARED_REPO;
sub _board_with_tasks {
    return $SHARED_REPO //= _fresh_board_with_tasks(@_);
}

subtest 'list --status with an unknown element is a usage error' => sub {
    my $repo = _board_with_tasks('ListStatus');

    for my $bad ( 'bogus', 'bogus,todo', 'todo,bogus' ) {
        my $rv = _run_karr( $repo, 'list', '--status', $bad );
        is( $rv->{exit}, 2, "list --status $bad is a usage error (2), not an empty list" )
            or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
        is( $rv->{stdout}, '', "list --status $bad prints no list" );
        like( $rv->{stderr}, qr/invalid status "bogus"/,
            "list --status $bad names the offending value" );
        like( $rv->{stderr}, qr/valid: /,
            "list --status $bad lists the valid statuses" );
    }
};

subtest 'list --priority with an unknown element is a usage error' => sub {
    my $repo = _board_with_tasks('ListPriority');

    for my $bad ( 'bogus', 'bogus,high', 'high,bogus' ) {
        my $rv = _run_karr( $repo, 'list', '--priority', $bad );
        is( $rv->{exit}, 2, "list --priority $bad is a usage error (2), not an empty list" )
            or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
        is( $rv->{stdout}, '', "list --priority $bad prints no list" );
        like( $rv->{stderr}, qr/invalid priority "bogus"/,
            "list --priority $bad names the offending value" );
        like( $rv->{stderr}, qr/valid: /,
            "list --priority $bad lists the valid priorities" );
    }
};

subtest 'list --status archived is accepted even though it is not a column' => sub {
    # `archived` is a real status karr hardcodes (Config/ARCHIVED_STATUS), so a
    # --status filter may name it on any board. The board here has no archived
    # tasks, so the answer is an empty list with exit 0 -- the point is that it
    # is not a usage error.
    my $repo = _board_with_tasks('ListArchived');

    my $rv = _run_karr( $repo, 'list', '--status', 'archived' );
    is( $rv->{exit}, 0, 'list --status archived exits 0 (not a usage error)' )
        or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
};

subtest 'list --status with a valid value still works' => sub {
    my $repo = _board_with_tasks('ListValid');

    my $rv = _run_karr( $repo, 'list', '--status', 'backlog,todo' );
    is( $rv->{exit}, 0, 'list --status backlog,todo exits 0' )
        or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
    like( $rv->{stdout}, qr/First task/, 'list --status backlog,todo shows the tasks' );
};

subtest 'pick --status with an unknown element is a usage error' => sub {
    my $repo = _board_with_tasks('PickStatus');

    for my $bad ( 'bogus', 'bogus,todo' ) {
        my $rv = _run_karr( $repo, 'pick', '--claim', 'agent-fox', '--status', $bad );
        is( $rv->{exit}, 2,
            "pick --status $bad is a usage error (2), not \"No available tasks\"" )
            or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
        is( $rv->{stdout}, '', "pick --status $bad prints no pick" );
        like( $rv->{stderr}, qr/invalid status "bogus"/,
            "pick --status $bad names the offending value" );
    }
};

subtest 'pick --status archived is accepted' => sub {
    # Same rule as list: `archived` is a valid filter value. No archived task
    # exists, so the pick finds nothing and says so with exit 0 -- the point is
    # that it is not a usage error.
    my $repo = _board_with_tasks('PickArchived');

    my $rv = _run_karr( $repo, 'pick', '--claim', 'agent-fox', '--status', 'archived' );
    is( $rv->{exit}, 0, 'pick --status archived exits 0 (not a usage error)' )
        or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
    like( $rv->{stdout}, qr/No available tasks to pick\./,
        'pick --status archived finds nothing and says so' );
};
}

#### from t/264-working-command-frequent.t ####
{
  package T264;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

# Ticket k264: finish the working-command sweep k263 started, on the frequent
# commands it deliberately set aside. Two messages had the same disease as the
# rare ones -- they named an id or quoted the way out in prose, but never showed
# the line that would have worked:
#
#   1. "Task $id not found", shared by move, edit, delete, archive and handoff.
#      It is raised from App::karr::Role::TaskMutation/task_not_found now, one
#      spelling reached through update_task_guarded, delete_task_guarded and the
#      unguarded pre-reads in Cmd::Archive/Cmd::Delete -- so every one of the
#      five ends on `karr list --compact`. `show` (read-only) carries the same.
#   2. "Unknown command: $unknown", which quoted `karr --help` inside prose
#      where it could be a line to copy. The "Unknown command:" marker still
#      leads the first line (App::karr::Error::is_usage_error / bin/karr key the
#      exit code on it, ADR 0002), and the hint follows on its own last line.
#
# Every check is one of k263's three: the suggestion carries the REAL id, it is
# the last line (behind at most the batch summary), and the exit code is exactly
# what it was before.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _bare_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0                                     or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0         or die 'git config';
    return $repo;
}

sub _fresh_board_repo {
    my (@titles) = @_;
    my $repo = _bare_repo();
    my $init = _run_karr( $repo, 'init', '--name', 'Hint Board' );
    is( $init->{exit}, 0, 'setup: karr init' ) or diag $init->{stderr};
    for my $title (@titles) {
        my $rv = _run_karr( $repo, 'create', $title, '--status', 'todo' );
        is( $rv->{exit}, 0, "setup: created '$title'" ) or diag $rv->{stderr};
    }
    return $repo;
}

# One board for the block (k402): the refused and reading calls leave it as it is.
my $SHARED_REPO;
sub _board_repo {
    return $SHARED_REPO //= _fresh_board_repo(@_);
}

# The lines a caller actually sees, trailing blanks dropped.
sub _lines {
    my ($text) = @_;
    my @lines = split /\n/, $text;
    pop @lines while @lines && $lines[-1] !~ /\S/;
    return @lines;
}

# The suggestion is the last line, except that a batch command still owes its
# "N of M ids failed" summary after the per-id output -- which is exactly why
# k263's reproduction pipes through `tail -3` rather than `tail -1`.
sub _hint_is_last {
    my ( $text, $want, $name ) = @_;
    my @lines = _lines($text);
    my $at    = $lines[-1] =~ /\A\d+ of \d+ ids failed\z/ ? -2 : -1;
    is( $lines[$at], $want, $name )
        or diag "full output was:\n$text";
    return;
}

#### Point 1: the shared not-found, one spelling, ending in the way to look

# Every command on the mutation path, plus show, gets the same last line -- and
# it is the real id every time, never a placeholder.
subtest 'move/edit/delete/archive all end on `karr list --compact`' => sub {
    my $repo = _board_repo('a card');

    for my $argv ( [qw( move 999 todo )], [ 'edit', 999, '-a', 'note' ],
        [qw( delete 999 --yes )], [qw( archive 999 )] )
    {
        my $name = join ' ', 'karr', @$argv;
        my $rv   = _run_karr( $repo, @$argv );

        is( $rv->{exit}, 1, "$name: a missing id is a runtime failure (1), unchanged" )
            or diag $rv->{stdout} . $rv->{stderr};
        like( $rv->{stderr}, qr/^Task 999 not found on this board:$/m,
            "$name: the id the caller typed is named" );
        _hint_is_last( $rv->{stderr}, '  karr list --compact',
            "$name: the way to find the ids that exist is the last line" );
        unlike( $rv->{stderr}, qr/karr list ID/, "$name: no placeholder in the suggestion" );
    }
};

# handoff and show are single-id -- no batch summary trails the hint, so it is
# the very last line of the whole message.
subtest 'handoff and show carry the same last line, with nothing after it' => sub {
    my $repo = _board_repo('a card');

    my $name = _run_karr( $repo, 'agent-name' )->{stdout};
    chomp $name;

    my $handoff = _run_karr( $repo, 'handoff', 999, '--claim', $name );
    is( $handoff->{exit}, 1, 'handoff 999: missing id is a runtime failure (1)' )
        or diag $handoff->{stdout} . $handoff->{stderr};
    is( ( _lines( $handoff->{stderr} ) )[-1], '  karr list --compact',
        'handoff has no batch summary, so the hint is the very last line' );

    my $show = _run_karr( $repo, 'show', 999 );
    is( $show->{exit}, 1, 'show 999: missing id is a runtime failure (1)' )
        or diag $show->{stdout} . $show->{stderr};
    like( $show->{stderr}, qr/^Task 999 not found on this board:$/m, 'show names the id' );
    is( ( _lines( $show->{stderr} ) )[-1], '  karr list --compact',
        'and ends on the same working line' );
};

# The id in the suggestion is the one the caller typed, not one left over from a
# previous message. (task_not_found builds the line per call.)
subtest 'a different id gives a different message, but the same last line' => sub {
    my $repo = _board_repo('a card');

    my $rv = _run_karr( $repo, 'move', 12345, 'review' );
    like( $rv->{stderr}, qr/^Task 12345 not found on this board:$/m,
        'the id is 12345, not a placeholder or a leftover' );
    _hint_is_last( $rv->{stderr}, '  karr list --compact', 'suggestion last' );
};

# k264 rule two: the batch runner still reduces --json's `error` to one line and
# drops the colon that only introduced the (now absent) suggestion. The shell
# line never enters the payload.
subtest '--json keeps a one-line error and no suggestion in the payload' => sub {
    my $repo = _board_repo('a card');

    for my $argv ( [qw( move 999 todo --json )], [qw( delete 999 --yes --json )] ) {
        my $name = join ' ', 'karr', @$argv;
        my $rv   = _run_karr( $repo, @$argv );

        is( $rv->{exit}, 1, "$name: exit 1, unchanged" ) or diag $rv->{stderr};
        unlike( $rv->{stdout}, qr/karr list/, "$name: the shell line is not in the JSON" );
        like( $rv->{stdout},
            qr/\Q"error":"Task 999 not found on this board"\E/,
            "$name: the error field is one line, with no dangling colon" );
    }
};

# The not-found line survives the batch runner's first-line reduction: a `move`
# whose id is missing is cleaned through App::karr::Error/clean_error before it
# is warned, and the reduction used to keep the first line only. If it did not
# survive, the hint would be gone and only "Task 999 not found on this board:"
# would print -- with the colon dangling and nothing under it.
use App::karr::Error qw( clean_error command_hint );
subtest 'clean_error carries the not-found suggestion through the batch runner' => sub {
    my $msg = "Task 999 not found on this board:\n"
        . command_hint( 'list', '--compact' ) . "\n";
    is( clean_error($msg),
        "Task 999 not found on this board:\n  karr list --compact",
        'the sentence and the suggestion both survive the reduction' );
};

#### Point 2: Unknown command

subtest 'an unknown command keeps the marker first and the hint last' => sub {
    my $repo = _board_repo('a card');

    my $rv = _run_karr( $repo, 'wibble' );

    is( $rv->{exit}, 2, 'an unknown command is a usage error (2), unchanged (ADR 0002)' )
        or diag $rv->{stdout} . $rv->{stderr};
    # The marker bin/karr and is_usage_error classify on is still at the start of
    # the first line -- move it and the exit code silently drops to 1.
    like( $rv->{stderr}, qr/\AUnknown command: wibble$/m, 'the marker leads the first line' );
    is( ( _lines( $rv->{stderr} ) )[-1], '  karr --help',
        'the way out is a line to copy, and it is last' );
    is( $rv->{stdout}, '', 'nothing on stdout -- no board behind the refusal' );
    # The prose it replaced is gone.
    unlike( $rv->{stderr}, qr/Run 'karr --help'/, 'no prose way-out any more' );
};

use App::karr::Error qw( is_usage_error );
subtest 'the reworded Unknown command still classifies as a usage error' => sub {
    ok( is_usage_error("Unknown command: wibble\n  karr --help\n"),
        'the marker still leads, so is_usage_error keys on it -> exit 2' );
};
}

#### from t/46-global-dir-option.t ####
{
  package T46;
  use Test::More;

use TestShell ();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

# Regression tests for karr board ticket #14.
#
# BUG: the documented global --dir option is silently ignored by dispatched
#     subcommands. `karr --dir /path/to/B create "X"` (root form) writes into
#     the CWD's board instead of B's, with exit 0 and no diagnostic --
#     App::karr.pm documents "--dir overrides" board discovery and declares
#     `option dir => (...)` on the ROOT class, but MooX::Cmd dispatches to
#     App::karr::Cmd::* objects that never get that attribute, so
#     BoardDiscovery::_build_git_root's `$self->can('has_dir') && $self->has_dir`
#     check is always false on the dispatched Cmd and discovery falls back to
#     cwd. Cmd::Init/Backup/Restore/Destroy additionally hardcode
#     `Git->new(dir => '.')` outright, bypassing BoardDiscovery entirely. This
#     exact shape (root-form --dir silently targeting cwd) caused real
#     accidental writes to the maintainer's dogfood board during ticket #13,
#     remediated from dangling commits.
#
# DESIGN (recorded on ticket #14, `karr show 14`): both call shapes must work
#     or fail LOUDLY -- never silently fall back to cwd:
#       - `karr CMD --dir X`   (Cmd-level option)
#       - `karr --dir X CMD`   (root form; MooX::Cmd passes command_chain to
#          execute(), the Cmd adopts the root's dir)
#     Discovery starts at the given path and still walks up looking for a Git
#     repo (parity note below). Invalid --dir (nonexistent path, or an
#     existing directory that isn't a Git repo) must produce a clean,
#     non-zero-exit error and must NOT operate on the cwd board. init/backup
#     (and by extension restore/destroy) must honour --dir too.
#
# PARITY CHECK (../kanban-md/cmd/root.go, requested on this ticket before
#     writing coverage): kanban-md's --dir is a cobra PersistentFlag bound to
#     a single package-level var, so both "before" and "after" the subcommand
#     name are equivalent to cobra's parser -- there is no root-form/cmd-form
#     distinction there, which is *why* kanban-md never had this bug shape.
#     Its resolveDir() returns flagDir verbatim with NO walk-up when set
#     (internal/config.FindDir's walk-up only applies to the unset/cwd case).
#     karr's already-agreed design deliberately diverges here: --dir is a
#     Git-repo discovery seed, not a literal kanban-directory path, so karr's
#     walk-up applies even when --dir is given (see DESIGN above). This is a
#     recorded, intentional divergence, not an open question.
#
# None of this is implemented yet (no lib/ changes accompany this test).
# Every subtest below was hand-probed against the current tree (VERSION
# 0.304, pre-#14-fix) before writing assertions; the exact current behaviour
# is recorded per subtest. All of them assert the desired post-fix contract,
# so all are expected RED until #14 lands:
#
#   - Cmd-form (`CMD --dir X`) on list/show/backup/init: today MooX::Options
#     doesn't know a `dir` option on the dispatched Cmd class at all, so it
#     dies "Unknown option: dir" (exit 1) before touching any board -- an
#     accidental non-zero exit, but for the wrong reason and with the wrong
#     message, not a validated/clean --dir error.
#   - Root-form (`--dir X CMD`) on list/show/backup: today silently succeeds
#     (exit 0) against the CWD's board, never touching X at all -- the exact
#     incident shape.
#   - Root-form on init: today dies "Board already exists in refs/karr/"
#     (exit 255) because it hardcodes dir => '.' and finds the CWD's
#     pre-existing board -- again non-zero, but for the wrong reason, and it
#     never touches the target repo.
#   - Invalid --dir in root form: today silently succeeds (exit 0) against
#     the CWD board -- the most dangerous shape, explicitly called out in the
#     ticket as "never silently fall back".

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is( $rc, 0, "@cmd" );
}

# Raw dump of every ref under refs/karr/* for a repo, read directly via git
# (never through karr itself), so "board A is untouched" assertions don't
# depend on the very discovery/read path this ticket is about fixing.
sub _refs_dump {
    my ($repo) = @_;
    my @cmd = ( 'git', '-C', $repo, 'for-each-ref',
        '--format=%(refname) %(objectname)', 'refs/karr' );
    return TestShell::capture(@cmd);
}

# Fresh isolated git repo + karr board, deliberately WITHOUT a remote (so
# sync_before/sync_after retry loops can't interfere with or slow down these
# assertions), seeded with one task whose title embeds $label so board A's
# and board B's output are trivially distinguishable from each other no
# matter which board a given command actually landed on.
sub _setup_board {
    my ($label) = @_;
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );

    my @remotes = `git -C '$repo' remote`;
    is( scalar(@remotes), 0, "board $label repo has no remote configured" );

    my $init = _run_karr( $repo, 'init', '--name', "Board $label" );
    is( $init->{exit}, 0, "karr init succeeds for board $label" ) or diag $init->{stderr};

    my $create = _run_karr( $repo, 'create', "$label-Only Seed Task" );
    is( $create->{exit}, 0, "seed task created for board $label" ) or diag $create->{stderr};

    return $repo;
}

# ----------------------------------------------------------------- Setup: two
# independent boards, A and B, never sharing a repo. Every _run_karr() call
# below uses cwd => $A unless a subtest explicitly says otherwise, matching
# the ticket's "Prozess-cwd ist immer A" requirement. State on A accumulates
# across subtests further down (including the deliberate incident repro in
# subtest 3) -- this mirrors the real dogfood incident, and every assertion
# below distinguishes boards by title/content, never by task count, so
# accumulation doesn't invalidate later checks. Board B is asserted never to
# change except in the one subtest that legitimately targets it.

my $A = _setup_board('A');
my $B = _setup_board('B');

# ------------------------------------------------------------- (1) Cmd-form:
# `karr list --dir B --compact` from cwd A.

subtest 'list --dir B --compact (cmd-form) shows B tasks, not A (RED, ticket #14)' => sub {
    my $rv = _run_karr( $A, 'list', '--dir', $B, '--compact' );

    # Probed today: dies "Unknown option: dir" (exit 1) -- MooX::Options
    # doesn't know a Cmd-level `dir` option yet, so this never reaches any
    # board at all.
    is( $rv->{exit}, 0, 'list --dir B --compact exits 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/B-Only Seed Task/, 'stdout shows B\'s seed task' );
    unlike( $rv->{stdout}, qr/A-Only Seed Task/, 'stdout does NOT show A\'s seed task' );
};

# ------------------------------------------------------- (2) Root-form: this
# IS the incident shape.

subtest '--dir B list --compact (root-form) shows B tasks, not A (RED, ticket #14 -- the incident shape)' => sub {
    my $rv = _run_karr( $A, '--dir', $B, 'list', '--compact' );

    # Probed today: exit 0, silently prints A's own list ("#1 backlog
    # A-Only Seed Task") -- --dir is parsed at the root but never reaches
    # the dispatched Cmd::List object, so discovery falls back to cwd.
    is( $rv->{exit}, 0, '--dir B list --compact exits 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/B-Only Seed Task/, 'stdout shows B\'s seed task' );
    unlike( $rv->{stdout}, qr/A-Only Seed Task/, 'stdout does NOT show A\'s seed task' );
};

# ---------------------------------------------- (3) The exact incident case:
# `karr --dir B create "..."` from cwd A must create in B and leave A's refs
# byte-for-byte unchanged.

subtest '--dir B create "Neu" (root-form) from cwd A creates in B, A left untouched (RED, ticket #14 -- exact incident repro)' => sub {
    my $before_A = _refs_dump($A);

    my $rv = _run_karr( $A, '--dir', $B, 'create', 'Neu In B' );

    # Probed today: exit 0, "Created task 2: Neu In B" -- but the task lands
    # in A (board A now has an extra task #2), not B. This is the exact
    # accidental-write shape that polluted the real dogfood board.
    is( $rv->{exit}, 0, '--dir B create "Neu In B" exits 0' ) or diag $rv->{stderr};

    my $after_A = _refs_dump($A);
    is( $after_A, $before_A, "board A's refs/karr/* are byte-identical before/after -- no accidental write" );

    my $list_B = _run_karr( $B, 'list', '--compact' );
    is( $list_B->{exit}, 0, 'list on B exits 0' ) or diag $list_B->{stderr};
    like( $list_B->{stdout}, qr/Neu In B/, 'the new task actually landed in board B' );

    my $list_A = _run_karr( $A, 'list', '--compact' );
    is( $list_A->{exit}, 0, 'list on A exits 0' ) or diag $list_A->{stderr};
    unlike( $list_A->{stdout}, qr/Neu In B/, 'board A does NOT contain the task meant for B' );
};

# --------------------------------------------------------------- (4) Show
# with a title that is unmistakably B's, not A's.

subtest 'show --dir B 1 (cmd-form) shows B\'s task 1, not A\'s (RED, ticket #14)' => sub {
    my $rv = _run_karr( $A, 'show', '--dir', $B, 1 );

    # Probed today: dies "Unknown option: dir" (exit 1), same as list.
    is( $rv->{exit}, 0, 'show --dir B 1 exits 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/^Task #1: B-Only Seed Task$/m, 'shows B\'s task 1 by its distinguishing title' );
    unlike( $rv->{stdout}, qr/A-Only Seed Task/, 'does NOT show A\'s task' );
};

subtest '--dir B show 1 (root-form) shows B\'s task 1, not A\'s (RED, ticket #14)' => sub {
    my $rv = _run_karr( $A, '--dir', $B, 'show', 1 );

    # Probed today: exit 0, silently shows A's own task #1
    # ("Task #1: A-Only Seed Task").
    is( $rv->{exit}, 0, '--dir B show 1 exits 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/^Task #1: B-Only Seed Task$/m, 'shows B\'s task 1 by its distinguishing title' );
    unlike( $rv->{stdout}, qr/A-Only Seed Task/, 'does NOT show A\'s task' );
};

# --------------------------------------------------------------- (5) Init on
# a fresh, boardless repo via --dir, in both call shapes. A already has a
# board (from setup), so a correct fix must neither touch A nor complain
# about A's pre-existing board.

subtest 'init --dir C (cmd-form) creates the board in C, not A (RED, ticket #14)' => sub {
    my $C = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $C );
    _git_ok( 'git', '-C', $C, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $C, 'config', 'user.name', 'Test User' );

    my $before_A = _refs_dump($A);

    my $rv = _run_karr( $A, 'init', '--dir', $C, '--name', 'Board C' );

    # Probed today: dies "Unknown option: dir" (exit 1) -- Cmd::Init has no
    # `dir` option and never touches C at all.
    is( $rv->{exit}, 0, 'init --dir C exits 0' ) or diag $rv->{stderr};

    is( _refs_dump($A), $before_A, "board A's refs are unchanged by init --dir C" );

    my $c_refs = _refs_dump($C);
    like( $c_refs, qr{refs/karr/config}, 'refs/karr/config now exists in C' );
};

subtest '--dir C2 init (root-form) creates the board in C2, not A (RED, ticket #14)' => sub {
    my $C2 = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $C2 );
    _git_ok( 'git', '-C', $C2, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $C2, 'config', 'user.name', 'Test User' );

    my $before_A = _refs_dump($A);

    my $rv = _run_karr( $A, '--dir', $C2, 'init', '--name', 'Board C2' );

    # Probed today: dies "Board already exists in refs/karr/\n" (exit 255)
    # -- Cmd::Init hardcodes Git->new(dir => '.'), which resolves to A (the
    # CWD), which already has a board from setup. C2 is never touched.
    is( $rv->{exit}, 0, '--dir C2 init exits 0' ) or diag $rv->{stderr};

    is( _refs_dump($A), $before_A, "board A's refs are unchanged by --dir C2 init" );

    my $c2_refs = _refs_dump($C2);
    like( $c2_refs, qr{refs/karr/config}, 'refs/karr/config now exists in C2' );
};

# ------------------------------------------------------------- (6) Backup on
# B via --dir, in both call shapes.

subtest 'backup --dir B (cmd-form) snapshots B, not A (RED, ticket #14)' => sub {
    my $rv = _run_karr( $A, 'backup', '--dir', $B );

    # Probed today: dies "Unknown option: dir" (exit 1) -- Cmd::Backup has
    # no `dir` option.
    is( $rv->{exit}, 0, 'backup --dir B exits 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/name: Board B/, 'snapshot contains board B\'s name' );
    like( $rv->{stdout}, qr/B-Only Seed Task/, 'snapshot contains B\'s seed task' );
    unlike( $rv->{stdout}, qr/A-Only Seed Task/, 'snapshot does NOT contain A\'s seed task' );
};

subtest '--dir B backup (root-form) snapshots B, not A (RED, ticket #14)' => sub {
    my $rv = _run_karr( $A, '--dir', $B, 'backup' );

    # Probed today: exit 0, silently dumps A's own snapshot (name: Board A,
    # A-Only Seed Task, plus the "Neu In B" task accidentally created there
    # by an earlier probe) -- Cmd::Backup hardcodes dir => '.'.
    is( $rv->{exit}, 0, '--dir B backup exits 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/name: Board B/, 'snapshot contains board B\'s name' );
    like( $rv->{stdout}, qr/B-Only Seed Task/, 'snapshot contains B\'s seed task' );
    unlike( $rv->{stdout}, qr/A-Only Seed Task/, 'snapshot does NOT contain A\'s seed task' );
};

# ------------------------------------------------------------ (7) Invalid
# --dir must fail loudly and cleanly, never silently fall back to A. Uses
# fresh System::TMPDIR-rooted paths (never nested under A/B/the repo) so the
# walk-up-inclusive design (see PARITY CHECK above) can't accidentally climb
# into an unrelated real repository above them.

subtest 'list --dir /nonexistent (cmd-form): clean error, no fallback to A (RED, ticket #14)' => sub {
    my $bogus_parent = tempdir( CLEANUP => 1 );
    my $bogus = "$bogus_parent/does-not-exist";

    my $rv = _run_karr( $A, 'list', '--dir', $bogus, '--compact' );

    # Probed today: dies "Unknown option: dir" (exit 1) -- non-zero, but for
    # the wrong reason (option parsing, not path validation).
    isnt( $rv->{exit}, 0, 'list --dir /nonexistent exits non-zero' );
    like( $rv->{stderr}, qr/not a git repository/i, 'stderr gives a clean "not a git repository" diagnostic' );
    unlike( $rv->{stdout}, qr/A-Only Seed Task/, 'stdout shows nothing from board A' );
};

subtest '--dir /nonexistent list (root-form): clean error, no silent fallback to A (RED, ticket #14)' => sub {
    my $bogus_parent = tempdir( CLEANUP => 1 );
    my $bogus = "$bogus_parent/does-not-exist";

    my $rv = _run_karr( $A, '--dir', $bogus, 'list', '--compact' );

    # Probed today: exit 0, silently prints A's own list -- the dangerous
    # silent-fallback shape the ticket explicitly forbids.
    isnt( $rv->{exit}, 0, '--dir /nonexistent list exits non-zero' );
    like( $rv->{stderr}, qr/not a git repository/i, 'stderr gives a clean "not a git repository" diagnostic' );
    unlike( $rv->{stdout}, qr/A-Only Seed Task/, 'stdout shows nothing from board A' );
};

subtest '--dir <existing, non-git dir> list (root-form): clean error, no silent fallback to A (RED, ticket #14)' => sub {
    my $no_git = tempdir( CLEANUP => 1 );    # exists, deliberately never git-inited

    my $rv = _run_karr( $A, '--dir', $no_git, 'list', '--compact' );

    # Probed today: exit 0, silently prints A's own list -- same dangerous
    # silent-fallback shape as the nonexistent-path case above.
    isnt( $rv->{exit}, 0, '--dir <non-git dir> list exits non-zero' );
    like( $rv->{stderr}, qr/not a git repository/i, 'stderr gives a clean "not a git repository" diagnostic' );
    unlike( $rv->{stdout}, qr/A-Only Seed Task/, 'stdout shows nothing from board A' );
};

# ------------------------------------------------------------- ticket #15:
# bare `karr --dir PATH` (root-form, NO subcommand, space-separated value)
# dies "Unknown command: PATH" (exit 2) instead of rendering that board.
#
# ROOT CAUSE: the unknown-command guard in App::karr::execute (added for
# ticket #5, see the k264 part above) does a raw
# `grep { !/^-/ } @$args_ref` over the leftover argv MooX::Cmd hands to
# execute() when nothing dispatched. That grep cannot tell a genuine leftover
# bare word (an actual unknown subcommand) apart from the already-parsed
# --dir value MooX::Cmd echoes back as a bare token in space form -- so
# `karr --dir /path/to/B` trips the guard on "/path/to/B" itself, even though
# --dir was successfully parsed and nothing is actually unrecognised.
# `karr --dir=/path/to/B` (equals form) never echoes a bare token, so it
# already works and must not regress.
#
# The fix (not part of this test -- lib/ changes are the karr-worker's job)
# is to run the guard's leftover-argv check through
# $self->positional_args($args_ref) (the same option-aware extractor from
# ticket #13, usable here because ticket #14 registered `dir` with
# `format => 's'` in App::karr's own _options_data via
# Role::BoardDiscovery) instead of the raw grep, so an option's own value
# token is correctly skipped rather than misread as a positional.
#
# Reuses boards A and B from the ticket #14 setup above; cwd is always A,
# per this file's established convention, and boards are told apart by
# their seeded task titles/board names, never by task count (state on both
# accumulates across this whole file).

subtest '--dir B (root-form, no subcommand, space form): renders board B, not "Unknown command" (RED, ticket #15)' => sub {
    my $rv = _run_karr( $A, '--dir', $B );

    # Probed today: exit 2, stderr "Unknown command: $B" -- the space-form
    # --dir value gets misread as an unknown bare subcommand by the guard's
    # raw grep, so the board is never rendered at all.
    is( $rv->{exit}, 0, '--dir B (space form, no subcommand) exits 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/^# Board B$/m, 'stdout renders board B\'s own name/header' );
    like( $rv->{stdout}, qr/B-Only Seed Task/, 'stdout shows B\'s seed task' );
    unlike( $rv->{stdout}, qr/A-Only Seed Task/, 'stdout does NOT show A\'s seed task' );
};

subtest '--dir=B (root-form, no subcommand, equals form): renders board B (GREEN pin, must survive the #15 fix)' => sub {
    my $rv = _run_karr( $A, "--dir=$B" );

    is( $rv->{exit}, 0, '--dir=B (equals form, no subcommand) exits 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/^# Board B$/m, 'stdout renders board B\'s own name/header' );
    like( $rv->{stdout}, qr/B-Only Seed Task/, 'stdout shows B\'s seed task' );
    unlike( $rv->{stdout}, qr/A-Only Seed Task/, 'stdout does NOT show A\'s seed task' );
};

subtest '--dir B definitiv-kein-kommando (root-form + a real unknown subcommand): names the unknown command, not the --dir path (RED, ticket #15)' => sub {
    my $rv = _run_karr( $A, '--dir', $B, 'definitiv-kein-kommando' );

    # Probed today: exit 2, stderr "Unknown command: $B" -- the raw grep
    # picks up the --dir value as the "unknown" token (it's the first
    # non-dash word in the leftover argv) before it ever reaches the actual
    # unrecognised subcommand, so the diagnostic misnames the -dir path
    # instead of the real offending word.
    isnt( $rv->{exit}, 0, '--dir B definitiv-kein-kommando exits non-zero' );
    like( $rv->{stderr}, qr/\Qdefinitiv-kein-kommando\E/,
        'stderr names the actual unrecognised subcommand' );
    unlike( $rv->{stderr}, qr/\Q$B\E/,
        'stderr does NOT name the --dir path instead (RED today)' );
};
}

#### from t/view-alias.t ####
{
  package TViewAlias;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

# `view` is a registered alias for the `show` command (same mechanism as
# set-refs/get-refs/agent-name in %COMMAND_ALIASES). `karr view ID` must
# dispatch to App::karr::Cmd::Show and produce byte-identical output to
# `karr show ID`, across the show forms (plain, --json, --compact). The help
# listing is checked in t/131.

sub _run_karr { return run_karr(@_) }

sub _git_ok {
  my (@cmd) = @_;
  my $rc = system(@cmd);
  is( $rc, 0, "@cmd" );
}

sub _fresh_setup_repo {
  my $repo = tempdir( CLEANUP => 1 );
  _git_ok( 'git', 'init', '-q', $repo );
  _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  _git_ok( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );

  my $init = _run_karr( $repo, 'init', '--name', 'View Alias Board' );
  is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

  my $create = _run_karr( $repo, 'create', 'Distinctive View Task', '--priority', 'high' );
  is( $create->{exit}, 0, 'seed task created' ) or diag $create->{stderr};

  return $repo;
}

# One board for the block (k402): the refused and reading calls leave it as it is.
my $SHARED_REPO;
sub _setup_repo {
    return $SHARED_REPO //= _fresh_setup_repo(@_);
}

subtest 'karr view ID matches karr show ID (plain)' => sub {
  my $repo = _setup_repo();

  my $show = _run_karr( $repo, 'show', '1' );
  my $view = _run_karr( $repo, 'view', '1' );

  is( $view->{exit}, 0, 'karr view exits 0' ) or diag $view->{stderr};
  is( $view->{exit}, $show->{exit}, 'view and show share the same exit code' );
  is( $view->{stdout}, $show->{stdout}, 'view stdout is identical to show stdout' );
  like( $view->{stdout}, qr/Distinctive View Task/,
    'view dispatches to Show (task detail, not the board summary)' );
};

subtest 'karr view ID --json matches karr show ID --json' => sub {
  my $repo = _setup_repo();

  my $show = _run_karr( $repo, 'show', '1', '--json' );
  my $view = _run_karr( $repo, 'view', '1', '--json' );

  is( $view->{exit}, 0, 'karr view --json exits 0' ) or diag $view->{stderr};
  is( $view->{stdout}, $show->{stdout}, 'view --json stdout is identical to show --json' );
};

subtest 'karr view ID --compact matches karr show ID --compact' => sub {
  my $repo = _setup_repo();

  my $show = _run_karr( $repo, 'show', '1', '--compact' );
  my $view = _run_karr( $repo, 'view', '1', '--compact' );

  is( $view->{exit}, 0, 'karr view --compact exits 0' ) or diag $view->{stderr};
  is( $view->{stdout}, $show->{stdout}, 'view --compact stdout is identical to show --compact' );
};
}

#### from t/49-config-skill-options-first.t ####
{
  package T49Skill;
  use Test::More;

# Regression tests for karr board ticket #17.
#
# BUG: `karr config` and `karr skill` read their action/key/value straight from
#     raw argv ($args_ref->[0]/[1]/[2]). MooX::Options runs with protect_argv,
#     so an option flag keeps its original position in argv; a flag placed
#     before the action makes $args_ref->[0] the flag, not the action:
#         karr config --json show   -> "Unknown action: --json"
#         karr skill  --json check  -> "Unknown action: --json"
#     even though the action-first forms (`config show --json`) work. Same class
#     as the already-fixed #13, whose option-aware extractor now lives in
#     App::karr::Role::CliArgs.
#
# FIX: both commands read positionals through positional_args (option-aware) and
#     enforce arity via check_positional_args. Config keeps action-dependent
#     arity (show=1, get KEY=2, set KEY VALUE=3); skill takes exactly one
#     positional (the action). `skill --agent NAME check` needs the real parser
#     because --agent (format=s) swallows its value -- a naive dash-filter would
#     read the agent value as the action.
#
# These subtests drive the real bin/karr via a subprocess, so they exercise the
# actual MooX::Cmd protect_argv argv echo that causes the bug (same harness as
# the #11/#13 regressions at the top of this file). RED before the fix: every
# "options-first" subtest died with "Unknown action: --<flag>"; the surplus-arg
# subtests did not reject (config) / had no arity guard (skill).
#
# JSON equality is checked against the *decoded* structure, not raw bytes:
# print_json is not canonical, so two separate processes can emit the same
# config with different hash key order.

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );

sub _run_karr { return run_karr(@_) }

# ------------------------------------------------------------------- skill ---
# skill needs no board (composes Output + CliArgs, never touches git/store), so
# a plain temp dir is enough.

subtest 'skill --json check: flag before action parses action=check (RED, #17)' => sub {
    my $dir = tempdir( CLEANUP => 1 );

    my $rv = _run_karr( $dir, 'skill', '--json', 'check' );

    is( $rv->{exit}, 0, 'exit 0 (all agents not installed, nothing outdated)' )
        or diag $rv->{stderr};
    unlike( $rv->{stderr}, qr/Unknown action/, 'no "Unknown action: --json" error' );

    my $data = eval { decode_json( $rv->{stdout} ) };
    ok( $data, 'stdout is valid JSON' )
        or diag "stdout: $rv->{stdout}\nstderr: $rv->{stderr}";
    is( ref $data, 'ARRAY', 'check --json prints a JSON array of agent statuses' );
};

subtest 'skill --agent claude-code check: --agent swallows its value, action=check (RED, #17)' => sub {
    my $dir = tempdir( CLEANUP => 1 );

    my $rv = _run_karr( $dir, 'skill', '--agent', 'claude-code', 'check' );

    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
    unlike( $rv->{stderr}, qr/Unknown action/,
        'action parsed as check, not the swallowed value "--agent"' );
    like( $rv->{stdout}, qr/claude-code/,
        'the claude-code agent was checked (its name was consumed as --agent value)' );
    unlike( $rv->{stdout}, qr/\bcodex\b/,
        'only the requested agent was checked -- proof --agent took claude-code, not "check"' );
};

subtest 'skill check extra: surplus positional rejected (arity 1) (#17)' => sub {
    my $dir = tempdir( CLEANUP => 1 );

    my $rv = _run_karr( $dir, 'skill', 'check', 'extra' );

    isnt( $rv->{exit}, 0, 'exits non-zero' );
    like( $rv->{stderr}, qr/\bextra\b|usage/i, 'STDERR names the extra arg or the usage' );
};
}

done_testing;
