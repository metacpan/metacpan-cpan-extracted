#!/usr/bin/env perl
# What goes to stdout: list bodies (k129), delete's prompt (k248), empty log
# (k253), context --write-to (k260), board --done (k10), and titles that look
# like a frontmatter delimiter (k52). Each was a file of its own (k402).
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();

#### from t/128-list-json-body.t ####
{
  package T128;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );

# Ticket #129: `karr list --json` built its payload from Task->to_frontmatter,
# which is the YAML frontmatter view -- and the body lives *below* the
# frontmatter in the file format, never inside it, so every card came out of
# list --json without its text. show, pick, and handoff already went through
# Task->to_json_hash, which is the same hash plus a body key, so the same card
# had a body in one command's JSON and none in another's.
#
# kanban-md marshals the full *task.Task structs in cmd/list.go (outputTaskList),
# and Body there carries `json:"body,omitempty"` (internal/task/task.go:33), so
# list --json ships bodies upstream too: this was a parity gap, and it forced an
# agent that wanted ticket text to fall back to one `show` per id.
#
# Pinned here, at the CLI, because the bug lived in the one line where the
# command chose its serializer -- an in-process Task->to_json_hash assertion
# (t/51) could not see it and stayed green throughout.
#
#   - a card with a body carries it, verbatim
#   - a card without one carries no body key at all (omitempty, not "body":"")
#   - a body of "0" is a body (ticket #78: emptiness is length, not truth)

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
  return $repo;
}

my $BODY = "First line of the body\n\nAnd a second paragraph.";

my $repo = _init_repo();
is( _run_karr( $repo, 'init', '--name', 'Body Board' )->{exit}, 0, 'board initialized' );

is( _run_karr( $repo, 'create', 'With body', '--body', $BODY )->{exit},
  0, 'card 1 created with a body' );
is( _run_karr( $repo, 'create', 'Without body' )->{exit},
  0, 'card 2 created without one' );
is( _run_karr( $repo, 'create', 'Falsy body', '--body', '0' )->{exit},
  0, 'card 3 created with a body of "0"' );

my $rv = _run_karr( $repo, 'list', '--json' );
is( $rv->{exit}, 0, 'list --json succeeds' ) or diag( $rv->{stderr} );

my $data = eval { decode_json( $rv->{stdout} ) };
is( ref $data, 'ARRAY', 'list --json emits a JSON array' ) or diag( $rv->{stdout} );

my %by_id = map { $_->{id} => $_ } @{ $data || [] };
is( scalar keys %by_id, 3, 'all three cards are in the payload' );

is( $by_id{1}{body}, $BODY, 'the card with a body carries it verbatim' )
  or diag( $rv->{stdout} );

# omitempty, exactly as kanban-md's Body tag spells it: an absent body is an
# absent key, not an empty string, so a consumer can tell "no text" from "".
ok( !exists $by_id{2}{body}, 'the bodyless card carries no body key at all' );

# Ticket #78 in the list payload: a body of "0" is false in Perl but is text.
is( $by_id{3}{body}, '0', 'a body of "0" is present, not dropped as empty' );

# The rest of the frontmatter must survive the switch of serializer -- the fix
# swaps the whole payload builder, so a regression there would be silent.
is( $by_id{1}{title},  'With body', 'title still present' );
is( $by_id{1}{status}, 'backlog',   'status still present' );
ok( exists $by_id{1}{created}, 'created still present' );

subtest 'a filtered list keeps the bodies too' => sub {
  # -s searches the body already, so the search path is the one most likely to
  # be used for "give me the text of everything matching X".
  my $found = _run_karr( $repo, 'list', '-s', 'second paragraph', '--json' );
  is( $found->{exit}, 0, 'list -s --json succeeds' ) or diag( $found->{stderr} );

  my $hits = eval { decode_json( $found->{stdout} ) };
  is( ref $hits,     'ARRAY', 'search --json emits a JSON array' ) or diag( $found->{stdout} );
  is( scalar @$hits, 1,       'one card matched' );
  is( $hits->[0]{id},   1,     'the matching card is the one with the body' );
  is( $hits->[0]{body}, $BODY, 'and it carries the body it was matched on' );
};
}

