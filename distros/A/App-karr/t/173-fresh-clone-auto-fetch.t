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

# The remote probe: the board auto-fetch on a fresh clone, what `init` refuses,
# and the probe's budget.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV (HOME included) and the
# pending-write count as it found them.

# =========================================================================
# 173-fresh-clone-auto-fetch.t
# =========================================================================
{
    package K402::T173;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Cwd qw( abs_path getcwd );
use IPC::Open3 qw( open3 );
use IO::Socket::INET;
use POSIX ();
use Symbol qw( gensym );
use Time::HiRes ();
use JSON::MaybeXS qw( decode_json );

# ---------------------------------------------------------------------------
# Ticket #173: `git clone` does not carry refs/karr/*, so every read command in
# a fresh checkout refused with "No karr board in this repository: nothing is
# stored under refs/karr/ ... Run 'karr sync' to fetch the board". Accurate,
# and its advice was right -- and karr had everything it needed to act on that
# advice itself: the remote is configured and `git ls-remote origin
# 'refs/karr/*'` answers in milliseconds. It hit every new checkout, and agents
# hardest: they read it as "there is no board" and moved on.
#
# So where refs/karr/ is empty, a remote exists, and that remote advertises
# refs/karr/*, the read fetches once and answers the question it was asked
# (App::karr::Role::BoardDiscovery::_autofetch_board). The refusal stays for
# the states where it is the truth, and those are the ones with the most to
# lose here, so each gets its own subtest below:
#
#   no remote                  nothing to ask; `karr init` really is the answer
#   remote without a board     same, and the probe is what establishes it
#   KARR_NO_AUTO_FETCH=1       the opt-out, for an environment where karr must
#                              not touch the network at all
#   a destroy not yet pushed   no local board and a whole board still on the
#                              remote is also what `karr destroy` looks like
#                              until its push lands -- fetching there would
#                              undo it on the next `karr list`
#   an unreachable remote      an unasked round trip has to be bounded, or a
#                              silent ssh peer parks a plain `karr list` (#174)
# ---------------------------------------------------------------------------

my $ROOT = abs_path('.');
my $BIN  = "$ROOT/bin/karr";

my @CHILDREN;
END { kill 'KILL', @CHILDREN if @CHILDREN }

# In-process runner (t/lib/TestKarr.pm), same return shape as a bin/karr child:
# nothing asserted through it is a property of the process itself (k402).
# _run_karr_bounded below stays a child: it has to be killable at a deadline.
sub _run_karr { return run_karr(@_) }

# The same, but the parent enforces a deadline and kills the run that blows it.
# `exit => undef` is the signature of the hang this has to rule out: a karr
# command that waits on an unasked probe forever. Reading the pipes only after
# the child is gone is safe here -- these commands print a few lines.
sub _run_karr_bounded {
    my ( $cwd, $deadline, @argv ) = @_;
    my $old = getcwd();
    chdir $cwd or die "chdir $cwd: $!";

    my $started = Time::HiRes::time();
    my $stderr  = gensym;
    my $pid = open3( undef, my $stdout_fh, $stderr, $^X, "-I$ROOT/lib", $BIN, @argv );
    push @CHILDREN, $pid;

    my $status;
    while ( ( Time::HiRes::time() - $started ) < $deadline ) {
        if ( waitpid( $pid, POSIX::WNOHANG() ) == $pid ) { $status = $?; last }
        Time::HiRes::sleep(0.05);
    }
    my $elapsed = Time::HiRes::time() - $started;
    unless ( defined $status ) {
        kill 'KILL', $pid;
        waitpid $pid, 0;
    }
    @CHILDREN = grep { $_ != $pid } @CHILDREN;

    my $out = do { local $/; <$stdout_fh> };
    my $err = do { local $/; <$stderr> };
    chdir $old or die "chdir $old: $!";
    return {
        exit    => ( defined $status ? $status >> 8 : undef ),
        elapsed => $elapsed,
        stdout  => defined $out ? $out : '',
        stderr  => defined $err ? $err : '',
    };
}

sub _repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or BAIL_OUT('git config failed');
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or BAIL_OUT('git config failed');
    return $repo;
}

sub _karr_refs {
    my ($repo) = @_;
    my @refs = `git -C '$repo' for-each-ref --format='%(refname)' 'refs/karr/'`;
    return scalar @refs;
}

sub _refs_under {
    my ( $repo, $prefix ) = @_;
    my @refs = `git -C '$repo' for-each-ref --format='%(refname)' '$prefix'`;
    chomp @refs;
    return @refs;
}

sub _drop_refs {
    my ( $repo, $prefix ) = @_;
    my @refs = _refs_under( $repo, $prefix );
    system( 'git', '-C', $repo, 'update-ref', '-d', $_ ) == 0 or BAIL_OUT("update-ref -d $_")
        for @refs;
    return scalar @refs;
}

