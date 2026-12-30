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

# Guarded pushes that land partly or not at all: ref by ref on the CLI and the
# native route, denials of an unwritable remote, and the race inside the push.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV (HOME included) and the
# pending-write count as it found them.

# =========================================================================
# 367-cli-nonatomic-partial-push-mirror.t
# =========================================================================
{
    package K402::T367;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestDenied qw( new_scene run reset_log karr_config can_deny );
use Path::Tiny qw( path );
use App::karr::Git;

# Ticket k367: the guarded board push goes through the git CLI with --atomic,
# and a server that does not support atomic pushes gets it again without, ref
# by ref (_push_guarded_cli). That push can land partly, the same shape k348
# fixed for the native route: the refs the remote took are on the remote, and
# the remote-tracking mirror (refs/karr-remote/origin/*) has to say so. Without
# it the saved-here line names refs the remote already holds, and the next
# guarded push sends them again under an expectation the remote no longer
# meets.
#
# The old server is a bare origin with receive.advertiseAtomic=false ("the
# receiving end does not support --atomic push"); the partial landing is an
# update hook, which receive-pack runs per ref, declining refs/karr/tasks/*.

sub rev {
    my ( $repo, $ref ) = @_;
    my $oid = `git -C '$repo' rev-parse --verify -q '$ref'`;
    chomp $oid;
    return $oid;
}

sub log_refs {
    my ($repo) = @_;
    my %refs = map { chomp; split / / }
        `git -C '$repo' for-each-ref --format='%(refname) %(objectname)' refs/karr/log`;
    return \%refs;
}

sub no_atomic {
    my ($s) = @_;
    system( 'git', '-C', $s->{origin}, 'config', 'receive.advertiseAtomic', 'false' ) == 0
        or die 'git config receive.advertiseAtomic';
    return;
}

# The board's pushes in the scene's git trace: [ with --atomic, without ].
sub push_kinds {
    my ($s) = @_;
    my @pushes = grep { /\btrace: built-in: git '?push'?(?:\s|$)/ }
        ( $s->{log}->exists ? $s->{log}->lines_raw : () );
    return [ scalar( grep { /--atomic/ } @pushes ), scalar( grep { !/--atomic/ } @pushes ) ];
}

subtest 'a card refused by the update hook, next-id and log landed' => sub {
    my $s = new_scene( seed => 1 );
    my ( $o, $c ) = @{$s}{qw( origin clone )};
    no_atomic($s);
    path("$o/hooks/update")->spew_raw(<<'HOOK');
#!/bin/sh
case "$1" in
  refs/karr/tasks/*) echo "k367: no cards here" >&2; exit 1 ;;
esac
exit 0
HOOK
    chmod 0755, "$o/hooks/update";

    reset_log($s);
    my $r = run( $s, 'create', 'probe' );
    diag "stderr: $r->{stderr}" if $ENV{KARR_TEST_DIAG};

    is_deeply push_kinds($s), [ 1, 1 ],
        'the --atomic push was refused by the old server and sent again without';
    is $r->{exit}, 1, 'karr create ends with exit 1';
    is rev( $o, 'refs/karr/meta/next-id' ), rev( $c, 'refs/karr/meta/next-id' ),
        'next-id reached the origin';
    is_deeply log_refs($o), log_refs($c), 'the activity log reached the origin';
    is rev( $o, 'refs/karr/tasks/2/data' ), '', 'the card did not';

    is rev( $c, 'refs/karr-remote/origin/meta/next-id' ), rev( $c, 'refs/karr/meta/next-id' ),
        'the mirror holds the next-id the push put on the remote';
    my $log = log_refs($c);
    for my $ref ( sort keys %$log ) {
        ( my $mirrored = $ref ) =~ s{\Arefs/karr/}{refs/karr-remote/origin/};
        is rev( $c, $mirrored ), $log->{$ref}, "the mirror holds $ref as pushed";
    }
    is rev( $c, 'refs/karr-remote/origin/tasks/2/data' ), '',
        'the mirror has no card #2';

    my $unpublished = App::karr::Git->new( dir => $c )->unpublished_refs('origin');
    is_deeply [ sort keys %$unpublished ], ['refs/karr/tasks/2/data'],
        'unpublished_refs names only the refused card ref';

    like $r->{stderr}, qr/^Saved in this clone, not on the remote: #2\. /m,
        'the saved-here line names #2 alone';
    unlike $r->{stderr}, qr/not on the remote: [^\n]*(?:log|next-id)/,
        'it does not name log or next-id, which the remote holds';
    my $cfg = karr_config($s);
    ok !scalar( grep { /^karr\.readonly/ } keys %$cfg ), 'the clone stays writable'
        or diag explain $cfg;

    # Once the remote takes cards again, sync sends the card alone: the landed
    # refs agree with the mirror and are not sent under a stale expectation.
    unlink "$o/hooks/update";
    my $sync = run( $s, 'sync' );
    is $sync->{exit}, 0, 'karr sync succeeds' or diag $sync->{stderr};
    is rev( $o, 'refs/karr/tasks/2/data' ), rev( $c, 'refs/karr/tasks/2/data' ),
        'the card is on the origin';
    is_deeply( App::karr::Git->new( dir => $c )->unpublished_refs('origin'), {},
        'nothing is left unpublished' );
};

subtest 'a stale ref and a fresh one: the fresh one landed and is mirrored' => sub {
    my $s = new_scene( seed => 1 );
    my ( $o, $c ) = @{$s}{qw( origin clone )};
    no_atomic($s);

    my $empty_tree = `git -C '$c' hash-object -t tree /dev/null`;
    chomp $empty_tree;
    my $commit = sub {
        my $oid = `git -C '$c' commit-tree $empty_tree -m '$_[0]'`;
        chomp $oid;
        return $oid;
    };

    # Another clone published card #1 since this one last synced: a plain git
    # push, which leaves this clone's mirror where it was.
    my $theirs = $commit->('theirs');
    system( 'git', '-C', $c, 'push', '-q', 'origin', "+$theirs:refs/karr/tasks/1/data" ) == 0
        or die 'git push theirs';

    my $ours  = $commit->('ours');
    my $fresh = $commit->('fresh');
    system( 'git', '-C', $c, 'update-ref', 'refs/karr/tasks/1/data', $ours ) == 0
        or die 'update-ref ours';
    system( 'git', '-C', $c, 'update-ref', 'refs/karr/meta/k367-probe', $fresh ) == 0
        or die 'update-ref fresh';

    reset_log($s);
    my $git = App::karr::Git->new( dir => $c );
    ok !$git->push('origin'), 'the push reports failure';
    is_deeply push_kinds($s), [ 1, 1 ],
        'the --atomic push was refused by the old server and sent again without';
    is_deeply $git->push_stale, ['refs/karr/tasks/1/data'], 'card #1 is stale';

    is rev( $o, 'refs/karr/meta/k367-probe' ), $fresh, 'the fresh ref landed';
    is rev( $o, 'refs/karr/tasks/1/data' ), $theirs, "the stale one kept the other clone's value";
    is rev( $c, 'refs/karr-remote/origin/meta/k367-probe' ), $fresh,
        'the mirror holds the fresh ref as pushed';
    isnt rev( $c, 'refs/karr-remote/origin/tasks/1/data' ), $ours,
        'the mirror does not claim card #1 as pushed';
    is_deeply [ sort keys %{ $git->unpublished_refs('origin') } ], ['refs/karr/tasks/1/data'],
        'unpublished_refs names only the stale card ref';
};

# The k347 shape without --atomic: the remote's ref store cannot create the
# card's directory, so the card fails with "unable to create directory" and the
# push stays the 'other' failure k347 made it -- but next-id and the log entry
# landed beside it, and those are mirrored all the same.
subtest 'a card the remote cannot create a directory for, the rest landed' => sub {
    plan skip_all => 'running as root or on MSWin32: the bare repository cannot be made read-only'
        unless can_deny();
    my $s = new_scene( seed => 1 );
    my ( $o, $c ) = @{$s}{qw( origin clone )};
    no_atomic($s);
    system( 'chmod', '-R', 'a-w', "$o/refs/karr/tasks" );

    my $r = run( $s, 'create', 'probe' );
    diag "stderr: $r->{stderr}" if $ENV{KARR_TEST_DIAG};

    is $r->{exit}, 1, 'karr create ends with exit 1';
    like $r->{stderr}, qr/unable to create directory/, 'the remote diagnostic is kept';
    is karr_config($s)->{'karr.lastpushfailure'}, 'other', "the verdict stays 'other' (k347)";
    is rev( $o, 'refs/karr/meta/next-id' ), rev( $c, 'refs/karr/meta/next-id' ),
        'next-id reached the origin';
    is rev( $c, 'refs/karr-remote/origin/meta/next-id' ), rev( $c, 'refs/karr/meta/next-id' ),
        'and the mirror holds it';
    is_deeply [ sort keys %{ App::karr::Git->new( dir => $c )->unpublished_refs('origin') } ],
        ['refs/karr/tasks/2/data'], 'unpublished_refs names only the card ref';
    like $r->{stderr}, qr/^Saved in this clone, not on the remote: #2\. /m,
        'the saved-here line names #2 alone';
};

# A denial is the exception: the command's change is taken back, and a mirror
# that claimed the refs which landed beside the refused one would make the
# next push rewind them on the remote. Here the card's own directory is
# read-only, so its lock file cannot be created ("Permission denied", the
# remote's files: denied) while the log entry lands. The mirror stays where it
# was, agreeing with the taken-back clone; the next pull adopts the log entry.
subtest 'denied with a landed log entry: nothing mirrored, nothing to rewind' => sub {
    plan skip_all => 'running as root or on MSWin32: the bare repository cannot be made read-only'
        unless can_deny();
    my $s = new_scene( seed => 1 );
    my ( $o, $c ) = @{$s}{qw( origin clone )};
    no_atomic($s);
    my $log_before = log_refs($c);
    system( 'chmod', '-R', 'a-w', "$o/refs/karr/tasks" );

    my $r = run( $s, 'edit', '1', '--title', 'renamed' );
    diag "stderr: $r->{stderr}" if $ENV{KARR_TEST_DIAG};

    is $r->{exit}, 1, 'karr edit ends with exit 1';
    is karr_config($s)->{'karr.readonly'}, 'denied', 'the push was denied';
    my ($log_ref) = keys %$log_before;
    isnt rev( $o, $log_ref ), $log_before->{$log_ref}, 'the log entry did reach the origin';
    is_deeply log_refs($c), $log_before, 'the clone took its log entry back';
    my $log = log_refs($c);
    for my $ref ( sort keys %$log ) {
        ( my $mirrored = $ref ) =~ s{\Arefs/karr/}{refs/karr-remote/origin/};
        is rev( $c, $mirrored ), $log->{$ref}, "the mirror still agrees with $ref";
    }
    is_deeply( App::karr::Git->new( dir => $c )->unpublished_refs('origin'), {},
        'nothing is left to publish, so nothing gets rewound' );
};
}

# =========================================================================
# 341-native-refs-unwritable-denied.t
# =========================================================================
{
    package K402::T341;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

SKIP: {
    skip 'running as root or on MSWin32: the bare repository cannot be made read-only', 1 unless can_deny();

use Test::More;
use TestClosures qw( require_native_transport );
use TestDenied qw( new_scene run allow karr_config can_deny );
use App::karr::Git;

# Ticket k343 (follow-up of k333): a local bare remote whose refs/ this user
# cannot write (objects/ stays writable) is "denied" over the native route as
# it is over the CLI route. Natively libgit2 reports per-ref failures such as
# "failed to create locked file '<remote>/refs/...lock': Permission denied"
# (or "unable to create directory for ./refs/karr/x"); those are about the
# remote's own files, not the remote's answer about the ref, so they must end
# in the same verdict: the denial message (exit 1), the change taken back, the
# clone read-only for the board, and no pull-and-retry as if the push were
# merely stale.
#
# Two shapes of "refs/ unwritable":
#   locked - refs/karr/ exists on the remote and is unwritable (lock file)
#   mkdir  - refs/ is unwritable and refs/karr/ does not exist (directory)
# plus the objects/-unwritable remote on the native route (the CLI route's is
# the first denied create of the k333 scene).

my $DENIED = qr/^karr: write access to the remote 'origin' \(.*\) was denied: /m;
my $STALE  = qr/pulling that in first|changed on the remote/;

sub make_scene {
    my ($shape) = @_;
    my $s = new_scene( seed => 1 );
    my $o = $s->{origin};
    if ( $shape eq 'locked' ) {
        system( 'chmod', '-R', 'a-w', "$o/refs" );
    }
    elsif ( $shape eq 'mkdir' ) {
        system( 'git', '-C', $o, 'pack-refs', '--all' ) == 0 or die 'pack-refs';
        system( 'rm', '-rf', "$o/refs/karr" );
        system( 'chmod', 'a-w', "$o/refs" );
    }
    elsif ( $shape eq 'objects' ) {
        system( 'chmod', '-R', 'a-w', "$o/objects" );
    }
    else { die "shape $shape" }
    return $s;
}

sub check_denied {
    my ( $s, $r ) = @_;
    is $r->{exit}, 1, 'exit 1 (the exit code does not change)';
    like $r->{stderr}, $DENIED, 'ends on the denial message naming the remote';
    like $r->{stderr}, qr/cannot write the remote repository/, 'with the reason';
    like $r->{stderr}, qr/this command's change was taken back/, 'the change was taken back';
    unlike $r->{stderr}, $STALE, 'not the stale "pull that in first" path';
    my $c = karr_config($s);
    ok scalar( grep { /^karr\.readonly/ } keys %$c ), 'karr.readonly is set in git config'
        or diag explain $c;
    my $ro = run( $s, 'readonly' );
    like $ro->{stdout} . $ro->{stderr}, qr/read-only|denied/i, '`karr readonly` reports it';
    my $again = run( $s, 'create', 'second' );
    is $again->{exit}, 1, 'a second write exits 1';
    like $again->{stderr}, qr/this clone is read-only for the board/, 'and is refused at the read-only door';
}

for my $case (
    [ 'native', 'locked',  1 ],
    [ 'native', 'mkdir',   1 ],
    [ 'cli',    'locked',  0 ],
    [ 'native', 'objects', 1 ],
) {
    my ( $route, $shape, $native ) = @$case;
    subtest "$route route, remote with unwritable $shape" => sub {
        require_native_transport() if $native;
        my $s = make_scene($shape);
        local $ENV{KARR_NO_CLI_FALLBACK} = $native ? 1 : 0;
        my $pushes = 0;
        my $orig   = \&App::karr::Git::push;
        my $r      = do {
            no warnings 'redefine';
            local *App::karr::Git::push = sub { $pushes++; goto &$orig };
            run( $s, 'create', 'probe' );
        };
        diag "stderr: $r->{stderr}" if $ENV{KARR_TEST_DIAG};
        is $pushes, 1, 'one push attempt';
        unlike $r->{stderr}, qr/Push retry/, 'no retry banner';
        if ( $native && $shape eq 'objects' ) {
            unlike $r->{stderr}, qr/git push failed: git push failed:/, 'no doubled prefix';
            my @shown = $r->{stderr} =~ /(failed to create temporary file)/g;
            is scalar @shown, 1, 'the transport error is shown once';
        }
        check_denied( $s, $r );
        allow($s);
    };
}

# Partial landing: only refs/karr/tasks/ is unwritable, so next-id and the log
# land and the new card ref does not. The clone could write part of the push:
# that is a rejection of one ref, not a denial, and the clone stays writable.
subtest 'native route, only refs/karr/tasks unwritable: partial landing is not a denial' => sub {
    require_native_transport();
    my $s = new_scene( seed => 1 );
    my $o = $s->{origin};
    my $before = `git -C '$o' rev-parse refs/karr/meta/next-id`;
    system( 'chmod', '-R', 'a-w', "$o/refs/karr/tasks" );
    local $ENV{KARR_NO_CLI_FALLBACK} = 1;
    my $r = run( $s, 'create', 'probe' );
    diag "stderr: $r->{stderr}" if $ENV{KARR_TEST_DIAG};

    my $after  = `git -C '$o' rev-parse refs/karr/meta/next-id`;
    my $clones = `git -C '$s->{clone}' rev-parse refs/karr/meta/next-id`;
    isnt $after, $before, 'next-id reached the origin (the scenario is the partial one)';
    is $after, $clones, 'and equals the clone\'s';

    is $r->{exit}, 1, 'exit 1 as for a rejected push';
    unlike $r->{stderr}, qr/Nothing was changed/, 'does not say nothing was changed';
    unlike $r->{stderr}, qr/was denied/, 'does not say denied';
    like $r->{stderr}, qr{tasks/2|#2}, 'the refused card ref is named';
    my $c = karr_config($s);
    ok !scalar( grep { /^karr\.readonly/ } keys %$c ), 'no karr.readonly* in git config'
        or diag explain $c;
    my $ro = run( $s, 'readonly' );
    like $ro->{stdout}, qr/Read-only: off/, '`karr readonly` prints Read-only: off';
    allow($s);
};
}
}

# =========================================================================
# 348-native-partial-push-mirror.t
# =========================================================================
{
    package K402::T348;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

SKIP: {
    skip 'running as root or on MSWin32: the bare repository cannot be made read-only', 1 unless can_deny();
    skip $TestClosures::NO_CLOSURES, 1 if closures_kill_perl();

use Test::More;
use TestClosures qw( require_native_transport closures_kill_perl );
use TestDenied qw( new_scene run allow karr_config can_deny );
use App::karr::Git;

# Ticket k348: the native (libgit2) guarded board push is not atomic -- it
# sends ref by ref. With only refs/karr/tasks/ unwritable on a local remote,
# next-id and the activity log entry of a `karr create` land and the card ref
# does not. The refs that landed are on the remote; the remote-tracking mirror
# (refs/karr-remote/origin/*) has to say so, or the report names them as "not
# on the remote" and the next guarded push sends them again under an
# expectation the remote no longer meets. Only the refused card stays
# unpublished, and a later `karr sync` publishes exactly that.

sub rev {
    my ( $repo, $ref ) = @_;
    my $oid = `git -C '$repo' rev-parse --verify -q '$ref'`;
    chomp $oid;
    return $oid;
}

sub log_refs {
    my ($repo) = @_;
    my %refs = map { chomp; split / / }
        `git -C '$repo' for-each-ref --format='%(refname) %(objectname)' refs/karr/log`;
    return \%refs;
}

my $s = new_scene( seed => 1 );
my ( $o, $c ) = @{$s}{qw( origin clone )};
system( 'chmod', '-R', 'a-w', "$o/refs/karr/tasks" );

my $r = do {
    local $ENV{KARR_NO_CLI_FALLBACK} = 1;
    run( $s, 'create', 'probe' );
};
diag "stderr: $r->{stderr}" if $ENV{KARR_TEST_DIAG};

subtest 'the scenario is the partial landing' => sub {
    is $r->{exit}, 1, 'karr create ends with exit 1';
    is rev( $o, 'refs/karr/meta/next-id' ), rev( $c, 'refs/karr/meta/next-id' ),
        'next-id reached the origin';
    is_deeply log_refs($o), log_refs($c), 'the activity log reached the origin';
    is rev( $o, 'refs/karr/tasks/2/data' ), '', 'the card did not';
};

subtest 'the refs that landed are mirrored, the refused one is not' => sub {
    is rev( $c, 'refs/karr-remote/origin/meta/next-id' ), rev( $c, 'refs/karr/meta/next-id' ),
        'the mirror holds the next-id the push put on the remote';
    my $log = log_refs($c);
    for my $ref ( sort keys %$log ) {
        ( my $mirrored = $ref ) =~ s{\Arefs/karr/}{refs/karr-remote/origin/};
        is rev( $c, $mirrored ), $log->{$ref}, "the mirror holds $ref as pushed";
    }
    is rev( $c, 'refs/karr-remote/origin/tasks/2/data' ), '',
        'the mirror has no card #2';

    my $unpublished = App::karr::Git->new( dir => $c )->unpublished_refs('origin');
    is_deeply [ sort keys %$unpublished ], ['refs/karr/tasks/2/data'],
        'unpublished_refs names only the refused card ref';
};

subtest 'the report names only the refused card as not on the remote' => sub {
    like $r->{stderr}, qr/^Saved in this clone, not on the remote: #2\. /m,
        'the saved-here line names #2 alone';
    unlike $r->{stderr}, qr/not on the remote: [^\n]*(?:log|next-id)/,
        'it does not name log or next-id, which the remote holds';
    my $cfg = karr_config($s);
    ok !scalar( grep { /^karr\.readonly/ } keys %$cfg ), 'the clone stays writable'
        or diag explain $cfg;
};

subtest 'once the remote takes the card, sync publishes it' => sub {
    allow($s);
    my $sync = do {
        local $ENV{KARR_NO_CLI_FALLBACK} = 1;
        run( $s, 'sync' );
    };
    is $sync->{exit}, 0, 'karr sync succeeds' or diag $sync->{stderr};
    is rev( $o, 'refs/karr/tasks/2/data' ), rev( $c, 'refs/karr/tasks/2/data' ),
        'the card is on the origin';
    is rev( $o, 'refs/karr/meta/next-id' ), rev( $c, 'refs/karr/meta/next-id' ),
        'next-id still agrees';
    my $unpublished = App::karr::Git->new( dir => $c )->unpublished_refs('origin');
    is_deeply $unpublished, {}, 'nothing is left unpublished';
};
}
}

# =========================================================================
# 366-native-push-negotiation.t
# =========================================================================
{
    package K402::T366;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

SKIP: {
    skip $TestClosures::NO_CLOSURES, 1 if closures_kill_perl();

use Test::More;
use Config ();
use TestClosures qw( require_native_transport closures_kill_perl );
use TestDenied qw( new_scene run run_subproc refs_dump );
use App::karr::Git;

# Ticket k366. The guarded board push on the native (libgit2) route -- taken
# when the git CLI cannot run, or KARR_NO_CLI_FALLBACK forbids it -- checked
# its expectations against a fetch it took right before the push, so a ref
# another clone moved on the remote between that fetch and the push was
# overwritten without a word. The check now runs inside the push, through
# Git::Native's negotiation callback, against what the remote advertises at
# that moment: the push is refused as stale, exactly like the CLI route's
# --force-with-lease, and nothing of it lands.
#
# The race is t/lib/RaceInNativePush.pm: clone b edits card 1 at the start of
# clone a's libgit2 push -- after everything karr looked at before pushing.

my $LIB = Cwd::abs_path('lib');
my $TL  = Cwd::abs_path('t/lib');
my $BIN = Cwd::abs_path('bin/karr');

# The scene of TestDenied (origin plus clone a with card 1 published) and a
# second clone b that has adopted the board.
sub two_clones {
    my $s = new_scene( seed => 1 );
    my $b = "$s->{work}/b";
    system("git clone -q '$s->{origin}' '$b' 2>/dev/null");
    system( 'git', '-C', $b, 'config', 'user.email', 'b@karr.test' );
    system( 'git', '-C', $b, 'config', 'user.name',  'agent-b' );
    run( { clone => $b }, 'sync' )->{exit} == 0 or die 'clone b could not adopt the board';
    return ( $s, $b );
}

sub race_in {
    my ($b) = @_;
    return "cd '$b' && env -u KARR_TEST_RACE PERL5OPT=-MTestSandbox '$^X' -I'$LIB' '$BIN' edit 1 --title 'from b' >/dev/null";
}

sub title { App::karr::Git->new( dir => $_[0] )->load_task_ref(1)->title }

subtest 'App::karr::Git->push: a ref moved during the push is stale, nothing lands' => sub {
    my ( $s, $b ) = two_clones();
    is run( $s, 'edit', '1', '--title', 'from a', '--local-only' )->{exit}, 0,
        'clone a edits card 1 in this clone only (precondition)';

    my $git = App::karr::Git->new( dir => $s->{clone} );
    my $ok = do {
        local $ENV{KARR_NO_CLI_FALLBACK} = 1;
        local $ENV{KARR_TEST_RACE}       = race_in($b);
        require RaceInNativePush;
        $git->push('origin');
    };

    is title($b), 'from b', 'the race ran: clone b published its edit (precondition)';
    ok !$ok, 'the push fails';
    is_deeply $git->push_stale, ['refs/karr/tasks/1/data'], 'push_stale names card 1';
    is_deeply $git->push_rejections, [], 'it is no rejection';
    is +( $git->push_failure || {} )->{class}, 'stale', 'push_failure says stale'
        or diag explain $git->push_failure;
    like $git->last_error, qr/changed tasks\/1\/data since this clone last synced/,
        'last_error is the stale wording';
    is title( $s->{origin} ), 'from b', "the remote keeps clone b's edit";
    is refs_dump( $s->{origin}, 'refs/karr' ), refs_dump( $b, 'refs/karr' ),
        "nothing of clone a's push landed, its activity log entry included";
};

subtest 'karr edit on the native route: refused as stale, the remote keeps the other edit' => sub {
    my ( $s, $b ) = two_clones();
    my $r = do {
        local $ENV{KARR_NO_CLI_FALLBACK} = 1;
        local $ENV{KARR_TEST_RACE}       = race_in($b);
        local $ENV{PERL5LIB} = join $Config::Config{path_sep}, $LIB, $TL,
            grep { defined && length } $ENV{PERL5LIB};
        local $ENV{PERL5OPT} = join ' ', grep { defined && length } $ENV{PERL5OPT}, '-MRaceInNativePush';
        run_subproc( $s, 'edit', '1', '--title', 'from a' );    # PERL5OPT
    };
    diag "stderr: $r->{stderr}" if $ENV{KARR_TEST_DIAG};

    is title($b), 'from b', 'the race ran (precondition)';
    is $r->{exit}, 1, 'karr edit ends with exit 1';
    like $r->{stderr}, qr/^task 1 changed on the remote while this command ran\.$/m,
        'with the stale refusal the CLI route gives';
    is title( $s->{origin} ), 'from b', "the remote keeps clone b's edit";
    is title( $s->{clone} ), 'from b', "clone a now holds the remote's version";
};
}
}

done_testing;