#### from t/248-delete-json-prompt-channel.t ####
{
  package T248;
  use Test::More;

use TestKarr qw( run_karr_stdin );
use File::Temp qw( tempdir );
use Cwd qw( abs_path getcwd );
use App::karr::Encoding qw( json_decode );

# Ticket #248: `karr delete ID --json` asked its confirmation on STDOUT, so the
# result object arrived behind a bare `Delete task 1: A? [y/N] ` and the stream
# as a whole would not decode:
#
#     printf "n\n" | karr delete 1 --json
#     -> Delete task 1: A? [y/N] {"deleted":false,"id":1,"title":"A"}
#
# The object was never the problem, which is why this pins the *stream* and not
# the object: every assertion below decodes what karr wrote to STDOUT in one
# piece, the way a caller does. A test that fished the JSON out of the line
# first would have passed against the bug it is here for.
#
# Both answers are covered on purpose. `y` and `n` print different results and
# take different branches out of the callback, and the prompt precedes both, so
# a fix that only covered the path it was reported on would leave the other
# half broken.
#
# The fix is the channel, not a --json branch: a question is dialogue and
# belongs on STDERR whatever the output format, so the plain path is pinned
# here too -- STDOUT there carries the outcome line and no question.

my $ROOT = abs_path('.');

# A throwaway repo, never the developer's board.
sub _fresh_board {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or die 'git config';

    _karr( $repo, [], 'init', '--name', 'Channel Board' );
    _karr( $repo, [], 'create', '--title', "Card $_" )
        for qw( one two three four five );
    return $repo;
}

# One board for the block (k402): the refused and reading calls leave it as it is.
my $SHARED_BOARD;
sub _board {
    return $SHARED_BOARD //= _fresh_board(@_);
}

# Runs karr with the answers on stdin and hands back the two streams apart.
# Keeping them apart is the whole point of the ticket, so the helper never
# merges them.
# In-process runner (t/lib/TestKarr.pm), same return shape as a bin/karr child:
# nothing asserted through it is a property of the process itself (k402).
sub _karr {
    my ( $cwd, $answers, @argv ) = @_;
    return run_karr_stdin( $cwd, join( '', @{ $answers || [] } ), @argv );
}

# What a JSON consumer does: decode the stream, not a line picked out of it.
sub _decodes {
    my ( $text, $label ) = @_;
    my $data = eval { json_decode($text) };
    ok( defined $data, $label ) or diag "stdout was: $text";
    return $data;
}

subtest 'answering no leaves stdout decodable as a whole (#248)' => sub {
    my $repo = _board();

    my $rv = _karr( $repo, ["n\n"], 'delete', '1', '--json' );
    is( $rv->{exit}, 0, 'answering no is an answer, not a failure' )
        or diag $rv->{stderr};

    my $data = _decodes( $rv->{stdout},
        'the whole stream decodes -- no prompt in front of the object' );
    is( $data->{id},      1,       '...and it names the card' );
    is( $data->{deleted}, 0,       '...and reports it was not deleted' );
    is( $data->{title},   'Card one', '...with the title it carries' );

    like( $rv->{stderr}, qr/Delete task 1: Card one\? \[y\/N\] /,
        'the question was asked, on STDERR where dialogue belongs' );
    unlike( $rv->{stdout}, qr/\[y\/N\]/,
        'and nothing of it reached STDOUT' );

    is( _karr( $repo, [], 'show', '1', '--json' )->{exit}, 0,
        'the card is still on the board' );
};

subtest 'answering yes leaves stdout decodable as a whole (#248)' => sub {
    my $repo = _board();

    my $rv = _karr( $repo, ["y\n"], 'delete', '2', '--json' );
    is( $rv->{exit}, 0, 'the delete succeeds' ) or diag $rv->{stderr};

    my $data = _decodes( $rv->{stdout},
        'the whole stream decodes on the answering half too' );
    is( $data->{id},      2, '...and it names the card' );
    is( $data->{deleted}, 1, '...and reports the delete happened' );

    like( $rv->{stderr}, qr/Delete task 2: Card two\? \[y\/N\] /,
        'the question was asked on STDERR' );
    unlike( $rv->{stdout}, qr/\[y\/N\]/,
        'and nothing of it reached STDOUT' );

    isnt( _karr( $repo, [], 'show', '2', '--json' )->{exit}, 0,
        'the card is gone' );
};

subtest 'a batch with mixed answers decodes as one array (#248)' => sub {
    my $repo = _board();

    # Two prompts, two different answers: the case --yes cannot express, and
    # therefore the reason --json without --yes stays a legal invocation
    # instead of being refused.
    my $rv = _karr( $repo, [ "n\n", "y\n" ], 'delete', '3,4', '--json' );
    is( $rv->{exit}, 0, 'the batch exits 0' ) or diag $rv->{stderr};

    my $data = _decodes( $rv->{stdout},
        'two prompts still leave one decodable array behind' );
    is( ref $data, 'ARRAY', 'a batch renders as an array' );
    is( scalar @$data, 2, '...with one entry per id' );
    is( $data->[0]{id},      3, 'the declined card is first' );
    is( $data->[0]{deleted}, 0, '...and was kept' );
    is( $data->[1]{id},      4, 'the confirmed card is second' );
    is( $data->[1]{deleted}, 1, '...and was deleted' );

    unlike( $rv->{stdout}, qr/\[y\/N\]/,
        'neither question reached STDOUT' );
};

subtest 'the plain path keeps the question off stdout too (#248)' => sub {
    my $repo = _board();

    # Without --json there is no object to corrupt, but the same rule decides
    # the channel: `karr delete 1 > kept.txt` used to write the question into
    # the file and show the operator a blank cursor.
    my $rv = _karr( $repo, ["n\n"], 'delete', '5' );
    is( $rv->{exit}, 0, 'answering no exits 0' ) or diag $rv->{stderr};

    like( $rv->{stderr}, qr/Delete task 5: Card five\? \[y\/N\] /,
        'the question is on STDERR' );
    unlike( $rv->{stdout}, qr/\[y\/N\]/,
        'and not on STDOUT' );
    like( $rv->{stdout}, qr/Skipped task 5: Card five/,
        'while the outcome stays on STDOUT, where results live' );
};
}