# A bare origin carrying a board, and nothing else -- the shape a fresh clone
# meets. Returns ( $origin, $source ).
sub _published_board {
    my ( $work, $name, @titles ) = @_;
    my $origin = "$work/origin.git";
    system( 'git', 'init', '-q', '--bare', $origin ) == 0
        or BAIL_OUT('git init --bare failed');

    my $source = _repo();
    _run_karr( $source, 'init', '--name', $name )->{exit} == 0
        or BAIL_OUT('karr init failed');
    for my $title (@titles) {
        _run_karr( $source, 'create', $title )->{exit} == 0
            or BAIL_OUT("karr create failed for $title");
    }
    system( 'git', '-C', $source, 'remote', 'add', 'origin', $origin ) == 0
        or BAIL_OUT('git remote add failed');
    _run_karr( $source, 'sync' )->{exit} == 0 or BAIL_OUT('karr sync failed');
    return ( $origin, $source );
}

sub _clone {
    my ( $origin, $to ) = @_;
    system("git clone -q '$origin' '$to' 2>/dev/null");
    system( 'git', '-C', $to, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $to, 'config', 'user.name',  'Test User' );
    return $to;
}

# One published origin for every scene that needs a board on the remote; none of
# them changes it (the destroy scene breaks its own push URL first), so each
# takes a fresh clone of it (k402).
my ($origin) = _published_board( tempdir( CLEANUP => 1 ), 'Remote Board',
    'a ticket that exists' );

subtest 'a fresh clone reads the board instead of refusing' => sub {
    my $work = tempdir( CLEANUP => 1 );
    my $clone = _clone( $origin, "$work/clone" );

    is( _karr_refs($clone), 0, 'setup: git clone fetched none of refs/karr/*' );

    my $list = _run_karr( $clone, 'list' );
    is( $list->{exit}, 0, 'karr list answers in a fresh clone' )
        or diag $list->{stderr};
    like( $list->{stdout}, qr{a ticket that exists},
        'with the ticket that was never missing, only unfetched' );
    cmp_ok( _karr_refs($clone), '>', 0, 'and the board is here now' );

    # The whole point of the one line being on STDERR: agents parse the other
    # stream, and this fires on a command they did not ask to sync.
    like( $list->{stderr}, qr{^karr: fetched the board from the remote},
        'one line says what it did' );
    is( scalar( grep { /\S/ } split /\n/, $list->{stderr} ), 1,
        'exactly one line, and nothing else' );

    my $json = _run_karr( $clone, 'list', '--json' );
    is( $json->{exit}, 0, 'a second read needs no fetch' );
    is( $json->{stderr}, '', 'and says nothing at all: the note is not a banner' );
    my $data = eval { decode_json( $json->{stdout} ) };
    is( scalar @{ $data || [] }, 1, '--json stdout stays parsable' )
        or diag $json->{stdout};
};

subtest '--json in the fresh clone itself is still parsable' => sub {
    # The fetch and the payload happen in one command here, which is the run
    # that would break a --json consumer if the note ever went to STDOUT.
    my $work = tempdir( CLEANUP => 1 );
    my $clone = _clone( $origin, "$work/clone" );

    my $rv = _run_karr( $clone, 'board', '--json' );
    is( $rv->{exit}, 0, 'karr board --json answers in a fresh clone' )
        or diag $rv->{stderr};
    my $data = eval { decode_json( $rv->{stdout} ) };
    is( $data->{name}, 'Remote Board', 'stdout is JSON and nothing but JSON' )
        or diag $rv->{stdout};
    is( $data->{total}, 1, 'with the remote board\'s card in it' );
    like( $rv->{stderr}, qr{fetched the board}, 'the note went to STDERR' );
};

subtest 'the states where the refusal is the truth still refuse' => sub {
    my $work = tempdir( CLEANUP => 1 );

    my $alone = _repo();                      # no remote at all
    my $rv    = _run_karr( $alone, 'list' );
    is( $rv->{exit}, 1, 'a repository with no remote still refuses' );
    like( $rv->{stderr}, qr{nothing is stored under refs/karr/}, 'with the old message' );
    unlike( $rv->{stderr}, qr{fetched the board}, 'having fetched nothing' );
    unlike( $rv->{stderr}, qr{could not ask}, 'and having asked nobody' );

    # A remote that answers and has no board: the probe's other answer, and the
    # one state where `karr init` is right even though there is a remote.
    system( 'git', 'init', '-q', '--bare', "$work/empty.git" ) == 0
        or BAIL_OUT('git init --bare failed');
    my $boardless = _repo();
    system( 'git', '-C', $boardless, 'remote', 'add', 'origin', "$work/empty.git" ) == 0
        or BAIL_OUT('git remote add failed');

    $rv = _run_karr( $boardless, 'list' );
    is( $rv->{exit}, 1, 'a remote without a board still refuses' );
    like( $rv->{stderr}, qr{nothing is stored under refs/karr/}, 'with the same message' );
    unlike( $rv->{stderr}, qr{fetched the board}, 'and nothing was fetched' );
    is( _karr_refs($boardless), 0, 'the repository is as empty as it was' );
};

