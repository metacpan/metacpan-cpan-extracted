package Local::PerlcTest;

use strict;
use warnings;

BEGIN {
    our @EXPORT_OK = qw(
        git_in
        has_git
        make_git_repo
        make_lib_dir
        new_perlc
        reset_singletons
        run_perlc
        run_perlc_in
        skip_reason_for_making_symlinks
        skip_reason_for_perlcrc_in_inc
        temp_dir
    );
}

use Capture::Tiny qw(capture);
use Carp qw(confess);
use Exporter qw(import);
use FindBin qw($Bin);
use Test2::API qw(test2_add_callback_exit);
use Test::TempDir::Tiny qw(tempdir);    ## no code_audit (temp_dirs) temp_dir wraps it

use App::perlc;
use App::perlc::Path qw(path);
use App::perlc::Perlcrc;
use App::perlc::Util qw(args_for_spawn);

use Local::NamedArgs;

# Shared helpers for tests under t/.  Load with:
#
#     use FindBin qw($Bin);
#     use lib "$Bin/../lib", "$Bin/../../lib";
#     use Local::PerlcTest qw(make_lib_dir run_perlc);
#
# Every test file and subtest plans before its first assertion, not
# done_testing: a plan catches assertions that silently never ran, as after an
# early return.  A subtest looping over cases plans from them, so a new case
# needs no count change:
#
#     plan 3;
#
#     subtest 'name' => sub {
#         plan 2;
#         ...
#     };
#
#     subtest 'table' => sub {
#         my @cases = ( ... );
#
#         plan scalar @cases;
#
#         for my $case (@cases) { ... }
#     };

my $ROOT   = path(__FILE__)->parent(4)->realpath;
my $SCRIPT = $ROOT->child( 'bin', 'perlc' );

# Dir of the test file's temp_dirs, once one made
my $TEST_TMP_DIR;

# Test::TempDir::Tiny keeps temp_dirs silently, so name them at the end of a
# failing test file, or any with PERL_TEST_TEMPDIR_TINY_NOCLEANUP set.  Its later
# cleanup keeps them on a non-zero exit, but Test2 adds failures to that status
# only after this, so checked here as Test2 will.  Kept only under tmp/, not the
# system temp dir it falls back to when run from outside the checkout.
test2_add_callback_exit(
    sub {
        my ( $ctx, undef, $new_exit ) = @_;

        return if !$TEST_TMP_DIR || !-d $TEST_TMP_DIR || $TEST_TMP_DIR->parent->basename ne 'tmp';

        my $is_failing = $$new_exit || !$ctx->hub->is_passing;
        return if !$is_failing && !$ENV{PERL_TEST_TEMPDIR_TINY_NOCLEANUP};

        my $removal = $ENV{PERL_TEST_TEMPDIR_TINY_NOCLEANUP} ? '' : ', removed once it passes';

        $ctx->diag("Test files kept in $TEST_TMP_DIR$removal");

        return;
    }
);

# New dir for test files, from Test::TempDir::Tiny: under tmp/ in the checkout,
# named for test file and $label, kept on failure for examining.
#
# Kept dir holding a symlink loop breaks perl Makefile.PL: its manifest check
# dies walking it.  Gone once the test passes, or rm -rf tmp.
#
#     my $dir = temp_dir('outer');
sub temp_dir {
    my ($label) = @_;

    if ( !$TEST_TMP_DIR ) {
        start_test_tmp_dir();
    }

    my $dir = path( tempdir($label) );

    return $dir;
}