#### from t/253-log-json-empty-stream.t ####
{
  package T253;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use File::Path qw( make_path );
use App::karr::Encoding qw( json_decode );

# Ticket #253: `karr log` carried a local no-repository answer that printed to
# STDOUT ahead of the `if ($self->json)` branch:
#
#     unless ($git->is_repo) {
#         print "Not a git repository. No log available.\n";
#         return;
#     }
#
# It was unreachable -- $self->git is built from git_root, and git_root refuses
# a non-repository itself -- and it was removed rather than fixed. Which is
# exactly why this file pins the contract instead of the branch: the four
# situations below are every way `karr log` can answer with nothing to show,
# and in each of them a --json caller must be able to decode STDOUT in one
# piece, or find it empty because the command failed. Any future answer written
# for an empty situation has to keep that true (#248: STDOUT carries the
# result, dialogue and notes go to STDERR), and re-liveing the removed branch
# by dropping require_local_board would break the third subtest here.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _git_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or die 'git config failed';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or die 'git config failed';
    return $repo;
}

# The board subtests share one board (k402): empty first, the config ref last.
my $BOARD = _git_repo();

# What a JSON consumer does: decode the stream, not a line picked out of it.
sub _decodes {
    my ( $text, $label ) = @_;
    my $data = eval { json_decode($text) };
    ok( defined $data, $label ) or diag "stdout was: $text";
    return $data;
}

