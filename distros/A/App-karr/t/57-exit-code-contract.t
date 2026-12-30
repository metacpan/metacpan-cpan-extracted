#!/usr/bin/env perl
# What a command reports and writes: the exit-code contract (k22, ADR 0002),
# batches with a bad id (k61, once t/100) and writes that change nothing (k231,
# once t/231). Each part was a file of its own (k402).
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();

#### from t/57-exit-code-contract.t ####
{
  package T57;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

# Exit-code contract matrix for ticket #22 / ADR 0002
# (docs/adr/0002-exit-code-contract.md).
#
#   0  success (including no-op successes like re-archiving)
#   1  runtime failure: not found, board missing, not a git repo, a Git/sync
#      failure, a destructive command refused for want of --yes
#   2  usage error: unknown command, unknown option, invalid option value,
#      surplus or missing positional argument
#
# This pins the *exact* code, unlike the sibling CLI error tests (t/43,
# t/44) which mostly assert only a non-zero exit. Two mechanisms
# back the contract and both are exercised here:
#   - the central handler in bin/karr classifies uncaught command-body dies
#     into 1 (runtime) vs 2 (usage, by a stable leading marker);
#   - App::karr::Role::ExitCodes (and the root's _print_help) remap
#     MooX::Options option-parse errors from 1 to 2.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _git_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die "git init failed";
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
    return $repo;
}

# A git repo with an initialized board and one seeded task (id 1).
sub _fresh_board_repo {
    my $repo = _git_repo();
    is( _run_karr( $repo, 'init', '--name', 'Contract Board' )->{exit},
        0, 'setup: karr init exits 0' );
    is( _run_karr( $repo, 'create', '--title', 'Sentinel', '--status', 'todo' )->{exit},
        0, 'setup: karr create exits 0' );
    return $repo;
}

# One board for the block (k402): the refused and reading calls leave it as it is.
my $SHARED_REPO;
sub _board_repo {
    return $SHARED_REPO //= _fresh_board_repo(@_);
}

# ------------------------------------------------------------------ exit 0

subtest 'success paths exit 0' => sub {
    my $repo = _board_repo();

    is( _run_karr( $repo, 'board' )->{exit},   0, 'board exits 0' );
    is( _run_karr( $repo, 'list' )->{exit},    0, 'list exits 0' );
    is( _run_karr( $repo, 'show', 1 )->{exit}, 0, 'show 1 exits 0' );

    # A no-op success: re-archiving an already-archived task stays 0 (ADR 0002
    # calls this out explicitly).
    # Card 2 is the one archived: the block's board keeps card 1 in todo.
    is( _run_karr( $repo, 'create', '--title', 'Archive me' )->{exit}, 0, 'setup: card 2' );
    is( _run_karr( $repo, 'archive', 2 )->{exit}, 0, 'first archive exits 0' );
    my $again = _run_karr( $repo, 'archive', 2 );
    is( $again->{exit}, 0, 're-archiving an archived task is a no-op success (0)' );
    like( $again->{stdout}, qr/already archived/i, 'and says so on stdout' );
};

subtest 'help requests exit 0 (not a usage error)' => sub {
    my $repo = _board_repo();

    is( _run_karr( $repo, '--help' )->{exit}, 0, 'root --help exits 0' );
    is( _run_karr( $repo, '-h' )->{exit},     0, 'root -h exits 0' );
    is( _run_karr( $repo, 'show', '--help' )->{exit},
        0, 'subcommand --help exits 0' );
};

# ------------------------------------------------------------------ exit 1

subtest 'runtime failures exit 1' => sub {
    my $repo = _board_repo();

    my $nf = _run_karr( $repo, 'show', 99 );
    is( $nf->{exit}, 1, 'not found exits 1' );
    like( $nf->{stderr}, qr/\b99\b/, 'not-found stderr names the id' );

    # Board missing: a git repo with no refs/karr/* board.
    my $empty = _git_repo();
    my $bm = _run_karr( $empty, 'show', 1 );
    is( $bm->{exit}, 1, 'board missing exits 1' );

    # A destructive command refused for want of --yes is a runtime refusal, not
    # a usage error: the invocation was well-formed, karr just declines to act.
    my $imp = _run_karr( $repo, 'import', '.' );
    is( $imp->{exit}, 1, 'import without --yes exits 1 (runtime refusal)' );
    like( $imp->{stderr}, qr/--yes/, 'import refusal stderr mentions --yes' );
};