subtest 'KARR_NO_AUTO_FETCH=1 turns it off' => sub {
    my $work = tempdir( CLEANUP => 1 );
    my $clone = _clone( $origin, "$work/clone" );

    local $ENV{KARR_NO_AUTO_FETCH} = 1;
    my $rv = _run_karr( $clone, 'list' );
    is( $rv->{exit}, 1, 'the opt-out puts the refusal back' );
    like( $rv->{stderr}, qr{Run 'karr sync' to fetch the board},
        'advice included -- it is the answer again' );
    is( _karr_refs($clone), 0, 'and nothing was fetched' );
};

subtest 'a destroy whose push has not landed is not undone by a read' => sub {
    my $work = tempdir( CLEANUP => 1 );
    my $clone = _clone( $origin, "$work/clone" );
    _run_karr( $clone, 'sync' )->{exit} == 0 or BAIL_OUT('karr sync failed');
    cmp_ok( _karr_refs($clone), '>', 0, 'setup: the clone holds the board' );

    # A destroy that deletes locally and cannot publish it: the push URL goes
    # nowhere, the fetch URL still works. That is the state a rejected or
    # interrupted push leaves behind, and from the outside it is exactly a
    # fresh clone -- no refs/karr/*, a whole board on the remote.
    system( 'git', '-C', $clone, 'remote', 'set-url', '--push', 'origin',
        "$work/nowhere.git" ) == 0 or BAIL_OUT('git remote set-url failed');
    my $destroy = _run_karr( $clone, 'destroy', '--yes' );
    is( $destroy->{exit}, 1, 'setup: the destroy could not publish itself' );
    is( _karr_refs($clone), 0, 'setup: and deleted the board locally' );
    cmp_ok( scalar _refs_under( $clone, 'refs/karr-local/deleted/' ), '>', 0,
        'setup: leaving tombstones for the deletions it owes the remote' );

    my $rv = _run_karr( $clone, 'list' );
    is( $rv->{exit}, 1, 'the read refuses rather than fetching the board back' );
    is( _karr_refs($clone), 0, 'and the destroyed board stays destroyed' );
    unlike( $rv->{stderr}, qr{fetched the board}, 'nothing was adopted' );

    # Two things stand in the way here and they are not the same thing. The
    # refs/karr-remote mirror is one: a ref it holds that the board no longer
    # does reads as this clone's own deletion, so reconciliation keeps it
    # deleted. Take the mirror away -- the state of a board fetched into
    # refs/karr by hand -- and the tombstones are the only guard left.
    _drop_refs( $clone, 'refs/karr-remote/' );
    $rv = _run_karr( $clone, 'list' );
    is( $rv->{exit}, 1, 'with the mirror gone the tombstones alone still refuse' );
    is( _karr_refs($clone), 0, 'and the board is still gone' );

    # The counter-proof: without either record this clone is indistinguishable
    # from a fresh clone, and then it does fetch. So the refusals above are the
    # guards, not some other accident of this setup.
    _drop_refs( $clone, 'refs/karr-local/deleted/' );
    $rv = _run_karr( $clone, 'list' );
    is( $rv->{exit}, 0, 'with no record of the deletion left, the read fetches' )
        or diag $rv->{stderr};
    cmp_ok( _karr_refs($clone), '>', 0, 'which is what makes the guards load-bearing' );
};

subtest 'the probe is bounded: a silent remote costs seconds, not the command' => sub {
    # #174: libgit2's server timeout does not reach libssh2, so a peer that
    # accepts the connection and then says nothing can park a native transport
    # indefinitely. That is survivable for a command someone typed; it is not
    # survivable for a round trip taken unasked in front of `karr list`, which
    # is why the probe runs through the git CLI, where the deadline holds.
    #
    # The silent peer is a socket that listens and never accepts: the kernel
    # completes the handshake from the backlog, so the client connects and then
    # waits for an answer that never comes.
    my $server = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 50, ReuseAddr => 1,
    ) or plan skip_all => "cannot listen on 127.0.0.1: $!";
    my $port = $server->sockport;

    my $repo = _repo();
    system( 'git', '-C', $repo, 'remote', 'add', 'origin',
        "git://127.0.0.1:$port/silent.git" ) == 0 or BAIL_OUT('git remote add failed');

    local $ENV{KARR_TRANSPORT_TIMEOUT} = 2;   # the probe takes the lower of this and 10s
    my $rv = _run_karr_bounded( $repo, 30, 'list' );

    ok( defined $rv->{exit}, 'the read came back on its own' )
        or diag sprintf 'still running after %.1fs; killed', $rv->{elapsed};

    SKIP: {
        skip 'the read never returned', 4 unless defined $rv->{exit};
        is( $rv->{exit}, 1, 'refusing, because the board could not be found' );
        like( $rv->{stderr}, qr{could not ask the remote whether it has the board},
            'saying in one line that it tried and could not' );
        like( $rv->{stderr}, qr{no answer within 2s},
            'and that it was the deadline that ended it' );
        cmp_ok( $rv->{elapsed}, '>=', 1.5, sprintf
            'it did wait for that deadline (%.2fs), so the bound measured here '
            . 'is the configured one and not an instant connection error',
            $rv->{elapsed} );
    }
};
}

