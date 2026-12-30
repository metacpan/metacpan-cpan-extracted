#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use lib 't/lib';
# A t/lib helper before any App::karr module (k402): the guard and the
# retry-pause override only reach code compiled after them.
use TestGit ();

# CLI errors, help pages and exit codes, karr and karr-foundation.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV as it found it.

# =========================================================================
# 263-error-shows-working-command.t
# =========================================================================
{
    package K402::T263;
    use Test::More;
    local %ENV = %ENV;

SKIP: {
    skip 'git too old (need >= 2.4 for karr)', 1 if !TestGit::git_at_least( 2, 4 );

use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestKarr qw( run_karr run_karr_subproc run_foundation );
use File::Temp qw( tempdir );
use Cwd qw( abs_path );
use Path::Tiny qw( path );

use App::karr::Git;
use App::karr::Task;
use App::karr::Error qw( clean_error command_hint );

# Ticket k263: every error about a missing or malformed option prints the
# invocation that would have worked, built from the words the caller actually
# typed, and prints it LAST.
#
# The case that prompted it -- an agent spending four calls on one move:
#
#   karr move 79 in-progress          -> "Status 'in-progress' requires --claim"
#   karr move 79 in-progress --claim  -> "Option claim requires an argument" + usage
#   karr move --help | head -30       -> read the usage
#   karr move 79 in-progress --claim main-agent
#
# Two faults, and this file pins both closed. The wording named the option but
# not that a value follows it, which is what provoked the second call. And the
# answer, when it finally appeared, sat high up inside a 15-line usage block
# while the agent was reading through `tail -3` -- so placement is asserted as
# hard as content here. Every check below is one of:
#
#   (a) the suggestion carries the REAL id and the REAL status, never a
#       placeholder id;
#   (b) it is the last line of the error (behind, at most, the batch summary --
#       the ticket's own reproduction is `2>&1 | tail -3`);
#   (c) the exit code is exactly what it was before (ADR 0002 is untouched).
#
# Scope is the six commands an agent meets rarely: move, handoff, needs,
# import, materialize, repair. list/show/create/edit stay as they are except
# where App::karr::Role::TaskMutation pulls edit in.

my $ROOT = abs_path('.');

# In-process runner (t/lib/TestKarr.pm), same return shape as a bin/karr child:
# nothing asserted through it is a property of the process itself (k402).
# --usage and the warning probe use run_karr_subproc instead: the former fails
# in-process, the latter injects a module through PERL5OPT.
sub _run_karr { return run_karr(@_) }

sub _bare_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0                                     or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0         or die 'git config';
    return $repo;
}

sub _board_repo {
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

# One board for the subtests whose commands are all refused, and so write
# nothing: two todo cards (k402).
my $SHARED;
sub _refusing_repo { return $SHARED //= _board_repo( 'a card', 'a second card' ) }

# The lines a caller actually sees, trailing blanks dropped, so "last line"
# means the last line with anything on it.
sub _lines {
    my ($text) = @_;
    my @lines = split /\n/, $text;
    pop @lines while @lines && $lines[-1] !~ /\S/;
    return @lines;
}

# The suggestion is the last line, except that a batch command still owes its
# "N of M ids failed" summary after the per-id output. That is exactly why the
# ticket's reproduction pipes through `tail -3` rather than `tail -1`.
sub _hint_is_last {
    my ( $text, $want, $name ) = @_;
    my @lines = _lines($text);
    my $at    = $lines[-1] =~ /\A\d+ of \d+ ids failed\z/ ? -2 : -1;
    is( $lines[$at], $want, $name )
        or diag "full output was:\n$text";
    return;
}

#### The helper itself

subtest 'command_hint renders one copy-pasteable line' => sub {
    is( command_hint( 'move', 79, 'in-progress', '--claim', 'NAME' ),
        '  karr move 79 in-progress --claim NAME',
        'the words after karr, indented, no trailing newline' );

    is( command_hint( 'edit', 5, '--body', 'two words' ),
        q{  karr edit 5 --body 'two words'},
        'a token with whitespace is quoted, so the line can be pasted as it stands' );

    is( command_hint( 'edit', 5, '--body', "it's here" ),
        q{  karr edit 5 --body 'it'\\''s here'},
        'and a quote inside it closes, escapes and reopens' );

    is( command_hint( 'needs', undef, '--resolve' ), '  karr needs --resolve',
        'an undef token contributes nothing rather than the string "undef"' );
};

subtest 'clean_error keeps the suggestion, and keeps it last' => sub {
    # This is what makes the whole ticket work for `move`: every per-id failure
    # is reduced by clean_error before the batch runner prints it, and the old
    # reduction kept the first line only.
    my $msg = "Status 'in-progress' requires a claim:\n"
        . command_hint( 'move', 79, 'in-progress', '--claim', 'NAME' ) . "\n";
    is( clean_error($msg),
        "Status 'in-progress' requires a claim:\n  karr move 79 in-progress --claim NAME",
        'message and suggestion both survive' );

    my $two = "Nothing to import:\n" . command_hint('materialize') . "\n"
        . command_hint( 'delete', 'ID' ) . "\n";
    is( clean_error($two), "Nothing to import:\n  karr materialize\n  karr delete ID",
        'two suggestions keep their order' );

    # And the reduction it exists for is unchanged.
    is( clean_error("git noise\nmore noise\nyet more\n"), 'git noise',
        'backend chatter still collapses to its first line' );
    is( clean_error("boom at /some/Module.pm line 42.\n"), 'boom',
        'and a call site is still cut away' );
};

#### move -- the case from the ticket

subtest 'move into a require_claim status names the move that would have worked' => sub {
    my $repo = _board_repo('Something to move');

    my $rv = _run_karr( $repo, 'move', 1, 'in-progress' );

    is( $rv->{exit}, 1, 'exit 1, exactly as before (ADR 0002)' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr},
        qr/^Status 'in-progress' requires a claim, and KARR_CLAIM is unset:$/m,
        'the wording says a VALUE is wanted, not just that --claim exists (ADR 0005)' );
    like( $rv->{stderr}, qr/^  export KARR_CLAIM=\$\(karr agent-name\)/m,
        'and the once-per-session export is the other way named' );
    _hint_is_last( $rv->{stderr}, '  karr move 1 in-progress --claim NAME',
        'the immediate copy-paste fix is still the last line of the error' );

    # (a): the real id and the real status, not a placeholder or an example.
    unlike( $rv->{stderr}, qr/karr move ID/, 'no placeholder id in the suggestion' );
    unlike( $rv->{stderr}, qr/karr move \d+ STATUS/, 'no placeholder status either' );

    # The ticket's own reproduction, verbatim.
    my @tail3 = ( _lines( $rv->{stdout} . $rv->{stderr} ) )[ -3 .. -1 ];
    ok( ( grep { $_ eq '  karr move 1 in-progress --claim NAME' } @tail3 ),
        'and `2>&1 | tail -3` still holds it' )
        or diag join "\n", @tail3;

    # It really is the command that works.
    my $ok = _run_karr( $repo, 'move', 1, 'in-progress', '--claim', 'NAME' );
    is( $ok->{exit}, 0, 'running the suggested line succeeds' ) or diag $ok->{stderr};
};

subtest 'a second card gets its own id in the suggestion' => sub {
    my $repo = _refusing_repo();

    my $rv = _run_karr( $repo, 'move', 2, 'review' );
    is( $rv->{exit}, 1, 'exit 1' ) or diag $rv->{stderr};
    _hint_is_last( $rv->{stderr}, '  karr move 2 review --claim NAME',
        'the id and the status are the ones typed, not the ones from the last test' );
};

subtest 'move usage errors keep the marker first and the suggestion last' => sub {
    my $repo = _refusing_repo();

    # Nothing was typed that could be quoted back, so there is no suggestion:
    # `karr move ID STATUS` would only spell the "Usage:" line again in
    # placeholders, which is the generic example k263 forbids -- and the one
    # line an agent reading `tail -1` would be left holding.
    my $none = _run_karr( $repo, 'move' );
    is( $none->{exit}, 2, 'no id at all is still a usage error (2)' );
    like( $none->{stderr}, qr/\AUsage:/,
        'the marker bin/karr classifies on is still at the start of the first line' );
    unlike( $none->{stderr}, qr/^  karr /m,
        'no suggestion at all when none of it would be the caller\'s own words' )
        or diag $none->{stderr};
    is( ( _lines( $none->{stderr} ) )[-1], 'Usage: karr move ID[,ID,...] [STATUS]',
        'the Usage: line is itself the actionable line, and it is last' );

    # `karr move , todo` splits to an empty id list. The status IS known here,
    # so the suggestion quotes it back instead of printing a placeholder.
    my $comma = _run_karr( $repo, 'move', ',', 'todo' );
    is( $comma->{exit}, 2, 'an empty id list is still a usage error (2)' );
    like( $comma->{stderr}, qr/\AUsage:/, 'marker first' );
    _hint_is_last( $comma->{stderr}, '  karr move ID todo',
        'the status the caller typed survives into the suggestion' );
};

subtest 'move without a status names the card and the board vocabulary' => sub {
    my $repo = _refusing_repo();

    my $rv = _run_karr( $repo, 'move', 1 );
    is( $rv->{exit}, 1, 'exit 1, unchanged' ) or diag $rv->{stderr};
    like( $rv->{stderr}, qr/\QNew status required (valid: backlog, todo, in-progress, review, done, archived)\E/,
        'the placeholder in the suggestion is backed by the list of real values' );
    _hint_is_last( $rv->{stderr}, '  karr move 1 STATUS', 'suggestion last' );
};

subtest '--next and --prev at the ends of the board' => sub {
    my $repo = _board_repo('a card');

    is( _run_karr( $repo, 'move', 1, 'backlog' )->{exit}, 0, 'setup: park it at the first column' );
    my $prev = _run_karr( $repo, 'move', 1, '--prev' );
    is( $prev->{exit}, 1, 'exit 1' ) or diag $prev->{stderr};
    like( $prev->{stderr}, qr/\QTask 1 is already at the first status 'backlog'\E/,
        'the card and the column it is in are named' );
    _hint_is_last( $prev->{stderr}, '  karr move 1 STATUS', 'suggestion last' );

    is( _run_karr( $repo, 'move', 1, 'archived' )->{exit}, 0, 'setup: park it at the last column' );
    my $next = _run_karr( $repo, 'move', 1, '--next' );
    is( $next->{exit}, 1, 'exit 1' ) or diag $next->{stderr};
    like( $next->{stderr}, qr/\QTask 1 is already at the last status 'archived'\E/,
        'same on the other end' );
    _hint_is_last( $next->{stderr}, '  karr move 1 STATUS', 'suggestion last' );
};

subtest 'a card in a column the board does not configure' => sub {
    my $repo = _board_repo('a card');

    # No command can produce this state, which is the point: the card was
    # written by a board with a different status list, or by kanban-md.
    my $git  = App::karr::Git->new( dir => $repo );
    my $task = $git->load_task_ref(1);
    $task->status('nowhere');
    $git->save_task_ref($task);

    my $rv = _run_karr( $repo, 'move', 1, '--next' );
    is( $rv->{exit}, 1, 'exit 1' ) or diag $rv->{stderr};
    like( $rv->{stderr},
        qr/\QTask 1 is at 'nowhere', which this board does not configure (valid: backlog, todo, in-progress, review, done, archived)\E/,
        'the card, its column and the board vocabulary are all named' );
    _hint_is_last( $rv->{stderr}, '  karr move 1 STATUS',
        'and the explicit form is the way out' );
};

subtest '--json is untouched: one-line error, no suggestion in the payload' => sub {
    my $repo = _refusing_repo();

    my $rv = _run_karr( $repo, 'move', 1, 'in-progress', '--json' );
    is( $rv->{exit}, 1, 'exit 1' ) or diag $rv->{stderr};
    unlike( $rv->{stdout}, qr/karr move/, 'the shell line is not in the JSON' );
    like( $rv->{stdout},
        qr/\Q"error":"Status 'in-progress' requires a claim, and KARR_CLAIM is unset"\E/,
        'the error field is one line, with no dangling colon where the suggestion was cut' );
};

#### handoff

subtest 'handoff without an id carries no suggestion, having nothing to quote' => sub {
    my $repo = _refusing_repo();

    # --claim is required on this command, so MooX::Options answers a bare
    # `karr handoff` first; the id guard is reached with the claim in hand --
    # and the id is the only thing it could have quoted back. A suggestion here
    # could only be `karr handoff ID --claim NAME`, the "Usage:" line a second
    # time in placeholders, so this guard deliberately has none.
    my $rv = _run_karr( $repo, 'handoff', '--claim', 'agent-fox' );

    is( $rv->{exit}, 2, 'a missing positional is still a usage error (2)' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/\AUsage:/, 'marker first' );
    unlike( $rv->{stderr}, qr/^  karr /m, 'and no placeholder-only suggestion' )
        or diag $rv->{stderr};
    is( ( _lines( $rv->{stderr} ) )[-1],
        'Usage: karr handoff ID --claim NAME [--note TEXT] [--block REASON] [--release]',
        'the Usage: line is the actionable line, and it is last' );
};

#### needs

subtest 'needs --board keeps the board name the caller typed' => sub {
    my $repo = _refusing_repo();

    my $rv = _run_karr( $repo, 'needs', '--board', 'other-repo' );
    is( $rv->{exit}, 2, 'a bad option value is still a usage error (2)' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/\AUsage error: invalid --board "other-repo"/, 'marker first' );
    _hint_is_last( $rv->{stderr}, '  karr needs --board other-repo=PATH',
        'the name is salvaged and only PATH stays a placeholder' );

    # The half-typed form salvages the same name.
    my $half = _run_karr( $repo, 'needs', '--board', 'other-repo=' );
    is( $half->{exit}, 2, 'still 2' );
    _hint_is_last( $half->{stderr}, '  karr needs --board other-repo=PATH',
        'NAME= is the same mistake and gets the same answer' );

    # Nothing to salvage: the placeholder is the honest answer.
    my $empty = _run_karr( $repo, 'needs', '--board', '=/srv/x' );
    is( $empty->{exit}, 2, 'still 2' );
    _hint_is_last( $empty->{stderr}, '  karr needs --board NAME=PATH',
        'with no name typed, both halves stay placeholders' );
};

subtest 'needs for an id that is not on the board' => sub {
    my $repo = _refusing_repo();

    my $rv = _run_karr( $repo, 'needs', 99 );
    is( $rv->{exit}, 1, 'a missing card is a runtime failure (1), unchanged' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/\QTask 99 not found on this board\E/, 'the id is named' );
    _hint_is_last( $rv->{stderr}, '  karr list --compact',
        'and the way to find the ids that do exist is the last line' );
};

#### import

subtest 'import spells out --yes instead of asking for it' => sub {
    my $repo = _refusing_repo();

    my $rv = _run_karr( $repo, 'import', '.' );
    is( $rv->{exit}, 1, 'a refused destructive operation is still 1' )
        or diag $rv->{stdout} . $rv->{stderr};
    _hint_is_last( $rv->{stderr}, '  karr import . --yes',
        'the whole command, not "re-run with --yes"' );
};

subtest 'import with no file view offers the command that writes one' => sub {
    my $repo = _refusing_repo();

    my $rv = _run_karr( $repo, 'import', '.', '--yes' );
    is( $rv->{exit}, 1, 'exit 1' ) or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/\QNo materialized task view found\E/, 'says what is missing' );
    _hint_is_last( $rv->{stderr}, '  karr materialize .', 'suggestion last' );
};

subtest 'an empty file view offers both intents, in order' => sub {
    my $repo = _board_repo('a card');
    path($repo)->child('tasks')->mkpath;

    my $rv = _run_karr( $repo, 'import', '.', '--yes' );
    is( $rv->{exit}, 1, 'exit 1' ) or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/\Qthe file view is empty\E/, 'says what it found' );

    my @lines = _lines( $rv->{stderr} );
    is_deeply( [ @lines[ -2, -1 ] ], [ '  karr materialize .', '  karr delete ID' ],
        'refresh the view first, delete deliberately second -- both last' )
        or diag $rv->{stderr};
};

#### materialize and repair

# Five commands raise this, four off App::karr::BoardStore/has_board_refs and
# one through App::karr::Role::BoardDiscovery/require_board. They are asserted
# together and character for character: the first pass of k263 converted only
# materialize and repair, which left the same sentence spelled two ways
# depending on which command a caller happened to type -- worse than either
# wording on its own, and invisible to a test that checks one command at a time.
subtest 'every board-less repository gets the same message, word for word' => sub {
    my @argv = (
        [ 'backup' ],
        [ 'destroy', '--yes' ],
        [ 'materialize', '.' ],
        [ 'repair' ],
        [ 'create', 'a card' ],   # via require_board, not has_board_refs
    );

    # One repository for all five: each refuses and writes nothing.
    my $repo = _bare_repo();
    for my $argv (@argv) {
        my $name = join ' ', 'karr', @$argv;
        my $rv   = _run_karr( $repo, @$argv );

        is( $rv->{exit}, 1, "$name: a missing board is a runtime failure (1), unchanged" )
            or diag $rv->{stdout} . $rv->{stderr};
        is_deeply( [ _lines( $rv->{stderr} ) ],
            [ 'No karr board found:', '  karr init' ],
            "$name: the sentence, then the command, and nothing else" )
            or diag $rv->{stderr};
    }
};

subtest 'repair dry run ends on the command that applies it' => sub {
    my $repo = _board_repo('a card');

    # A bare-date `started` that precedes the card's own `created` is what the
    # clamp pass reports; without it the dry run has nothing to offer. `created`
    # is set at construction, so the card is rebuilt rather than edited.
    App::karr::Git->new( dir => $repo )->save_task_ref(
        do {
            my $t = App::karr::Task->new(
                id      => 1,
                title   => 'a card',
                status  => 'done',
                created => '2026-07-02T10:00:00Z',
                updated => '2026-07-09T18:00:00Z',
            );
            $t->started('2026-07-02');
            $t;
        } );

    my $rv = _run_karr( $repo, 'repair' );
    is( $rv->{exit}, 0, 'a dry run still exits 0' ) or diag $rv->{stderr};
    _hint_is_last( $rv->{stdout}, '  karr repair --yes',
        'the offer is a command, and it is the last thing printed' );
};

#### Part B: where the answer stands

# The ticket's second fault, and the one that is only about placement. The
# answer was always in the output -- it just sat above a fifteen-line usage
# block, and the agent that hit it was reading through `tail -3`:
#
#   $ karr move 1 in-progress --claim
#   Option claim requires an argument            <- the answer
#   USAGE: karr move ID[,ID,...] STATUS [--claim NAME] [--next|--prev]
#       --claim=String  Claim task for an agent  <- the second answer
#       ... thirteen more lines ...
#       --man           show the manual          <- all `tail -3` saw
#
# App::karr::Role::ExitCodes buffers STDERR for the length of new_with_options
# and puts the diagnostic back AFTER the block, with the invocation that would
# have worked under it. MooX::Options' wording is untouched: it only moves, and
# gains the colon that introduces the suggestion.
#
# Both writers are covered here, because they are two different mechanisms and
# only one of them is a warning: Getopt::Long warns "Option claim requires an
# argument" (move), while a `required => 1` option that was never given fails in
# the constructor and MooX::Options reports it with a bare `print STDERR`
# (handoff). "Unknown option" is the third shape, and the one that gets the
# reordering without a suggestion.

# Everything part B asserts about one invocation. $hint is undef where no
# suggestion is expected, and the diagnostic is then the last line itself.
sub _answer_is_last {
    my ( $rv, $diagnostic, $hint, $name ) = @_;

    is( $rv->{exit}, 2, "$name: an option-parse error is still a usage error (2)" )
        or diag $rv->{stdout} . $rv->{stderr};
    is( $rv->{stdout}, '', "$name: nothing of it reaches stdout" );

    # The USAGE: line, wherever the block starts -- the root's own help writes
    # it through Term::ANSIColor, so the marker is not at the start of the line
    # there the way it is for a subcommand.
    my @lines = _lines( $rv->{stderr} );
    my ($usage_at) = grep { $lines[$_] =~ /USAGE:/ } 0 .. $#lines;
    my $wanted = defined $hint ? $diagnostic . ':' : $diagnostic;
    my ($at)   = grep { $lines[$_] eq $wanted } 0 .. $#lines;

    ok( defined $usage_at, "$name: the usage block is still printed" )
        or diag $rv->{stderr};
    ok( defined $at, "$name: MooX::Options' own wording, unchanged: '$wanted'" )
        or diag $rv->{stderr};
    return unless defined $usage_at && defined $at;

    cmp_ok( $at, '>', $usage_at, "$name: the diagnostic stands AFTER the usage block" );
    is( $lines[-1], defined $hint ? $hint : $wanted,
        "$name: and the actionable line is the last line of all" )
        or diag $rv->{stderr};
    return;
}

subtest 'a missing option value answers under the block, not over it' => sub {
    my $repo = _board_repo('a card');

    my $rv = _run_karr( $repo, 'move', 1, 'in-progress', '--claim' );
    _answer_is_last( $rv, 'Option claim requires an argument',
        '  karr move 1 in-progress --claim NAME', 'move 1 in-progress --claim' );

    # NAME is not invented here: it is the word Move's own usage_string uses
    # for that value (`[--claim NAME]`), which is the word the require_claim
    # message quotes back two subtests up. One option, one placeholder, in
    # every message about it -- and a command that renames its placeholder
    # drags this line along with it.
    like( $rv->{stderr}, qr/^USAGE: karr move .*\Q[--claim NAME]\E/m,
        'the same word the usage block itself uses' );
    like( $rv->{stderr}, qr/\Q--claim NAME\E$/m,
        'and it stands where the value was missing, not at the end of the line' );

    # The ticket's own reproduction, verbatim.
    my @tail3 = ( _lines( $rv->{stdout} . $rv->{stderr} ) )[ -3 .. -1 ];
    ok( ( grep { $_ eq '  karr move 1 in-progress --claim NAME' } @tail3 ),
        '`2>&1 | tail -3` now holds the answer instead of the -h/--help/--man lines' )
        or diag join "\n", @tail3;

    # It really is the command that works.
    is( _run_karr( $repo, 'move', 1, 'in-progress', '--claim', 'NAME' )->{exit},
        0, 'running the suggested line succeeds' );
};

subtest 'handoff with neither --claim nor KARR_CLAIM names both ways out' => sub {
    my $repo = _board_repo('a card');

    # --claim was MooX::Options `required => 1` before ADR 0005 -- a constructor
    # error saying "claim is missing". Now KARR_CLAIM fills it when the flag is
    # omitted, and a handoff with neither is karr's own usage error (still
    # exit 2), naming both ways: the once-per-session export, and the immediate
    # --claim invocation last, for the agent reading `tail -1`.
    local $ENV{KARR_CLAIM};
    delete $ENV{KARR_CLAIM};

    my $rv = _run_karr( $repo, 'handoff', 1 );

    is( $rv->{exit}, 2, 'still a usage error (2), as the old required was' )
        or diag $rv->{stdout} . $rv->{stderr};
    is( $rv->{stdout}, '', 'nothing of it reaches stdout' );
    like( $rv->{stderr}, qr/needs a claim, and KARR_CLAIM is unset/,
        'the diagnostic names the empty environment' );
    like( $rv->{stderr}, qr/^  export KARR_CLAIM=\$\(karr agent-name\)/m,
        'the once-per-session export is named' );
    is( ( _lines( $rv->{stderr} ) )[-1], '  karr handoff 1 --claim NAME',
        'and the immediate --claim invocation is the last line' )
        or diag $rv->{stderr};

    is( _run_karr( $repo, 'handoff', 1, '--claim', 'NAME' )->{exit},
        0, 'running the suggested line succeeds' );
};

subtest 'an unknown option gets the reordering and no suggestion' => sub {
    my $repo = _refusing_repo();

    # The one k263 shape karr has no honest answer for. The other two are
    # missing a VALUE and the value is what gets filled in, so the caller's
    # intent survives whole; here the only line that would run is the caller's
    # own word deleted -- `karr move 1 todo`, a card being moved that nobody
    # asked to move, handed to an agent reading `tail -1`. So: the diagnostic
    # moves behind the block, and stops there. No suggestion, and therefore no
    # colon on it either. The names that DO exist are in the block above.
    my $rv = _run_karr( $repo, 'move', 1, 'todo', '--bogus' );
    _answer_is_last( $rv, 'Unknown option: bogus', undef, 'move 1 todo --bogus' );
    unlike( $rv->{stderr}, qr/^  karr /m, 'no command is offered in its place' )
        or diag $rv->{stderr};

    # Nothing ran: the card is still where it was.
    my $show = _run_karr( $repo, 'show', 1 );
    like( $show->{stdout}, qr/^Status:\s+todo$/m, 'and the card was not touched' );

    # The root command reaches none of this through Role::ExitCodes -- its own
    # _print_help override is what MooX::Options calls -- so it is asserted
    # separately, and answers the same way.
    # No `unlike qr/^  karr /` here: the root's help block ends in an EXAMPLES
    # list whose lines are indented invocations of exactly that shape. That the
    # diagnostic is the LAST line is the assertion that carries the meaning --
    # a suggestion would have to stand behind it.
    my $root = _run_karr( $repo, '--bogus' );
    _answer_is_last( $root, 'Unknown option: bogus', undef, 'karr --bogus' );
};

subtest 'the suggestion carries the spelling the caller typed' => sub {
    my $repo = _refusing_repo();

    # bin/karr rewrites --claimed-by to --claimed_by before MooX::Options sees
    # it (#256), and Getopt::Long reports the underscored name back. The
    # suggestion is built from the argv bin/karr recorded BEFORE that rewrite,
    # so it shows the dashes the caller actually typed.
    # CLAIMED_BY is the other half of the placeholder rule: List's usage_string
    # does not name --claimed-by at all, so there is no word to quote and the
    # option's own name upper-cased is the fallback.
    my $rv = _run_karr( $repo, 'list', '--json', '--claimed-by' );
    _answer_is_last( $rv, 'Option claimed_by requires an argument',
        '  karr list --json --claimed-by CLAIMED_BY', 'list --json --claimed-by' );

    # And where the usage_string DOES name one, it wins even for an option
    # reached by abbreviation: List writes `[--priority LIST]`.
    my $abbrev = _run_karr( $repo, 'list', '--prio' );
    _answer_is_last( $abbrev, 'Option priority requires an argument',
        '  karr list --prio LIST', 'list --prio' );
};

subtest 'no recorded argv, no suggestion -- and the diagnostic still moves' => sub {
    my $repo = _bare_repo();

    # karr-foundation records no argv (only bin/karr does), so there is nothing
    # to quote back and the suggestion is left out rather than invented. The
    # reordering is not conditional on it: the diagnostic goes last either way.
    my $rv = run_foundation( $repo, '--totally-bogus' );
    my ( $exit, $stderr_text ) = @$rv{qw( exit stderr )};

    is( $exit, 2, 'karr-foundation --totally-bogus still exits 2' ) or diag $stderr_text;
    my @lines = _lines($stderr_text);
    my ($usage_at) = grep { $lines[$_] =~ /\AUSAGE: karr-foundation / } 0 .. $#lines;
    my ($at)       = grep { $lines[$_] eq 'Unknown option: totally_bogus' } 0 .. $#lines;
    ok( defined $usage_at && defined $at, 'block and diagnostic are both there' )
        or diag $stderr_text;
    cmp_ok( $at, '>', $usage_at, 'the diagnostic still stands after the block' );
    is( $lines[-1], 'Unknown option: totally_bogus',
        'and with no suggestion to print it is itself the last line' )
        or diag $stderr_text;
    unlike( $stderr_text, qr/^  karr/m, 'nothing was guessed at' );
};

subtest 'a help request is untouched by any of it' => sub {
    my $repo = _board_repo('a card');

    # ADR 0002: -h/--help/--usage print to STDOUT and exit 0. They travel
    # through the very methods the reordering hooks, so they are pinned here
    # rather than assumed.
    for my $flag (qw( --help -h --usage )) {
        my $rv = $flag eq '--usage'
            ? run_karr_subproc( $repo, 'move', $flag )
            : run_karr( $repo, 'move', $flag );
        is( $rv->{exit}, 0, "karr move $flag exits 0" ) or diag $rv->{stderr};
        is( $rv->{stderr}, '', "karr move $flag writes nothing to stderr" );
        like( $rv->{stdout}, qr/\AUSAGE: karr move /,
            "karr move $flag prints the usage on stdout" );
        unlike( $rv->{stdout}, qr/^  karr /m,
            "karr move $flag is offered no suggestion" );
    }

    my $root = run_karr( $repo, '--help' );
    is( $root->{exit}, 0, 'karr --help exits 0' );
    is( $root->{stderr}, '', 'and writes nothing to stderr' );
};

# Ticket k263 rule two: buffering STDERR may not cost a single line of anything
# else. A warning raised while options are being parsed is still printed when
# the parse then succeeds, and a warning from a command body -- which is outside
# the buffered window entirely -- passes through untouched.
subtest 'nothing else on stderr is swallowed by the buffering' => sub {
    my $repo = _board_repo('a card');

    my $probe = tempdir( CLEANUP => 1 );
    path($probe)->child('KarrWarnProbe.pm')->spew_utf8( <<'PROBE' );
package KarrWarnProbe;
use strict;
use warnings;
use App::karr::Cmd::AgentName;

no warnings 'redefine';
my $parse = App::karr::Cmd::AgentName->can('parse_options');
*App::karr::Cmd::AgentName::parse_options = sub {
    warn "probe: raised while options were being parsed\n";
    return $parse->(@_);
};
my $execute = App::karr::Cmd::AgentName->can('execute');
*App::karr::Cmd::AgentName::execute = sub {
    warn "probe: raised from the command body\n";
    return $execute->(@_);
};
1;
PROBE

    # -I rather than PERL5LIB, which would replace the paths this perl was
    # started with rather than add to them.
    local $ENV{PERL5OPT} = join ' ', grep { defined && length } $ENV{PERL5OPT}, "-I$probe -MKarrWarnProbe";
    my $rv = run_karr_subproc( $repo, 'agent-name' );

    is( $rv->{exit}, 0, 'the run still succeeds' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/\A\S+\n\z/, 'and still prints one agent name' );
    is_deeply(
        [ _lines( $rv->{stderr} ) ],
        [ 'probe: raised while options were being parsed',
          'probe: raised from the command body' ],
        'both warnings arrive, unchanged and in the order they were raised' )
        or diag $rv->{stderr};
};
}
}

