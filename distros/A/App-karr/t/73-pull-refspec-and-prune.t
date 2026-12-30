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

# The pull half of the transport: the tracking mirror, what a pull applies,
# prunes, parks or refuses, and what a pull that did not finish leaves behind.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV (HOME included) and the
# pending-write count as it found them.

# =========================================================================
# 73-pull-refspec-and-prune.t
# =========================================================================
{
    package K402::T73;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestClosures qw( closures_kill_perl require_native_transport );
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Cwd qw( abs_path );
use App::karr::Git;
use App::karr::Task;
use Git::Native::Remote;

# Regression tests for the pull half of the transport (#40, #49, #41).
#
#   #40  pull used the non-forced refspec `refs/karr/*:refs/karr/*` while push
#        used the forced one. Since write_ref commits are parentless, every
#        board update is non-fast-forward, so the fetch silently declined it,
#        pull still returned success, and the next push force-wrote the stale
#        local ref over the other agent's work.
#   #49  pull never pruned, so a task deleted in one clone came back from any
#        other clone that still had it.
#   #41  the two transports disagreed on a diverged board: libgit2 no-opped in
#        silence, the git-CLI fallback failed with "non-fast-forward" on every
#        ref and locked the clone out permanently. The fix has to land on both,
#        so every scenario below runs twice and the outcomes are compared.
#
# Plus the regression the first attempt at those introduced: pruning on "the
# remote does not have this ref" alone deleted local work that had been written
# but not pushed yet -- precisely what karr promises to keep after a failed
# push ("Local refs are intact. Run 'karr sync' to retry."). pull therefore
# fetches into a tracking mirror (refs/karr-remote/<remote>/*) and reconciles
# against it, which makes the four cases decidable. All four are pinned below.
#
# "native" runs with KARR_NO_CLI_FALLBACK=1 so libgit2 has to do the work on
# its own. "cli" makes the whole native remote surface throw, which is the
# production fallback path (ssh-config / ProxyCommand remotes).

sub two_clones {
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    my @git;
    for my $name (qw( a b )) {
        system("git clone -q '$work/origin.git' '$work/$name' 2>/dev/null");
        system( 'git', '-C', "$work/$name", 'config', 'user.email',
            "$name\@karr.test" );
        system( 'git', '-C', "$work/$name", 'config', 'user.name',
            "agent-$name" );
        push @git, App::karr::Git->new( dir => "$work/$name" );
    }
    return ( $work, @git );
}

sub origin_board_refs {
    my ($work) = @_;
    my @refs = `git -C '$work/origin.git' for-each-ref --format='%(refname)' 'refs/karr/'`;
    chomp @refs;
    return [ sort @refs ];
}

sub task {
    my ( $id, $title, $body ) = @_;
    return App::karr::Task->new(
        id       => $id,
        title    => $title,
        status   => 'todo',
        priority => 'high',
        class    => 'standard',
        body     => $body // '',
    );
}

sub warnings_from {
    my ($code) = @_;
    my @warned;
    local $SIG{__WARN__} = sub { push @warned, $_[0] };
    $code->();
    return \@warned;
}

# Point the clone's push URL at nothing, so its push really fails while its
# fetch keeps working -- the state karr describes as "Local refs are intact".
sub break_push {
    my ($dir) = @_;
    system( 'git', '-C', $dir, 'remote', 'set-url', '--push', 'origin',
        '/nonexistent-karr-remote.git' );
    return;
}

sub fix_push {
    my ( $dir, $work ) = @_;
    system( 'git', '-C', $dir, 'remote', 'set-url', '--push', 'origin',
        "$work/origin.git" );
    return;
}

# Run $code with the transport the caller asked for, and nothing else.
sub with_transport {
    my ( $transport, $code ) = @_;
    if ( $transport eq 'native' ) {
        local $ENV{KARR_NO_CLI_FALLBACK} = 1;
        return $code->();
    }
    no warnings 'redefine';
    local *Git::Native::Remote::fetch =
        sub { die "forced libgit2 fetch failure\n" };
    local *Git::Native::Remote::list_refs =
        sub { die "forced libgit2 ls failure\n" };
    return $code->();
}

my %outcome;

for my $transport (qw( native cli )) {
    subtest "$transport transport: pull applies updates and deletions" => sub {
        require_native_transport() if $transport eq 'native';
        my ( $work, $a, $b ) = two_clones();

        # A publishes a board with two tasks.
        $a->save_task_ref( task( 1, 'Shared task', 'hello' ) );
        $a->save_task_ref( task( 3, 'Doomed task' ) );
        ok $a->push, 'A pushes the initial board';

        ok with_transport( $transport, sub { $b->pull } ),
            'B pulls the initial board';
        my $first = $b->load_task_ref(1);
        ok $first, 'B has task 1 after the first pull';
        is $first && $first->body, 'hello', 'B sees the initial body';

        # A moves task 1 on and drops task 3 -- both are non-fast-forward
        # changes for B, which is the whole point.
        my $updated = $a->load_task_ref(1);
        $updated->body("hello\nnote from A");
        $a->save_task_ref($updated);
        $a->delete_ref('refs/karr/tasks/3/data');
        ok $a->push, 'A pushes the update and the deletion';

        my $diverged_rv = with_transport( $transport, sub { $b->pull } ) ? 1 : 0;
        ok $diverged_rv,
            '#41: pull succeeds on a diverged board (no silent no-op, no lockout)';

        my $seen = $b->load_task_ref(1);
        ok $seen, 'B still has task 1';
        like $seen && $seen->body, qr/note from A/,
            "#40: B's pull actually applied A's update";
        ok !$b->ref_exists('refs/karr/tasks/3/data'),
            '#49: the ref A deleted is pruned from B';

        # The headline of #40: B writes on top of what it just read, and A's
        # work survives instead of being force-written away.
        my $mine = $b->load_task_ref(1);
        $mine->body( $mine->body . "\nnote from B" );
        $b->save_task_ref($mine);
        ok $b->push, 'B pushes its own edit';

        ok $a->pull, 'A pulls B back';
        my $merged = $a->load_task_ref(1);
        like $merged && $merged->body, qr/note from A/,
            "#40: A's note survived B's write";
        like $merged && $merged->body, qr/note from B/,
            "B's note is on the shared board";

        # #49 again, from the other side: B's push must not resurrect task 3.
        # (The board-id in these lists is the identity stamp #95 adds: B's
        # first pull of this hand-built, unstamped board is the pre-change
        # migration case, so B stamped it, and B's push armed the remote.)
        is_deeply origin_board_refs($work),
            [ 'refs/karr/meta/board-id', 'refs/karr/tasks/1/data' ],
            '#49: the deleted task stays deleted after a round trip through B';

        # The diverged-pull return value is in here on purpose: before the fix
        # the two transports differed exactly there (libgit2 returned success
        # after doing nothing, the CLI returned failure and stayed failing),
        # so this is what makes the comparison below a real #41 assertion and
        # not just two equally broken boards agreeing.
        $outcome{$transport} = {
            diverged_pull_rv => $diverged_rv,
            body             => $merged ? $merged->body : undef,
            origin_refs      => origin_board_refs($work),
            local_refs       => [ sort $b->list_refs('refs/karr/') ],
        };
    };
}

# #41: same repo, same refs, same operation -- the two transports have to end
# up in the same place.
SKIP: {
    skip $TestClosures::NO_CLOSURES, 1 if closures_kill_perl();
    is_deeply $outcome{cli}, $outcome{native},
        '#41: the libgit2 and git-CLI transports leave the board in the same state';
}

# The prune added for #49 must not turn a not-yet-pushed board into an empty
# one. `karr init` writes the board into local refs and never pushes, so the
# remote's karr namespace is legitimately empty on the first command that
# syncs -- an unguarded prune-on-fetch wipes the whole board there (verified:
# both transports do delete every local refs/karr/* in that situation).
for my $transport (qw( native cli )) {
    subtest "$transport transport: pull does not wipe a board the remote has never seen" => sub {
        require_native_transport() if $transport eq 'native';
        my ( $work, $a ) = two_clones();
        $a->write_ref( 'refs/karr/config',        "board:\n  name: fresh\n" );
        $a->write_ref( 'refs/karr/meta/next-id',  "1\n" );
        $a->save_task_ref( task( 1, 'Local only' ) );

        ok with_transport( $transport, sub { $a->pull } ),
            'pull against a remote without a board succeeds';
        is_deeply [ sort $a->list_refs('refs/karr/') ],
            [ sort qw(
                refs/karr/config
                refs/karr/meta/board-id
                refs/karr/meta/next-id
                refs/karr/tasks/1/data
            ) ],
            'the freshly initialized board is still there';
    };
}

# ---------------------------------------------------------------------
# The four cases the tracking mirror exists to tell apart. Each is built
# from scratch so a failure names exactly which distinction broke.
# ---------------------------------------------------------------------
for my $transport (qw( native cli )) {
    subtest "$transport transport: the four sync cases" => sub {
        require_native_transport() if $transport eq 'native';

        # Cases 1 and 2 (the remote moved or deleted, nothing unpushed here)
        # are 'pull applies updates and deletions' and the ping-pong below.
        subtest 'case 3: remote never had it, unpushed here -> keep it' => sub {
            my ( $work, $a, $b ) = two_clones();
            $a->save_task_ref( task( 1, 'Shared task' ) );
            ok $a->push, 'A publishes the board';
            ok with_transport( $transport, sub { $b->pull } ), 'B syncs';

            # From here B is in the state karr reports as "Local refs are
            # intact. Run 'karr sync' to retry."
            break_push("$work/b");
            $b->save_task_ref( task( 2, 'UNPUSHED WORK' ) );
            ok !$b->push, "B's push really fails";
            ok $b->ref_exists('refs/karr/tasks/2/data'),
                'the local ref is there, as karr just promised';

            ok with_transport( $transport, sub { $b->pull } ),
                'B pulls before it manages to retry the push';
            ok $b->ref_exists('refs/karr/tasks/2/data'),
                'the unpushed task survives the pull';
            my $kept = $b->load_task_ref(2);
            is $kept && $kept->title, 'UNPUSHED WORK',
                'and still has its content';

            # The promise is only kept if the retry actually works afterwards.
            fix_push( "$work/b", $work );
            ok $b->push, "B's retried push succeeds";
            is_deeply origin_board_refs($work),
                [ 'refs/karr/meta/board-id',
                  'refs/karr/tasks/1/data', 'refs/karr/tasks/2/data' ],
                'the rescued task reaches the remote';
        };

        subtest 'case 3b: an unpushed local deletion stays deleted' => sub {
            my ( $work, $a, $b ) = two_clones();
            $a->save_task_ref( task( 1, 'Kept' ) );
            $a->save_task_ref( task( 2, 'To delete' ) );
            ok $a->push, 'A publishes two tasks';
            ok with_transport( $transport, sub { $b->pull } ), 'B syncs';

            break_push("$work/b");
            $b->delete_ref('refs/karr/tasks/2/data');
            ok !$b->push, "B's push of the deletion fails";

            my $warned = warnings_from(
                sub { with_transport( $transport, sub { $b->pull } ) } );
            ok !$b->ref_exists('refs/karr/tasks/2/data'),
                'the deletion is not undone by the remote copy';
            is_deeply $warned, [],
                'and it is not mistaken for a conflict';

            fix_push( "$work/b", $work );
            ok $b->push, "B's retried push succeeds";
            is_deeply origin_board_refs($work),
                [ 'refs/karr/meta/board-id', 'refs/karr/tasks/1/data' ],
                'the deletion finally reaches the remote';
        };

        subtest 'case 4: both sides moved -> remote wins, local parked, warned' => sub {
            my ( $work, $a, $b ) = two_clones();
            $a->save_task_ref( task( 1, 'Shared task', 'base' ) );
            ok $a->push, 'A publishes the board';
            ok with_transport( $transport, sub { $b->pull } ), 'B syncs';

            $a->save_task_ref( task( 1, 'Shared task', 'from A' ) );
            ok $a->push, 'A edits and pushes';
            $b->save_task_ref( task( 1, 'Shared task', 'from B' ) );

            my $warned = warnings_from(
                sub { with_transport( $transport, sub { $b->pull } ) } );

            my $won = $b->load_task_ref(1);
            is $won && $won->body, 'from A',
                'the remote version takes the slot';
            like join( '', @$warned ), qr/both changed .*tasks/,
                'the user is told, instead of it happening silently';
            like join( '', @$warned ), qr{refs/karr-conflict/},
                'and is told where the local version went';

            my $parked = $b->read_ref('refs/karr-conflict/origin/tasks/1/data');
            like $parked, qr/from B/,
                "B's displaced version is recoverable, not just reported";

            ok $b->push, 'B pushes on';
            is_deeply origin_board_refs($work),
                [ 'refs/karr/meta/board-id', 'refs/karr/tasks/1/data' ],
                'the parked conflict is never pushed to the remote';
        };

        subtest 'case 4b: remote deleted it while this clone edited it' => sub {
            my ( $work, $a, $b ) = two_clones();
            $a->save_task_ref( task( 1, 'Shared task', 'base' ) );
            ok $a->push, 'A publishes the board';
            ok with_transport( $transport, sub { $b->pull } ), 'B syncs';

            $a->delete_ref('refs/karr/tasks/1/data');
            ok $a->push, 'A deletes it and pushes';
            $b->save_task_ref( task( 1, 'Shared task', 'edited by B' ) );

            my $warned = warnings_from(
                sub { with_transport( $transport, sub { $b->pull } ) } );

            ok !$b->ref_exists('refs/karr/tasks/1/data'),
                'the deletion wins, as the last write did';
            like join( '', @$warned ), qr/both changed/,
                'but the clone that had edited it is told';
            like $b->read_ref('refs/karr-conflict/origin/tasks/1/data'),
                qr/edited by B/, "and B's edit is still recoverable";
        };
    };
}

# Guards the other half of the mirror contract: push has to update it too.
# Without that, every ref this clone ever pushed reads as "changed locally" and
# the next ordinary update from the other side is reported as a conflict.
for my $transport (qw( native cli )) {
    subtest "$transport transport: ordinary two-agent ping-pong is conflict-free" => sub {
        require_native_transport() if $transport eq 'native';
        my ( $work, $a, $b ) = two_clones();
        $a->save_task_ref( task( 1, 'Shared task', 'a1' ) );
        ok $a->push, 'A writes and pushes';

        my $warned = warnings_from( sub {
            with_transport( $transport, sub { $b->pull } );
            $b->save_task_ref( task( 1, 'Shared task', 'b1' ) );
            $b->push;
            with_transport( $transport, sub { $a->pull } );
            $a->save_task_ref( task( 1, 'Shared task', 'a2' ) );
            $a->push;
            with_transport( $transport, sub { $b->pull } );
        } );

        my $final = $b->load_task_ref(1);
        is $final && $final->body, 'a2', 'both sides converge';
        is_deeply $warned, [], 'no spurious conflict reports';
    };
}

# ---------------------------------------------------------------------
# The reported regression, through the CLI exactly as filed: push broken,
# `create`, then `sync --pull`, and the work has to survive.
# ---------------------------------------------------------------------
subtest 'end to end: a failed push leaves work that the next sync keeps' => sub {
    my $root = abs_path('.');

    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    system("git clone -q '$work/origin.git' '$work/a' 2>/dev/null");
    system( 'git', '-C', "$work/a", 'config', 'user.email', 'a@karr.test' );
    system( 'git', '-C', "$work/a", 'config', 'user.name',  'agent-a' );

    my $karr = sub {
        my (@argv) = @_;
        return run_karr( '.', '--dir', "$work/a", @argv );
    };

    is $karr->( 'init', '--name', 'demo' )->{exit}, 0, 'board created';
    is $karr->( 'create', 'task that is safely pushed' )->{exit}, 0,
        'first task created and pushed';

    break_push("$work/a");

    my $created = $karr->( 'create', 'UNPUSHED WORK' );
    like $created->{stderr}, qr/Saved in this clone, not on the remote: .*#2/,
        'karr says the card is saved in this clone, not on the remote';
    unlike $created->{stderr}, qr/Local refs are intact/, 'and no longer reassures';

    my $before = $karr->( 'list', '--compact' );
    like $before->{stdout}, qr/UNPUSHED WORK/, 'the work is on the board';

    is $karr->('sync', '--pull')->{exit}, 0, 'sync --pull succeeds';
    my $after = $karr->( 'list', '--compact' );
    like $after->{stdout}, qr/UNPUSHED WORK/,
        'sync --pull did not delete it';

    # Every writing command pulls through sync_before, so it has to survive
    # those too -- that path is wider than the filed reproduction.
    $karr->( 'edit', '1', '-a', 'note' );
    like $karr->( 'list', '--compact' )->{stdout}, qr/UNPUSHED WORK/,
        'a writing command did not delete it either';

    fix_push( "$work/a", $work );
    is $karr->('sync')->{exit}, 0, 'the retried sync succeeds';
    is_deeply [ grep { m{/tasks/} } @{ origin_board_refs($work) } ],
        [ 'refs/karr/tasks/1/data', 'refs/karr/tasks/2/data' ],
        'and the rescued task reaches the remote';
};
}