# =========================================================================
# 182-init-remote-board.t
# =========================================================================
{
    package K402::T182;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );

# ---------------------------------------------------------------------------
# Ticket #182: `karr init` decided whether this repository already had a board
# by looking at refs/karr/config and nothing else. `git clone` does not fetch
# refs/karr/*, so in a fresh clone of a repository whose board lives on origin
# that check answers "no board here" -- and init wrote a second board, with its
# own refs/karr/meta/board-id beside the one on the remote. The next sync then
# hit the board-identity guard (#95) with "the remote is a different board":
# correct, and by then the user was holding two boards.
#
# So init asks the remote first, through the bounded ls-remote probe #173 left
# behind (App::karr::Git/remote_has_board), before it writes any ref, and
# refuses a repository whose board is one `karr sync` away. What it must not do
# is refuse anything else, so the states that have to stay exactly as they were
# get their own subtests below:
#
#   no remote                nothing to ask; init is the answer and always was
#   remote without a board   the probe's other answer, and the common case
#   unreachable remote       fail open: a question that could not be put is not
#                            evidence of a board, and init has to work offline
#   --new-board              the deliberate opt-out, for a clone that really
#                            does want its own independent board
# ---------------------------------------------------------------------------

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or BAIL_OUT('git config failed');
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or BAIL_OUT('git config failed');
    return $repo;
}

sub _karr_refs {
    my ($repo) = @_;
    my @refs = `git -C '$repo' for-each-ref --format='%(refname)' 'refs/karr/'`;
    chomp @refs;
    return @refs;
}

sub _board_id {
    my ($repo) = @_;
    my $id = `git -C '$repo' cat-file -p refs/karr/meta/board-id 2>/dev/null` // '';
    $id =~ s/\s+//g;
    return length $id ? $id : undef;
}

# A bare origin carrying a board, and nothing else -- the shape a fresh clone
# of a karr-using project meets.
sub _published_board {
    my ( $work, $name, @titles ) = @_;
    my $origin = "$work/origin.git";
    system( 'git', 'init', '-q', '--bare', $origin ) == 0
        or BAIL_OUT('git init --bare failed');

    my $source = _repo();
    _run_karr( $source, 'init', '--name', $name )->{exit} == 0
        or BAIL_OUT('karr init failed');
    _run_karr( $source, 'create', $_ )->{exit} == 0 or BAIL_OUT('karr create failed')
        for @titles;
    system( 'git', '-C', $source, 'remote', 'add', 'origin', $origin ) == 0
        or BAIL_OUT('git remote add failed');
    _run_karr( $source, 'sync' )->{exit} == 0 or BAIL_OUT('karr sync failed');
    return ( $origin, $source );
}

sub _clone {
    my ( $origin, $to ) = @_;
    system("git clone -q '$origin' '$to' 2>/dev/null") == 0 or BAIL_OUT('git clone failed');
    system( 'git', '-C', $to, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $to, 'config', 'user.name',  'Test User' );
    return $to;
}

# One published origin for the three clones below (k402): a clone takes the
# board from it, none of them publishes a board of its own back.
my ( $origin, $source ) = _published_board( tempdir( CLEANUP => 1 ),
    'Remote Board', 'a ticket that exists' );