subtest 'a board with no activity answers an empty JSON array (#253)' => sub {
    my $repo = $BOARD;
    is( _run_karr( $repo, 'init', '--name', 'Quiet Board' )->{exit},
        0, 'setup: karr init exits 0' );

    my $rv = _run_karr( $repo, 'log', '--json' );
    is( $rv->{exit}, 0, 'an empty log is a successful read, not a failure' )
        or diag $rv->{stderr};

    my $data = _decodes( $rv->{stdout}, 'the whole stream decodes' );
    is( ref $data, 'ARRAY', '...as an array' );
    is( scalar @$data, 0, '...with no entries in it' );

    # The plain form says it in words; --json must not borrow that sentence.
    my $plain = _run_karr( $repo, 'log' );
    like( $plain->{stdout}, qr/\ANo log entries\.\s*\z/,
        'the plain form is the one that says so in words' );
    unlike( $rv->{stdout}, qr/No log entries/,
        'and none of it leaks into the JSON stream' );
};

subtest 'no board and no repository put nothing on STDOUT (#253)' => sub {
    # The two situations the removed branch was about. Both refuse before any
    # ref is read, so the honest --json answer is an empty stream and exit 1
    # (#135) -- not a sentence a decoder would choke on.
    my $no_board = _git_repo();

    my $rv = _run_karr( $no_board, 'log', '--json' );
    is( $rv->{exit}, 1, 'a repository with no board exits 1' );
    is( $rv->{stdout}, '', '...and writes nothing at all to STDOUT' );
    like( $rv->{stderr}, qr/\QNo karr board in this repository\E/,
        '...with the refusal on STDERR' );

    my $no_repo = tempdir( CLEANUP => 1 );
    make_path("$no_repo/plain");

    my $out = _run_karr( "$no_repo/plain", 'log', '--json' );
    is( $out->{exit}, 1, 'a directory that is no repository exits 1' );
    is( $out->{stdout}, '', '...and writes nothing at all to STDOUT' );
    like( $out->{stderr}, qr/\QNot a git repository. karr requires Git.\E/,
        '...with git_root\'s refusal on STDERR, which is what answers here' );
    unlike( $out->{stdout}, qr/No log available/,
        'the removed branch is gone and did not come back to STDOUT' );
};

subtest 'a filter that matches nothing decodes too (#253)' => sub {
    my $repo = $BOARD;
    is( _run_karr( $repo, 'create', '--title', 'Seed' )->{exit},
        0, 'setup: karr create exits 0' );

    # The fourth empty situation, and the only one reached after the refs have
    # been read: entries exist, the filter keeps none of them.
    for my $argv ( [ 'log', '--json', '--task', '999' ],
        [ 'log', '--json', '--agent', 'nobody-at-all' ] )
    {
        my $label = join ' ', @$argv;
        my $rv = _run_karr( $repo, @$argv );
        is( $rv->{exit}, 0, "karr $label exits 0" ) or diag $rv->{stderr};
        my $data = _decodes( $rv->{stdout}, "karr $label decodes as a whole" );
        is_deeply( $data, [], "karr $label answers an empty array" );
    }
};


subtest 'a half-initialized board notes on STDERR and decodes on STDOUT (#253)' => sub {
    my $repo = $BOARD;

    # The state #135 reads rather than refuses: task refs are there, the config
    # ref is not, so require_local_board prints a note and carries on.
    system( 'git', '-C', $repo, 'update-ref', '-d', 'refs/karr/config' ) == 0
        or die 'update-ref -d failed';

    my $rv = _run_karr( $repo, 'log', '--json' );
    is( $rv->{exit}, 0, 'the half board still reads' ) or diag $rv->{stderr};
    like( $rv->{stderr}, qr/half-initialized/,
        'the note about it is on STDERR' );

    my $data = _decodes( $rv->{stdout},
        'and STDOUT decodes as a whole, note and all kept off it' );
    is( ref $data, 'ARRAY', '...as an array' );
    ok( scalar @$data >= 1, '...carrying the activity that is there' );
};
}

#### from t/260-context-write-to-with-output-flags.t ####
{
  package T260;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );
use Path::Tiny;