# =========================================================================
# 85-wholesale-wipe-guard.t
# =========================================================================
{
    package K402::T85;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestClosures qw( closures_kill_perl require_native_transport );
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Cwd qw( abs_path );
use App::karr::Git;
use App::karr::Task;
use Git::Native::Remote;

# Ticket #82: a remote that is empty for the wrong reason reconciled the whole
# board away.
#
# Since the tracking mirror landed (#40/#49), "the remote had these refs at the
# last sync and does not have them now" is a well-founded observation, and
# acting on it is what makes a delete propagate across clones. It is also
# exactly what these look like:
#
#   * origin re-created or re-initialised
#   * the remote URL edited to point somewhere else
#   * a hosting-side restore that rolled the namespace back
#
# In each of those, a routine writing command reconciled the local board down
# to nothing, in one step, silently. Nothing in the refs can tell them apart
# from a deliberate `karr destroy`, so the wholesale case -- and only that one
# -- now stops and asks. Everything else still reconciles unattended.
#
# Both transports are exercised: reconciliation is one code path in local Perl
# code, but that is a property worth pinning rather than assuming (#41).

sub two_clones {
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    my @git;
    for my $name (qw( a b )) {
        system("git clone -q '$work/origin.git' '$work/$name' 2>/dev/null");
        system( 'git', '-C', "$work/$name", 'config', 'user.email',
            "$name\@karr.test" );
        system( 'git', '-C', "$work/$name", 'config', 'user.name', "agent-$name" );
        push @git, App::karr::Git->new( dir => "$work/$name" );
    }
    return ( $work, @git );
}

sub task {
    my ( $id, $title, $body ) = @_;
    return App::karr::Task->new(
        id => $id, title => $title, status => 'todo',
        priority => 'high', class => 'standard', body => $body // '',
    );
}

sub with_transport {
    my ( $transport, $code ) = @_;
    if ( $transport eq 'native' ) {
        local $ENV{KARR_NO_CLI_FALLBACK} = 1;
        return $code->();
    }
    no warnings 'redefine';
    local *Git::Native::Remote::fetch =
        sub { die "forced libgit2 fetch failure\n" };
    local *Git::Native::Remote::list_refs =
        sub { die "forced libgit2 ls failure\n" };
    return $code->();
}

# A published board on A, synced once by B, so B's mirror holds the remote as
# it was. Returns the pair plus the ref names B is carrying. The board carries
# the identity stamp a current karr init writes (#95); B adopts it on the
# first pull, which is why the ref count below is 6, not 5.
sub published_board {
    my ($transport) = @_;
    my ( $work, $a, $b ) = two_clones();
    $a->write_ref( 'refs/karr/config',        "board:\n  name: demo\n" );
    $a->write_ref( 'refs/karr/meta/next-id',  "4\n" );
    $a->write_ref( 'refs/karr/meta/board-id', 'a' x 32 . "\n" );
    $a->save_task_ref( task( $_, "Task $_" ) ) for 1 .. 3;
    $a->push or die 'A could not publish the board';
    with_transport( $transport, sub { $b->pull } ) or die 'B could not sync';
    return ( $work, $a, $b, [ sort $b->list_refs('refs/karr/') ] );
}

# The accident: origin is readable, answers cleanly, and has no karr refs --
# because it is not the origin it was.
sub recreate_origin {
    my ($work) = @_;
    system("rm -rf '$work/origin.git'");
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    return;
}

for my $transport (qw( native cli )) {
    subtest "$transport transport: a re-created origin does not wipe the board" => sub {
        require_native_transport() if $transport eq 'native';
        my ( $work, $a, $b, $before ) = published_board($transport);
        is scalar(@$before), 6, 'B carries the whole board before the accident';

        recreate_origin($work);

        my $rv  = eval { with_transport( $transport, sub { $b->pull } ) };
        my $err = $@;
        ok !$rv, 'the pull does not quietly report success';
        like $err, qr/refusing to sync/,
            'it refuses, instead of applying the deletion';
        like $err, qr/would delete the whole board/,
            'and says what it was about to do';
        like $err, qr/karr sync --prune/,
            'and how to go through with it if that is really what is wanted';
        is_deeply [ sort $b->list_refs('refs/karr/') ], $before,
            'every board ref is still there';

        # The refusal has to be repeatable. If the emptied mirror were left in
        # place, the next pull would read the whole board as unpushed local
        # work, keep it -- and then push it back at whatever origin now is.
        my $again = eval { with_transport( $transport, sub { $b->pull } ) };
        ok !$again, 'the second pull refuses too, rather than passing silently';
        is_deeply [ sort $b->list_refs('refs/karr/') ], $before,
            'and the board is still intact after it';
    };

    subtest "$transport transport: --prune goes through with it" => sub {
        require_native_transport() if $transport eq 'native';
        my ( $work, $a, $b, $before ) = published_board($transport);
        recreate_origin($work);

        my $rv = eval {
            with_transport( $transport, sub { $b->pull( 'origin', accept_wipe => 1 ) } );
        };
        ok $rv, 'the caller that opted in gets the reconciliation';
        is_deeply [ sort $b->list_refs('refs/karr/') ], [],
            'and the board is reconciled away as asked';
    };

    subtest "$transport transport: unpushed local work is not a wipe either" => sub {
        require_native_transport() if $transport eq 'native';
        my ( $work, $a, $b ) = published_board($transport);

        # B has work the remote has never seen; the remote then goes wrong.
        # The board does not go to zero here (case 3 keeps the unpushed ref),
        # so the guard must not fire -- the loud stop belongs to the total
        # loss, not to every unlucky pull.
        $b->save_task_ref( task( 9, 'UNPUSHED WORK' ) );
        recreate_origin($work);

        my $rv = eval { with_transport( $transport, sub { $b->pull } ) };
        ok $rv, 'the pull completes';
        ok $b->ref_exists('refs/karr/tasks/9/data'),
            'and the unpushed task survives it';
    };
}

# ---------------------------------------------------------------------
# The legitimate path, end to end through the CLI: a `karr destroy` on one
# clone still reaches another one. It is no longer silent -- that is the
# whole point -- but it must still be reachable.
# ---------------------------------------------------------------------
subtest 'end to end: karr destroy on one clone still propagates to another' => sub {
    my $root = abs_path('.');

    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    for my $name (qw( a b )) {
        system("git clone -q '$work/origin.git' '$work/$name' 2>/dev/null");
        system( 'git', '-C', "$work/$name", 'config', 'user.email',
            "$name\@karr.test" );
        system( 'git', '-C', "$work/$name", 'config', 'user.name', "agent-$name" );
    }

    my $karr = sub {
        my ( $clone, @argv ) = @_;
        return run_karr( '.', '--dir', "$work/$clone", @argv );
    };

    is $karr->( 'a', 'init', '--name', 'demo' )->{exit}, 0, 'A creates the board';
    is $karr->( 'a', 'create', 'Shared task' )->{exit}, 0, 'A creates a task';
    is $karr->( 'b', 'sync', '--pull' )->{exit}, 0, 'B syncs the board in';
    like $karr->( 'b', 'list', '--compact' )->{stdout}, qr/Shared task/,
        'B has the board';

    is $karr->( 'a', 'destroy', '--yes' )->{exit}, 0, 'A destroys the board';

    # B's next writing command stops instead of losing the board behind the
    # user's back -- the same refusal, reached through the CLI.
    my $blocked = $karr->( 'b', 'create', 'Another task' );
    isnt $blocked->{exit}, 0, 'a writing command on B fails instead of wiping';
    like $blocked->{stderr}, qr/refusing to sync/, 'and says why';
    like $karr->( 'b', 'list', '--compact' )->{stdout}, qr/Shared task/,
        'B still has its board while the question is open';

    my $pruned = $karr->( 'b', 'sync', '--prune' );
    is $pruned->{exit}, 0, 'karr sync --prune succeeds';
    my $gone = App::karr::Git->new( dir => "$work/b" );
    is_deeply [ sort $gone->list_refs('refs/karr/') ], [],
        'and the destroy has propagated to B';
};

# The other way out: the remote was wrong, so republish this board over it.
subtest 'end to end: karr sync --push --force republishes instead of accepting the loss' => sub {
    my $root = abs_path('.');

    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    system("git clone -q '$work/origin.git' '$work/a' 2>/dev/null");
    system( 'git', '-C', "$work/a", 'config', 'user.email', 'a@karr.test' );
    system( 'git', '-C', "$work/a", 'config', 'user.name',  'agent-a' );

    my $karr = sub {
        my (@argv) = @_;
        return run_karr( '.', '--dir', "$work/a", @argv );
    };

    is $karr->( 'init', '--name', 'demo' )->{exit}, 0, 'board created';
    is $karr->( 'create', 'Precious task' )->{exit}, 0, 'and published';

    recreate_origin($work);

    my $blocked = $karr->( 'create', 'Second task' );
    isnt $blocked->{exit}, 0, 'the accident stops the next writing command';
    # Since k322 a plain push only sends what changed against what this clone
    # last saw on the remote -- here, nothing. Overwriting the remote with the
    # local board is the explicit --force, and the guard says so.
    like $blocked->{stderr}, qr/karr sync --push --force/,
        'and names the command that republishes';

    is $karr->( 'sync', '--push', '--force' )->{exit}, 0,
        'sync --push --force republishes the board';
    my @remote =
      `git -C '$work/origin.git' for-each-ref --format='%(refname)' 'refs/karr/'`;
    chomp @remote;
    ok scalar( grep { m{tasks/1/data} } @remote ),
        'the board is back on the remote';

    # And the standoff is over: ordinary commands work again.
    is $karr->( 'create', 'Third task' )->{exit}, 0,
        'writing commands resume once the remote agrees again';
};
}