subtest 'a fresh clone whose remote has a board is refused, and nothing is written' => sub {
    my $work = tempdir( CLEANUP => 1 );
    my $clone = _clone( $origin, "$work/clone" );

    is( scalar _karr_refs($clone), 0, 'setup: git clone fetched none of refs/karr/*' );

    my $rv = _run_karr( $clone, 'init', '--name', 'Rival' );
    is( $rv->{exit}, 1, 'karr init refuses' );
    like( $rv->{stderr}, qr{already has a board on origin},
        'saying the board is on the remote' );
    like( $rv->{stderr}, qr{'karr sync'}, 'and how to get it' );
    like( $rv->{stderr}, qr{--new-board}, 'and how to insist on a second board' );

    # The point of the whole ticket: the probe runs in front of the first ref
    # write, so a refused init leaves the repository exactly as it found it --
    # no config, no counter, no encoding stamp and above all no second
    # board-id, which is the ref that makes the next sync unrecoverable by
    # ordinary means.
    is( scalar _karr_refs($clone), 0, 'and wrote no ref at all' );
    ok( !-e "$clone/.gitignore", 'not even the .gitignore entries' );

    # The advice has to be actionable, or the refusal is just a wall.
    my $sync = _run_karr( $clone, 'sync' );
    is( $sync->{exit}, 0, "the 'karr sync' it names succeeds" ) or diag $sync->{stderr};
    like( _run_karr( $clone, 'list', '--compact' )->{stdout}, qr{a ticket that exists},
        'and brings in the board that was there all along' );
    ok( defined _board_id($source), 'setup: the published board carries an identity' );
    is( _board_id($clone), _board_id($source),
        'and the clone now carries that one, not a second board of its own' );

    # And once the board is here, the ordinary local refusal takes over again.
    my $again = _run_karr( $clone, 'init' );
    is( $again->{exit}, 1, 'a second init still refuses' );
    like( $again->{stderr}, qr{Board already exists in refs/karr/},
        'with the local message, which needs no remote to be true' );
};

subtest '--new-board initializes anyway, deliberately beside the remote board' => sub {
    my $work = tempdir( CLEANUP => 1 );
    my $clone = _clone( $origin, "$work/clone" );

    my $rv = _run_karr( $clone, 'init', '--name', 'Independent', '--new-board' );
    is( $rv->{exit}, 0, 'karr init --new-board succeeds' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr{Initialized karr board in refs/karr/}, 'and says so' );
    unlike( $rv->{stderr}, qr{already has a board}, 'without the refusal' );
    cmp_ok( scalar _karr_refs($clone), '>', 0, 'the board is here' );

    my $mine = _board_id($clone);
    ok( defined $mine, 'and carries an identity of its own' );
    isnt( $mine, _board_id($source), 'a different one from the board on origin' );
    like( _run_karr( $clone, 'board' )->{stdout}, qr{Independent},
        'it is this clone\'s own board that answers here' );
};

subtest 'the states that must not change: no remote, no board on the remote' => sub {
    my $work = tempdir( CLEANUP => 1 );

    my $alone = _repo();
    my $rv    = _run_karr( $alone, 'init', '--name', 'Alone' );
    is( $rv->{exit}, 0, 'a repository with no remote initializes as before' )
        or diag $rv->{stderr};
    is( $rv->{stderr}, '', 'and says nothing on STDERR: nobody was asked' );
    cmp_ok( scalar _karr_refs($alone), '>', 0, 'the board is here' );

    system( 'git', 'init', '-q', '--bare', "$work/empty.git" ) == 0
        or BAIL_OUT('git init --bare failed');
    my $boardless = _repo();
    system( 'git', '-C', $boardless, 'remote', 'add', 'origin', "$work/empty.git" ) == 0
        or BAIL_OUT('git remote add failed');

    $rv = _run_karr( $boardless, 'init', '--name', 'First' );
    is( $rv->{exit}, 0, 'a remote without a board initializes as before' )
        or diag $rv->{stderr};
    # Was: STDERR empty. The claim it carried -- the probe answered, so init
    # has no probe message to print -- stays. What changed is that init does not
    # push, so the board is in this clone and not on the remote, and the lasting
    # warning (k333, C3) says so truthfully on every command, init included.
    unlike( $rv->{stderr}, qr/could not ask the remote/,
        'the probe answered, so there is no probe message' );
    like( $rv->{stderr},
        qr/^karr: changes still not on the remote 'origin': board-id, config, encoding, next-id\. Run 'karr sync' to publish them\.$/m,
        'only the true line that init pushed nothing: the board is not on the remote yet' );
    is( scalar( grep { /\S/ } split /\n/, $rv->{stderr} ), 1,
        'and that is the only line' );
    cmp_ok( scalar _karr_refs($boardless), '>', 0, 'the board is here' );
};

subtest 'a probe that gets no answer does not block init' => sub {
    my $work = tempdir( CLEANUP => 1 );

    # A remote URL that goes nowhere: the probe fails rather than answering,
    # and init must go on. Refusing here would make init unusable offline,
    # where a configured remote says nothing about what it holds.
    my $repo = _repo();
    system( 'git', '-C', $repo, 'remote', 'add', 'origin', "$work/nowhere.git" ) == 0
        or BAIL_OUT('git remote add failed');

    my $rv = _run_karr( $repo, 'init', '--name', 'Offline' );
    is( $rv->{exit}, 0, 'init goes ahead when the remote could not be asked' )
        or diag $rv->{stderr};
    cmp_ok( scalar _karr_refs($repo), '>', 0, 'and the board is here' );
    like( $rv->{stderr}, qr{could not ask the remote whether it already has a board},
        'with one line saying what could not be established' );
    # Was: exactly one STDERR line (the probe's). That claim narrows to "exactly
    # one probe line": init does not push, so the C3 line that the board is not
    # on the remote follows it, and is asserted explicitly.
    is( scalar( grep { /could not ask the remote/ } split /\n/, $rv->{stderr} ), 1,
        'exactly one probe line' );
    like( $rv->{stderr},
        qr/^karr: changes still not on the remote 'origin': board-id, config, encoding, next-id\./m,
        'followed by the line that the new board is not on the remote' );
    is( scalar( grep { /\S/ } split /\n/, $rv->{stderr} ), 2,
        'and nothing else: the probe line and that one' );
};