# Regression tests for karr board ticket #260.
#
# BUG: `karr context --json --write-to FILE` answered --json and returned
#     before --write-to was looked at, so the file was never written and
#     nothing said so -- exit 0, JSON on stdout, no file. The same class as
#     #225/#226/#254: an option accepted and silently thrown away.
#
# THE RULE, decided by the maintainer with this ticket: --write-to is a SIDE
#     EFFECT and the output flags decide stdout. They were never in conflict.
#     --write-to does not redirect the output; it maintains a block delimited
#     by sentinels karr shares with kanban-md inside a host file (AGENTS.md
#     and the like), replacing it in place on a later run. What goes between
#     those sentinels is Markdown by that interop contract and is not the
#     caller's to choose -- so there is nothing for --json or --compact to
#     decide about the FILE, and no reason for either to cancel the write.
#
#     The same rule settles --compact --write-to, which until now wrote the
#     file and swallowed --compact (the shape #254 left behind). Both now do
#     what they say.
#
# THE CHANNEL: with an output flag stdout belongs to the payload, so the
#     "Context written to X" confirmation moves to stderr there -- the answer
#     #248 gave for `delete`'s prompt, for the same reason: a caller doing
#     `karr context --json --write-to AGENTS.md > ctx.json` must get a file
#     that decodes whole. Without an output flag stdout is prose anyway and
#     the line stays where it was.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _fresh_setup_repo {
    my $repo = tempdir( CLEANUP => 1 );
    is( system( 'git', 'init', '-q', $repo ), 0, 'git init' );
    is( system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ), 0, 'git config email' );
    is( system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ), 0, 'git config name' );

    my $init = _run_karr( $repo, 'init', '--name', 'Context Board' );
    is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

    my $create = _run_karr( $repo, 'create', '--title', 'A card', '--status', 'todo' );
    is( $create->{exit}, 0, 'a card exists' ) or diag $create->{stderr};

    return $repo;
}

# One board for the block (k402): the refused and reading calls leave it as it is.
my $SHARED_REPO;
sub _setup_repo {
    return $SHARED_REPO //= _fresh_setup_repo(@_);
}

my $SENTINEL = qr/<!-- BEGIN kanban-md context -->.*<!-- END kanban-md context -->/s;

subtest '--json --write-to writes the file AND prints the payload (RED)' => sub {
    my $repo = _setup_repo();
    my $host = path($repo)->child('AGENTS.md');
    $host->remove;
    $host->spew_utf8("# AGENTS.md\n\nText of my own.\n");

    my $rv = _run_karr( $repo, 'context', '--json', '--write-to', 'AGENTS.md' );
    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};

    my $content = $host->slurp_utf8;
    like( $content, $SENTINEL, 'the block is in the file' );
    like( $content, qr/Text of my own/, 'the surrounding text survives' );

    my $payload = eval { decode_json( $rv->{stdout} ) };
    ok( $payload, 'stdout decodes as JSON on its own' ) or diag $rv->{stdout};
    is( $payload->{board_name}, 'Context Board', 'and it is the context payload' );

    like( $rv->{stderr}, qr/Context written to AGENTS\.md/,
        'the confirmation went to stderr, so stdout stayed parseable' );
};

subtest '--compact --write-to writes the file AND prints the numbers (RED)' => sub {
    my $repo = _setup_repo();
    my $host = path($repo)->child('AGENTS.md');
    $host->remove;

    my $rv = _run_karr( $repo, 'context', '--compact', '--write-to', 'AGENTS.md' );
    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};

    ok( $host->exists, 'the file was created' );
    like( $host->slurp_utf8, $SENTINEL, 'and carries the block' );

    like( $rv->{stdout}, qr/^board_name=Context Board$/m, 'stdout carries board_name' );
    like( $rv->{stdout}, qr/^total_tasks=1$/m,            'stdout carries total_tasks' );
    unlike( $rv->{stdout}, qr/Context written to/,
        'and not the prose line, which would not be key=value' );

    like( $rv->{stderr}, qr/Context written to AGENTS\.md/, 'the confirmation went to stderr' );
};