subtest 'a Git/sync failure exits 1' => sub {
    my $repo = _board_repo();

    # A remote that cannot possibly be reached, offline and deterministic.
    system( 'git', '-C', $repo, 'remote', 'add', 'origin', '/nonexistent/karr-bogus.git' );

    my $rv = _run_karr( $repo, 'sync' );
    is( $rv->{exit}, 1, 'karr sync against a broken remote exits 1' );
    system( 'git', '-C', $repo, 'remote', 'remove', 'origin' ) == 0
        or die 'git remote remove failed';
};

subtest 'not a git repository exits 1' => sub {
    # A directory that is not inside any git repository. tempdir lives under the
    # system temp dir, whose ancestors are not git repos, so discovery fails.
    my $bare = tempdir( CLEANUP => 1 );
    my $rv = _run_karr( $bare, 'list' );
    is( $rv->{exit}, 1, 'list outside a git repo exits 1' );
    like( $rv->{stderr}, qr/not a git repository/i, 'stderr explains why' );
};

# ------------------------------------------------------------------ exit 2

subtest 'usage errors exit 2' => sub {
    my $repo = _board_repo();

    my $uc = _run_karr( $repo, 'definitely-not-a-command' );
    is( $uc->{exit}, 2, 'unknown command exits 2' );
    like( $uc->{stderr}, qr/\QUnknown command\E/, 'unknown-command stderr' );

    my $surplus = _run_karr( $repo, 'show', 1, 2, 3 );
    is( $surplus->{exit}, 2, 'surplus positional exits 2' );

    # Missing required positional: `move` with no id dies "Usage: karr move ..."
    my $missing = _run_karr( $repo, 'move' );
    is( $missing->{exit}, 2, 'missing required positional exits 2' );
    like( $missing->{stderr}, qr/^Usage:/m, 'missing-positional stderr is a Usage: line' );

    # A "Usage:" die from a board-less command too.
    my $gr = _run_karr( $repo, 'get-refs' );
    is( $gr->{exit}, 2, 'get-refs with no ref exits 2' );
};

subtest 'unknown option exits 2 on every command shape' => sub {
    my $repo = _board_repo();

    # Root option parsing.
    is( _run_karr( $repo, '--totally-bogus' )->{exit},
        2, 'unknown option on the root exits 2' );

    # A subcommand that inherits ExitCodes via BoardDiscovery.
    is( _run_karr( $repo, 'list', '--totally-bogus' )->{exit},
        2, 'unknown option on a board command exits 2' );

    # A board-less command that composes ExitCodes directly.
    is( _run_karr( $repo, 'agent-name', '--totally-bogus' )->{exit},
        2, 'unknown option on agent-name exits 2' );
    is( _run_karr( $repo, 'skill', '--totally-bogus' )->{exit},
        2, 'unknown option on skill exits 2' );
};

# ------------------------------------------------------- 1 vs 2 for the id "0"

# Ticket #239. `my $id = $pos[0] or die "Usage: ..."` in move, archive, delete,
# edit and handoff read the given-but-false id "0" as "no id was passed at all"
# and answered a usage error (2), while `show` -- which never had that guard --
# called it a missing task (1). Card numbers start at 1, so no reachable card
# was lost; what split was this contract, and ADR 0002 makes it a promise to
# agents that script the CLI. An agent whose id arithmetic produced a 0 heard
# "no such card" from one command and "you mistyped" from five others -- the
# one distinction the two codes exist to draw, landing on the wrong side. Third
# instance of the truthiness-guard root behind #153 and #230, and fixed the
# same way there: `defined && length`.
subtest 'the id 0 is a missing task (1), never a usage error (2)' => sub {
    my $repo = _board_repo();

    my @invocations = (
        [ 'show',    '0' ],
        [ 'move',    '0', 'todo' ],
        [ 'archive', '0' ],
        [ 'delete',  '0', '--yes' ],
        [ 'edit',    '0', '--title', 'x' ],
        [ 'handoff', '0', '--claim', 'some-agent' ],
    );

    for my $argv (@invocations) {
        my $label = join ' ', @$argv;
        my $rv = _run_karr( $repo, @$argv );
        is( $rv->{exit}, 1, "karr $label exits 1 (runtime: no such task)" )
            or diag $rv->{stderr};
        like( $rv->{stderr}, qr/\QTask 0 not found\E/,
            "karr $label names the id it could not find" );
        unlike( $rv->{stderr}, qr/^Usage:/m,
            "karr $label does not answer with a usage line" );
    }
};