subtest 'a half-board in a clone is not completed into a rival board' => sub {
    my $work = tempdir( CLEANUP => 1 );
    my $clone = _clone( $origin, "$work/clone" );

    # The #62 state: refs under refs/karr/ but no refs/karr/config, which a
    # stray write command leaves behind and which init otherwise completes.
    # Here the completion would stamp refs/karr/meta/board-id -- and this
    # repository's board, the one on origin, already carries one, so the very
    # next sync would be back in #95. The remote's answer therefore outranks
    # the local refs.
    my $seed = "$work/next-id";
    open my $fh, '>', $seed or BAIL_OUT("open $seed: $!");
    print {$fh} "7\n";
    close $fh;
    my $blob = `git -C '$clone' hash-object -w -- '$seed'`;
    $blob =~ s/\s+//g;
    system( 'git', '-C', $clone, 'update-ref', 'refs/karr/meta/next-id', $blob ) == 0
        or BAIL_OUT('update-ref failed');
    my @before = _karr_refs($clone);
    is( scalar @before, 1, 'setup: a half-board, with no config ref' );

    my $rv = _run_karr( $clone, 'init', '--name', 'Completed' );
    is( $rv->{exit}, 1, 'init refuses to complete it against a remote that has a board' );
    like( $rv->{stderr}, qr{already has a board on origin}, 'with the same reason' );
    is_deeply( [ _karr_refs($clone) ], \@before,
        'and the refs that were here are untouched -- no config, no board-id' );

    # --new-board is still the way through, and it completes the half-board the
    # way it always did.
    $rv = _run_karr( $clone, 'init', '--name', 'Completed', '--new-board' );
    is( $rv->{exit}, 0, '--new-board completes it' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr{Completed a half-board}, 'and says that is what it did' );
    isnt( _board_id($clone), _board_id($source), 'as a board of its own' );
};
}

# =========================================================================
# 203-remote-board-probe.t
# =========================================================================
{
    package K402::T203;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestClosures qw( require_native_transport );
use File::Temp qw( tempdir );
use IO::Socket::INET;
use Time::HiRes ();
use App::karr::Git;

# ---------------------------------------------------------------------------
# Ticket #203: App::karr::Git/remote_has_board -- the probe that runs unasked
# in front of every read command in a board-less repository (#173) -- used to
# take the git CLI and only the git CLI. The reason was #174: libssh2 retried
# past libgit2's socket timeout, so a native ssh:// probe had no deadline at
# all, and an unasked round trip without a deadline is worse than no probe.
# The 1.9.3 floor cpanfile pins closed that, so the probe joins the house
# policy of the rest of the class: native first, CLI as the fallback.
#
# Three properties have to survive the swap, and each gets a subtest:
#
#   the three answers stay apart   1 / 0 / undef, with last_error on undef
#   the CLI is still the fallback  it is what reaches a remote libgit2 cannot
#                                  resolve, and KARR_NO_CLI_FALLBACK now means
#                                  "native only" rather than "do not ask"
#   the budget is spent once       a silent remote must not burn the cap
#                                  natively and then the cap again on the CLI
# ---------------------------------------------------------------------------

sub _sh {
    my (@cmd) = @_;
    system(@cmd) == 0 or BAIL_OUT("failed: @cmd");
    return;
}

# A work tree with a board pushed to a bare origin, plus a boardless bare repo
# to point other remotes at.
sub _fixture {
    my $work = tempdir( CLEANUP => 1 );
    _sh( 'git', 'init', '-q', '--bare', "$work/board.git" );
    _sh( 'git', 'init', '-q', '--bare', "$work/empty.git" );
    _sh( 'git', 'init', '-q', "$work/src" );
    _sh( 'git', '-C', "$work/src", 'config', 'user.email', 'test@example.com' );
    _sh( 'git', '-C', "$work/src", 'config', 'user.name',  'Test User' );

    # One board ref is enough: the probe asks what the remote advertises under
    # refs/karr/, not what a board needs to be complete.
    my $oid = `printf board-id | git -C '$work/src' hash-object -w --stdin`;
    $oid =~ s/\s+//g;
    _sh( 'git', '-C', "$work/src", 'update-ref', 'refs/karr/meta/board-id', $oid );
    _sh( 'git', '-C', "$work/src", 'remote', 'add', 'board', "$work/board.git" );
    _sh( 'git', '-C', "$work/src", 'push', '-q', 'board', 'refs/karr/*:refs/karr/*' );
    _sh( 'git', '-C', "$work/src", 'remote', 'add', 'empty', "$work/empty.git" );

    return ( $work, App::karr::Git->new( dir => "$work/src" ) );
}

# A socket that listens and never accepts: the kernel completes the handshake
# from the backlog, so a client connects and then waits for an answer that
# never comes. The remote that is silent rather than absent is the one the
# probe's budget exists for.
sub _silent_port {
    my $server = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 50, ReuseAddr => 1,
    ) or return undef;
    # Held open for the life of the test: closing it would make the connection
    # fail fast, which is the opposite of what is being measured.
    return ( $server->sockport, $server );
}

