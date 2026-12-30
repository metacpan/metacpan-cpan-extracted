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

# Two clones pushing over each other: the guarded push, the id counter, and the
# push that does not prune.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV (HOME included) and the
# pending-write count as it found them.

# =========================================================================
# 322-two-clone-guarded-push.t
# =========================================================================
{
    package K402::T322;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Cwd qw( abs_path );
use IPC::Open3 qw( open3 );
use Symbol qw( gensym );
use App::karr::Git;

# Ticket k322: two clones writing in the window between a command's pull and
# its push overwrote each other without a word. The board push was a forced
# refspec carrying no expectation of what the remote held, so whichever clone
# pushed second replaced the first one's ref -- a `create` lost a card (both
# clones had allocated the same id from the same counter) and a `pick` handed
# one card to two agents. No conflict was parked on either side: the loser had
# already pushed, so its next pull adopted the winner's version as an ordinary
# remote update.
#
# The race is made deterministic with RaceBeforePush (t/lib): clone b's command
# runs its pull, writes, and right before its push the command in
# KARR_TEST_RACE runs in clone a and pushes. That is the sequence the ticket
# describes, with plain `karr create` and `karr pick` on both sides.
#
# Beside the #181 contention retry (t/56) on purpose: #181 taught the push to
# retry "a reference with that name already exists", which on a new task ref
# is exactly the signal that another clone created that id.

my $ROOT = abs_path('.');
my $BIN  = "$ROOT/bin/karr";

sub _run {
    my ( $dir, @argv ) = @_;
    my $race = ref $argv[0] eq 'HASH' ? shift @argv : undef;
    # Without a race the run goes in-process (t/lib/TestKarr.pm). A race loads
    # RaceBeforePush into a fresh perl and needs a real second process (k402).
    return run_karr( '.', '--dir', $dir, @argv ) unless $race;
    local $ENV{KARR_TEST_RACE} = $race->{race};
    my $err = gensym;
    my $pid = open3( my $in, my $out, $err,
        $^X, "-I$ROOT/lib", "-I$ROOT/t/lib",
        '-MRaceBeforePush',
        $BIN, '--dir', $dir, @argv );
    close $in;
    my $stdout = do { local $/; <$out> };
    my $stderr = do { local $/; <$err> };
    waitpid $pid, 0;
    return {
        exit   => $? >> 8,
        stdout => defined $stdout ? $stdout : '',
        stderr => defined $stderr ? $stderr : '',
    };
}

sub _karr_ok {
    my ( $dir, $what, @argv ) = @_;
    my $r = _run( $dir, @argv );
    is( $r->{exit}, 0, $what ) or diag "stdout: $r->{stdout}\nstderr: $r->{stderr}";
    return $r;
}

# The shell command that runs one karr command in another clone, for
# KARR_TEST_RACE.
sub _race {
    my ( $dir, @argv ) = @_;
    my $q = sub { my $s = shift; $s =~ s/'/'\\''/g; "'$s'" };
    return { race => join( ' ', map { $q->($_) }
        $^X, "-I$ROOT/lib", $BIN, '--dir', $dir, '--quiet', @argv )
        . ' >/dev/null' };
}

# A bare origin and two clones of it, each with a git identity of its own.
sub _clones {
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" ) == 0
        or die "cannot create origin";
    for my $name (qw( a b )) {
        system("git clone -q '$work/origin.git' '$work/$name' 2>/dev/null") == 0
            or die "cannot clone $name";
        system( 'git', '-C', "$work/$name", 'config', 'user.email',
            "$name\@karr.test" ) == 0 or die;
        system( 'git', '-C', "$work/$name", 'config', 'user.name',
            "agent-$name" ) == 0 or die;
    }
    return ( $work, "$work/a", "$work/b" );
}

# id => title for every card on the board in $dir.
sub _cards {
    my ($dir) = @_;
    my $git = App::karr::Git->new( dir => $dir );
    return { map { $_ => $git->load_task_ref($_)->title } $git->list_task_refs };
}

sub _task {
    my ( $dir, $id ) = @_;
    return App::karr::Git->new( dir => $dir )->load_task_ref($id);
}

sub _parked {
    my ($dir) = @_;
    return [ App::karr::Git->new( dir => $dir )->list_refs('refs/karr-conflict/') ];
}

subtest 'two clones creating at once keep both cards' => sub {
    my ( $work, $a, $b ) = _clones();
    my $origin = "$work/origin.git";

    _karr_ok( $a, 'init in clone a', 'init', '--name', 'Raced' );
    _karr_ok( $a, 'seed card', 'create', 'seed' );
    _karr_ok( $b, 'clone b adopts the board', 'sync', '--quiet' );

    # b pulls (counter 2), a creates and pushes id 2, then b writes and pushes.
    my $r = _run( $b, _race( $a, 'create', 'card from A' ), 'create', 'card from B' );
    is( $r->{exit}, 0, 'the create in clone b succeeds' )
        or diag "stdout: $r->{stdout}\nstderr: $r->{stderr}";

    is_deeply( _cards($origin),
        { 1 => 'seed', 2 => 'card from A', 3 => 'card from B' },
        'the remote holds both cards, each under an id of its own' );
    like( $r->{stdout}, qr/^Created task 3: card from B$/m,
        'clone b reports the id its card ended up with' );

    _karr_ok( $a, 'clone a syncs', 'sync', '--quiet' );
    is_deeply( _cards($a),
        { 1 => 'seed', 2 => 'card from A', 3 => 'card from B' },
        "clone a still has its card and now b's too" );
    is_deeply( _cards($b),
        { 1 => 'seed', 2 => 'card from A', 3 => 'card from B' },
        'clone b agrees' );
    # Only the cards: when both clones moved the id counter, the pull parks
    # the local counter commit even though it keeps the further value, which
    # is older behaviour and no card.
    is_deeply( [ grep { m{/tasks/} } @{ _parked($b) } ], [],
        'and no card had to be parked as a conflict' );
};

subtest 'two clones picking at once: exactly one holds the claim' => sub {
    my ( $work, $a, $b ) = _clones();
    my $origin = "$work/origin.git";

    _karr_ok( $a, 'init in clone a', 'init', '--name', 'Raced' );
    _karr_ok( $a, 'first card',  'create', 'first',  '--priority', 'high' );
    _karr_ok( $a, 'second card', 'create', 'second', '--priority', 'low' );
    _karr_ok( $a, 'release both', 'move', '1,2', 'todo' );
    _karr_ok( $b, 'clone b adopts the board', 'sync', '--quiet' );

    # Both rank card 1 first. a picks it and pushes inside b's window.
    my $r = _run( $b, _race( $a, 'pick', '--claim', 'agentA' ),
        'pick', '--claim', 'agentB' );
    is( $r->{exit}, 0, 'the pick in clone b succeeds' )
        or diag "stdout: $r->{stdout}\nstderr: $r->{stderr}";
    like( $r->{stdout}, qr/^Picked task 2: second \(claimed by agentB\)$/m,
        'clone b moved on to the next candidate' );

    is( _task( $origin, 1 )->claimed_by, 'agentA',
        'card 1 is held by the agent that got there first' );
    is( _task( $origin, 2 )->claimed_by, 'agentB',
        'card 2 by the other one' );

    _karr_ok( $a, 'clone a syncs', 'sync', '--quiet' );
    is( _task( $a, 1 )->claimed_by, 'agentA', 'clone a still says agentA holds card 1' );
    is( _task( $b, 1 )->claimed_by, 'agentA', 'and so does clone b' );
};

subtest 'an edit whose card changed underneath it fails and says so' => sub {
    my ( $work, $a, $b ) = _clones();
    my $origin = "$work/origin.git";

    _karr_ok( $a, 'init in clone a', 'init', '--name', 'Raced' );
    _karr_ok( $a, 'a card', 'create', 'original' );
    _karr_ok( $b, 'clone b adopts the board', 'sync', '--quiet' );

    my $r = _run( $b, _race( $a, 'edit', '1', '--title', 'from A' ),
        'edit', '1', '--title', 'from B' );
    is( $r->{exit}, 1, 'the edit in clone b fails' )
        or diag "stdout: $r->{stdout}\nstderr: $r->{stderr}";
    like( $r->{stderr}, qr/task 1 changed on the remote/,
        'and names the card that changed underneath it' );

    is( _task( $origin, 1 )->title, 'from A', "the remote keeps a's edit" );
    is( _task( $b, 1 )->title, 'from A',
        "clone b now holds the remote's version, not its own" );
    is_deeply( _parked($b), [], 'nothing of the failed edit is left behind' );
};

subtest 'a push from a clone that has not seen the change does not overwrite it' => sub {
    my ( $work, $a, $b ) = _clones();
    my $origin = "$work/origin.git";

    _karr_ok( $a, 'init in clone a', 'init', '--name', 'Raced' );
    _karr_ok( $a, 'a card', 'create', 'original' );
    _karr_ok( $b, 'clone b adopts the board', 'sync', '--quiet' );

    _karr_ok( $b, 'clone b edits locally', 'edit', '1', '--title', 'from B', '--local-only' );
    _karr_ok( $a, 'clone a edits and pushes', 'edit', '1', '--title', 'from A' );

    my $r = _run( $b, 'sync', '--push', '--quiet' );
    is( $r->{exit}, 0, 'the push converges' )
        or diag "stdout: $r->{stdout}\nstderr: $r->{stderr}";
    is( _task( $origin, 1 )->title, 'from A', 'the remote kept the version b had not seen' );
    like( $r->{stderr}, qr/both changed tasks\/1\/data/,
        'clone b is told its version lost' );
    is_deeply( _parked($b), ['refs/karr-conflict/origin/tasks/1/data'],
        'and keeps it parked rather than losing it' );
};

subtest "a pull's writes are not the command's own" => sub {
    my ( $work, $a, $b ) = _clones();

    _karr_ok( $a, 'init in clone a', 'init', '--name', 'Raced' );
    _karr_ok( $a, 'a card', 'create', 'original' );
    _karr_ok( $b, 'clone b adopts the board', 'sync', '--quiet' );
    _karr_ok( $a, 'clone a edits and pushes', 'edit', '1', '--title', 'from A' );

    # The pull a stale push makes before pushing again adopts the other
    # clone's card. Were that recorded as the command's write, a later stale
    # round would take the remote's version back out of this clone. The pull
    # writes through the untracked path, which the journal never sees.
    my $git = App::karr::Git->new( dir => $b );
    $git->start_journal;
    ok( $git->pull('origin'), 'clone b pulls' );
    is( _task( $b, 1 )->title, 'from A', "and took clone a's edit" );
    is_deeply( [ $git->journal_refs ], [], 'which its journal does not count' );
};
}