# =========================================================================
# 149-unapplied-ref-sync.t
# =========================================================================
{
    package K402::T149;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use File::Path qw( make_path );
use Cwd qw( abs_path );
use App::karr::Git;
use App::karr::Task;
use Git::Native::Repository;
use Git::Native::Error;

# Ticket #154: a pulled ref that could not be written locally was dropped in
# silence, and the tracking mirror was advanced as if it had been applied.
#
# The apply step used a bare, unretried reference_create whose 0 nobody looked
# at, so a ref whose .lock file was held -- by another karr mid-write, or left
# behind by one that was killed -- simply did not land. That alone would be a
# missed update. What made it data loss is the mirror: left claiming the remote
# OID was in place, the NEXT reconciliation read the stale local ref as
# L != T, R == T -- "unpushed local work: keep it" -- and the forced, pruning
# push wrote it over the remote's newer card, in every clone, at exit 0.
#
# So this file pins three things, and the loss two syncs later is the point of
# the third:
#
#   * the write is retried, on the same terms as every other ref write in the
#     class: losing the race for refs/<name>.lock is a write that has not been
#     attempted yet, not one that failed (#46)
#   * a ref that could not be applied fails the pull loudly and by name, which
#     is what stops the push -- pushing after a partial pull is the destructive
#     step
#   * the mirror never records an OID that was not applied, so once the lock
#     clears the next sync decides that ref again instead of force-pushing the
#     stale local version over the remote

sub two_clones {
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    my @git;
    for my $name (qw( a b )) {
        system("git clone -q '$work/origin.git' '$work/$name' 2>/dev/null");
        system( 'git', '-C', "$work/$name", 'config', 'user.email',
            "$name\@karr.test" );
        system( 'git', '-C', "$work/$name", 'config', 'user.name',
            "agent-$name" );
        push @git, App::karr::Git->new( dir => "$work/$name" );
    }
    return ( $work, @git );
}

sub task {
    my ( $id, $title, $body ) = @_;
    return App::karr::Task->new(
        id       => $id,
        title    => $title,
        status   => 'todo',
        priority => 'high',
        class    => 'standard',
        body     => $body // '',
    );
}

# A lock nobody will release is retried until the deadline and then reported, so
# the scenes that plant one shorten the wait; the outcome is the same, sooner
# (k402). Not for the scene whose lock clears during the retries.
sub short_deadline { return 0.3 }

# The failure this is all about, reproduced without any timing: the lock file
# a killed karr leaves behind. libgit2 refuses to take refs/<name>.lock while
# it is there and reports GIT_ELOCKED, exactly as it does for a live writer.
sub stale_lock {
    my ( $dir, $ref ) = @_;
    my $path = "$dir/.git/$ref.lock";
    my ($parent) = $path =~ m{^(.*)/[^/]+$};
    make_path($parent);
    open my $fh, '>', $path or die "cannot create $path: $!";
    close $fh;
    return $path;
}

sub mirror_oid {
    my ( $git, $ref ) = @_;
    my $oids = $git->ref_oids('refs/karr-remote/origin/') || {};
    return $oids->{"refs/karr-remote/origin/$ref"};
}

sub warnings_from {
    my ($code) = @_;
    my @warned;
    local $SIG{__WARN__} = sub { push @warned, $_[0] };
    $code->();
    return \@warned;
}

# ---------------------------------------------------------------------
subtest 'a ref that cannot be written fails the pull and leaves the mirror alone'
    => sub {
    local $App::karr::Git::CAS_DEADLINE = short_deadline();

    my ( $work, $a, $b ) = two_clones();

    $a->write_ref( 'refs/karr/config',       "board:\n  name: demo\n" );
    $a->write_ref( 'refs/karr/meta/next-id', "2\n" );
    $a->save_task_ref( task( 1, 'Original title', 'v1' ) );
    ok $a->push, 'A publishes the board';
    ok $b->pull, 'B syncs it in';
    is $b->load_task_ref(1)->title, 'Original title', 'B has the card';

    my $before = mirror_oid( $b, 'tasks/1/data' );
    ok $before, 'and a mirror entry for it';

    my $edited = $a->load_task_ref(1);
    $edited->title('IMPORTANT EDIT FROM A');
    $a->save_task_ref($edited);
    ok $a->push, 'A publishes an edit';

    my $lock = stale_lock( "$work/b", 'refs/karr/tasks/1/data' );

    my $rv  = eval { $b->pull };
    my $err = $@;
    ok !$rv, 'the pull does not report success';
    like $err, qr/could not apply the remote's version/,
        'it fails loudly instead of skipping the ref';
    like $err, qr{refs/karr/tasks/1/data}, 'and names the ref it could not apply';

    is $b->load_task_ref(1)->title, 'Original title',
        "B's local card is untouched -- the write really did not land";
    is mirror_oid( $b, 'tasks/1/data' ), $before,
        'the mirror still holds the pre-fetch OID, not the one that was not applied';

    # The loss used to happen here, two syncs later and with the lock long
    # gone: the mirror said B had already seen A's edit, so B's stale card read
    # as unpushed work worth keeping and the forced push put it back on origin.
    unlink $lock;
    ok $b->pull, 'the next pull, with the lock cleared, goes through';
    is $b->load_task_ref(1)->title, 'IMPORTANT EDIT FROM A',
        "and applies A's edit";
    ok $b->push, 'B pushes afterwards';

    ok $a->pull, 'A pulls back';
    is $a->load_task_ref(1)->title, 'IMPORTANT EDIT FROM A',
        "A's edit survived B's sync round trip";
};

# ---------------------------------------------------------------------
subtest 'a remote deletion that cannot be applied is not swallowed either' => sub {
    local $App::karr::Git::CAS_DEADLINE = short_deadline();

    my ( $work, $a, $b ) = two_clones();

    $a->write_ref( 'refs/karr/config',       "board:\n  name: demo\n" );
    $a->write_ref( 'refs/karr/meta/next-id', "3\n" );
    $a->save_task_ref( task( $_, "Task $_" ) ) for 1 .. 2;
    ok $a->push, 'A publishes two tasks';
    ok $b->pull, 'B syncs them in';

    my $before = mirror_oid( $b, 'tasks/2/data' );
    ok $a->delete_ref('refs/karr/tasks/2/data'), 'A deletes task 2';
    ok $a->push, 'and pushes the deletion';

    my $lock = stale_lock( "$work/b", 'refs/karr/tasks/2/data' );

    my $rv  = eval { $b->pull };
    my $err = $@;
    ok !$rv, 'the pull does not report success';
    like $err, qr{refs/karr/tasks/2/data}, 'and names the ref';
    ok $b->ref_exists('refs/karr/tasks/2/data'), 'the local ref is still there';
    is mirror_oid( $b, 'tasks/2/data' ), $before,
        'and the mirror has not been pruned for a deletion that did not land';

    # Without the rollback the next pull reads the surviving local ref as
    # unpushed work and the push resurrects the task on origin (#49 again).
    unlink $lock;
    ok $b->pull, 'the next pull goes through';
    ok !$b->ref_exists('refs/karr/tasks/2/data'), 'and the deletion is applied';
    ok $b->push, 'B pushes afterwards';

    my @origin = `git -C '$work/origin.git' for-each-ref --format='%(refname)' 'refs/karr/tasks/'`;
    chomp @origin;
    is_deeply [ sort @origin ], ['refs/karr/tasks/1/data'],
        'the deleted task is not resurrected on origin';
};

# ---------------------------------------------------------------------
subtest 'a conflict whose local side cannot be parked keeps the local ref' => sub {
    local $App::karr::Git::CAS_DEADLINE = short_deadline();

    my ( $work, $a, $b ) = two_clones();

    $a->write_ref( 'refs/karr/config',       "board:\n  name: demo\n" );
    $a->write_ref( 'refs/karr/meta/next-id', "2\n" );
    $a->save_task_ref( task( 1, 'Shared', 'v1' ) );
    ok $a->push, 'A publishes the board';
    ok $b->pull, 'B syncs it in';

    my $mine = $b->load_task_ref(1);
    $mine->body('v2 from B');
    $b->save_task_ref($mine);          # local only: never pushed

    my $theirs = $a->load_task_ref(1);
    $theirs->body('v2 from A');
    $a->save_task_ref($theirs);
    ok $a->push, 'A publishes its own version';

    my $before = mirror_oid( $b, 'tasks/1/data' );
    my $lock = stale_lock( "$work/b", 'refs/karr-conflict/origin/tasks/1/data' );

    my $rv  = eval { $b->pull };
    my $err = $@;
    ok !$rv, 'the pull does not report success';
    like $err, qr{refs/karr/tasks/1/data}, 'and names the board ref';
    is $b->load_task_ref(1)->body, 'v2 from B',
        "B's version is kept rather than replaced with nothing to point at";
    ok !$b->ref_exists('refs/karr-conflict/origin/tasks/1/data'),
        'nothing was parked';
    is mirror_oid( $b, 'tasks/1/data' ), $before,
        'and the mirror was rolled back for the conflicted ref';

    unlink $lock;
    my $warned = warnings_from( sub { $rv = $b->pull } );
    ok $rv, 'the next pull goes through';
    like join( '', @$warned ), qr/both changed/, 'and reports the conflict';
    is $b->load_task_ref(1)->body, 'v2 from A', "the remote's version is in place";
    ok $b->ref_exists('refs/karr-conflict/origin/tasks/1/data'),
        "and B's version is parked where the warning says it is";
};

# ---------------------------------------------------------------------
# The same defect one ref over, in the identity guard's migration branch (#95):
# a remote that still is this board but has lost its stamp gets the mirror slot
# pointed back at the local one, so reconciliation does not read the missing
# ref as "the remote deleted the id". Unchecked, that write failing stripped
# the stamp from this clone too.
subtest 'a mirror stamp slot that cannot be cleared stops the pull' => sub {
    local $App::karr::Git::CAS_DEADLINE = short_deadline();

    my ( $work, $a, $b ) = two_clones();

    # A board from before identities existed: no meta/board-id anywhere.
    $a->write_ref( 'refs/karr/config',       "board:\n  name: demo\n" );
    $a->write_ref( 'refs/karr/meta/next-id', "2\n" );
    $a->save_task_ref( task( 1, 'Shared' ) );
    ok $a->push, 'A publishes an unstamped board';
    ok $b->pull, 'B syncs it in';

    my $stamp = $b->read_board_id_ref;
    ok $stamp, 'B stamped the board on the way in';
    ok $b->push, 'and publishes the stamp';
    ok mirror_oid( $b, 'meta/board-id' ), "so B's mirror says the remote has it";

    # What a pre-change karr's forced, pruning push does: the stamp goes off
    # the remote, the rest of the board stays.
    system( 'git', '-C', "$work/origin.git", 'update-ref', '-d',
        'refs/karr/meta/board-id' ) == 0 or die 'cannot drop the stamp';

    # B's next pull takes the migration branch, which clears the mirror slot
    # so the stamp reads as unpublished work -- with that slot locked. Since
    # k322 it is the mirror slot; before, the fetched copy was written.
    my $lock = stale_lock( "$work/b",
        'refs/karr-remote/origin/meta/board-id' );
    my $rv  = eval { $b->pull };
    my $err = $@;
    ok !$rv, 'the pull does not report success';
    like $err, qr/could not update the mirror/, 'and says what failed';
    is $b->read_board_id_ref, $stamp,
        "the board's identity stamp is still here";

    unlink $lock;
    ok $b->pull, 'the next pull goes through';
    is $b->read_board_id_ref, $stamp, 'and the stamp is still the same one';

    # And the point of clearing the mirror slot: a guarded push only sends
    # what differs from the mirror, so the stamp goes out again.
    ok $b->push, 'B pushes';
    is( App::karr::Git->new( dir => "$work/origin.git" )->read_board_id_ref,
        $stamp, 'which re-arms the remote with the same stamp' );
};

# ---------------------------------------------------------------------
# The retry half (#46). A lock held for a moment by a live karr is not a failed
# write, it is a write that has not been attempted yet -- and before this
# ticket the reconciliation apply step was the one ref write in the class that
# did not retry at all, so a single microsecond-wide collision was enough to
# drop the update.
subtest 'a lock that clears is retried, not reported' => sub {
    my ( $work, $a, $b ) = two_clones();

    $a->write_ref( 'refs/karr/config',       "board:\n  name: demo\n" );
    $a->write_ref( 'refs/karr/meta/next-id', "2\n" );
    $a->save_task_ref( task( 1, 'Original title' ) );
    ok $a->push, 'A publishes the board';
    ok $b->pull, 'B syncs it in';

    my $edited = $a->load_task_ref(1);
    $edited->title('IMPORTANT EDIT FROM A');
    $a->save_task_ref($edited);
    ok $a->push, 'A publishes an edit';

    # Exactly what a live writer holding the lock looks like from here, and it
    # lets go after three attempts.
    my $target   = 'refs/karr/tasks/1/data';
    my $attempts = 0;
    my $rv;
    {
        my $real = \&Git::Native::Repository::reference_create;
        no warnings 'redefine';
        local *Git::Native::Repository::reference_create = sub {
            my ( $repo, $ref, @rest ) = @_;
            if ( $ref eq $target ) {
                $attempts++;
                die Git::Native::Error->new(
                    code    => -14,          # GIT_ELOCKED
                    message => "failed to lock file '$ref.lock' for writing",
                ) if $attempts <= 3;
            }
            return $real->( $repo, $ref, @rest );
        };
        $rv = eval { $b->pull };
    }

    ok $rv, 'the pull succeeds';
    is $@, '', 'without an exception';
    cmp_ok $attempts, '>', 3, 'the contended write was retried, not given up on';
    is $b->load_task_ref(1)->title, 'IMPORTANT EDIT FROM A',
        "and A's edit landed once the lock cleared";
};

# ---------------------------------------------------------------------
# End to end through the CLI, which is where the cost was: `karr sync` reported
# "Done." at exit 0 while origin lost the card. The fix is only a fix if the
# sync after the lock is gone converges.
subtest 'end to end: karr sync stops instead of pushing over the remote' => sub {
    local $App::karr::Git::CAS_DEADLINE = short_deadline();

    my $root = abs_path('.');

    my $run = sub {
        my ( $work, $clone, @argv ) = @_;
        return run_karr( '.', '--dir', "$work/$clone", @argv );
    };

    my $origin_title = sub {
        my ($work) = @_;
        my $blob = `git -C '$work/origin.git' show refs/karr/tasks/1/data:data 2>/dev/null`;
        my ($title) = $blob =~ /^title:\s*(.*)$/m;
        return $title // '';
    };

    my ($work) = two_clones();

    is $run->( $work, 'a', 'init', '--name', 'demo' )->{exit}, 0,
        "A creates the board";
    is $run->( $work, 'a', 'create', 'Original title' )->{exit}, 0,
        "A creates a task";
    is $run->( $work, 'a', 'sync' )->{exit}, 0, "A syncs";
    is $run->( $work, 'b', 'sync' )->{exit}, 0, "B syncs";

    is $run->( $work, 'a', 'edit', '1', '--title', 'IMPORTANT EDIT FROM A' )
        ->{exit}, 0, "A edits the card";
    is $run->( $work, 'a', 'sync' )->{exit}, 0, "A syncs the edit out";
    is $origin_title->($work), 'IMPORTANT EDIT FROM A',
        "origin carries the edit";

    my $lock = stale_lock( "$work/b", 'refs/karr/tasks/1/data' );
    my $sync = $run->( $work, 'b', 'sync' );
    isnt $sync->{exit}, 0, "B's sync fails instead of saying Done.";
    like $sync->{stderr}, qr/could not apply the remote's version/,
        'and says which ref it could not apply';
    like $sync->{stderr}, qr{refs/karr/tasks/1/data}, 'by name';
    unlink $lock;

    is $origin_title->($work), 'IMPORTANT EDIT FROM A',
        "origin still carries the edit";

    # And the sync after it -- the one that used to force-push the stale
    # card -- converges instead.
    is $run->( $work, 'b', 'sync' )->{exit}, 0, "B's next sync succeeds";
    like $run->( $work, 'b', 'list', '--compact' )->{stdout},
        qr/IMPORTANT EDIT FROM A/, "B has the edit";
    is $origin_title->($work), 'IMPORTANT EDIT FROM A',
        "and origin still has it";
};
}