subtest 'the single id and the comma list agree about 0' => sub {
    my $repo = _board_repo();

    # parse_ids('0') has always returned the one-element list ("0"), so the
    # emptiness guard under it (ticket #152, `die ... unless @ids`) never fired
    # for a 0 either: `karr move 0,1 todo` already reported "Task 0 not found"
    # and exited 1 while `karr move 0 todo` exited 2. Two spellings of the same
    # argument, two contradictory answers -- now one.
    my $single = _run_karr( $repo, 'move', '0',   'todo' );
    my $list   = _run_karr( $repo, 'move', '0,1', 'todo' );

    is( $single->{exit}, 1, 'karr move 0 todo exits 1' )
        or diag $single->{stderr};
    is( $list->{exit}, 1, 'karr move 0,1 todo exits 1' )
        or diag $list->{stderr};
    like( $list->{stderr}, qr/\QTask 0 not found\E/,
        'the list form still reports the 0 as missing' );
};

subtest 'what stays a usage error: no id at all, and an id list that is empty' => sub {
    my $repo = _board_repo();

    # The branch the "0" was wrongly falling into is for a genuinely absent id.
    for my $argv (
        ['move'], ['archive'], [ 'edit', '--title', 'x' ],
        [ 'delete', '--yes' ], [ 'handoff', '--claim', 'some-agent' ],
    ) {
        my $label = join ' ', @$argv;
        my $rv = _run_karr( $repo, @$argv );
        is( $rv->{exit}, 2, "karr $label (no id) still exits 2" )
            or diag $rv->{stderr};
        like( $rv->{stderr}, qr/^Usage:/m, "karr $label answers a Usage: line" );
    }

    # And, via the #152 guard below it, for an id argument that is present but
    # splits to no ids -- the shell-built list that came out empty.
    for my $argv (
        [ 'move', ',', 'todo' ], ['archive', ','],
        [ 'edit', ',', '--title', 'x' ], [ 'delete', ',', '--yes' ],
    ) {
        my $label = join ' ', @$argv;
        my $rv = _run_karr( $repo, @$argv );
        is( $rv->{exit}, 2, "karr $label (empty id list) still exits 2" )
            or diag $rv->{stderr};
    }

    # A non-numeric id is NOT that branch and never was: "abc" is truthy, so it
    # passed the old guard too, reached find_task and came back as a missing
    # task (1). Pinned because #239 asked whether the conversion could tip it
    # into a usage error -- it cannot. These guards only ever see the argument
    # that is absent and the one that names no ids; deciding whether a present
    # id exists is find_task's job, and its answer is a runtime failure.
    my $abc = _run_karr( $repo, 'move', 'abc', 'todo' );
    is( $abc->{exit}, 1, 'karr move abc todo exits 1: a bad id is not a typo' )
        or diag $abc->{stderr};
    like( $abc->{stderr}, qr/\QTask abc not found\E/,
        'and reports it as a task that does not exist' );
    unlike( $abc->{stderr}, qr/^Usage:/m, 'not as a usage error' );
};

# ------------------------------------------ 1 vs 2 for the config key "0"

# Ticket #244, the last site of the shape above: `my $key = $pos[1] or die
# "Usage: ..."` in Cmd::Config, once for `get` and once for `set`. Same split
# as the ids -- `karr config get 0` answered a usage error (2) where every
# other unknown key answers "Unknown key" (1) -- but a key, not an id, which is
# why #239 left it standing rather than taking it along.
#
# Pinned here even though the class is already pinned three times, because
# nothing else can fail when these two lines change: the ids above are a
# different command surface with a different message pair, and the second of
# the two sites (set) is exactly the kind that gets fixed halfway. The last
# assertion is the reason the value below it is guarded with // and not with
# `or`: "0" is a legal value for foundation.enabled, so a falsy value must
# still be written.
subtest 'the config key 0 is an unknown key (1), never a usage error (2)' => sub {
    my $repo = _board_repo();

    my $get = _run_karr( $repo, 'config', 'get', '0' );
    is( $get->{exit}, 1, 'karr config get 0 exits 1 (runtime: no such key)' )
        or diag $get->{stderr};
    like( $get->{stderr}, qr/\QUnknown key: 0\E/,
        'and names the key it could not resolve' );
    unlike( $get->{stderr}, qr/^Usage:/m, 'not a usage line' );

    my $set = _run_karr( $repo, 'config', 'set', '0', 'x' );
    is( $set->{exit}, 1, 'karr config set 0 x exits 1 (runtime: not writable)' )
        or diag $set->{stderr};
    unlike( $set->{stderr}, qr/^Usage:/m, 'not a usage line either' );

    # The branch those two were wrongly falling into is for a key that is
    # genuinely absent, and it stays a usage error.
    for my $argv ( [ 'config', 'get' ], [ 'config', 'set' ],
        [ 'config', 'set', 'claim_timeout' ] )
    {
        my $label = join ' ', @$argv;
        my $rv = _run_karr( $repo, @$argv );
        is( $rv->{exit}, 2, "karr $label (nothing to act on) still exits 2" )
            or diag $rv->{stderr};
        like( $rv->{stderr}, qr/^Usage:/m, "karr $label answers a Usage: line" );
    }

    # A falsy *value* is a value, and always was: the guard on $pos[2] is //.
    is( _run_karr( $repo, 'config', 'set', 'foundation.enabled', '0' )->{exit},
        0, 'karr config set foundation.enabled 0 still writes the falsy value' );
    my $read = _run_karr( $repo, 'config', 'get', 'foundation.enabled' );
    is( $read->{exit},   0,     'and reading it back exits 0' );
    like( $read->{stdout}, qr/\A0\s*\z/, 'with the 0 that was written' );
};
}