subtest '--write-to alone is unchanged (GREEN)' => sub {
    my $repo = _setup_repo();
    my $host = path($repo)->child('AGENTS.md');
    $host->remove;

    my $rv = _run_karr( $repo, 'context', '--write-to', 'AGENTS.md' );
    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};

    like( $host->slurp_utf8, $SENTINEL, 'the block is in the file' );
    like( $rv->{stdout}, qr/Context written to AGENTS\.md/,
        'stdout keeps the prose line when no output flag claims it' );
    is( $rv->{stderr}, '', 'and stderr stays empty' );
};

subtest 'the block is still replaced in place, not appended (RED)' => sub {
    my $repo = _setup_repo();
    my $host = path($repo)->child('AGENTS.md');
    $host->remove;
    $host->spew_utf8("# AGENTS.md\n\nText of my own.\n");

    _run_karr( $repo, 'context', '--json',    '--write-to', 'AGENTS.md' );
    _run_karr( $repo, 'context', '--compact', '--write-to', 'AGENTS.md' );
    _run_karr( $repo, 'context', '--write-to', 'AGENTS.md' );

    my $content = $host->slurp_utf8;
    my $begins = () = $content =~ /<!-- BEGIN kanban-md context -->/g;
    is( $begins, 1, 'three runs across all three renderings leave one block' );
    like( $content, qr/Text of my own/, 'and the host text is still there' );
};

subtest '--json --write-to still refuses a file it cannot read (GREEN, #77)' => sub {
    my $repo = _setup_repo();
    my $dir  = path($repo)->child('AGENTS.md');
    $dir->remove;
    $dir->mkpath;    # a directory where a file is expected

    my $rv = _run_karr( $repo, 'context', '--json', '--write-to', 'AGENTS.md' );
    isnt( $rv->{exit}, 0, 'the unwritable target is reported, not swallowed' );
    like( $rv->{stderr}, qr/AGENTS\.md/, 'and the message names the path' );
};
}

#### from t/40-board-done-cli.t ####
{
  package T40;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

# Ticket #10: `karr board` (and bare `karr`, which routes through
# App::karr::execute -> App::karr::Cmd::Board->new, App/karr.pm:230-237)
# should hide `done` tasks by default and reveal them with --done. This
# file exercises the real CLI/option-parsing layer (bin/karr as a
# subprocess) specifically to pin the bare-`karr --done` plumbing, which
# t/98-terminal-status-config.t cannot reach since it drives Cmd::Board directly.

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

sub _fresh_setup_repo {
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );

    my $init = _run_karr( $repo, 'init', '--name', 'CLI Board' );
    is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

    # 'in-progress' is a require_claim column (ticket #270's own default
    # board config), so its create needs a claim or the create is refused --
    # a fixed, spoken-for name rather than `karr agent-name`, since nothing
    # here reads it back.
    for my $spec (
        [ 'Open work',    'todo',        [] ],
        [ 'In flight',    'in-progress', [ '--claim', 'agent-t40' ] ],
        [ 'Shipped thing', 'done',       [] ],
    ) {
        my ( $title, $status, $extra ) = @$spec;
        my $rv = _run_karr( $repo, 'create', '--title', $title, '--status', $status, @$extra );
        is( $rv->{exit}, 0, "karr create '$title' --status $status succeeds" ) or diag $rv->{stderr};
    }

    return $repo;
}

# One board for the block (k402): the refused and reading calls leave it as it is.
my $SHARED_REPO;
sub _setup_repo {
    return $SHARED_REPO //= _fresh_setup_repo(@_);
}