# =========================================================================
# 81-error-messages.t
# =========================================================================
{
    package K402::T81;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
use lib 't/lib';
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use Carp qw( croak );

use App::karr::Error qw( user_error clean_error );

# Ticket #77: user-facing errors leaked karr's own source locations, because
# Carp appends " at F<Some/Module.pm> line N." even when the message already
# ends in a newline, and because exceptions from underneath karr (Path::Tiny,
# libgit2, captured git stderr) carry the same suffix plus extra lines.
#
# Probed pre-fix, `karr skill install` into an unwritable directory (back when
# the one skill it installed was kanban-issues-karr-cli):
#
#   mkpath failed for .claude/skills/kanban-issues-karr-cli: Permission denied at
#   /.../lib/App/karr/Cmd/Skill.pm line 134.
#
# App::karr::Error is the single place that turns such an error into one clean
# line. This file pins the mechanism and its use in App::karr::Cmd::Skill; the
# rest of the sweep -- App::karr::Role::BoardDiscovery, the two sync failures in
# App::karr::Role::SyncLifecycle, App::karr::Foundation, its Runner, and the
# raw Path::Tiny errors from `karr restore` / `backup` / `init` / `context` --
# is pinned in t/120-error-message-sweep.t. App::karr::Git::_ref_error, which
# used to carry its own inline copy of the same reduction, now calls
# clean_error.

subtest 'croak really does ignore the trailing-newline convention' => sub {
    # The premise of the whole ticket. If this ever stops being true, the
    # mechanism below is solving a problem that no longer exists.
    eval { croak "already newline terminated\n" };
    like $@, qr/ at \S+ line \d+/,
        'croak appends a call site even to a newline-terminated message';

    eval { die "already newline terminated\n" };
    is $@, "already newline terminated\n",
        'die honours it, which is why user_error uses die';
};

subtest 'user_error raises exactly the message it was given' => sub {
    eval { user_error('Task 7 not found') };
    is $@, "Task 7 not found\n", 'one line, newline terminated, nothing appended';

    eval { user_error( 'Could not write ', '/some/path', ': ', 'Permission denied' ) };
    is $@, "Could not write /some/path: Permission denied\n", 'parts are concatenated';

    eval { user_error("trailing whitespace and newlines \n\n") };
    is $@, "trailing whitespace and newlines\n", 'trailing whitespace collapses to one newline';

    eval { user_error( 'defined', undef, ' parts only' ) };
    is $@, "defined parts only\n", 'undef parts are dropped';

    eval { user_error('anything') };
    unlike $@, qr/ at \S+ line \d+/, 'no file or line number anywhere in it';
    unlike $@, qr/\.pm/, 'no module path either';
};

subtest 'clean_error reduces an internal error to one line' => sub {
    is clean_error("boom at /some/where/Module.pm line 42.\n"), 'boom',
        'a die string loses its call site';

    is clean_error("boom at /some/where/Module.pm line 42.\n\t...propagated at x line 9.\n"),
        'boom', 'and everything Carp propagated after it';

    is clean_error("first line of git noise\nsecond line\nthird line\n"),
        'first line of git noise', 'a multi-line backend error keeps only its first line';

    is clean_error("no call site here"), 'no call site here', 'a clean message passes through';
    is clean_error(''),      'unknown error', 'an empty error still says something';
    is clean_error("  \n "), 'unknown error', 'so does a whitespace-only one';
};

{
    # Stand-in for a libgit2 exception, which carries its text in ->message.
    package KarrTestErrorObject;
    sub message { return "libgit2 style message at /somewhere/Git.pm line 7.\n" }
}

subtest 'clean_error handles the exception objects karr actually meets' => sub {
    my $pt = eval { path('/nonexistent-karr-test-dir/nope')->slurp_utf8; 1 } ? undef : $@;
    isa_ok $pt, 'Path::Tiny::Error', 'Path::Tiny raised an object';
    like "$pt", qr/ at \S+ line \d+/, 'which stringifies with a call site';
    my $clean = clean_error($pt);
    unlike $clean, qr/ at \S+ line \d+/, 'clean_error strips it';
    unlike $clean, qr/\n/,               'and leaves a single line';
    like $clean, qr/No such file or directory/, 'while keeping the reason';

    # libgit2 raises objects that carry their text in ->message.
    my $obj = bless {}, 'KarrTestErrorObject';
    is clean_error($obj), 'libgit2 style message', 'an object with ->message is read through it';
};

subtest 'karr skill install reports an unwritable target without a source location' => sub {
    plan skip_all => 'running as root: an unwritable directory is still writable'
        if $> == 0;

    my $home = tempdir( CLEANUP => 1 );
    path($home)->child('.claude/skills')->mkpath;
    chmod 0500, path($home)->child('.claude/skills')->stringify
        or plan skip_all => "cannot chmod the target directory: $!";

    my $rv = run_karr( $home, 'skill', 'install', '--agent', 'claude-code' );
    my ( $exit, $err ) = @$rv{qw( exit stderr )};
    chmod 0700, path($home)->child('.claude/skills')->stringify;

    isnt $exit, 0, 'the failed install is reported as a failure';
    like $err, qr/Could not write /, 'stderr says what karr could not do';
    like $err, qr/Permission denied/, 'and keeps the reason from the OS';
    unlike $err, qr/ at \S+ line \d+/, 'no "at FILE line N." suffix'
        or diag "stderr was:\n$err";
    unlike $err, qr/Skill\.pm/, 'no karr module path leaks'
        or diag "stderr was:\n$err";
    my @lines = split /\n/, $err;
    is scalar(@lines), 1, 'exactly one line of error'
        or diag "stderr was:\n$err";
};
}