# Make the dir of the test file's temp_dirs, and set the environment for the rest
# of the test file, and the perlc and git it runs:
#
# - TMPDIR in it, so perlc's generated scripts are apart from those of other test
#   files, and kept or removed with the temp_dirs.
# - git stopped searching above it, so a dir without .git isn't taken as in
#   perlc's checkout.
sub start_test_tmp_dir {
    my $placeholder = make_placeholder_in_tmp();

    # Its first call, which makes the test file's dir in tmp/ too
    my $system_temp_dir = path( tempdir('TMPDIR') );

    rmdir $placeholder;

    $TEST_TMP_DIR = $system_temp_dir->parent;

    ## no critic (RequireLocalizedPunctuationVars) not local, as for the rest of the test file
    $ENV{TMPDIR}                  = $system_temp_dir->stringify;
    $ENV{GIT_CEILING_DIRECTORIES} = $TEST_TMP_DIR->stringify;

    return;
}

# Make an empty dir in tmp/, so a test file finishing in parallel can't remove
# tmp/, as it does when empty.  On Windows, Test::TempDir::Tiny 0.018 dies if that
# happens during its first call.
sub make_placeholder_in_tmp {
    my $tmp_dir     = $ROOT->child('tmp');
    my $placeholder = $tmp_dir->child("placeholder_$$");

    # Again if tmp/ is removed between the two.  Never made if tmp/ isn't writable;
    # Test::TempDir::Tiny then uses the system temp dir, so not an error.
    for ( 1 .. 100 ) {
        mkdir $tmp_dir;
        last if mkdir $placeholder;
    }

    return $placeholder;
}

# Lib dir in a new temp_dir.  $files maps each path in it to its content; the
# .perlcrc marking it for perlc to find is empty unless given.
#
#     my $lib_dir = make_lib_dir( { 'Foo.pm' => "package Foo;\n1;\n" } );
sub make_lib_dir {
    my ($files) = @_;

    my $lib_dir = temp_dir('lib');

    my %files = ( '.perlcrc' => '', %{ $files || {} } );

    for my $file ( sort keys %files ) {
        $lib_dir->child($file)->touchpath->spew_utf8( $files{$file} );
    }

    return $lib_dir;
}

# True if git can run, as make_git_repo needs
sub has_git {
    my ( undef, undef, $exit ) = capture { system 'git', '--version' };

    my $has_git = $exit == 0;

    return $has_git;
}

# Git repo in a new temp_dir.  files maps each repo-relative path to its
# content; every file added to the index, so git ls-files lists it.  No
# .perlcrc unless given.  separate_git_dir: .git a file pointing to the git dir,
# as in a worktree or submodule.
#
#     my $repo     = make_git_repo( { 'lib/Foo.pm' => "package Foo;\n1;\n" } );
#     my $worktree = make_git_repo( files => { ... }, separate_git_dir => 1 );
sub make_git_repo {    ## no critic (RequireArgUnpacking) one argument: the files
    my $args = Local::NamedArgs->new( @_ == 1 ? ( files => @_ ) : @_ );

    my $files            = $args->get_o( 'files', {} );
    my $separate_git_dir = $args->get_o('separate_git_dir');

    $args->done;

    my $repo = temp_dir('git_repo');

    for my $file ( sort keys %$files ) {
        $repo->child($file)->touchpath->spew_utf8( $files->{$file} );
    }

    my @separate = $separate_git_dir ? ( '--separate-git-dir', $repo->child('gitdir') ) : ();

    for my $git_args ( [ '-c', 'init.defaultBranch=main', 'init', '-q', @separate, $repo ],
        [ '-C', $repo, 'add', '-A', '--', '.', ':!gitdir' ] )
    {
        my ( undef, $stderr, $exit ) = capture { system 'git', @$git_args };

        die "Unable to make a git repository in $repo: $stderr" if $exit;
    }

    return $repo;
}

# Run git in $repo with @args, dying on failure.  Commits use a fixed identity,
# as the test machine may have none.
#
#     git_in( $repo, qw(checkout -q -b feature) );
sub git_in {
    my ( $repo, @args ) = @_;

    my ( undef, $stderr, $exit ) = capture {
        system 'git', '-c', 'user.name=perlc', '-c', 'user.email=perlc@example.com', '-C', $repo, @args;
    };

    die "git @args failed in $repo: $stderr" if $exit;

    return;
}