#### from t/100-batch-partial-failure.t ####
{
  package T100;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );

# Ticket #61: move, edit and delete died on the first missing id *inside* the
# loop, so every id after it was silently skipped. `karr move 4,999,5 todo`
# moved 4, reported 999 on STDERR, and never looked at 5 -- and which ids
# survived depended on where the bad one sat in the list, so `move 1,999` and
# `move 999,1` did different things to the same board.
#
# ADR 0002 (docs/adr/0002-exit-code-contract.md) settled the contract this
# pins: "partial success is committed, the exit code reports the failure (1)".
# kanban-md's runBatch (cmd/root.go) does the same -- every id is attempted,
# per-id failures are printed, and the batch still returns 1 if any of them
# failed. `archive` was the only karr command that already behaved that way.
#
# The other half of the contract is that a *usage* error is not a per-id
# failure: `move 1,2,3 bogus-status` is wrong for every id at once, so it
# rejects the whole invocation with exit 2 and touches nothing (ticket #54's
# rule, pinned in t/77). A batch runner that swallowed those would quietly
# demote them to exit 1.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

# One throwaway board for the block (k402), a different id trio per subtest.
# Never the developer's real board.
my $repo = tempdir( CLEANUP => 1 );
system( 'git', 'init', '-q', $repo ) == 0                                  or die 'git init';
system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' ) == 0     or die 'git config';
is( _run_karr( $repo, 'init', '--name', 'Batch Board' )->{exit}, 0,
    'setup: karr init exits 0' );
for my $i ( 1 .. 17 ) {
    is( _run_karr( $repo, 'create', "Task $i" )->{exit}, 0,
        "setup: task $i created" );
}

sub _status_of {
    my ( $repo, $id ) = @_;
    my $rv = _run_karr( $repo, 'show', $id );
    return 'MISSING' unless $rv->{exit} == 0;
    my ($status) = $rv->{stdout} =~ /^Status:\s+(\S+)/m;
    return defined $status ? $status : 'UNKNOWN';
}

# ---------------------------------------------------------------------------
# the bad id sits in the middle: every good id either side of it is applied
# ---------------------------------------------------------------------------

subtest 'move: a missing id in the middle does not skip the ids after it' => sub {
    my $rv = _run_karr( $repo, 'move', '1,999,3', 'todo' );

    is( $rv->{exit}, 1, 'partial batch failure exits 1 (ADR 0002)' );
    like( $rv->{stderr}, qr/Task 999 not found/, 'STDERR names the missing id' );
    like( $rv->{stderr}, qr/1 of 3 ids failed/,
        'STDERR says how much of the batch failed' );

    is( _status_of( $repo, 1 ), 'todo', 'the id before the bad one moved' );
    is( _status_of( $repo, 3 ), 'todo', 'the id AFTER the bad one moved too' );
};

subtest 'edit: a missing id in the middle does not skip the ids after it' => sub {
    my $rv = _run_karr( $repo, 'edit', '4,999,6', '--title', 'Renamed' );

    is( $rv->{exit}, 1, 'partial batch failure exits 1' );
    like( $rv->{stderr}, qr/Task 999 not found/, 'STDERR names the missing id' );
    like( $rv->{stderr}, qr/1 of 3 ids failed/,
        'STDERR says how much of the batch failed' );

    like( _run_karr( $repo, 'show', 4 )->{stdout}, qr/Renamed/,
        'the id before the bad one was edited' );
    like( _run_karr( $repo, 'show', 6 )->{stdout}, qr/Renamed/,
        'the id AFTER the bad one was edited too' );
};

subtest 'delete: a missing id in the middle does not skip the ids after it' => sub {
    my $rv = _run_karr( $repo, 'delete', '7,999,9', '--yes' );

    is( $rv->{exit}, 1, 'partial batch failure exits 1' );
    like( $rv->{stderr}, qr/Task 999 not found/, 'STDERR names the missing id' );
    like( $rv->{stderr}, qr/1 of 3 ids failed/,
        'STDERR says how much of the batch failed' );

    is( _status_of( $repo, 7 ), 'MISSING', 'the id before the bad one was deleted' );
    is( _status_of( $repo, 9 ), 'MISSING', 'the id AFTER the bad one was deleted too' );
    isnt( _status_of( $repo, 8 ), 'MISSING', 'and an id not in the batch is untouched' );
};