# =========================================================================
# 201-foundation-exit-codes.t
# =========================================================================
{
    package K402::T201;
    use Test::More;
    local %ENV = %ENV;

SKIP: {
    skip 'git too old (need >= 2.4 for karr)', 1 if !TestGit::git_at_least( 2, 4 );

use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestKarr qw( run_foundation );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use Cwd qw( abs_path getcwd );
use IPC::Open3 qw( open3 );
use Symbol qw( gensym );

# Ticket #201: karr-foundation joins the exit-code contract
# (docs/adr/0002-exit-code-contract.md, the same one t/57-exit-code-contract.t
# pins for bin/karr).
#
#   0  success
#   1  runtime failure
#   2  usage error
#
# Before the fix bin/karr-foundation had no central handler at all: it ran
#
#     my $foundation = App::karr::Foundation->new_with_options;
#     exit $foundation->run(@ARGV);
#
# so every user_error left perl to invent the status. Probed against the
# pre-fix tree, all of these were the accident and none of them were 1 or 2:
#
#   $ karr-foundation --config <a YAML sequence>        # exit 255
#   Config must be a YAML mapping
#   $ karr-foundation wibble                            # exit 25 (errno!)
#   Unknown command 'wibble' (expected: answer, ask)
#   $ karr-foundation answer 1 cpan                     # exit 25, question settled
#   Question #1 was already answered 'darkpan'
#   $ karr-foundation --totally-bogus                   # exit 1 -- indistinguishable
#   Unknown option: totally_bogus                       # from a failed drain
#
# 25 is ENOTTY left in $! by an earlier check: the code a caller saw was not
# even stable between runs. That is why this test pins the *exact* code
# everywhere and never settles for "non-zero" -- non-zero is what the old
# behaviour already satisfied, and t/120-error-message-sweep.t asserting it for
# the two config errors is exactly why nobody noticed.
#
# No agent is ever started here: the only invocations that reach a board are
# --status (read-only overview) and the mailbox commands, which discover no
# board at all.

my $ROOT = abs_path('.');

# Most cases run bin/karr-foundation in-process (t/lib/TestKarr.pm). One of
# each way out stays a real process, since the exit status of the process is the
# contract: --help, an uncaught die, an unknown command, an option-parse error
# (k402).
sub run_foundation_process {
    my ( $cwd, @argv ) = @_;
    my $old = getcwd();
    chdir $cwd or die "chdir $cwd: $!";
    my $errfh = gensym;
    my $pid = open3( my $in, my $outfh, $errfh,
        $^X, "-I$ROOT/lib", "$ROOT/bin/karr-foundation", @argv );
    close $in;
    my $out = do { local $/; <$outfh> };
    my $err = do { local $/; <$errfh> };
    waitpid( $pid, 0 );
    my $exit = $? >> 8;
    chdir $old or die "chdir $old: $!";
    return {
        exit   => $exit,
        stdout => defined $out ? $out : '',
        stderr => defined $err ? $err : '',
    };
}

sub init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
    system( 'git', '-C', $repo, 'config', 'user.email', 'fleet@example.com' ) == 0
        or BAIL_OUT('git config failed');
    system( 'git', '-C', $repo, 'config', 'user.name', 'Fleet' ) == 0
        or BAIL_OUT('git config failed');
    return $repo;
}

# A config file in its own directory, so a test never picks up ~/.karr-foundation.
sub write_config {
    my ( $body ) = @_;
    my $cfg = path( tempdir( CLEANUP => 1 ) )->child('config.yml');
    $cfg->spew_utf8($body);
    return "$cfg";
}

# ------------------------------------------------------------------ exit 0

subtest 'success and help exit 0' => sub {
    my $repo = init_repo();
    my $cfg  = write_config("hub: $repo\ndirs:\n  - $repo\n");

    is( run_foundation( $repo, '--config', $cfg, '--status' )->{exit},
        0, 'the read-only overview exits 0' );

    # Help is not a usage error: MooX::Options reaches options_usage with 0.
    is( run_foundation_process( $repo, '--help' )->{exit}, 0, '--help exits 0' );
    is( run_foundation( $repo, '-h' )->{exit},     0, '-h exits 0' );

    my $ask = run_foundation( $repo, '--config', $cfg, 'ask', 'Which registry?' );
    is( $ask->{exit}, 0, 'ask exits 0' ) or diag "stderr: $ask->{stderr}";
    my $answer = run_foundation( $repo, '--config', $cfg, 'answer', '1', 'cpan' );
    is( $answer->{exit}, 0, 'answer exits 0' ) or diag "stderr: $answer->{stderr}";
};

# ------------------------------------------------------------------ exit 1

subtest 'a broken config is a runtime failure (1)' => sub {
    plan skip_all => 'needs a drain, which karr-foundation refuses on MSWin32 (k325)'
        if $^O eq 'MSWin32';
    my $repo = init_repo();

    # Not a mapping: the config is syntactically fine YAML, karr-foundation
    # just cannot use it.
    my $seq = run_foundation( $repo, '--config', write_config("- a\n- b\n") );
    is( $seq->{exit}, 1, 'a config that is not a mapping exits 1' );
    like( $seq->{stderr}, qr/Config must be a YAML mapping/,
        'and the message reaches STDERR' );
    is( $seq->{stdout}, '', 'nothing on STDOUT' );

    my $broken = run_foundation_process( $repo, '--config', write_config("foo: [unclosed\n") );
    is( $broken->{exit}, 1, 'an unparseable config exits 1' );
    like( $broken->{stderr}, qr/Cannot parse config/, 'and says so' );
};

subtest 'other runtime failures exit 1' => sub {
    plan skip_all => 'needs a drain, which karr-foundation refuses on MSWin32 (k325)'
        if $^O eq 'MSWin32';
    my $repo = init_repo();

    # Nothing to work on: run() returns 1 by value rather than dying, and the
    # handler must not swallow the returned code on its way to exit().
    my $none = run_foundation( $repo, '--config', write_config("dirs: []\n") );
    is( $none->{exit}, 1, 'a config that discovers no repo exits 1' );
    like( $none->{stderr}, qr/no repos found/, 'and says why' );

    # The mailbox needs a hub. A well-formed command that cannot be carried out
    # is a runtime failure, not a usage error.
    my $nohub = run_foundation( $repo, '--config', write_config("dirs:\n  - $repo\n"),
        'ask', 'Q?' );
    is( $nohub->{exit}, 1, 'ask without a hub exits 1' );
    like( $nohub->{stderr}, qr/hub/, 'and names what is missing' );

    # A value MooX::Options accepts as a plain string, then ask's own
    # validation rejects, is a runtime failure -- not the usage error the
    # subtest below pins for a value MooX::Options itself cannot parse
    # (--wait). Ticket #217: the POD used to lump both under "invalid option
    # value" as if either exited 2.
    my $badpolicy = run_foundation( $repo,
        '--config', write_config("hub: $repo\ndirs:\n  - $repo\n"),
        'ask', 'Q?', '--policy', 'nonsense' );
    is( $badpolicy->{exit}, 1, 'an unrecognized --policy value exits 1, not 2' );
    like( $badpolicy->{stderr}, qr/unknown policy/, 'and says why' );
};

subtest 'answering an already answered question exits 1 (#191)' => sub {
    my $repo = init_repo();
    my $cfg  = write_config("hub: $repo\ndirs:\n  - $repo\n");

    is( run_foundation( $repo, '--config', $cfg, 'ask', 'Which registry?',
            '--options', 'cpan,darkpan' )->{exit},
        0, 'setup: the question is asked' );
    is( run_foundation( $repo, '--config', $cfg, 'answer', '1', 'darkpan' )->{exit},
        0, 'setup: and answered once' );

    my $again = run_foundation( $repo, '--config', $cfg, 'answer', '1', 'cpan' );
    is( $again->{exit}, 1,
        'answering a settled question is a runtime refusal (1): the command was '
      . 'typed correctly, the mailbox declines to act' );
    like( $again->{stderr}, qr/already answered/, 'and says why' );
};

# ------------------------------------------------------------------ exit 2

subtest 'usage errors exit 2' => sub {
    my $repo = init_repo();
    my $cfg  = write_config("hub: $repo\ndirs:\n  - $repo\n");

    my $unknown = run_foundation_process( $repo, '--config', $cfg, 'wibble' );
    is( $unknown->{exit}, 2, 'an unknown mailbox command exits 2' );
    like( $unknown->{stderr}, qr/\QUnknown command:\E/,
        'carrying the marker App::karr::Error::is_usage_error keys on' );
    like( $unknown->{stderr}, qr/wibble/, 'and naming what was typed' );

    # Missing positional.
    my $bare_ask = run_foundation( $repo, '--config', $cfg, 'ask' );
    is( $bare_ask->{exit}, 2, 'ask with no question exits 2' );
    like( $bare_ask->{stderr}, qr/^Usage: karr-foundation ask/m, 'with a Usage: line' );

    my $bare_answer = run_foundation( $repo, '--config', $cfg, 'answer', '1' );
    is( $bare_answer->{exit}, 2, 'answer with no answer exits 2' );
    like( $bare_answer->{stderr}, qr/^Usage: karr-foundation answer/m,
        'with a Usage: line' );

    # Surplus positional.
    is( run_foundation( $repo, '--config', $cfg, 'answer', '1', 'cpan', 'extra' )->{exit},
        2, 'answer with a surplus argument exits 2' );
    is( run_foundation( $repo, '--config', $cfg, 'ask', 'one?', 'two?' )->{exit},
        2, 'ask with two questions exits 2' );
};

subtest 'option-parse errors exit 2, not 1' => sub {
    my $repo = init_repo();

    # These never reach the handler in bin/karr-foundation: MooX::Options exits
    # from inside options_usage, and App::karr::Role::ExitCodes (composed by
    # App::karr::Foundation) is what makes that exit a 2. Without the role they
    # are 1 -- the same code a drain that genuinely failed returns, which is
    # the distinction the contract exists for.
    my $bogus = run_foundation_process( $repo, '--totally-bogus' );
    is( $bogus->{exit}, 2, 'an unknown option exits 2' );
    like( $bogus->{stderr}, qr/Unknown option/, 'and says which' );

    is( run_foundation( $repo, '--wait', 'soon', 'ask', 'Q?' )->{exit},
        2, 'an option value that does not parse exits 2' );
};
}
}

