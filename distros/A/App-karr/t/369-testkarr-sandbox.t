#!/usr/bin/env perl
# TestSandbox, the guard that keeps a test run off the developer's own board:
# run_karr (k369), bare bin/karr children (k370), the relative lib of
# `prove -l` (k336) and the empty protected set (k382). Each part runs its
# helpers in fresh processes and was a file of its own (k402).
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c git_at_least );
require_git_c();

#### from t/369-testkarr-sandbox.t ####
{
  package T369;
  use Test::More;

use TestGit qw( git_at_least );
use TestShell ();
use TestKarr qw( run_karr );
use Cwd qw( abs_path getcwd );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

# k369: on 2026-12-12 card k364 ('probe', body 'x', log actor 'unknown') landed
# on karr's own board. A repro ran bin/karr with a temporary HOME but without
# pointing it at its scratch clone, so it worked in the directory it was
# started from -- a linked worktree of this checkout, whose refs/karr/* is the
# real board -- and pushed the card to the real origin.
#
# TestKarr now refuses to open the repository a test run started in (the
# distribution's checkout), worktrees of it included, in-process and in the
# KARR_TEST_SUBPROC child alike. Proving that without going near the real
# board takes a stand-in: a scratch "checkout" with a board, in which a helper
# perl starts, loads TestKarr, and makes the incident's mistakes through
# run_karr. Without the guard each of them writes a card onto the stand-in's
# board; with it each is refused and the stand-in's refs stay byte-identical.

my $work = tempdir( CLEANUP => 1 );
my $co   = "$work/checkout";
my $wt   = "$work/checkout-wt";
my $else = "$work/elsewhere";

sub git_ok { return system( 'git', @_ ) == 0 }

for my $repo ( $co, $else ) {
    git_ok( 'init', '-q', $repo ) or BAIL_OUT("git init $repo failed");
    git_ok( '-C', $repo, 'config', 'user.email', 'dev@karr.test' ) or BAIL_OUT('git config failed');
    git_ok( '-C', $repo, 'config', 'user.name', 'dev' ) or BAIL_OUT('git config failed');
    git_ok( '-C', $repo, 'commit', '-q', '--allow-empty', '-m', 'init' ) or BAIL_OUT('git commit failed');
    is run_karr( $repo, 'init' )->{exit}, 0, "a board in $repo";
}
mkdir "$co/scratch" or BAIL_OUT("mkdir: $!");   # inside the checkout, not a repository
my $have_wt = git_at_least( 2, 5 )
    && git_ok( '-C', $co, 'worktree', 'add', '-q', '--detach', $wt );

sub board_refs {
    my $out = `git -C '$co' for-each-ref --format='%(refname) %(objectname)' refs/karr refs/karr-local`;
    return $out;
}
my $before = board_refs();
like $before, qr{^refs/karr/config }m, 'the stand-in checkout has a board (precondition)';

my $root = abs_path('.');
my $LIB  = "$root/lib";
my $TLIB = "$root/t/lib";

# A helper perl started in $cwd, as a test file is started in the checkout:
# it loads TestKarr there and runs `karr create probe --body x` in $target.
# The protected set it inherited from this process (the real checkout) is
# dropped, so the helper computes its own from where it starts.
# It goes to the child as a file, never through -e: on MSWin32 perl joins a
# list-form pipe open into one command line for cmd.exe, which drops what
# follows a newline (k358).
my $code = <<'PERL';
use strict; use warnings;
BEGIN { open STDERR, '>&', \*STDOUT or die "dup: $!" }
use TestKarr qw( run_karr );
for my $target (@ARGV) {
    my $r = run_karr( $target, 'create', 'probe', '--body', 'x' );
    print "CASE $target\nexit=$r->{exit}\n", $r->{stdout}, $r->{stderr}, "\nENDCASE\n";
}
PERL
my $code_file = "$work/helper.pl";
path($code_file)->spew_utf8($code);

# One helper per mode takes every target (k402); returns { target => [ exit, output ] }.
sub helper {
    my ( $cwd, $subproc, @targets ) = @_;
    my $old = getcwd();
    chdir $cwd or die "chdir $cwd: $!";
    delete local $ENV{KARR_TEST_PROTECTED_GITDIRS};
    local $ENV{KARR_TEST_SUBPROC} = $subproc;
    my $out = TestShell::capture( $^X, "-I$LIB", "-I$TLIB", $code_file, @targets );
    chdir $old or die "chdir $old: $!";
    my %got;
    while ( $out =~ /^CASE ([^\n]*)\n(.*?)^ENDCASE$/msg ) {
        my ( $target, $text ) = ( $1, $2 );
        my ($exit) = $text =~ /^exit=(\d+)$/m;
        $got{$target} = [ $exit, $text ];
    }
    return ( \%got, $out );
}

for my $mode ( [ 'in-process', 0 ], [ 'subprocess', 1 ] ) {
    my ( $label, $subproc ) = @$mode;

    my @cases = (
        [ 'the checkout itself (run_karr ".")',                      '.' ],
        [ 'a relative non-repository directory inside the checkout', 'scratch' ],
        [ 'an absolute non-repository directory inside the checkout', "$co/scratch" ],
    );
    push @cases, [ 'a linked worktree of the checkout (shared refs)', $wt ] if $have_wt;

    my ( $got, $all ) = helper( $co, $subproc, ( map { $_->[1] } @cases ), $else );

    for my $case (@cases) {
        my ( $name, $target ) = @$case;
        subtest "$label: $name is refused" => sub {
            my ( $exit, $out ) = @{ $got->{$target} // [ undef, $all ] };
            ok defined $exit && $exit != 0, 'karr does not succeed'
                or diag $out;
            like $out, qr/TestSandbox \(k369\): refusing to open the repository/,
                'the refusal names the guard';
            unlike $out, qr/Created task/, 'no card was created';
        };
    }

    subtest "$label: a scratch repository elsewhere still works" => sub {
        my ( $exit, $out ) = @{ $got->{$else} // [ undef, $all ] };
        is $exit, 0, 'karr create succeeds there' or diag $out;
        like $out, qr/^Created task \d+: probe$/m, 'the card is created there';
    };

    is board_refs(), $before, "$label: the checkout's refs/karr* are byte-identical";
}

diag 'git worktree unavailable: the linked-worktree cases did not run'
    unless $have_wt;
}

#### from t/370-bare-child-sandbox.t ####
{
  package T370;
  use Test::More;

use TestKarr qw( run_karr );
use Cwd qw( abs_path getcwd );
use File::Temp qw( tempdir );
use IPC::Open3 qw( open3 );
use Symbol qw( gensym );

# k370 (follow-up of k369): TestSandbox refuses to let karr open the repository
# a test run started in, but it only reached karr runs started through
# TestKarr. About seventy test files start a bare `perl bin/karr` (open3,
# system, backticks) and loaded no guard in that child. Loading TestEnv --
# which TestGit and TestKarr already do -- now exports it in PERL5OPT and PERL5LIB,
# so a bare child loads it as well.
#
# Proving that without going near the real board takes the same stand-in as
# t/369: a scratch "checkout" with a board, in which a helper perl starts,
# loads TestGit the way a test file does, and starts bare bin/karr children
# aimed at it. Without the guard each of them writes a card onto the
# stand-in's board; with it each is refused and the stand-in's refs stay
# byte-identical. The real checkout is never a target here.

my $root = abs_path('.');
my $LIB  = "$root/lib";
my $TLIB = "$root/t/lib";
my $BIN  = "$root/bin/karr";

my $work = tempdir( CLEANUP => 1 );
my $co   = "$work/checkout";
my $else = "$work/elsewhere";

sub git_ok { return system( 'git', @_ ) == 0 }

for my $repo ( $co, $else ) {
    git_ok( 'init', '-q', $repo ) or BAIL_OUT("git init $repo failed");
    git_ok( '-C', $repo, 'config', 'user.email', 'dev@karr.test' ) or BAIL_OUT('git config failed');
    git_ok( '-C', $repo, 'config', 'user.name', 'dev' ) or BAIL_OUT('git config failed');
    git_ok( '-C', $repo, 'commit', '-q', '--allow-empty', '-m', 'init' ) or BAIL_OUT('git commit failed');
    is run_karr( $repo, 'init' )->{exit}, 0, "a board in $repo";
}
mkdir "$co/scratch" or BAIL_OUT("mkdir: $!");    # inside the checkout, not a repository

sub board_refs {
    return scalar `git -C '$co' for-each-ref --format='%(refname) %(objectname)' refs/karr refs/karr-local`;
}
my $before = board_refs();
like $before, qr{^refs/karr/config }m, 'the stand-in checkout has a board (precondition)';

# The helper is a test file in miniature: it loads TestGit, then starts
# bin/karr the ways the test files do -- open3 with a list and backticks
# through the shell -- once for every (way, directory) pair named in argv
# (k402: one helper, several targets).
my $helper = <<'PERL';
use strict; use warnings;
use TestGit;
use IPC::Open3 qw( open3 );
my ( $lib, $bin, @cases ) = @ARGV;
while ( my ( $how, $dir ) = splice @cases, 0, 2 ) {
    my @cmd = ( $^X, "-I$lib", $bin, '--dir', $dir, 'create', 'probe', '--body', 'x' );
    # This file is not under t/, so TestShell leaves its command lines to the
    # platform's shell, and cmd.exe knows no single quotes.
    my $q = $^O eq 'MSWin32' ? '"' : "'";
    my $line = "$q$^X$q -I$q$lib$q $q$bin$q --dir $q$dir$q create probe --body x 2>&1";
    my $out;
    if ( $how eq 'open3' ) {
        # One pipe for both: draining stderr second can hang on MSWin32.
        my $pid = open3( undef, my $o, undef, @cmd );
        $out = do { local $/; <$o> } // '';
        waitpid $pid, 0;
    }
    else {
        $out = `$line`;
    }
    print "CASE $how $dir\n", $out, "\nENDCASE\n";
}
PERL
# As a file, never through -e: MSWin32 mangles the quotes of a multi-line one.
my $helper_file = "$work/helper.pl";
open my $hfh, '>', $helper_file or die "open $helper_file: $!";
print {$hfh} $helper;
close $hfh or die "close $helper_file: $!";

sub run_helper {
    my (@cases) = @_;
    my $old = getcwd();
    chdir $co or die "chdir $co: $!";
    # What the helper inherits of this process's guard is dropped, so it works
    # out its own from where it starts, as a test file started in a checkout.
    delete local $ENV{KARR_TEST_PROTECTED_GITDIRS};
    my $err = gensym;
    my $pid = open3( undef, my $o, $err, $^X, "-I$LIB", "-I$TLIB", $helper_file,
        $LIB, $BIN, map { @{$_}[ 0, 2 ] } @cases );
    my $out = do { local $/; <$o> } // '';
    $out .= do { local $/; <$err> } // '';
    waitpid $pid, 0;
    chdir $old or die "chdir $old: $!";
    # CRLF from a child on MSWin32. More than one CR: the helper prints what it
    # read from its own child, CR and all, through a layer that adds another.
    $out =~ s/\r+\n/\n/g;
    return $out;
}

# Each way of starting a child once on the checkout itself; the directory that
# is not a repository (discovery would walk up into the checkout) once more.
my @cases = (
    [ 'open3',     'the checkout itself',                            '.' ],
    [ 'open3',     'a non-repository directory inside the checkout', "$co/scratch" ],
    [ 'backticks', 'the checkout itself',                            '.' ],
);
my $all = run_helper( @cases, [ 'open3', 'elsewhere', $else ] );
my %got;
$got{$1} = $2 while $all =~ /^CASE ([^\n]*)\n(.*?)^ENDCASE$/msg;

for my $case (@cases) {
    my ( $how, $name, $target ) = @$case;
    subtest "$how: a bare bin/karr child aimed at $name is refused" => sub {
        my $out = $got{"$how $target"} // $all;
        like $out, qr/TestSandbox \(k369\): refusing to open the repository/,
            'the refusal names the guard';
        unlike $out, qr/Created task/, 'no card was created';
    };
}

subtest 'a bare bin/karr child aimed at a scratch repository elsewhere still works' => sub {
    my $out = $got{"open3 $else"} // $all;
    like $out, qr/^Created task \d+: probe$/m, 'the card is created there' or diag $out;
};

is board_refs(), $before, "the checkout's refs/karr* are byte-identical after the bare children";

# The guard must not outrank what a test hands its child on the command line.
# It used to travel as -I<lib> in PERL5OPT, which perl puts ahead of the
# command line's -I: under `prove -b` the child then found blib/lib's shipped
# share dir and modules before the test's own. From a checkout only the order
# of @INC shows that, so it is what this checks.
subtest 'the guard leaves a child\'s own -I first in @INC' => sub {
    my $own = tempdir( CLEANUP => 1 );
    my $err = gensym;
    my $pid = open3( undef, my $o, $err, $^X, "-I$own", '-e',
        'print $INC[0], chr(10), ( $INC{q(TestSandbox.pm)} ? q(guarded) : q(bare) ), chr(10)' );
    my @got = <$o>;
    my $diag = do { local $/; <$err> } // '';
    waitpid $pid, 0;
    s/\r\n/\n/g for @got;    # CRLF from a child on MSWin32
    chomp @got;
    is $got[0], $own, 'the -I directory of the command line comes first' or diag $diag;
    is $got[1], 'guarded', 'and the guard is loaded all the same';
};
}

#### from t/349-lib-absolute-after-chdir.t ####
{
  package T349;
  use Test::More;

use Cwd ();
use File::Spec;
use Config ();
# The tree under test, taken before any chdir.
my $LIB = Cwd::abs_path('lib');
use TestShell ();
use File::Temp qw( tempdir );

# Ticket k336: `prove -l` puts the relative `lib` into @INC, run_karr chdirs
# into the repository under test, and a command class loaded lazily after
# that chdir would resolve `lib/App/karr/Cmd/X.pm` against the new cwd, miss,
# and fall through to an installed App::karr -- the test running old code
# without a sign. TestKarr makes @INC absolute at load time. This file
# deliberately has no `use lib abs_path` of its own.
#
# Modern `prove -l` already hands tests an absolute lib, so this file cannot
# rely on how it was started: each check runs in a fresh perl given the
# relative -Ilib -It/lib that `perl -Ilib`, `prove -Ilib` or an old prove gives.
# Child: load TestKarr as a test would, report relative @INC entries, then run
# `init` and `set-refs --help` (set-refs is not loaded by TestKarr itself) and
# report where the lazily loaded class came from.
my $code = <<'CHILD';
use File::Spec;
use TestKarr qw(run_karr);
my $class = "App/karr/Cmd/SetRefs.pm";
print "preloaded=", ( $INC{$class} ? 1 : 0 ), "\n";
print "relative=", join( ",", grep { !ref $_ && !File::Spec->file_name_is_absolute($_) } @INC ), "\n";
my $i = run_karr( $ARGV[0], "init" );
# Its class is only asked about in-process; the child of a child is not.
run_karr( $ARGV[0], "set-refs", "--help" ) unless $ENV{KARR_TEST_SUBPROC};
print "init=$i->{exit}\n";
( my $inc = $INC{$class} // "" ) =~ tr{\\\\}{/};
print "inc=", $inc, "\n";
CHILD

# k358: the program goes to the child as a file, never through -e. On MSWin32
# perl joins a list-form command into one command line for cmd.exe, which
# drops what follows a newline and mangles the double quotes of a multi-line -e.
my $code_file = File::Temp->new( SUFFIX => '.pl', TMPDIR => 1, UNLINK => 1 );
print {$code_file} $code;
close $code_file;

for my $mode ( 0, 1 ) {
    subtest( ( $mode ? 'subprocess' : 'in-process' ) . ' mode' => sub {
        local $ENV{KARR_TEST_SUBPROC} = $mode;
        # prove -l also exports the absolute lib in PERL5LIB, which would
        # mask the bug in the child: drop this tree from it.
        local $ENV{PERL5LIB} = join $Config::Config{path_sep},
            grep { $_ ne $LIB } split /\Q$Config::Config{path_sep}\E/, $ENV{PERL5LIB} // '';
        # TestSandbox (k370) puts that lib in PERL5LIB too, and skips doing so
        # again while PERL5OPT names it: drop PERL5OPT as well, so the child,
        # which loads TestKarr, sets the guard up afresh.
        delete local $ENV{PERL5OPT};
        my $repo = tempdir( CLEANUP => 1 );
        system( 'git', '-C', $repo, 'init', '-q' ) == 0 or BAIL_OUT('git init');
        my %got = map { /\A(\w+)=(.*)\z/ ? ( $1 => $2 ) : () } split /\n/,
            TestShell::capture( $^X, '-Ilib', '-It/lib', $code_file->filename, $repo );
        is( $got{relative}, '', 'TestKarr leaves no relative entry in @INC' );
        is( $got{init}, 0, 'init in the temp repo' );
        if ($mode) {
            # The command class loads in the child's child; the point here is
            # that the run works from the temp repo at all.
            pass('subprocess run found the tree under test');
        }
        else {
            is( $got{preloaded}, 0, 'set-refs is not loaded before the first run' );
            ( my $lib_fwd = $LIB ) =~ tr{\\\\}{/};
            like( $got{inc}, qr/\A\Q$lib_fwd\E\//,
                'set-refs, loaded after the chdir, came from this tree' );
        }
    } );
}
}

#### from t/382-sandbox-empty-protected-set.t ####
{
  package T382;
  use Test::More;

use Config ();
use Cwd qw( abs_path );
use File::Copy qw( copy );
use File::Temp qw( tempdir );
use IPC::Open3 qw( open3 );
use Symbol qw( gensym );

# A subtest, so that the skip inside skips this part only.
subtest 'k382: an empty protected set reaches the child as empty' => sub {
    # k382: TestSandbox hands the set of protected repositories to child processes
    # in KARR_TEST_PROTECTED_GITDIRS. Run from an unpacked dist, outside any
    # repository, that set is empty. Windows removes a variable that is set to the
    # empty string, so a child could not tell "nothing to protect" from "not
    # computed", computed the set from its own working directory and refused the
    # scratch repository it was meant to work on.
    #
    # The helper below is such a test process: its copy of TestSandbox lives
    # outside any repository and it starts outside one. Before starting bin/karr it
    # drops every empty variable, which is what Windows does to a child's
    # environment.

    my $root = abs_path('.');
    my $work = abs_path( tempdir( CLEANUP => 1 ) );
    my $tlib = "$work/tlib";
    my $repo = "$work/repo";

    mkdir $tlib or die "mkdir $tlib: $!";
    for my $module (qw( TestSandbox.pm TestClosures.pm )) {    # one loads the other
        copy( "$root/t/lib/$module", "$tlib/$module" ) or die "copy: $!";
    }

    sub git_ok { return system( 'git', @_ ) == 0 }
    git_ok( 'init', '-q', $repo ) or BAIL_OUT("git init $repo failed");
    git_ok( '-C', $repo, 'config', 'user.email', 'dev@karr.test' ) or BAIL_OUT('git config failed');
    git_ok( '-C', $repo, 'config', 'user.name', 'dev' ) or BAIL_OUT('git config failed');

    my $helper = "$work/helper.pl";
    open my $fh, '>', $helper or die "open $helper: $!";
    print {$fh} <<'PERL';
use strict; use warnings;
use TestSandbox;
my ( $bin, $repo ) = @ARGV;
print 'protected=', scalar( TestSandbox::protected() ), "\n";
delete @ENV{ grep { !length $ENV{$_} } keys %ENV };
chdir $repo or die "chdir $repo: $!";
open STDERR, '>&', \*STDOUT or die "dup: $!";
system( $^X, $bin, 'init' ) == 0 or print "karr init failed\n";
PERL
    close $fh or die "close $helper: $!";

    my $out = do {
        # Nothing of this process's own guard is inherited: not its protected set,
        # not the -MTestSandbox it put in PERL5OPT, not its t/lib in PERL5LIB.
        local $ENV{PERL5LIB} = join $Config::Config{path_sep},
            grep { length && !-e "$_/TestSandbox.pm" }
            split /\Q$Config::Config{path_sep}\E/, $ENV{PERL5LIB} // '';
        local $ENV{PERL5OPT} = $ENV{PERL5OPT} // '';
        $ENV{PERL5OPT} =~ s/(?:\A|\s)-MTestSandbox(?=\s|\z)//g;
        delete local $ENV{KARR_TEST_PROTECTED_GITDIRS};
        chdir $work or die "chdir $work: $!";
        my $err = gensym;
        my $pid = open3( undef, my $o, $err, $^X, "-I$root/lib", "-I$tlib",
            $helper, "$root/bin/karr", $repo );
        my $got = do { local $/; <$o> } // '';
        $got .= do { local $/; <$err> } // '';
        waitpid $pid, 0;
        chdir $root or die "chdir $root: $!";
        $got =~ s/\r\n/\n/g;    # CRLF from a child on MSWin32
        $got;
    };

    plan skip_all => 'the temporary directory is inside a git repository'
        if $out =~ /^protected=[1-9]/m;

    like $out, qr/^protected=0$/m, 'outside any repository nothing is protected'
        or diag $out;
    unlike $out, qr/TestSandbox \(k369\)/,
        'the child does not protect its own working directory';
    unlike $out, qr/karr init failed/, 'and karr init works there' or diag $out;
    ok scalar `git -C "$repo" for-each-ref refs/karr/config`,
        'the board is in the scratch repository';
};
}

done_testing;