subtest 'archive: keeps the behaviour it already had' => sub {
    my $rv = _run_karr( $repo, 'archive', '10,999,11' );

    is( $rv->{exit}, 1, 'partial batch failure exits 1' );
    like( $rv->{stderr}, qr/Task 999 not found/, 'STDERR names the missing id' );
    like( $rv->{stderr}, qr/1 of 3 ids failed/,
        'STDERR says how much of the batch failed' );
    is( _status_of( $repo, 10 ), 'archived', 'the id before the bad one archived' );
    is( _status_of( $repo, 11 ), 'archived', 'the id after the bad one archived' );
};

subtest 'an all-good batch still exits 0 and says nothing on STDERR' => sub {
    my $rv = _run_karr( $repo, 'move', '13,14,15', 'todo' );
    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
    is( $rv->{stderr}, '', 'nothing on STDERR' );
    is( _status_of( $repo, $_ ), 'todo', "task $_ moved" ) for 13 .. 15;
};

# ---------------------------------------------------------------------------
# the outcome does not depend on where the bad id sits
# ---------------------------------------------------------------------------

subtest 'the surviving ids do not depend on the order of the list' => sub {
    # `move 1,999` moved 1 and `move 999,1` moved nothing: the sharpest form
    # of the bug. The subtests above have a good id in front of the bad one.
    my $rv = _run_karr( $repo, 'move', '999,12', 'todo' );

    is( $rv->{exit}, 1, 'move 999,12 exits 1' );
    is( _status_of( $repo, 12 ), 'todo',
        'the good id is applied although the bad one comes first' );
};

# ---------------------------------------------------------------------------
# --json: the results array is produced even when part of the batch failed
# ---------------------------------------------------------------------------

subtest '--json still emits parseable results for a partly failed batch' => sub {
    my $rv = _run_karr( $repo, 'move', '16,999,17', 'todo', '--json' );
    is( $rv->{exit}, 1, 'exit 1' );

    my $data = eval { decode_json( $rv->{stdout} ) };
    is( ref $data, 'ARRAY', 'STDOUT is a JSON array' )
        or diag "stdout was: $rv->{stdout}";
    return unless ref $data eq 'ARRAY';

    is( scalar @$data, 3, 'one entry per id in the batch' );
    is( $data->[0]{id}, 16, 'first entry is the first id' );
    is( $data->[1]{id}, 999, 'the failed id is reported as a number, not a string' );
    like( $data->[1]{error}, qr/not found/, 'and carries the reason' );
    ok( !exists $data->[2]{error}, 'the id after the bad one succeeded' );
};

# ---------------------------------------------------------------------------
# usage errors are still usage errors: whole invocation rejected, exit 2
# ---------------------------------------------------------------------------

subtest 'an invalid status rejects the whole batch with exit 2 and writes nothing' => sub {
    # The `edit --status` row is t/77's "a batch edit is rejected".
    for my $case ( [ 'move', [ 'move', '2,5,8', 'totally-invalid' ] ] )
    {
        my ( $name, $argv ) = @$case;
        my $rv = _run_karr( $repo, @$argv );
        is( $rv->{exit}, 2, "$name with a bad status is a usage error (2), not 1" );
        like( $rv->{stderr}, qr/Usage error: invalid status/,
            "$name says which value was wrong, once" );
        unlike( $rv->{stderr}, qr/ids failed/,
            "$name does not report it as a per-id batch failure" );
    }

    is( _status_of( $repo, $_ ), 'backlog', "task $_ untouched" ) for 2, 5, 8;
};
}