sub _assert_hides_done {
    my ( $rv, $label ) = @_;
    is( $rv->{exit}, 0, "$label exits successfully" ) or diag $rv->{stderr};
    unlike( $rv->{stdout}, qr/^## Done$/m,        "$label: Done section omitted by default" );
    unlike( $rv->{stdout}, qr/Shipped thing/,     "$label: done task title is hidden" );
    like( $rv->{stdout}, qr/^3 tasks \(1 done hidden\)/m,
        "$label: footer reports the hidden done count" );
}

sub _assert_shows_done {
    my ( $rv, $label ) = @_;
    is( $rv->{exit}, 0, "$label exits successfully" ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/^## Done$/m,      "$label: Done section is rendered" );
    like( $rv->{stdout}, qr/Shipped thing/,   "$label: done task title is visible" );
    unlike( $rv->{stdout}, qr/done hidden/,   "$label: no hidden-count hint" );
}

subtest 'karr board hides done by default; karr board --done reveals it' => sub {
    my $repo = _setup_repo();
    _assert_hides_done( _run_karr( $repo, 'board' ),            'karr board' );
    _assert_shows_done( _run_karr( $repo, 'board', '--done' ),  'karr board --done' );
};

subtest 'bare karr matches karr board, including --done plumbing (App/karr.pm:230-237)' => sub {
    my $repo = _setup_repo();
    _assert_hides_done( _run_karr($repo),              'bare karr' );
    _assert_shows_done( _run_karr( $repo, '--done' ),  'bare karr --done' );
};
}

#### from t/69-frontmatter-delimiter.t ####
{
  package T69;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );

use App::karr::Task;

# Ticket #52: Task::_parse_content matched the closing frontmatter delimiter
# with a bare `---` instead of anchoring it to the start of a line, so the
# non-greedy scan stopped at the first `---` *anywhere* -- including one at the
# end of an ordinary frontmatter value, which YAML::XS dumps unquoted. The
# frontmatter was then cut mid-line and Task->new died with "Missing required
# arguments: id, title".
#
# The severity was in the blast radius, not the parse: every command loads the
# board before doing anything, `delete` included, so one `karr edit N --block
# "waiting ---"` left the board unrepairable through karr -- the only way out
# was a raw `git update-ref -d`. The CLI subtests below are therefore as much
# the point as the unit ones: they assert the board stays *usable*.
#
# kanban-md has never had this bug; splitFrontmatter
# (../kanban-md/internal/task/file.go) scans for the literal "\n---\n".

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _fresh_init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
  is( _run_karr( $repo, 'init', '--name', 'Delimiter Board' )->{exit}, 0, 'board initialized' );
  return $repo;
}

# One board for the block (k402): the refused and reading calls leave it as it is.
my $SHARED_REPO;
sub _init_repo {
    return $SHARED_REPO //= _fresh_init_repo(@_);
}

subtest 'a title ending in --- round-trips instead of truncating the document' => sub {
  my $task = App::karr::Task->new(
    id    => 1,
    title => 'Release v1 ---',
    body  => 'important notes',
  );
  my $md = $task->to_markdown;
  my $back = App::karr::Task->from_string($md);

  is( $back->id,    1,                'id survived the split' );
  is( $back->title, 'Release v1 ---', 'the title kept its trailing ---' );
  is( $back->body,  'important notes', 'the body is the body' );

  # The old failure did not lose the rest of the frontmatter, it demoted it into
  # the body: `updated: ...` and the real `---` ended up as body text.
  unlike( $back->body, qr/^updated:/m, 'no frontmatter leaked into the body' );
  is( $back->updated, $task->updated, 'updated is still a frontmatter field' );
};

subtest 'tags and a block reason ending in --- round-trip' => sub {
  my $task = App::karr::Task->new(
    id      => 7,
    title   => 'Blocked card',
    tags    => [ 'rel---', 'x' ],
    blocked => 'waiting ---',
    body    => 'hello',
  );
  my $back = App::karr::Task->from_string( $task->to_markdown );

  is_deeply( $back->tags, [ 'rel---', 'x' ], 'a tag ending in --- survived' );
  is( $back->block_reason, 'waiting ---', 'a block reason ending in --- survived' );
  is( $back->title,   'Blocked card', 'title untouched' );
  is( $back->body,    'hello',        'body untouched' );
};