# =========================================================================
# 256-dashed-option-after-flag.t
# =========================================================================
{
    package K402::T256;
    use Test::More;
    local %ENV = %ENV;

SKIP: {
    skip 'git too old (need >= 2.4 for karr)', 1 if !TestGit::git_at_least( 2, 4 );

use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestKarr qw( run_karr run_foundation );
use File::Temp qw( tempdir );
use Cwd qw( abs_path );
use JSON::MaybeXS qw( decode_json );

# Regression tests for karr board ticket #256.
#
# BUG: an option whose name has a dash in it is "Unknown option" as soon as a
#     boolean flag stands directly in front of it. The same option one place
#     earlier is fine:
#
#       karr list --claimed-by NAME          -> 0 task(s)                 (0)
#       karr list --json --claimed-by NAME   -> Unknown option: claimed-by (2)
#       karr list --not-blocked --compact    -> the list                  (0)
#       karr list --compact --not-blocked    -> Unknown option: not-blocked (2)
#
#     Nothing declares a dashed option name; the attribute is claimed_by, and
#     MooX::Options::Role::_options_fix_argv folds '-' to '_' in every option
#     name it walks past (4.103, line 148) before Getopt::Long is called. That
#     walk misses one position: having recognised an option it takes the next
#     token as that option's value unconditionally (line 171-172) and re-emits
#     it verbatim, unfolded. After a value-taking option the swallowed token
#     really is the value, so it must stay verbatim; after a BOOLEAN it is the
#     next flag, and it reaches Getopt::Long under a name the generated
#     specification does not have.
#
# UPSTREAM OR HERE (settled before writing this file): 4.103 is the current
#     MooX::Options release and still has the unconditional shift, so no
#     version pin fixes it and karr routes around it -- bin/karr respells the
#     option flags in argv with underscores before MooX::Cmd dispatches, via
#     App::karr::Role::CliArgs/normalize_option_argv. Folding a flag's own
#     dashes is safe because _options_fix_argv folds the same characters one
#     step later for every flag it does reach; the thing that must not be
#     folded is a value that merely looks like a flag, and the role's existing
#     option-table walk is what tells the two apart. Same weaker question as
#     #247: never what an option means, only whether it takes a value.
#
# Sections (a) and (b) are RED on the pre-fix tree, section (c) is GREEN there
# and has to stay that way -- above all `karr edit 1 --body --we-ird`, which a
# fix that simply folded every dashed token would corrupt, and `archive --jso 1`,
# which one that consumed after every unrecognised token would.

my $ROOT = abs_path('.');

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path. bin/karr-foundation goes through run_foundation.
sub _run_karr { return run_karr(@_) }

sub _run_foundation { return run_foundation( $ROOT, @_ ) }

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is( $rc, 0, "@cmd" );
}

# Fresh isolated temp repo per subtest, never the developer's real board.
sub _setup_repo {
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );

    my $init = _run_karr( $repo, 'init', '--name', 'Dashed-Option Board' );
    is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

    return $repo;
}

