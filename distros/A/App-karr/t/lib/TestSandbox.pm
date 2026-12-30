package TestSandbox;
use strict;
use warnings;

# k369: no test may run karr against the repository the test run started in --
# the distribution's own checkout, whose refs/karr/* is the developer's real
# board. On 2026-12-12 a karr run with a temporary HOME but the checkout's
# worktree as its working directory created card k364 ('probe', actor
# 'unknown') on karr's own board and pushed it. That run was a hand-written
# repro that forgot to point karr at its scratch clone, not a test file, but a
# test makes the same mistake with one wrong argument: run_karr('.', ...), a
# relative or not-yet-created directory, a scratch directory that is not a
# repository and so lets discovery walk up into the checkout.
#
# Loading this module wraps App::karr::Git::_repo -- the one place karr opens a
# repository through libgit2, and the CLI transport only ever runs in the root
# that open found -- so that opening any repository whose git common directory
# is a protected one dies before a single ref is read or written. The common
# directory, not the work tree: a linked worktree has its own work tree but
# shares refs/ with the main checkout, which is how the incident reached the
# real board.
#
# Protected are the repositories enclosing the working directory the test
# process started in and enclosing this file (the two differ only for a test
# that starts a helper process in a scratch "checkout"). They are passed on to
# child processes in KARR_TEST_PROTECTED_GITDIRS, so a bin/karr child started
# from TestKarr's subprocess path guards the same set rather than its own
# working directory, which is the repository it is meant to work on.

# k402: karr waits a second between its three sync attempts, in
# Role::SyncLifecycle and in SyncGuard. A test against a dead or refusing
# remote asserts the attempts and the verdict, not the waiting, so these two
# callers -- and no other -- return at once and leave the seconds they asked
# for in @TestSandbox::RETRY_PAUSES (t/56 pins it). Every other sleep, a
# test's own included, stays real. Installed before anything compiles App::karr:
# an override binds only code compiled after it, so a test loads its helper
# before it uses an App::karr module. Through PERL5OPT (below) it holds in
# every karr child as well.
our @RETRY_PAUSES;

BEGIN {
    no warnings 'once';
    # (;$) keeps the builtin's parsing for every sleep compiled after this.
    *CORE::GLOBAL::sleep = sub (;$) {
        my @seconds = @_;
        if ( @seconds && caller() =~ /\AApp::karr::(?:SyncGuard|Role::SyncLifecycle)\z/ ) {
            push @RETRY_PAUSES, $seconds[0];
            return $seconds[0];
        }
        return @seconds ? CORE::sleep( $seconds[0] ) : CORE::sleep();
    };
}

use Config ();
use Cwd qw( abs_path getcwd );
use File::Basename qw( dirname );
use File::Spec;
use Git::Native;
use App::karr::Git;
use TestClosures;    # k386: every process the guard reaches needs this too

our $ENV_KEY = 'KARR_TEST_PROTECTED_GITDIRS';

# k382: the first line of the exported value, dropped by the reader. Windows
# removes a variable set to the empty string, which would turn "computed,
# nothing to protect" (an unpacked dist, outside any repository) into "not
# computed", and a child would then protect its own working directory. A git
# directory is an absolute path, so none is ever equal to this.
my $MARK = '-';

our @PROTECTED;

# The git common directory of the repository $dir is in (walking up, the same
# discovery karr does), absolute and resolved; undef when there is none.
sub common_dir {
    my ($dir) = @_;
    my $gitdir = eval { Git::Native->open_ext($dir)->gitdir };
    return undef unless defined $gitdir && length $gitdir;
    $gitdir =~ s{/+\z}{};
    # A linked worktree's gitdir (.git/worktrees/NAME) names the shared one in
    # its commondir file, relative to itself.
    my $file = "$gitdir/commondir";
    if ( -f $file && open my $fh, '<', $file ) {
        my $common = <$fh>;
        close $fh;
        if ( defined $common ) {
            $common =~ s/\s+\z//;
            $gitdir = File::Spec->rel2abs( $common, $gitdir ) if length $common;
        }
    }
    return abs_path($gitdir);
}

sub _protect {
    my (@gitdirs) = @_;
    for my $g ( grep { defined && length } @gitdirs ) {
        push @PROTECTED, $g unless grep { $_ eq $g } @PROTECTED;
    }
    $ENV{$ENV_KEY} = join "\n", $MARK, @PROTECTED;
    return;
}

# The protected set: inherited from a parent test process when it set one,
# else computed here, at load time, before anything has chdir'ed.
if ( exists $ENV{$ENV_KEY} ) {
    _protect( grep { $_ ne $MARK } split /\n/, $ENV{$ENV_KEY} );
}
else {
    _protect(
        common_dir( getcwd() ),
        common_dir( dirname( abs_path(__FILE__) ) ),
    );
}

sub protected { return @PROTECTED }

# The message names the start directory karr was handed and the protected
# repository, so the test author sees which run_karr argument was wrong.
sub check_dir {
    my ($dir) = @_;
    return unless @PROTECTED;
    my $common = common_dir($dir);
    return unless defined $common;
    return unless grep { $_ eq $common } @PROTECTED;
    die "TestSandbox (k369): refusing to open the repository at '$dir': it is "
      . "the repository this test run started in ($common), whose refs/karr/* "
      . "is the developer's own board. Point karr at the test's own scratch "
      . "repository.\n";
}

{
    my $orig = \&App::karr::Git::_repo;
    no warnings 'redefine';
    *App::karr::Git::_repo = sub {
        my ($self) = @_;
        # Once open, the object is already past the check; during global
        # destruction _repo refuses on its own, and libgit2 must not be
        # re-entered from here either.
        check_dir( $self->dir->stringify )
            unless $self->{_repo} || ${^GLOBAL_PHASE} eq 'DESTRUCT';
        goto &$orig;
    };
}

# k370: the guard has to reach every karr process a test run starts, not only
# the ones TestKarr starts itself -- some seventy test files run bin/karr (or
# bin/karr-foundation, which starts karr) through system, open3 or backticks.
# Loading this module therefore also puts `-MTestSandbox` in PERL5OPT, which
# every child perl reads, and <lib> and <t/lib> in PERL5LIB, so each of them
# loads the guard and guards the same protected set (KARR_TEST_PROTECTED_GITDIRS,
# set above) rather than its own working directory. Absolute paths, because a
# child chdirs. PERL5LIB and never -I in PERL5OPT: perl puts the latter ahead
# of the -I on the child's command line, so a test's own lib or share dir
# would lose to the tree's (blib/lib and its shipped skills under `prove -b`).
# A test that sets PERL5OPT or PERL5LIB for one child has to keep the
# inherited value in it.
sub _export_child_guard {
    ( my $lib = $INC{'App/karr/Git.pm'} // '' ) =~ s{[/\\]?App[/\\]karr[/\\]Git\.pm\z}{};
    $lib = abs_path($lib) if length $lib;
    my $tlib = dirname( abs_path(__FILE__) );
    return unless length $lib;
    my $opt = $ENV{PERL5OPT} // '';
    return if $opt =~ /(?:\A|\s)-MTestSandbox(?:\s|\z)/;
    $ENV{PERL5LIB} = join $Config::Config{path_sep}, $lib, $tlib,
        grep { length } $ENV{PERL5LIB} // ();
    $ENV{PERL5OPT} = join ' ', '-MTestSandbox', ( length $opt ? $opt : () );
    return;
}
_export_child_guard();

1;
