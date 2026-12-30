#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
BEGIN { plan skip_all => 'karr-foundation cannot run agents on MSWin32' if $^O eq 'MSWin32' }
use lib 't/lib';
# A t/lib helper before any App::karr module (k402): the guard and the
# retry-pause override only reach code compiled after them.
use TestGit qw( require_git_c );
require_git_c();

# karr-foundation against a remote it may not or cannot write.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV as it found it.

# =========================================================================
# 334-foundation-read-only.t
# =========================================================================
{
    package K402::T334;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
use lib 't/lib';
use Cwd ();
use lib Cwd::abs_path('lib');
use TestGit qw( require_git_c );
use TestDenied qw( new_scene run deny allow pushes reset_log refs_dump karr_config can_deny );
use TestKarr qw( run_foundation );
use Path::Tiny qw( path );

# Ticket k333, part B/E: karr-foundation treats a board whose clone is
# read-only like a disabled one -- it runs nothing there, writes no ref -- and
# --status marks it.
#
# A control pass on the same board with the state off proves the marker file
# would exist if foundation had run the agent: without it "no marker" could be
# any reason at all.

my $ROOT = Cwd::abs_path('.');

# In-process (t/lib/TestKarr.pm, k402).
sub foundation {
    my ( $cfg, @argv ) = @_;
    return run_foundation( $ROOT, '--config', "$cfg", @argv );
}

my $s      = new_scene( seed => 1 );
my $clone  = $s->{clone};
my $marker = path("$s->{work}/agent-ran");
my $cfg    = path("$s->{work}/foundation.yml");
$cfg->spew_utf8("dirs:\n  - $clone\n");
path("$clone/.karr")->spew_utf8("command: touch $marker\n");
is run( $s, 'move', '1', 'todo' )->{exit}, 0, 'a todo card gives the pass something to do';

subtest 'control: a board that may write runs the agent, and --status shows no read-only flag' => sub {
    my $r = foundation( $cfg, '--status' );
    is $r->{exit}, 0, '--status exits 0' or diag $r->{stderr};
    unlike $r->{stdout}, qr/read-only/, 'no read-only mark';
    $r = foundation($cfg);
    ok -e "$marker", 'the pass ran the agent command (so the absence below means something)'
        or diag $r->{stdout} . $r->{stderr};
    $marker->remove;
};

subtest 'karr readonly on: marked in --status, and a pass runs nothing and writes no ref' => sub {
    is run( $s, 'readonly', 'on' )->{exit}, 0, 'readonly on';
    my $r = foundation( $cfg, '--status' );
    is $r->{exit}, 0, '--status exits 0';
    like $r->{stdout}, qr/\[[^\]]*read-only: on[^\]]*\]/, 'the board is marked [read-only: on]';
    unlike $r->{stdout}, qr/read-only:\s+denied|^\s+read-only:   /m, 'no denied detail line for on';
    unlike $r->{stdout}, qr/\bagent\b[^\n]*\]/, 'and no agent flag: no agent will run here';

    reset_log($s);
    my $before = refs_dump( $clone, 'refs/karr', 'refs/karr-foundation', 'refs/karr-local' );
    $r = foundation($cfg);
    ok !-e "$marker", 'the pass did not run the agent';
    is refs_dump( $clone, 'refs/karr', 'refs/karr-foundation', 'refs/karr-local' ), $before, 'no ref was written';
    is pushes($s), 0, 'no push was attempted';
    is karr_config($s)->{'karr.readonly'}, 'on', 'and the state is unchanged';
};

SKIP: {
    skip 'running as root or on MSWin32: the bare repository cannot be made read-only', 1 unless can_deny();

    subtest 'denied: marked with a detail line, the pass writes nothing' => sub {
        run( $s, 'readonly', 'off' );
        deny($s);
        is run( $s, 'edit', '1', '-a', 'learn the denial' )->{exit}, 1, 'the clone learns denied';
        is karr_config($s)->{'karr.readonly'}, 'denied', 'state denied';

        my $r = foundation( $cfg, '--status' );
        like $r->{stdout}, qr/\[[^\]]*read-only: denied[^\]]*\]/, 'marked [read-only: denied]';
        like $r->{stdout}, qr/^\s+read-only:\s+\S/m, 'with a read-only: detail line';
        like $r->{stdout}, qr/\Q$s->{origin}\E/, 'naming the push URL';

        my $before = refs_dump( $clone, 'refs/karr', 'refs/karr-foundation', 'refs/karr-local' );
        reset_log($s);
        $r = foundation($cfg);
        ok !-e "$marker", 'the pass did not run the agent';
        is refs_dump( $clone, 'refs/karr', 'refs/karr-foundation', 'refs/karr-local' ), $before, 'no ref was written';
        is pushes($s), 0, 'no push was attempted';
        allow($s);
    };
}
}