sub _seed_tasks {
    my ( $repo, $n ) = @_;
    for my $i ( 1 .. $n ) {
        my $rv = _run_karr( $repo, 'create', '--title', "Task $i", '--status', 'todo' );
        is( $rv->{exit}, 0, "seed task $i created" ) or diag $rv->{stderr};
    }
}

sub _show { my ( $r, $i ) = @_; _run_karr( $r, 'show', $i )->{stdout} }

# ------------------------------------------------------- (a) RED, #256:
# the two orders of the same invocation give the same answer.

subtest 'list --json --claimed-by NAME: the exact ticket repro (RED)' => sub {
    my $repo = _setup_repo();
    _seed_tasks( $repo, 2 );

    my $claim = _run_karr( $repo, 'move', 1, 'in-progress', '--claim', 'test-agent' );
    is( $claim->{exit}, 0, 'task 1 claimed' ) or diag $claim->{stderr};

    my $flag_first = _run_karr( $repo, 'list', '--json', '--claimed-by', 'test-agent' );
    my $opt_first  = _run_karr( $repo, 'list', '--claimed-by', 'test-agent', '--json' );

    is( $flag_first->{exit}, 0, '--json --claimed-by NAME exits 0' )
        or diag $flag_first->{stderr};
    unlike( $flag_first->{stderr}, qr/Unknown option/,
        'the option behind the flag is not reported as unknown' );
    is( $flag_first->{stdout}, $opt_first->{stdout},
        'both orders return the same JSON' );

    my $tasks = eval { decode_json( $flag_first->{stdout} ) } || [];
    is( scalar @$tasks, 1, 'the filter actually filtered: one claimed task' );
    is( $tasks->[0]{id}, 1, 'and it is the claimed one' );
};