# k358: what a slow run is made of -- each leg of the probe timed on its own, so
# a failure of the bound above says whether libgit2 overran its share, the git
# child was slow to start or slow to be taken down (the Windows smoke run took
# 6.5s for a 3s budget, and nothing in its output said which part it was).
sub _legs {
    my ( $git, $budget ) = @_;
    my %t;
    my $t0 = Time::HiRes::time();
    {
        local $ENV{KARR_NO_CLI_FALLBACK} = 1;
        $git->remote_has_board('silent');
        $t{'native only (the whole budget)'} = Time::HiRes::time() - $t0;
    }
    $t0 = Time::HiRes::time();
    $git->_run_git( { timeout => $budget / 2 }, 'ls-remote', '--quiet', 'silent' );
    $t{'git ls-remote, cut off at half the budget'} = Time::HiRes::time() - $t0;
    $t0 = Time::HiRes::time();
    $git->_run_git( 'version' );
    $t{'git version (process start)'} = Time::HiRes::time() - $t0;
    return join '', map { sprintf "  %-45s %.2fs\n", $_, $t{$_} } sort keys %t;
}

subtest 'the native transport answers the probe on its own' => sub {
    require_native_transport();
    my ( $work, $git ) = _fixture();

    # KARR_NO_CLI_FALLBACK leaves the native attempt alone, so every answer
    # under it is one libgit2 produced. Before #203 all three were undef.
    local $ENV{KARR_NO_CLI_FALLBACK} = 1;

    is( $git->remote_has_board('board'), 1,
        'a remote advertising refs/karr/* answers 1, natively' );
    is( $git->remote_has_board('empty'), 0,
        'a remote that answered and has no board is 0, not undef' );
    is( $git->remote_has_board('nosuch'), 0,
        'a remote that is not configured is 0 as well -- nothing to ask' );

    # The refs a board does not own must not be mistaken for one: the native
    # listing is the remote's own ref names, HEAD and refs/heads/* included.
    _sh( 'git', '-C', "$work/src", 'commit', '-q', '--allow-empty', '-m', 'x' );
    _sh( 'git', '-C', "$work/src", 'push', '-q', 'empty', 'HEAD:refs/heads/main' );
    is( $git->remote_has_board('empty'), 0,
        'a remote with branches but no refs/karr/* is still 0' );
};

subtest 'the CLI stays the fallback for a remote libgit2 cannot resolve' => sub {
    my ( $work, $git ) = _fixture();

    # The real case is a ~/.ssh/config Host alias, an IdentityFile or a
    # ProxyCommand -- none of which libgit2 reads, and none of which a test can
    # set up without an sshd. A relative remote URL is the same shape and needs
    # nothing: `git -C <root>` resolves it against the work tree root, libgit2
    # does not resolve it at all.
    _sh( 'git', '-C', "$work/src", 'remote', 'add', 'rel', '../board.git' );

    is( $git->remote_has_board('rel'), 1,
        'the CLI fallback answers where the native transport cannot' );

    {
        local $ENV{KARR_NO_CLI_FALLBACK} = 1;
        my $answer = $git->remote_has_board('rel');
        is( $answer, undef,
            'and with the fallback off the question goes unanswered' );
        like( $git->last_error, qr/\S/,
            'with last_error carrying libgit2 reason for it' );
    }

    # Both routes failing is still undef, and the reason is the last one tried:
    # git's wording, which is what proves the CLI ran after the native attempt.
    _sh( 'git', '-C', "$work/src", 'remote', 'add', 'nowhere', "$work/nowhere.git" );
    is( $git->remote_has_board('nowhere'), undef,
        'a remote that is not a repository cannot answer' );
    like( $git->last_error, qr/does not appear to be a git repository/,
        'and the reason is the git CLI, so the fallback ran after the native attempt' );
};