# =========================================================================
# 346-foundation-push-failure-reported.t
# =========================================================================
{
    package K402::T346;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
use lib 't/lib';
use Cwd ();
use lib Cwd::abs_path('lib');
use TestGit qw( require_git_c );
use TestDenied qw( closed_port_url );
use TestKarr qw( run_foundation run_foundation_stdin );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

use App::karr::Git;
use App::karr::Foundation::ChainStore;

# Ticket k338: a push of refs/karr-foundation/* that fails WITHOUT dying (an
# unreachable remote) used to be silent in `karr-foundation ask`, `answer`,
# `plan` and in the chain executor's push, although the code promises a
# warning. The write is local either way -- which is why the commands must say
# so: what is saved in this clone and not on the remote, and to run
# `karr sync`. Same text the board commands print, on STDERR.
#
# The exit code of each path is pinned as it is today (ADR 0002 is not
# touched by this ticket): 0 for the mailbox commands, plan and chain.
#
# Each subtest first proves the write really happened in the hub clone and
# not on the remote, so "reported" cannot pass on a command that wrote nothing.
# The denied case is k333's and lives in t/334-foundation-read-only.t.

my $ROOT = Cwd::abs_path('.');

# No HOME config of the developer, no credential prompt.
my $home = tempdir( CLEANUP => 1 );
$ENV{HOME}                = $home;
$ENV{GIT_TERMINAL_PROMPT} = 0;

sub sh { system( 'git', @_ ) == 0 or BAIL_OUT("git @_ failed") }

# A hub clone whose fetch URL is a real bare origin and whose push URL is a
# closed port: the pull works, the push is refused with a connection error.
sub new_hub {
    my ($reachable) = @_;
    my $work   = tempdir( CLEANUP => 1 );
    my $origin = "$work/origin.git";
    sh( 'init', '-q', '--bare', $origin );
    system("git clone -q '$origin' '$work/hub' 2>/dev/null");
    sh( '-C', "$work/hub", 'config', 'user.email', 'fleet@karr.test' );
    sh( '-C', "$work/hub", 'config', 'user.name',  'Fleet' );
    sh( '-C', "$work/hub", 'remote', 'set-url', '--push', 'origin', closed_port_url() )
        unless $reachable;
    my $cfg = path("$work/foundation.yml");
    $cfg->spew_utf8("hub: $work/hub\ndirs:\n  - $work/hub\n");
    return { work => $work, origin => $origin, hub => "$work/hub", cfg => "$cfg" };
}

# In-process (t/lib/TestKarr.pm, k402).
sub foundation {
    my ( $h, $stdin, @argv ) = @_;
    my @call = ( '--config', $h->{cfg}, @argv );
    return run_foundation_stdin( $ROOT, $stdin, @call ) if defined $stdin;
    return run_foundation( $ROOT, @call );
}

sub fleet_refs {
    my ( $repo, $pat ) = @_;
    return scalar grep { length } split /\n/,
        `git -C '$repo' for-each-ref --format='%(refname)' '$pat'`;
}

# The two stable parts of the board commands' push-failure text.
sub like_push_failure {
    my ( $r, $what ) = @_;
    like $r->{stderr}, qr/not on the remote/, "$what: STDERR says what is saved here and not on the remote"
        or diag "STDERR was: [$r->{stderr}]";
    like $r->{stderr}, qr/karr sync/, "$what: STDERR says to run karr sync";
}

subtest 'ask: the question is written here, the failed push is reported' => sub {
    my $h = new_hub();
    my $r = foundation( $h, undef, 'ask', 'which one?' );
    is $r->{exit}, 0, 'exit code as today: 0';
    like $r->{stdout}, qr/Asked question #\d+/, 'the question was asked';
    ok fleet_refs( $h->{hub}, 'refs/karr-foundation/questions' ), 'the question ref is in the hub clone';
    is fleet_refs( $h->{origin}, 'refs/karr-foundation' ), 0, 'and nothing is on the remote';
    like_push_failure( $r, 'ask' );
};

subtest 'answer: the answer is written here, the failed push is reported' => sub {
    my $h = new_hub();
    my $q = foundation( $h, undef, 'ask', 'which one?' );
    my ($id) = $q->{stdout} =~ /Asked question #(\d+)/ or BAIL_OUT('no question id');
    my $before = fleet_refs( $h->{hub}, 'refs/karr-foundation/questions' );

    my $r = foundation( $h, undef, 'answer', $id, 'this one' );
    is $r->{exit}, 0, 'exit code as today: 0';
    like $r->{stdout}, qr/Answered question #$id: this one/, 'the question was answered';
    cmp_ok fleet_refs( $h->{hub}, 'refs/karr-foundation/questions' ), '>', $before,
        'an answer ref joined the question in the hub clone';
    is fleet_refs( $h->{origin}, 'refs/karr-foundation' ), 0, 'nothing is on the remote';
    like_push_failure( $r, 'answer' );
};

subtest 'plan: the chain is written here, the failed push is reported' => sub {
    my $h   = new_hub();
    my $doc = "steps:\n  - id: one\n    kind: shell\n    repo: $h->{work}\n    command: 'true'\n";
    my $r   = foundation( $h, $doc, 'plan' );
    is $r->{exit}, 0, 'exit code as today: 0';
    like $r->{stdout}, qr/Wrote chain/, 'the chain was written';
    ok fleet_refs( $h->{hub}, 'refs/karr-foundation/chain' ), 'the step ref is in the hub clone';
    is fleet_refs( $h->{origin}, 'refs/karr-foundation' ), 0, 'nothing is on the remote';
    like_push_failure( $r, 'plan' );
};

# The chain publishes its claim before it runs a step, and a claim that cannot
# be published declines the step ("left for the next tick", on STDOUT) -- the
# one push whose failure is already handled. So the remote is reachable at the
# claim, and the step command itself makes it unreachable: the pushes after the
# step (its outcome, the run log's end) are the best-effort ones this ticket is
# about.
subtest 'chain tick: the step state is written here, the failed push is reported' => sub {
    my $h      = new_hub(1);
    my $marker = path("$h->{work}/ran");
    my $break  = "git -C '$h->{hub}' remote set-url --push origin " . closed_port_url();
    my $store  = App::karr::Foundation::ChainStore->new(
        git => App::karr::Git->new( dir => $h->{hub} ) );
    $store->write_chain( [
        { id => 1, kind => 'shell', repo => $h->{work}, command => "echo x >> '$marker'; $break" },
    ] );

    my $r = foundation( $h, undef, 'chain' );
    is $r->{exit}, 0, 'exit code as today: 0';
    ok -e "$marker", 'the step command ran' or diag $r->{stdout} . $r->{stderr};
    is $store->step(1)->{state}, 'done', 'the step is written back as done in the hub clone';
    my $here   = `git -C '$h->{hub}' for-each-ref --format='%(objectname)' refs/karr-foundation/chain`;
    my $there  = `git -C '$h->{origin}' for-each-ref --format='%(objectname)' refs/karr-foundation/chain`;
    ok length $there, 'the claim reached the remote while it was reachable (the control)';
    isnt $here, $there, 'but the outcome is only in the hub clone';
    like_push_failure( $r, 'chain' );
};
}