# =========================================================================
# 172-next-id-monotonic-sync.t
# =========================================================================
{
    package K402::T172;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Cwd qw( abs_path );
use App::karr::Git;

# Ticket #172: eight parallel `karr create` in ONE clone handed out the same
# task id twice, and the second card overwrote the first.
#
# The compare-and-swap in allocate_next_id_ref was not the defect -- it is
# provably exclusive on its own (t/75) -- but it is only the sole authority for
# handing out an id while nothing else moves the ref it counts on. The pull did
# exactly that: reconciliation is last-writer-wins per ref, so a remote counter
# behind the local one was force-written over it, and the next create was
# handed an id that already had a card on it. A run of the reproducer walked
# the counter from 7 back to 4 and then created 4 and 5 a second time.
#
# The remote does get behind, without anything being wrong with it: every push
# force-writes the whole namespace, so a push that started earlier can land
# after one that started later, and a clone that has not synced for a while
# holds an older counter it will publish the moment it does.
#
# So this pins the invariant the allocator needs, in both directions:
#
#   * a pull never walks the id counter backwards, and the create after such a
#     pull does not reuse a live id
#   * a counter the remote really has moved ahead is still adopted -- the fix
#     is "merge forward", not "never take the remote's value"

my $ROOT = abs_path('.');

# In-process runner (t/lib/TestKarr.pm), same return shape as a bin/karr child:
# nothing asserted through it is a property of the process itself (k402).
sub _run {
    my ( $dir, @argv ) = @_;
    return run_karr( '.', '--dir', $dir, @argv );
}

sub _karr_ok {
    my ( $dir, $what, @argv ) = @_;
    my $r = _run( $dir, @argv );
    is( $r->{exit}, 0, $what ) or diag "stdout: $r->{stdout}\nstderr: $r->{stderr}";
    return $r;
}

# A bare origin and two clones of it, each with a git identity of its own.
sub _clones {
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" ) == 0
        or die "cannot create origin";
    for my $name (qw( a b )) {
        system("git clone -q '$work/origin.git' '$work/$name' 2>/dev/null") == 0
            or die "cannot clone $name";
        system( 'git', '-C', "$work/$name", 'config', 'user.email',
            "$name\@karr.test" ) == 0 or die;
        system( 'git', '-C', "$work/$name", 'config', 'user.name',
            "agent-$name" ) == 0 or die;
    }
    return ( "$work/a", "$work/b" );
}

sub _counter {
    my ($dir) = @_;
    return App::karr::Git->new( dir => $dir )->read_next_id_ref;
}

sub _title_of {
    my ( $dir, $id ) = @_;
    my $r = _run( $dir, 'show', $id );
    my ($title) = $r->{stdout} =~ /^Task \#\d+: (.*)$/m;
    return $title;
}

subtest 'a pull never walks the id counter backwards' => sub {
    my ( $a, $b ) = _clones();

    _karr_ok( $a, 'init in clone a', 'init', '--name', 'Monotonic' );
    _karr_ok( $a, "create task $_", 'create', "A$_" ) for 1 .. 3;
    is( _counter($a), 4, 'clone a has handed out 1..3 and stands at 4' );

    # Clone b syncs here and then goes quiet: from now on it holds a counter
    # that is real, was correct when it was read, and is behind.
    _karr_ok( $b, 'clone b adopts the board', 'sync', '--pull', '--quiet' );
    is( _counter($b), 4, 'clone b is at 4 too' );

    _karr_ok( $a, "create task $_", 'create', "A$_" ) for 4 .. 6;
    is( _counter($a), 7, 'clone a has moved on to 7' );

    # What a stale push landing late looks like on the wire, with nothing else
    # in the way: only the counter ref goes, so the remote's cards stay as
    # clone a published them and the counter alone is behind.
    is( system( 'git', '-C', $b, 'push', '-q', 'origin',
            '+refs/karr/meta/next-id:refs/karr/meta/next-id' ),
        0, "clone b's older counter reaches the remote" );

    _karr_ok( $a, 'clone a pulls', 'sync', '--pull', '--quiet' );
    is( _counter($a), 7,
        'the pull kept the counter clone a had reached, not the older remote one' );

    # The consequence the ticket is actually about: with the counter walked
    # back to 4, this create was handed 4 -- an id task "A4" is sitting on --
    # and overwrote it.
    my $created = _karr_ok( $a, 'create after the pull', 'create', 'After' );
    like( $created->{stdout}, qr/^Created task 7: After$/m,
        'the create after the pull got a fresh id, not a live one' );
    is( _title_of( $a, 4 ), 'A4', 'and the card that id used to belong to is untouched' );
};

subtest 'a counter the remote moved ahead is still adopted' => sub {
    my ( $a, $b ) = _clones();

    _karr_ok( $a, 'init in clone a', 'init', '--name', 'Monotonic' );
    _karr_ok( $a, 'create task 1', 'create', 'A1' );
    _karr_ok( $b, 'clone b adopts the board', 'sync', '--pull', '--quiet' );
    is( _counter($b), 2, 'both clones stand at 2' );

    _karr_ok( $b, "create task $_", 'create', "B$_" ) for 2 .. 4;
    is( _counter($b), 5, 'clone b has moved the counter to 5' );

    _karr_ok( $a, 'clone a pulls', 'sync', '--pull', '--quiet' );
    is( _counter($a), 5,
        'the remote counter is adopted when it really is the further one' );

    my $created = _karr_ok( $a, 'create after the pull', 'create', 'After' );
    like( $created->{stdout}, qr/^Created task 5: After$/m,
        'so the next create continues past the other clone, not over it' );
};
}