subtest 'other string fields ending in --- round-trip' => sub {
  my $task = App::karr::Task->new(
    id       => 9,
    title    => 'Fields',
    assignee => 'someone ---',
    estimate => '3d ---',
    due      => '2026-01-01 ---',
    body     => 'b',
  );
  my $back = App::karr::Task->from_string( $task->to_markdown );

  is( $back->assignee, 'someone ---',    'assignee' );
  is( $back->estimate, '3d ---',         'estimate' );
  is( $back->due,      '2026-01-01 ---', 'due' );
  is( $back->body,     'b',              'body' );
};

subtest 'a horizontal rule inside the body is still body' => sub {
  # The closing delimiter is the *first* line-start `---` after the
  # frontmatter, so a later one in the body must be left alone. This is what
  # stops "anchor it to a line start" from being fixed by making the match
  # greedy instead.
  my $task = App::karr::Task->new( id => 3, title => 'Doc', body => "intro\n---\noutro" );
  my $back = App::karr::Task->from_string( $task->to_markdown );
  is( $back->body, "intro\n---\noutro", 'the rule in the body is preserved' );
  is( $back->title, 'Doc', 'and the frontmatter still parsed' );
};

subtest 'a genuinely malformed document still fails loudly' => sub {
  my $err = '';
  eval { App::karr::Task->from_string("no frontmatter at all\n"); 1 } or $err = $@;
  like( $err, qr/Invalid task format/, 'a document without frontmatter is rejected' );

  $err = '';
  eval { App::karr::Task->from_string("---\nid: 1\ntitle: unterminated\n"); 1 } or $err = $@;
  like( $err, qr/Invalid task format/, 'frontmatter without a closing delimiter is rejected' );
};

subtest 'a block reason ending in --- leaves the whole board usable' => sub {
  my $repo = _init_repo();
  is( _run_karr( $repo, 'create', 'Normal task', '--body', 'hello' )->{exit}, 0, 'task created' );

  my $edit = _run_karr( $repo, 'edit', '1', '--block', 'waiting ---' );
  is( $edit->{exit}, 0, 'the block reason is accepted' );

  # Under #52 all four of these exited 1 with "Missing required arguments: id,
  # title" -- including delete, which is why the board could not be repaired.
  my $list = _run_karr( $repo, 'list' );
  is( $list->{exit}, 0, 'list still works' ) or diag $list->{stderr};
  unlike( $list->{stderr}, qr/Missing required arguments/, 'and does not hit the Task constructor' );
  like( $list->{stdout}, qr/Normal task/, 'the card is listed' );

  is( _run_karr( $repo, 'board' )->{exit}, 0, 'board still works' );

  my $show = _run_karr( $repo, 'show', '1' );
  is( $show->{exit}, 0, 'show still works' );
  like( $show->{stdout}, qr/^Blocked:\s+waiting ---$/m, 'the block reason renders in full' );
  like( $show->{stdout}, qr/^hello$/m, 'the body is still just the body' );

  is( _run_karr( $repo, 'delete', '1', '--yes' )->{exit}, 0, 'delete can still remove the card' );
};

subtest 'a title and a tag ending in --- leave the board usable' => sub {
  my $repo = _init_repo();
  is(
    _run_karr( $repo, 'create', 'Release v1 ---', '--tags', 'rel---,x', '--body', 'important notes' )->{exit},
    0, 'task created'
  );

  my $list = _run_karr( $repo, 'list' );
  is( $list->{exit}, 0, 'list still works' ) or diag $list->{stderr};
  like( $list->{stdout}, qr/\QRelease v1 ---\E/, 'the full title is listed, not a truncated one' );

  my $show = _run_karr( $repo, 'show', '2', '--json' );
  is( $show->{exit}, 0, 'show --json still works' );
  my $data = decode_json( $show->{stdout} );
  is( $data->{title}, 'Release v1 ---', 'title survived the ref round trip' );
  is_deeply( $data->{tags}, [ 'rel---', 'x' ], 'tags survived the ref round trip' );
  is( $data->{body}, 'important notes', 'body is not the leftover frontmatter' );
};
}

done_testing;