#### from t/231-writes-that-change-nothing.t ####
{
  package T231;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use App::karr::Git;
use JSON::MaybeXS qw( decode_json );

# Ticket #231. Two commands wrote a card they had changed in no way:
#
#   karr move 5 backlog        # card 5 is already at backlog
#   -> Moved task 5: backlog -> backlog     (updated stamped, move logged)
#
#   karr edit 3                # not one field option
#   -> Updated task 3: K3                   (updated stamped, edit logged)
#
# The write is what costs: App::karr::BoardStore/save_task_cas stamps `updated`
# on every write and App::karr::Role::BoardAccess/save_task appends the
# activity-log entry at the same door. `updated` is the field karr-foundation's
# drain reads to tell a stuck card from a worked one (t/31-foundation-drain.t),
# and `context` and `metrics` read it too -- so a command that changed nothing
# and wrote anyway forged that signal and put an entry in the log for an event
# that did not happen.
#
# The two answers differ on purpose, both out of ADR 0002:
#
#   * `move` to the status the card already has is a request whose outcome
#     already holds -- "a no-op like re-archiving an archived task", which the
#     ADR files under exit 0. It reports "Task N is already at X" and, under
#     --json, `changed: false`. kanban-md answers the same way
#     (internal/board/mutate.go:101-104), and `karr archive` on an archived
#     card already did here.
#
#   * `edit` with no field option is not a request at all: no field is named,
#     so there is no state to reach. That is "an argument list that is
#     syntactically fine but semantically empty", which
#     App::karr::Role::ExitCodes/usage_error exists for -- exit 2.
#
# Every subtest below carries its counterproof: the same command with something
# real to do still stamps `updated` and still logs.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

# Always a throwaway repo; never the developer's real board.
sub _setup_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
      or die 'git config failed';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
      or die 'git config failed';

    is( _run_karr( $repo, 'init', '--name', 'Ticket231 Board' )->{exit}, 0,
        'setup: karr init exits 0' );
    is( _run_karr( $repo, 'create', 'K1' )->{exit}, 0, 'setup: card 1 created' );
    is( _run_karr( $repo, 'create', 'K2' )->{exit}, 0, 'setup: card 2 created' );

    return $repo;
}

sub _field_of {
    my ( $repo, $id, $label ) = @_;
    my $rv = _run_karr( $repo, 'show', $id );
    my ($value) = $rv->{stdout} =~ /^\Q$label\E:\s+(\S+)/m;
    return defined $value ? $value : '';
}

sub _updated_of { _field_of( $_[0], $_[1], 'Updated' ) }

# The actions in the activity log, in order. A write that landed has an entry
# here; one that did not, has none.
sub _log_actions {
    my ( $repo, $id ) = @_;
    my $rv = _run_karr( $repo, 'log', '--json', '--task', $id );
    my $data = eval { decode_json( $rv->{stdout} ) };
    return () unless ref $data eq 'ARRAY';
    return map { $_->{action} } @$data;
}

# `updated` has one-second resolution, so a same-second write would be
# invisible to the assertions below. The card is written back with an old stamp
# instead of waiting for the next second (k402): save_task_ref does not stamp,
# so "untouched" reads as the old stamp and any karr write replaces it.
my $OLD = '2020-01-01T00:00:00Z';

sub _backdate {
    my ( $repo, $id ) = @_;
    my $git  = App::karr::Git->new( dir => $repo );
    my $task = $git->load_task_ref($id);
    $task->updated($OLD);
    $git->save_task_ref($task);
    is( _updated_of( $repo, $id ), $OLD, "setup: card $id carries the old stamp" );
    return $OLD;
}

# Four boards for the block: no-ops, real writes, the bare edit, claims.
my $noop   = _setup_repo();
my $writes = _setup_repo();
my $bare   = _setup_repo();
my $claims = _setup_repo();
is( _run_karr( $claims, 'create', 'K3' )->{exit}, 0, 'setup: card 3 for the claim cases' );

subtest 'a move to the status the card already has writes nothing' => sub {
    my $repo = $noop;

    my $before     = _backdate( $repo, 1 );
    my @before_log = _log_actions( $repo, 1 );

    my $rv = _run_karr( $repo, 'move', '1', 'backlog' );
    is( $rv->{exit}, 0, 'exit 0 -- a no-op is success, the way ADR 0002 has it' )
        or diag $rv->{stderr};
    like( $rv->{stdout}, qr/^Task 1 is already at backlog: K1$/m,
        'and it says the card is already there' );
    unlike( $rv->{stdout}, qr/Moved task/,
        'instead of reporting a move from backlog to backlog' );

    is( _updated_of( $repo, 1 ), $before,
        '`updated` is untouched -- the field the drain reads was being forged' );
    is_deeply( [ _log_actions( $repo, 1 ) ], \@before_log,
        'and the activity log gained no entry for an event that did not happen' );
};

subtest 'a batch decides per id, not once for the whole list' => sub {
    my $repo = $noop;
    is( _run_karr( $repo, 'move', '2', 'todo' )->{exit}, 0, 'setup: card 2 is at todo' );

    my $rv = _run_karr( $repo, 'move', '1,2', 'backlog', '--json' );
    is( $rv->{exit}, 0, 'the batch exits 0' ) or diag $rv->{stderr};

    my $data = eval { decode_json( $rv->{stdout} ) };
    is( ref $data, 'ARRAY', 'two ids are an array' ) or diag $rv->{stdout};
    ok( !$data->[0]{changed}, 'card 1 was already at backlog: changed false' );
    ok( $data->[1]{changed},  'card 2 came back from todo: changed true' );
    is( $data->[1]{old_status}, 'todo', 'and reports where it came from' );
};