# =========================================================================
# 178-push-does-not-prune-unseen-cards.t
# =========================================================================
{
    package K402::T178;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use File::Path qw( make_path );
use Cwd qw( abs_path );
use App::karr::Git;
use App::karr::BoardStore;

# Ticket #178: a `karr create` that reported success could be gone from the
# board a moment later -- not just from the remote, from the clone that made
# it. Eight parallel creates in one clone lost a whole card in 2 of 20 runs.
#
# The race was not needed to lose one. Every push used to send the board under
# a forced, *pruning* refspec, and prune says "the refs I have are the whole
# namespace" -- a claim no clone is in a position to make. A card another clone
# created and this one has never pulled is a ref this one does not have, so the
# push deleted it off the remote. _mirror_local_state then made the mirror
# agree, and on the clone that owned the card the next pull read it as
# "L == T, R gone" -- the branch for a card the remote deliberately deleted,
# which is silent by design -- and removed it locally too. Card gone from the
# remote, gone from its own clone, never seen by the clone that pushed.
#
# So the first subtest below needs no concurrency at all: one `karr sync
# --push` from a clone that had not pulled was enough.
#
# The fix is that a routine push publishes only what this clone actually did:
# its own refs, plus a delete refspec for every board ref it deleted itself,
# recorded as a tombstone under refs/karr-local/deleted/ so the record outlives
# the process that made it. The other two subtests pin what must not be lost
# along with prune -- deletions still propagate, and one that could not be
# pushed still gets published later.

my $ROOT = abs_path('.');

# In-process runner (t/lib/TestKarr.pm), same return shape as a bin/karr child:
# nothing asserted through it is a property of the process itself (k402).
sub _run {
    my ( $dir, @argv ) = @_;
    return run_karr( '.', '--dir', $dir, @argv );
}

sub _karr_ok {
    my ( $dir, $what, @argv ) = @_;
    my $r = _run( $dir, @argv );
    is( $r->{exit}, 0, $what ) or diag "stdout: $r->{stdout}\nstderr: $r->{stderr}";
    return $r;
}

# A bare origin and two clones of it, each with a git identity of its own.
sub _clones {
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" ) == 0
        or die "cannot create origin";
    for my $name (qw( a b )) {
        system("git clone -q '$work/origin.git' '$work/$name' 2>/dev/null") == 0
            or die "cannot clone $name";
        system( 'git', '-C', "$work/$name", 'config', 'user.email',
            "$name\@karr.test" ) == 0 or die;
        system( 'git', '-C', "$work/$name", 'config', 'user.name',
            "agent-$name" ) == 0 or die;
    }
    return ( $work, "$work/a", "$work/b" );
}

sub _task_ids {
    my ($dir) = @_;
    return [ sort { $a <=> $b } App::karr::Git->new( dir => $dir )->list_task_refs ];
}

subtest 'a push does not take a card the pusher has never seen off the remote' => sub {
    my ( $work, $a, $b ) = _clones();
    my $origin = "$work/origin.git";

    _karr_ok( $a, 'init in clone a', 'init', '--name', 'Unpruned' );
    _karr_ok( $a, 'clone a publishes the board', 'sync', '--quiet' );
    _karr_ok( $b, 'clone b adopts the board', 'sync', '--pull', '--quiet' );

    my $created = _karr_ok( $b, 'clone b creates a card', 'create', 'B card' );
    like( $created->{stdout}, qr/^Created task 1: B card$/m, 'the create reported success' );
    is_deeply( _task_ids($origin), [1], 'and the card is on the remote' );
    is_deeply( _task_ids($a), [], 'clone a has never seen that card' );

    # The push that used to destroy it. Nothing exotic: a clone whose board is
    # older than the remote's publishing what it has.
    _karr_ok( $a, 'clone a pushes without pulling first', 'sync', '--push', '--quiet' );
    is_deeply( _task_ids($origin), [1],
        "the push left the other clone's card on the remote" );

    # And the half that made it a total loss: b's own copy read the pruned
    # remote as a deletion and deleted itself.
    _karr_ok( $b, 'clone b syncs', 'sync', '--quiet' );
    is_deeply( _task_ids($b), [1], 'clone b still has the card it created' );
    like( _run( $b, 'show', 1 )->{stdout}, qr/B card/, 'and the card still reads back' );

    _karr_ok( $a, 'clone a pulls', 'sync', '--quiet' );
    is_deeply( _task_ids($a), [1], 'clone a converges on it the ordinary way' );
};

subtest 'a deletion still reaches the remote and the other clone' => sub {
    my ( $work, $a, $b ) = _clones();
    my $origin = "$work/origin.git";

    _karr_ok( $a, 'init in clone a', 'init', '--name', 'Unpruned' );
    _karr_ok( $a, 'create task 1', 'create', 'A1' );
    _karr_ok( $a, 'create task 2', 'create', 'A2' );
    _karr_ok( $b, 'clone b adopts the board', 'sync', '--pull', '--quiet' );
    is_deeply( _task_ids($b), [ 1, 2 ], 'both clones hold both cards' );

    _karr_ok( $b, 'clone b deletes task 2', 'delete', 2, '--yes' );
    is_deeply( _task_ids($origin), [1], 'the deletion reached the remote' );
    ok( !App::karr::Git->new( dir => $b )->list_refs('refs/karr-local/deleted/'),
        'and the tombstone that carried it was cleared by the push' );

    _karr_ok( $a, 'clone a syncs', 'sync', '--quiet' );
    is_deeply( _task_ids($a), [1], 'so the card is gone in the other clone too' );
};

subtest 'a deletion whose push failed is published by the next one' => sub {
    my ( $work, $a ) = _clones();
    my $origin = "$work/origin.git";

    _karr_ok( $a, 'init in clone a', 'init', '--name', 'Unpruned' );
    _karr_ok( $a, 'create task 1', 'create', 'A1' );
    _karr_ok( $a, 'create task 2', 'create', 'A2' );
    is_deeply( _task_ids($origin), [ 1, 2 ], 'both cards are on the remote' );

    # The remote goes away between the delete and the push, which is what the
    # sync guard's "Local refs are intact. Run 'karr sync' to retry." promises
    # to be recoverable. prune used to make good on that by accident: it
    # re-derived every deletion from the local refs on any later push. The
    # tombstone is what makes it deliberate.
    rename "$work/origin.git", "$work/gone.git" or die "cannot move origin: $!";
    {
        local $ENV{KARR_NO_CLI_FALLBACK} = 1;
        my $git = App::karr::Git->new( dir => $a );
        App::karr::BoardStore->new( git => $git )->delete_task(2);
        ok( !$git->push('origin'), 'the push right after the delete fails' );
        is_deeply( _task_ids($a), [1], 'the card is deleted locally all the same' );
        is_deeply(
            [ $git->list_refs('refs/karr-local/deleted/') ],
            ['refs/karr-local/deleted/tasks/2/data'],
            'and the unpublished deletion is recorded'
        );
    }
    rename "$work/gone.git", "$work/origin.git" or die "cannot restore origin: $!";

    # A new process, as `karr sync` after the failure would be: nothing of the
    # first one's state is left except what is in the refs.
    ok( App::karr::Git->new( dir => $a )->push('origin'), 'the retry push lands' );
    is_deeply( _task_ids($origin), [1], 'and it publishes the deletion' );
};

subtest 'a repository with no remote settles its tombstones instead of hoarding them' => sub {
    # Ticket #197: push returns before anything else when no remote is
    # configured, so _clear_pending_deletes never ran there and every deletion
    # left a ref under refs/karr-local/deleted/ for good -- one per deleted
    # card, each holding that card's commit reachable, and all of them queued
    # for a push that had not happened yet.
    my $solo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $solo ) == 0 or die "cannot init $solo";
    system( 'git', '-C', $solo, 'config', 'user.email', 'solo@karr.test' ) == 0
        or die;
    system( 'git', '-C', $solo, 'config', 'user.name', 'agent-solo' ) == 0
        or die;

    _karr_ok( $solo, 'init without a remote', 'init', '--name', 'Solo' );
    _karr_ok( $solo, 'create task 1',         'create', 'S1' );
    _karr_ok( $solo, 'create task 2',         'create', 'S2' );
    _karr_ok( $solo, 'delete task 1', 'delete', 1, '--yes' );
    _karr_ok( $solo, 'delete task 2', 'delete', 2, '--yes' );

    my $git = App::karr::Git->new( dir => $solo );
    is_deeply( [ $git->list_refs('refs/karr-local/deleted/') ],
        [], 'no tombstone survives a push that had nothing to publish to' );
    is_deeply( _task_ids($solo), [], 'and the cards really are deleted' );
    ok( !$git->has_pending_deletes,
        'so the auto-fetch guard (#173) reads "nothing unpublished" too' );

    # Why it matters that they are settled rather than kept: a remote added
    # later inherits the whole backlog, and a push checks no board identity
    # (#95 guards the pull), so a board that happens to have cards at the same
    # paths loses them to deletions made in a repository that never saw it.
    my ( $work, $a ) = _clones();
    my $origin = "$work/origin.git";
    _karr_ok( $a, 'a board exists elsewhere', 'init', '--name', 'Shared' );
    _karr_ok( $a, 'with a card at tasks/1',   'create', 'A1' );
    is_deeply( _task_ids($origin), [1], 'and that card is on the remote' );

    system( 'git', '-C', $solo, 'remote', 'add', 'origin', $origin ) == 0
        or die "cannot add remote";
    # Since k322 the push carries what it expects the remote to hold, so it
    # does not get as far as sending the backlog: the remote already holds a
    # board where this clone expected none, the push pulls first, and the
    # board identity check (#95) refuses the foreign board out loud.
    my $pushed = _run( $solo, 'sync', '--push', '--quiet' );
    is( $pushed->{exit}, 1,
        'the solo repository gets a remote and its push is refused' )
        or diag "stdout: $pushed->{stdout}\nstderr: $pushed->{stderr}";
    like( $pushed->{stderr}, qr/different board/,
        'because the remote holds a different board' );
    is_deeply( _task_ids($origin), [1],
        "the other board's card is still there" );
};
}

done_testing;