# =========================================================================
# 347-foundation-coordinator-read-only-hub.t
# =========================================================================
{
    package K402::T347;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
use lib 't/lib';
use Cwd ();
use lib Cwd::abs_path('lib');
use TestGit qw( require_git_c );
use TestDenied qw( new_scene run deny allow can_deny );
use TestKarr qw( run_foundation );
use Path::Tiny qw( path );
use YAML::XS ();
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;

# Ticket k339: a hub clone that is read-only for its board does not start the
# coordination agent. Its plan/answer calls would be refused at the read-only
# door and an agent run is the expensive part of a tick, so foundation prints
# one line instead and the deviation is recorded again by the next tick once
# the hub can write. Exit code of the tick is unchanged (ADR 0002).
#
# Deviation used: a board no assignment routes (Coordinator->route wants the
# coordination agent for it). Two branches of Foundation::run call
# _coordinator->dispatch after that:
#   overview -- no board resolves an agent ("No agent will run on any board")
#   drain    -- another board has its own agent, so a drain happens first
#
# The control (writable hub, same deviation) runs the coordinator command, so
# a missing marker below cannot mean "the coordinator was never wanted".

my $ROOT = Cwd::abs_path('.');

# In-process (t/lib/TestKarr.pm, k402).
sub foundation {
    my ( $cfg, @argv ) = @_;
    my $r = run_foundation( $ROOT, '--config', "$cfg", @argv );
    return { %$r, all => $r->{stdout} . $r->{stderr} };
}

my @KEEP;

# A plain repo with one todo card on a local board (no remote needed).
sub board_repo {
    my $dir = Path::Tiny->tempdir( CLEANUP => 1 );
    push @KEEP, $dir;
    system( 'git', '-C', "$dir", 'init', '-q' ) == 0 or die 'git init';
    system( 'git', '-C', "$dir", 'config', 'user.email', 'fleet@example.com' );
    system( 'git', '-C', "$dir", 'config', 'user.name',  'Fleet' );
    my $store = App::karr::BoardStore->new( git => App::karr::Git->new( dir => "$dir" ) );
    my $id    = $store->allocate_next_id;
    $store->save_task( App::karr::Task->new( id => $id, title => "task $id", status => 'todo' ) );
    return $dir;
}

# One tick. $branch is 'overview' (no board has an agent) or 'drain' (a second
# board names its own agent, so the tick drains before dispatching).
sub scenario {
    my ( $s, $branch ) = @_;
    my $work     = path( $s->{work} );
    my $tag      = $branch . '-' . int( rand 1e9 );
    my $marker   = $work->child("coordinator-ran-$tag");
    my $unrouted = board_repo();
    my @dirs     = ("$unrouted");
    if ( $branch eq 'drain' ) {
        my $own = board_repo();
        $own->child('.karr')->spew_utf8("agent: worker\n");
        push @dirs, "$own";
    }
    my $cfg = $work->child("fleet-$tag.yml");
    $cfg->spew_utf8( YAML::XS::Dump( {
        hub    => $s->{clone},
        dirs   => \@dirs,
        agents => {
            planner => { command => "touch $marker", role => 'coordinator' },
            worker  => { command => 'true' },
        },
    } ) );
    my $r = foundation($cfg);
    return ( $r, $marker );
}

# Pins that a scenario really reached the Foundation::run branch it names.
sub branch_is {
    my ( $r, $branch ) = @_;
    my $overview = $r->{stdout} =~ /No agent will run on any board/;
    ok $branch eq q{overview} ? $overview : !$overview, "the tick took the $branch branch of run" or diag $r->{all};
}

my $s = new_scene( seed => 1 );

for my $branch (qw( overview drain )) {
    subtest "control ($branch): a writable hub calls the coordination agent" => sub {
        my ( $r, $marker ) = scenario( $s, $branch );
        branch_is($r, $branch);
        is $r->{exit}, 0, 'exit 0' or diag $r->{all};
        ok -e "$marker", 'the coordinator command ran (so its absence below means something)'
            or diag $r->{all};
        like $r->{stdout}, qr/calling the coordination agent 'planner'/, 'and the tick says so';
    };
}

sub assert_not_called {
    my ($branch) = @_;
    my ( $r, $marker ) = scenario( $s, $branch );
    branch_is($r, $branch);
    is $r->{exit}, 0, 'tick exit code is unchanged (0)' or diag $r->{all};
    ok !-e "$marker", 'the coordinator command never ran' or diag $r->{all};
    unlike $r->{all}, qr/calling the coordination agent/, 'the tick does not claim to call it';
    my ($line) = grep { /coordinat/i && /read-only/i } split /\n/, $r->{all};
    ok defined $line, 'one line says the coordination agent was not called because the hub is read-only'
        or diag $r->{all};
    $line //= '';
    ok index( $line, $s->{clone} ) >= 0 || index( $line, path( $s->{clone} )->basename ) >= 0,
        'and that line names the hub' or diag "line: $line";
}

for my $branch (qw( overview drain )) {
    subtest "karr readonly on ($branch): the coordination agent is not started" => sub {
        is run( $s, 'readonly', 'on' )->{exit}, 0, 'readonly on';
        assert_not_called($branch);
        run( $s, 'readonly', 'off' );
    };
}

SKIP: {
    skip 'running as root or on MSWin32: the bare repository cannot be made read-only', 2 unless can_deny();

    for my $branch (qw( overview drain )) {
        subtest "denied ($branch): the coordination agent is not started" => sub {
            deny($s);
            is run( $s, 'edit', '1', '-a', 'learn the denial' )->{exit}, 1, 'the clone learns denied';
            assert_not_called($branch);
            allow($s);
            run( $s, 'readonly', 'off' );
        };
    }
}
}

done_testing;