# Run bin/perlc in a new process with @args; returns a hash of stdout, stderr
# and exit status.  A subprocess whenever the code exits, as pod2usage and the
# config subcommand does.  Dies if perlc dies by a signal, such as a segfault,
# whose exit status is 0.
sub run_perlc {
    my @args = @_;

    my ( $stdout, $stderr, $status ) = capture {
        system args_for_spawn( $^X, $SCRIPT->stringify, @args );
        $?;
    };

    if ( my $signal = $status & 127 ) {
        confess "perlc @args died with signal $signal\n$stderr";
    }

    return {
        stdout => $stdout,
        stderr => $stderr,
        exit   => $status >> 8,
    };
}

# run_perlc with cwd $dir, as when run within a git repo without --lib
sub run_perlc_in {
    my ( $dir, @args ) = @_;

    my $cwd = App::perlc::Path->cwd;

    chdir $dir or die "chdir $dir: $!";
    my $result = eval { run_perlc(@args) };
    my $error  = $@;
    chdir $cwd or die "chdir $cwd: $!";

    die $error if $error;

    return $result;
}

# Reason to skip a test of what perlc finds in @INC, or warns about there: this
# machine's @INC holds a .perlcrc, as one installed into site_perl by mistake.
# undef if none.  perlc's own lib, from the checkout or blib, left out.
#
#     if ( my $skip_reason = skip_reason_for_perlcrc_in_inc() ) {
#         skip_all $skip_reason;
#     }
sub skip_reason_for_perlcrc_in_inc {
    my %is_own_lib = map { $ROOT->child(@$_) => 1 } [qw(lib)], [qw(blib lib)];

    my @inc_dirs = grep { !ref && -d && !$is_own_lib{ path($_)->realpath } } @INC;

    my @perlcrc_paths = grep { $_->exists } map { path( $_, '.perlcrc' ) } @inc_dirs;

    my $skip_reason
        = @perlcrc_paths
        ? "\@INC holds @{[ join ', ', @perlcrc_paths ]}, which perlc finds or warns about"
        : undef;

    return $skip_reason;
}

# Reason to skip a test that makes symlinks: this perl has no symlink, or making
# one failed, as on Windows without Developer Mode or admin rights (#501).
# undef if one was made.  Links to a missing target: one to its own dir is a
# loop.
#
#     if ( my $skip_reason = skip_reason_for_making_symlinks() ) {
#         skip_all $skip_reason;
#     }
sub skip_reason_for_making_symlinks {
    return 'symlinks unsupported' if !eval { symlink '', ''; 1 };

    my $link = temp_dir('symlink_probe')->child('link');

    my $skip_reason
        = symlink( 'missing', $link )
        ? undef
        : "can't make symlinks: $!";

    return $skip_reason;
}

# Clear App::perlc (holding its Perlcrc) and every plugin singleton, so nothing
# carries over between tests in one process
sub reset_singletons {
    App::perlc->clear_instance;

    for my $plugin_class ( grep {/\AApp::perlc::Plugin::\w+\z/x} loaded_classes() ) {
        $plugin_class->clear_instance;
    }

    return;
}

# Packages loaded so far, from %INC
sub loaded_classes {
    my @loaded_classes = grep {/\.pm\z/} keys %INC;

    # File names to package names
    for my $loaded_class (@loaded_classes) {
        $loaded_class =~ s{/}{::}g;
        $loaded_class =~ s{\.pm\z}{};
    }

    return @loaded_classes;
}

# Fresh App::perlc for lib dir $lib_dir, tested in process, @argv its command line
sub new_perlc {
    my ( $lib_dir, @argv ) = @_;

    reset_singletons();

    my $perlc = App::perlc->initialize( argv => \@argv );
    $perlc->lib_path($lib_dir);

    return $perlc;
}

1;

__END__