subtest '--json says changed: false, and a real move says true' => sub {
    my $repo = $noop;

    my $rv = _run_karr( $repo, 'move', '1', 'backlog', '--json' );
    is( $rv->{exit}, 0, 'move --json onto the same status exits 0' ) or diag $rv->{stderr};
    my $data = eval { decode_json( $rv->{stdout} ) };
    is( ref $data, 'HASH', 'a single id is still a bare object' ) or diag $rv->{stdout};

    ok( exists $data->{changed}, 'the result carries `changed`' );
    ok( !$data->{changed},
        'which is false -- a JSON reader never sees the human line' );
    is( $data->{id},         1,         'the id is reported' );
    is( $data->{old_status}, 'backlog', 'old_status holds the status the card has' );
    is( $data->{new_status}, 'backlog', 'and so does new_status' );

    # The counterproof for the field: it is on both answers, so a reader tests
    # its value rather than its existence.
    my $moved = _run_karr( $repo, 'move', '1', 'todo', '--json' );
    is( $moved->{exit}, 0, 'a real move exits 0' ) or diag $moved->{stderr};
    my $moved_data = eval { decode_json( $moved->{stdout} ) };
    ok( $moved_data->{changed}, 'and reports changed: true' ) or diag $moved->{stdout};
    is( $moved_data->{old_status}, 'backlog', 'from backlog' );
    is( $moved_data->{new_status}, 'todo',    'to todo' );
};

subtest 'a move that really moves the card still stamps and still logs' => sub {
    my $repo = $writes;

    my $before = _backdate( $repo, 1 );

    my $rv = _run_karr( $repo, 'move', '1', 'todo' );
    is( $rv->{exit}, 0, 'the move goes through' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/^Moved task 1: backlog -> todo$/m, 'and reports it' );

    isnt( _updated_of( $repo, 1 ), $before, '`updated` moved with the card' );
    is_deeply( [ _log_actions( $repo, 1 ) ], [ 'create', 'move' ],
        'and the move is in the activity log' );
};

subtest 'edit with no field option is a usage error and writes nothing' => sub {
    my $repo = $bare;

    my $before     = _backdate( $repo, 1 );
    my @before_log = _log_actions( $repo, 1 );

    my $rv = _run_karr( $repo, 'edit', '1' );
    is( $rv->{exit}, 2, 'exit 2 -- an invocation that names nothing to change' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stderr}, qr/no changes specified/, 'and says what is missing' );
    unlike( $rv->{stdout}, qr/Updated task/,
        'nothing claims the card was updated' );

    is( _updated_of( $repo, 1 ), $before, '`updated` is untouched' );
    is_deeply( [ _log_actions( $repo, 1 ) ], \@before_log,
        'and no edit entry was appended' );

    # An output option is not a field: it says how the result is printed, not
    # what it is.
    my $json = _run_karr( $repo, 'edit', '1', '--json' );
    is( $json->{exit}, 2, 'edit --json alone is refused the same way' )
        or diag $json->{stdout} . $json->{stderr};
    is( _updated_of( $repo, 1 ), $before, 'and wrote nothing either' );
};

subtest 'an edit that names a field still stamps and still logs' => sub {
    my $repo = $writes;

    my $before = _backdate( $repo, 2 );

    my $rv = _run_karr( $repo, 'edit', '2', '-a', 'a real note' );
    is( $rv->{exit}, 0, 'the edit goes through' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/^Updated task 2: K2$/m, 'and reports it' );

    isnt( _updated_of( $repo, 2 ), $before, '`updated` moved with the change' );
    is_deeply( [ _log_actions( $repo, 2 ) ], [ 'create', 'edit' ],
        'and the edit is in the activity log' );

    # --release and --unblock carry no value, so they have to count as fields
    # in their own right -- `edit ID --release` is how a stale claim is broken
    # and must not become a usage error (ticket #150, t/303). Out of backlog
    # first: a card there holds no claim (ticket k306).
    my $claim = _run_karr( $repo, 'edit', '1', '--claim', 'agent-fox' );
    is( $claim->{exit}, 0, 'edit --claim goes through' ) or diag $claim->{stderr};
    my $release = _run_karr( $repo, 'edit', '1', '--release' );
    is( $release->{exit}, 0, 'and edit --release on its own is not a usage error' )
        or diag $release->{stderr};
    is( _field_of( $repo, 1, 'Claimed' ), '', 'the claim is gone' );
};