subtest 'list --compact --not-blocked: a dashed boolean behind a boolean (RED)' => sub {
    my $repo = _setup_repo();
    _seed_tasks( $repo, 2 );

    my $blocked = _run_karr( $repo, 'edit', 2, '--block', 'waiting' );
    is( $blocked->{exit}, 0, 'task 2 blocked' ) or diag $blocked->{stderr};

    my $flag_first = _run_karr( $repo, 'list', '--compact', '--not-blocked' );
    my $opt_first  = _run_karr( $repo, 'list', '--not-blocked', '--compact' );

    is( $flag_first->{exit}, 0, '--compact --not-blocked exits 0' )
        or diag $flag_first->{stderr};
    unlike( $flag_first->{stderr}, qr/Unknown option/, 'not reported as unknown' );
    is( $flag_first->{stdout}, $opt_first->{stdout},
        'both orders print the same list' );
    like( $flag_first->{stdout}, qr/^#1\s/m, 'the unblocked task is listed' );
    unlike( $flag_first->{stdout}, qr/^#2\s/m, 'the blocked one is filtered out' );
};

subtest 'edit --unblock --add-tag: the write path, not just the reader (RED)' => sub {
    my $repo = _setup_repo();
    _seed_tasks( $repo, 1 );

    my $rv = _run_karr( $repo, 'edit', 1, '--unblock', '--add-tag', 'behind-a-flag' );

    is( $rv->{exit}, 0, 'edit 1 --unblock --add-tag TAG exits 0' ) or diag $rv->{stderr};
    like( _show( $repo, 1 ), qr/^Tags:\s+behind-a-flag$/m, 'the tag was added' );
};

subtest 'root option, command, then the broken order (RED)' => sub {
    my $repo = _setup_repo();
    _seed_tasks( $repo, 1 );

    # --dir in front of the command is the documented orchestrator form (#71).
    # The normalization has to split argv the way MooX::Cmd does, or the
    # command's option table is applied to the wrong slice.
    my $rv = _run_karr( $ROOT, '--dir', $repo, 'list', '--json', '--claimed-by', 'nobody' );

    is( $rv->{exit}, 0, 'karr --dir PATH list --json --claimed-by NAME exits 0' )
        or diag $rv->{stderr};
    is_deeply( eval { decode_json( $rv->{stdout} ) }, [], 'nobody has claimed anything' );
};

subtest 'context --json --activity-limit N: a dashed value option on a second command (RED)' => sub {
    my $repo = _setup_repo();
    _seed_tasks( $repo, 1 );

    my $flag_first = _run_karr( $repo, 'context', '--json', '--activity-limit', 2 );
    my $opt_first  = _run_karr( $repo, 'context', '--activity-limit', 2, '--json' );

    is( $flag_first->{exit}, 0, 'context --json --activity-limit 2 exits 0' )
        or diag $flag_first->{stderr};
    is( $flag_first->{stdout}, $opt_first->{stdout}, 'both orders agree' );
};

subtest 'init --new-board --claude-skill: two booleans in a row (RED)' => sub {
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );

    my $rv = _run_karr( $repo, 'init', '--new-board', '--claude-skill', '--name', 'Fresh' );

    is( $rv->{exit}, 0, 'init --new-board --claude-skill exits 0' ) or diag $rv->{stderr};
    unlike( $rv->{stderr}, qr/Unknown option/, 'neither dashed flag is unknown' );
    like( $rv->{stdout}, qr/Installed Claude Code skill/, '--claude-skill took effect' );
};

# ------------------------------------------------------- (b) RED, #256:
# the closed class. Every karr command with an underscore in an option name
# had the defect, in exactly the position tested above -- so pin the whole set
# at the level where the fix lives, rather than inventing a valid invocation
# for each of the seventeen options.

subtest 'every Cmd class can normalize its own argv (RED)' => sub {
    require App::karr;

    my $commands = App::karr->_build_command_commands( {} );
    my %seen;
    my @classes = grep { !$seen{$_}++ } sort values %$commands;
    ok( scalar @classes >= 25, 'the command scan found the command classes' );

    for my $class (@classes) {
        eval "require $class; 1" or do { fail("$class loads: $@"); next };
        ok( $class->can('normalize_option_argv'),
            "$class composes App::karr::Role::CliArgs" );
    }
};

subtest 'every dashed option survives a boolean flag in front of it (RED)' => sub {
    require App::karr;

    my $commands = App::karr->_build_command_commands( {} );
    my %seen;
    my @classes = grep { !$seen{$_}++ } sort values %$commands;

    my $dashed = 0;
    for my $class (@classes) {
        eval "require $class; 1" or next;
        next unless $class->can('_options_data') && $class->can('normalize_option_argv');

        my %data    = $class->_options_data;
        my @dashed  = sort grep { /_/ } keys %data;
        my ($flag)  = sort grep { !defined $data{$_}{format} } keys %data;
        next unless @dashed && defined $flag;

        for my $name (@dashed) {
            ( my $spelled = $name ) =~ tr/_/-/;
            my @argv = ( "--$flag", "--$spelled" );
            push @argv, 'VALUE' if defined $data{$name}{format};

            my @normalized = $class->normalize_option_argv( \@argv );
            is( $normalized[1], "--$name",
                "$class: --$spelled behind --$flag reaches Getopt::Long as --$name" );
            $dashed++;
        }
    }

    cmp_ok( $dashed, '>=', 19,
        "the whole affected set was checked (19 dashed options at #256, $dashed now)" );
};

subtest 'even a typo behind a flag is folded before it is reported (RED)' => sub {
    my $repo = _setup_repo();

    # The defect is not only about options that exist: the swallowed token
    # reached Getopt::Long unfolded whatever it was, so `--json --bogus-opt`
    # answered "Unknown option: bogus-opt" while `--bogus-opt` alone answered
    # "Unknown option: bogus_opt". Same mistake, two spellings of the report.
    my $rv = _run_karr( $repo, 'list', '--json', '--bogus-opt' );

    is( $rv->{exit}, 2, 'list --json --bogus-opt exits 2' );
    like( $rv->{stderr}, qr/Unknown option: bogus_opt/,
        'and names it the same way it does without the flag in front' );
};

subtest 'a dashed abbreviation resolves behind a flag too (RED)' => sub {
    my $repo = _setup_repo();
    _seed_tasks( $repo, 1 );

    # The fold happens before MooX::Options' own prefix resolution, so both
    # engines still see a prefix and neither has to be second-guessed (#247).
    my $rv = _run_karr( $repo, 'list', '--json', '--claimed-b', 'nobody' );

    is( $rv->{exit}, 0, 'list --json --claimed-b nobody exits 0' ) or diag $rv->{stderr};
    is_deeply( eval { decode_json( $rv->{stdout} ) }, [], 'and filters on nobody' );
};

subtest 'normalize_option_argv touches flags only (RED)' => sub {
    require App::karr::Cmd::List;
    require App::karr::Cmd::Edit;

    is_deeply(
        [ App::karr::Cmd::List->normalize_option_argv( [qw( --json --claimed-by a-name )] ) ],
        [qw( --json --claimed_by a-name )],
        'the flag is folded, its value is not' );
    is_deeply(
        [ App::karr::Cmd::List->normalize_option_argv( ['--claimed-by=a-name'] ) ],
        ['--claimed_by=a-name'],
        'an inline value keeps its dashes' );
    # The carrier changed with #259 -- a flag-shaped value now rides inline on
    # its own option instead of standing behind it -- but the promise this and
    # the short-option pin below make is the same one, and #259 is what makes
    # it hold in every argv position: the value keeps its dashes and is never
    # read as a flag.
    is_deeply(
        [ App::karr::Cmd::Edit->normalize_option_argv( [qw( --body --we-ird )] ) ],
        [qw( --body=--we-ird )],
        'a flag-shaped value keeps its dashes, carried inline' );
    is_deeply(
        [ App::karr::Cmd::Edit->normalize_option_argv( [ '--timestamp', '--', '--we-ird' ] ) ],
        [ '--timestamp', '--', '--we-ird' ],
        'nothing after the separator is folded' );
    is_deeply(
        [ App::karr::Cmd::Edit->normalize_option_argv( [qw( -a --we-ird )] ) ],
        [qw( --append_body=--we-ird )],
        'a short option is resolved to its long name to carry the value' );
    is_deeply(
        [ App::karr::Cmd::List->normalize_option_argv( ['--no-not-blocked'] ) ],
        ['--no-not_blocked'],
        'a leading no- is left standing for MooX::Options to read as negation' );
};

# ------------------------------------------------------- (d) RED, #256:
# the OTHER binary. bin/karr respells argv before MooX::Cmd dispatches, but
# bin/karr-foundation calls new_with_options straight, so the same defect
# survives there -- dry_run is its only option whose name folds, and
# `--verbose --dry-run` is the spelling the SYNOPSIS itself invites.
#
# Pointed at a config path that does not exist on purpose: the binary then
# says so and exits 0 without touching a repository, which makes the two
# orders comparable byte for byte and keeps the developer's own fleet config
# out of the test.

subtest 'karr-foundation --verbose --dry-run: the same defect, one binary over (RED)' => sub {
    my $missing = tempdir( CLEANUP => 1 ) . '/no-such-config.yml';
    ok( !-e $missing, 'the config path really does not exist' );

    my $flag_first = _run_foundation( '--config', $missing, '--verbose', '--dry-run' );
    my $opt_first  = _run_foundation( '--config', $missing, '--dry-run', '--verbose' );

    unlike( $flag_first->{stderr}, qr/Unknown option/,
        'the dashed option behind the flag is not reported as unknown' );
    is( $flag_first->{exit}, $opt_first->{exit},
        'both orders exit the same' );
    is( $flag_first->{stderr}, $opt_first->{stderr},
        'both orders say the same thing' );
};

subtest 'App::karr::Foundation normalizes its own argv (RED)' => sub {
    require App::karr::Foundation;

    can_ok( 'App::karr::Foundation', 'normalize_option_argv' )
        or return;

    is_deeply(
        [ App::karr::Foundation->normalize_option_argv( [qw( --verbose --dry-run )] ) ],
        [qw( --verbose --dry_run )],
        'the flag behind a boolean is respelled' );
    is_deeply(
        [ App::karr::Foundation->normalize_option_argv( [ '--note', '--we-ird' ] ) ],
        [ '--note=--we-ird' ],
        'a flag-shaped value keeps its dashes, carried inline (#259)' );
    is_deeply(
        [ App::karr::Foundation->normalize_option_argv( [qw( answer 7 darkpan )] ) ],
        [qw( answer 7 darkpan )],
        'the hub command and its positionals are untouched' );
};

# ------------------------------------------------------- (e) RED, #259:
# the other half of the same upstream shift. #256 fixed the case where a
# BOOLEAN is followed by an option whose name has a dash. This is the case
# where a boolean is followed by a VALUE-TAKING option whose value looks like
# a flag: _options_fix_argv swallows the value-taking option as the boolean's
# value, so the value behind it lands in flag position and is folded --
#
#     karr edit 1 --json -a --dashed-note      stored --dashed_note
#     karr list --json --claimed-by --weird-name   filtered on --weird_name
#
# -- and the second one is the worse shape, because #256 turned what used to
# be a loud `Unknown option: claimed-by` (exit 2) into a silent exit 0 with an
# empty list: a plausible answer to a question nobody typed, which #225, #226
# and #251 all rank below an error message.
#
# The value is never in doubt here. _classify_argv has already decided that
# this token is the value of the option in front of it -- the same weaker
# question #247 settled -- so the fix is to hand it over in a form
# _options_fix_argv cannot read as a flag whatever stands in front of it.

subtest 'edit --json -a --dashed-note stores the value as typed (RED)' => sub {
    my $repo = _setup_repo();
    _seed_tasks( $repo, 1 );

    my $rv = _run_karr( $repo, 'edit', 1, '--json', '-a', '--dashed-note' );
    is( $rv->{exit}, 0, 'the edit succeeds' ) or diag $rv->{stderr};

    my $body = _show( $repo, 1 );
    like( $body, qr/--dashed-note/, 'the body carries the value as typed' );
    unlike( $body, qr/--dashed_note/, 'and not the folded spelling' );
};

subtest 'list --json --claimed-by --weird-name filters on what was typed (RED)' => sub {
    my $repo = _setup_repo();
    _seed_tasks( $repo, 2 );

    my $claim = _run_karr( $repo, 'move', 1, 'in-progress', '--claim', '--weird-name' );
    is( $claim->{exit}, 0, 'a card is claimed under a flag-shaped name' )
        or diag $claim->{stderr};

    my $flag_first = _run_karr( $repo, 'list', '--json', '--claimed-by', '--weird-name' );
    my $opt_first  = _run_karr( $repo, 'list', '--claimed-by', '--weird-name', '--json' );

    is( $flag_first->{exit}, 0, '--json --claimed-by VALUE exits 0' )
        or diag $flag_first->{stderr};
    is( $flag_first->{stdout}, $opt_first->{stdout},
        'both orders return the same JSON' );

    my $found = decode_json( $flag_first->{stdout} );
    is( scalar(@$found), 1, 'the claimed card is found, not a silent empty list' );
};

subtest 'a flag-shaped value is handed over inline (RED)' => sub {
    require App::karr::Cmd::Edit;
    require App::karr::Cmd::List;

    is_deeply(
        [ App::karr::Cmd::Edit->normalize_option_argv( [qw( --json -a --dashed-note )] ) ],
        [qw( --json --append_body=--dashed-note )],
        'a short option is resolved to its long name to carry the value' );
    is_deeply(
        [ App::karr::Cmd::List->normalize_option_argv( [qw( --json --claimed-by --weird-name )] ) ],
        [qw( --json --claimed_by=--weird-name )],
        'a long option keeps its own spelling and takes the value inline' );
    is_deeply(
        [ App::karr::Cmd::Edit->normalize_option_argv( [qw( --prio --weird )] ) ],
        [qw( --prio=--weird )],
        'an abbreviation is not resolved -- the = is all it needs (#247)' );
    is_deeply(
        [ App::karr::Cmd::Edit->normalize_option_argv( [qw( --body plain-value )] ) ],
        [qw( --body plain-value )],
        'a value that is not flag-shaped is left in space form' );
    is_deeply(
        [ App::karr::Cmd::Edit->normalize_option_argv( [ '--timestamp', '--', '--we-ird' ] ) ],
        [ '--timestamp', '--', '--we-ird' ],
        'nothing after the separator is touched' );
};

# ------------------------------------------------------- (c) GREEN pins:
# what the fix must not break. A flag-shaped VALUE keeps its dashes, the
# end-of-options separator still ends options, and #243/#247 still hold.

subtest 'a flag-shaped value keeps its dashes (GREEN)' => sub {
    my $repo = _setup_repo();
    _seed_tasks( $repo, 1 );

    my $rv = _run_karr( $repo, 'edit', 1, '--body', '--we-ird' );
    is( $rv->{exit}, 0, 'edit 1 --body --we-ird exits 0' ) or diag $rv->{stderr};
    like( _show( $repo, 1 ), qr/^--we-ird$/m,
        'the value is stored verbatim, not folded to --we_ird' );

    my $append = _run_karr( $repo, 'edit', 1, '-a', '--also-dashed' );
    is( $append->{exit}, 0, 'edit 1 -a --also-dashed exits 0' ) or diag $append->{stderr};
    like( _show( $repo, 1 ), qr/^--also-dashed$/m,
        'a short option keeps its dashed value too' );
};

subtest 'the -- separator still ends option processing (GREEN, #72)' => sub {
    my $repo = _setup_repo();

    my $rv = _run_karr( $repo, 'create', '--', '--not-blocked' );
    is( $rv->{exit}, 0, 'create -- --not-blocked exits 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/Created task 1: --not-blocked/,
        'the escaped title is the literal token, dashes and all' );
};

subtest 'an unknown dashed option alone still reports the folded name (GREEN)' => sub {
    my $repo = _setup_repo();

    my $rv = _run_karr( $repo, 'list', '--bogus-opt' );

    is( $rv->{exit}, 2, 'list --bogus-opt exits 2' );
    like( $rv->{stderr}, qr/Unknown option: bogus_opt/,
        'MooX::Options folds a typo the same way, so the message is unchanged' );
};

subtest 'the empty-argument guard still fires first (GREEN, #243)' => sub {
    my $repo = _setup_repo();
    _seed_tasks( $repo, 1 );

    my $rv = _run_karr( $repo, 'list', '--json', '', '--claimed-by', 'nobody' );

    is( $rv->{exit}, 2, 'an empty argument still exits 2' );
    like( $rv->{stderr}, qr/^Usage error: argument 3 is empty/,
        'and is still refused before anything else looks at argv' );
};

subtest 'positional_args is unchanged by the shared walk (GREEN)' => sub {
    require App::karr::Cmd::Edit;

    is_deeply(
        [ App::karr::Cmd::Edit->positional_args( [qw( 1 --claim tester --timestamp )] ) ],
        ['1'],
        'a space-form value is not a positional' );
    is_deeply(
        [ App::karr::Cmd::Edit->positional_args( [qw( --priority=high 1 )] ) ],
        ['1'],
        'an inline value consumes nothing after it' );
    is_deeply(
        [ App::karr::Cmd::Edit->positional_args( [ '--timestamp', '--', '--json' ] ) ],
        ['--json'],
        'the separator itself is dropped and the rest are positionals' );
    is_deeply(
        [ App::karr::Cmd::Edit->positional_args( [qw( --prio high 1 )] ) ],
        ['1'],
        'an abbreviated value option still consumes its value (#247)' );
};
}
}