subtest 'the probe budget is split between the two attempts, not spent twice' => sub {
    require_native_transport();
    my ( $port, $server ) = _silent_port();
    plan skip_all => "cannot listen on 127.0.0.1: $!" unless $port;

    my ( $work, $git ) = _fixture();
    _sh( 'git', '-C', "$work/src", 'remote', 'add', 'silent',
        "git://127.0.0.1:$port/silent.git" );

    local $ENV{KARR_TRANSPORT_TIMEOUT} = 3;   # under the probe's 10s cap

    # k386: the wall clock of a loaded machine (7.35s for a 3s budget on a
    # smoker running six suites) cannot tell one budget from two, so look at
    # the deadlines handed to the two attempts instead, and when.
    my ( @native, @cli );
    my $set_native = \&App::karr::Git::_set_native_transport_timeouts;
    my $run_git    = \&App::karr::Git::_run_git;
    no warnings 'redefine';
    local *App::karr::Git::_set_native_transport_timeouts = sub {
        push @native, [ Time::HiRes::time(), $_[0] ];
        # 0 is libgit2's "no limit": recorded as such, but bounded here, so a
        # probe that asks for it fails below instead of hanging on the silence.
        return $set_native->( $_[0] || 1.5 );
    };
    local *App::karr::Git::_run_git = sub {
        my ( $self, @args ) = @_;
        # Every ls-remote, one without a deadline of its own as undef.
        push @cli, ( ref $args[0] ? $args[0]{timeout} : undef )
            if grep { !ref && $_ eq 'ls-remote' } @args;
        return $run_git->( $self, @args );
    };

    my $started = Time::HiRes::time();
    my $answer  = $git->remote_has_board('silent');
    my $elapsed = Time::HiRes::time() - $started;

    is( $answer, undef, 'a remote that never speaks cannot answer' );
    like( $git->last_error, qr/no answer within 3s/,
        'and the deadline is reported as the whole probe, not as one attempt' );
    cmp_ok( $elapsed, '>=', 1.5, sprintf
        'it waited for a deadline (%.2fs), so this is not an instant failure',
        $elapsed );

    # _repo sets the configured timeout when it opens the repository; the
    # probe then lowers it to its share and puts it back when the native
    # attempt is over.
    my ($lowered) = grep { $native[$_][1] < 3 } 0 .. $#native;
    ok( defined $lowered && $native[$lowered][1] > 0 && $native[$lowered][1] <= 1.5,
        'the native attempt is given a deadline, at most half of the budget' )
        or diag explain \@native;

    # What the native attempt used is gone from what the CLI may use. Both ends
    # of that interval lie inside the probe, so load only makes this easier.
    my $used = defined $lowered && $native[ $lowered + 1 ]
        ? $native[ $lowered + 1 ][0] - $native[$lowered][0] : 0;
    cmp_ok( $used, '>', 0, 'the native attempt was timed' );

    # No CLI run at all is only right once the budget is used up.
    my $unbounded = grep { !defined } @cli;
    my $given     = 0;
    $given += $_ // 0 for @cli;
    ok( @cli ? !$unbounded && $given <= 3 - $used : $elapsed >= 3, sprintf
        'the CLI gets only what is left of the budget (%s after %.2fs)',
        join( ' + ', map { defined $_ ? sprintf( '%.2fs', $_ ) : 'no deadline' } @cli )
            || 'no run', $used )
        or diag _legs( $git, 3 );

    # A catch for a probe that does not end at all, far above any load.
    cmp_ok( $elapsed, '<', 60, sprintf 'it did not hang (%.2fs)', $elapsed );
};

subtest 'the probe puts the transport budget back when it is done' => sub {
    require_native_transport();
    my ( $port, $server ) = _silent_port();
    plan skip_all => "cannot listen on 127.0.0.1: $!" unless $port;

    my ( $work, $git ) = _fixture();
    _sh( 'git', '-C', "$work/src", 'remote', 'add', 'silent',
        "git://127.0.0.1:$port/silent.git" );

    # The probe lowers libgit2's server timeout to its own share -- a
    # process-global, not per-object state. A transport that runs afterwards
    # has to get the budget it was configured with, not the probe's half of it.
    local $ENV{KARR_TRANSPORT_TIMEOUT} = 2;
    $git->remote_has_board('silent');

    local $ENV{KARR_NO_CLI_FALLBACK} = 1;   # time the native leg alone
    my $started = Time::HiRes::time();
    is( $git->fetch('silent'), 0, 'the fetch fails against a silent remote' );
    my $elapsed = Time::HiRes::time() - $started;

    cmp_ok( $elapsed, '>=', 1.6, sprintf
        'and it had the whole 2s to fail in (%.2fs), not the probe share of 1s',
        $elapsed );
};
}

done_testing;