# =========================================================================
# 324-interrupted-pull-mirror.t
# =========================================================================
{
    package K402::T324;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use File::Temp qw( tempdir );
use App::karr::Git;
use App::karr::Task;

# k324: a pull that did not finish used to leave the tracking mirror at the
# remote's new state while the board still held the old one.
#
# The fetch wrote straight into refs/karr-remote/<remote>/*, and the
# reconciliation that follows is what brings the board in line with it. A pull
# that stopped in between -- the fetch reported a failure after its refs had
# landed (a CLI fallback killed at the transport timeout), or the process died
# -- left a mirror claiming a remote state this clone never reconciled against.
# The next pull then read every stale local ref as L != T, R == T -- "unpushed
# local work: keep it" -- and the push behind it wrote the old card over the
# remote's newer one, in every clone, at exit 0. In a fresh clone the same
# state made the whole board come out as locally deleted.
#
# What is pinned here is the invariant, from the outside: whatever a pull that
# stopped left behind, the next complete pull adopts the remote's version and
# the push after it does not take it back.

sub clones {
    my (@names) = @_;
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    my @git;
    for my $name (@names) {
        system("git clone -q '$work/origin.git' '$work/$name' 2>/dev/null");
        system( 'git', '-C', "$work/$name", 'config', 'user.email',
            "$name\@karr.test" );
        system( 'git', '-C', "$work/$name", 'config', 'user.name',
            "agent-$name" );
        push @git, App::karr::Git->new( dir => "$work/$name" );
    }
    return ( $work, @git );
}

sub task {
    my ( $id, $title ) = @_;
    return App::karr::Task->new(
        id       => $id,
        title    => $title,
        status   => 'todo',
        priority => 'high',
        class    => 'standard',
        body     => '',
    );
}

# A publishes a board with $count cards; every other clone pulls it; A then
# retitles every card and publishes that.
sub board_then_edit {
    my ( $count, $a, @others ) = @_;
    $a->write_ref( 'refs/karr/config',       "board:\n  name: demo\n" );
    $a->write_ref( 'refs/karr/meta/next-id', ( $count + 1 ) . "\n" );
    $a->save_task_ref( task( $_, "Original $_" ) ) for 1 .. $count;
    $a->ensure_board_id_ref;
    ok $a->push, 'A publishes the board';
    ok $_->pull, 'the other clone syncs it in' for @others;

    for my $id ( 1 .. $count ) {
        my $card = $a->load_task_ref($id);
        $card->title("Edited $id");
        $a->save_task_ref($card);
    }
    ok $a->push, 'A publishes its edits';
    return;
}

sub titles {
    my ( $git, $count ) = @_;
    return [ map { my $card = $git->load_task_ref($_); $card ? $card->title : undef }
            1 .. $count ];
}

# The remote as a third party sees it, not as either clone remembers it.
sub remote_titles {
    my ( $work, $count ) = @_;
    my ( undef, $fresh ) = ( undef, undef );
    my $dir = tempdir( CLEANUP => 1 );
    system("git clone -q '$work/origin.git' '$dir/fresh' 2>/dev/null");
    $fresh = App::karr::Git->new( dir => "$dir/fresh" );
    $fresh->pull or return [];
    return titles( $fresh, $count );
}

# ---------------------------------------------------------------------
subtest 'a fetch that reports failure after its refs landed' => sub {
    my ( $work, $a, $b ) = clones(qw( a b ));
    board_then_edit( 2, $a, $b );

    {
        # The transport did its work and is then reported as failed -- what a
        # CLI fallback killed at the timeout looks like from inside pull.
        no warnings 'redefine';
        my $real = \&App::karr::Git::_fetch_refspecs;
        local *App::karr::Git::_fetch_refspecs = sub {
            $real->(@_);
            $_[0]{_last_error} = 'git fetch (CLI fallback) timed out';
            return 0;
        };
        ok !$b->pull, 'the pull reports the failure';
    }
    is_deeply titles( $b, 2 ), [ 'Original 1', 'Original 2' ],
        'and the board is untouched by it';

    ok $b->pull, 'the next pull goes through';
    is_deeply titles( $b, 2 ), [ 'Edited 1', 'Edited 2' ],
        'and adopts the remote cards rather than keeping the stale ones';

    ok $b->push, 'B pushes';
    is_deeply remote_titles( $work, 2 ), [ 'Edited 1', 'Edited 2' ],
        'and the remote still holds what A published';
};

# ---------------------------------------------------------------------
subtest 'a pull that died between the fetch and the reconciliation' => sub {
    my ( $work, $a, $b ) = clones(qw( a b ));
    board_then_edit( 2, $a, $b );

    # The fetch half of pull, and nothing after it.
    ok $b->_fetch_refspecs( 'origin', [ $b->_fetch_refspec('origin') ],
        prune => 1 ), 'the fetch lands';
    is_deeply titles( $b, 2 ), [ 'Original 1', 'Original 2' ],
        'the board has not been reconciled';

    ok $b->pull, 'the next pull goes through';
    is_deeply titles( $b, 2 ), [ 'Edited 1', 'Edited 2' ],
        'and adopts the remote cards';

    ok $b->push, 'B pushes';
    is_deeply remote_titles( $work, 2 ), [ 'Edited 1', 'Edited 2' ],
        'and the remote still holds what A published';
};

# ---------------------------------------------------------------------
subtest 'a pull that died halfway through the reconciliation' => sub {
    my ( $work, $a, $b ) = clones(qw( a b ));
    board_then_edit( 3, $a, $b );

    {
        no warnings 'redefine';
        my $real  = \&App::karr::Git::_adopt_remote_ref;
        my $calls = 0;
        local *App::karr::Git::_adopt_remote_ref = sub {
            die "killed\n" if ++$calls > 1;
            return $real->(@_);
        };
        ok !eval { $b->pull; 1 }, 'the pull dies after its first ref';
    }
    my $half = titles( $b, 3 );
    is scalar( grep { /^Edited/ } @$half ), 1, 'one card made it across'
        or diag explain $half;

    ok $b->pull, 'the next pull goes through';
    is_deeply titles( $b, 3 ), [ 'Edited 1', 'Edited 2', 'Edited 3' ],
        'and finishes the job';

    ok $b->push, 'B pushes';
    is_deeply remote_titles( $work, 3 ), [ 'Edited 1', 'Edited 2', 'Edited 3' ],
        'and the remote still holds what A published';
};

# ---------------------------------------------------------------------
subtest 'a fresh clone whose first pull died after the fetch' => sub {
    my ( $work, $a, $c ) = clones(qw( a c ));
    board_then_edit( 2, $a );

    ok $c->_fetch_refspecs( 'origin', [ $c->_fetch_refspec('origin') ],
        prune => 1 ), 'the fetch lands';
    is_deeply [ $c->list_refs('refs/karr/') ], [],
        'and no board ref exists yet';

    ok $c->pull, 'the next pull goes through';
    is_deeply titles( $c, 2 ), [ 'Edited 1', 'Edited 2' ],
        'and the board is there, not read as deleted here';

    ok $c->push, 'C pushes';
    is_deeply remote_titles( $work, 2 ), [ 'Edited 1', 'Edited 2' ],
        'and the remote board is intact';
};
}

done_testing;