# =========================================================================
# 276-command-help.t
# =========================================================================
{
    package K402::T276;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
use lib 't/lib';
use TestKarr qw( run_karr run_foundation );
use File::Temp qw( tempdir );

# Ticket #276: per-command --help output.
#
# MooX::Options' default long help spelled every option with the underscored
# form MooX::Options hands Getopt::Long (`--claimed_by`), listed the four
# built-ins (--usage, -h, --help, --man) on the per-command page where they
# are noise, and inserted the two blank lines that surrounded them. None of
# that matched what the user types (the README spells them with dashes, every
# existing per-command USAGE line spells them with dashes), and a help page
# listing `claimed_by` next to a USAGE line listing `claimed-by` was a
# contradiction a screen apart.
#
# The fix:
#
#   * the per-command help block is hyphenated end-to-end,
#   * the four built-ins are dropped (they have a separate `karr --help` page
#     that lists them once),
#   * --dir and --quiet are dropped from every page that carries them
#     (`hidden => 1`),
#   * --help and -h render the SAME block (one option per line),
#   * karr-foundation does the same for its options (the only underscored one
#     was --dry_run).
#
# These are the four properties the README pinned and the rendering used to
# fail. RED before the renderer in App::karr::Role::ExitCodes/_render_help_long
# existed; GREEN after.

my $TMP = tempdir( CLEANUP => 1 );

sub _help {
    my (@argv) = @_;
    return run_karr( $TMP, @argv, '--help' );
}

# A help page is allowed to mention --help / -h / --usage / --man only as the
# description of one of its own options (none here does); never as a row of
# its own. --dir and --quiet are the two hidden ones every board command
# carries and are the same rule.
subtest 'built-in and shared options are not listed' => sub {
    my $rv = _help('move');
    is( $rv->{exit}, 0, 'karr move --help exits 0' ) or diag $rv->{stderr};

    my $out = $rv->{stdout};
    unlike( $out, qr/^    --(?:usage|help|man)\b/m,
        'no --usage/--help/--man row in per-command help' );
    unlike( $out, qr/^    -h\b/m, 'no -h row in per-command help' );
    unlike( $out, qr/^    --dir\b/m,
        'no --dir row on a board command that would carry it' );
};

# A help page must not contain whitespace-only lines, ever. MooX inserted two
# blank lines before its built-in rows (the divider the README complained
# about); the new block has no built-ins, so the only blanks left are the
# ones between the USAGE line and the option table, and those carry a row.
subtest 'no whitespace-only lines, ever' => sub {
    my $rv = _help('move');
    is( $rv->{exit}, 0, 'karr move --help exits 0' ) or diag $rv->{stderr};

    unlike( $rv->{stdout}, qr/^[ \t]*\n/m,
        'no whitespace-only lines in per-command help' )
      or diag $rv->{stdout};
};

# The compact one-line-per-option form was previously the -h form and the
# long form (paragraphs) was --help. The ticket asked for one rendering, the
# compact one, on both. The two streams must be byte-identical.
subtest '-h and --help render the same page' => sub {
    my $long  = _help('move');
    my $short = run_karr( $TMP, 'move', '-h' );
    is( $long->{exit},  0, 'karr move --help exits 0' ) or diag $long->{stderr};
    is( $short->{exit}, 0, 'karr move -h exits 0' )      or diag $short->{stderr};
    is( $short->{stdout}, $long->{stdout},
        'karr move -h and --help print byte-identical pages' );
};

# Hyphenation end-to-end. The list covers one underscored option per command
# class: a board-side filter (list), a writing command (edit).
subtest 'every option name is hyphenated' => sub {
    my $rv = _help('list');
    is( $rv->{exit}, 0, 'karr list --help exits 0' ) or diag $rv->{stderr};

    my $out = $rv->{stdout};
    like( $out, qr/^    --claimed-by=String\b/m,
        'list: --claimed-by (was --claimed_by)' );
    like( $out, qr/^    --not-blocked\b/m,
        'list: --not-blocked (was --not_blocked)' );
    like( $out, qr/^    --group-by=String\b/m,
        'list: --group-by (was --group_by)' );

    # And nothing underscored survives.
    unlike( $out, qr/^    --[a-z]+_[a-z_]+/m,
        'list: no underscored option name in the rendered page' );

    my $edit = _help('edit');
    is( $edit->{exit}, 0, 'karr edit --help exits 0' ) or diag $edit->{stderr};
    my $eout = $edit->{stdout};
    like( $eout, qr/^    --add-tag=String\b/m,
        'edit: --add-tag (was --add_tag)' );
    like( $eout, qr/(?:^|\s)--append-body=String\b/,
        'edit: --append-body (was --append_body)' );
    like( $eout, qr/^    --add-depends-on=String\b/m,
        'edit: --add-depends-on (was --add_depends_on)' );
    unlike( $eout, qr/^    --[a-z]+_[a-z_]+/m,
        'edit: no underscored option name in the rendered page' );
};

# A syncing command carries --quiet. The page must not list it.
subtest '--quiet is hidden on the syncing commands' => sub {
    my $rv = _help('sync');
    is( $rv->{exit}, 0, 'karr sync --help exits 0' ) or diag $rv->{stderr};
    unlike( $rv->{stdout}, qr/^    --quiet\b/m,
        'sync: --quiet not on the per-command page' );
};

# USAGE line first, option table second. The ticket's second complaint: two
# blank lines before the built-ins. There are no built-ins now, and the only
# newline between sections is the one that ends the USAGE line.
subtest 'the USAGE line is the first line' => sub {
    my $rv = _help('move');
    is( $rv->{exit}, 0, 'karr move --help exits 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/\AUSAGE: karr move ID\[,ID,\.\.\.\] STATUS /,
        'stdout opens with the USAGE line' );
};

# karr-foundation is its own command class composing the same role, and
# carries the only underscored option name karr-foundation has (--dry_run).
# The same renderer reaches it, but a bug in the rendering would surface here
# first since the page is small.
subtest 'karr-foundation renders --dry-run and the same hygiene rules' => sub {
    my $rv = run_foundation( $TMP, '--help' );
    my ( $exit, $out, $err ) = @$rv{qw( exit stdout stderr )};

    is( $exit, 0, 'karr-foundation --help exits 0' ) or diag $err;
    like( $out, qr/^    --dry-run\b/m,
        'karr-foundation: --dry-run (was --dry_run)' );
    unlike( $out, qr/^    --dry_run\b/m,
        'karr-foundation: --dry_run is not on the page' );
    unlike( $out, qr/^    --(?:usage|help|man)\b/m,
        'karr-foundation: no built-ins on the page' );
    unlike( $out, qr/^    -h\b/m,
        'karr-foundation: no -h on the page' );
    unlike( $out, qr/^[ \t]*\n/m,
        'karr-foundation: no whitespace-only lines' );
};
}

done_testing;