subtest 'the reopen release of #224 is neither skipped nor silently taken' => sub {
    my $repo = $claims;

    is( _run_karr( $repo, 'move', '1', 'in-progress', '--claim', 'alpha-one' )->{exit},
        0, 'setup: alpha-one takes the card up' );
    is( _run_karr( $repo, 'move', '1', 'done', '--claim', 'alpha-one' )->{exit},
        0, 'setup: alpha-one finishes it' );
    is( _field_of( $repo, 1, 'Claimed' ), 'alpha-one', 'setup: the finisher is on the card' );

    my $before = _backdate( $repo, 1 );

    # done -> done is terminal to terminal, which is exactly the pair the #224
    # release cannot fire on -- so the short-circuit in front of it takes
    # nothing away. The claim has to survive this, as provenance (#223).
    my $again = _run_karr( $repo, 'move', '1', 'done' );
    is( $again->{exit}, 0, 'moving a done card to done is a no-op' ) or diag $again->{stderr};
    like( $again->{stdout}, qr/already at done/, 'and says so' );
    is( _field_of( $repo, 1, 'Claimed' ), 'alpha-one',
        'the claim was not released behind the short-circuit' );
    is( _updated_of( $repo, 1 ), $before, 'and nothing was written' );

    # And the release itself still happens where it always did: a real reopen.
    my $reopen = _run_karr( $repo, 'move', '1', 'todo' );
    is( $reopen->{exit}, 0, 'the reopen goes through' ) or diag $reopen->{stderr};
    is( _field_of( $repo, 1, 'Claimed' ), '',
        'and it still releases the claim (#224 intact)' );
    isnt( _updated_of( $repo, 1 ), $before, 'that one did write' );
};

subtest 'move --claim onto the same status is a change and is written' => sub {
    my $repo = $claims;
    # In todo: backlog holds no claim (ticket k306), so there a claim-only
    # move is refused -- t/306-backlog-held-back.t pins that side.
    is( _run_karr( $repo, 'move', '2', 'todo' )->{exit}, 0, 'setup: card 2 in todo' );

    my $before = _backdate( $repo, 2 );

    # Deliberately not kanban-md's answer. It short-circuits in front of its
    # claim handling and drops the claim; karr's claims expire and gate `pick`,
    # so an agent taking over a card whose claim ran out -- without moving it to
    # another column first -- must not be told nothing happened while nothing
    # did.
    my $rv = _run_karr( $repo, 'move', '2', 'todo', '--claim', 'agent-fox' );
    is( $rv->{exit}, 0, 'move --claim onto the same status goes through' )
        or diag $rv->{stderr};
    is( _field_of( $repo, 2, 'Claimed' ), 'agent-fox', 'the claim landed' );
    isnt( _updated_of( $repo, 2 ), $before, 'the write happened' );
    is_deeply( [ _log_actions( $repo, 2 ) ], [ 'create', 'move', 'move' ],
        'and it is in the activity log, because something did change' );
};

subtest 'a same-status move is not asked for a claim it does not need' => sub {
    my $repo = $claims;

    is( _run_karr( $repo, 'move', '3', 'in-progress', '--claim', 'alpha-one' )->{exit},
        0, 'setup: the card is in a require_claim column' );
    is( _run_karr( $repo, 'edit', '3', '--release' )->{exit}, 0,
        'setup: and its claim is released there' );

    my $before = _backdate( $repo, 3 );

    # Deliberate, and the order kanban-md uses: the short-circuit sits in front
    # of require_claim, so a card already parked in a column that wants an owner
    # is not what the command declining to move it has to answer for. It used to
    # exit 1 with "Status 'in-progress' requires a claim" for a move that would
    # not have moved anything.
    my $rv = _run_karr( $repo, 'move', '3', 'in-progress' );
    is( $rv->{exit}, 0, 'the no-op is not refused for a missing claim' )
        or diag $rv->{stdout} . $rv->{stderr};
    like( $rv->{stdout}, qr/already at in-progress/, 'it reports the no-op' );
    is( _updated_of( $repo, 3 ), $before, 'and wrote nothing' );

    # The rule itself is untouched where it applies: an actual move into that
    # column still wants an owner.
    is( _run_karr( $repo, 'move', '3', 'todo' )->{exit}, 0, 'move it out again' );
    my $back = _run_karr( $repo, 'move', '3', 'in-progress' );
    is( $back->{exit}, 1, 'a real move into in-progress without --claim is refused' )
        or diag $back->{stdout} . $back->{stderr};
    like( $back->{stderr}, qr/requires a claim/, 'with the require_claim message' );
};
}

done_testing;
