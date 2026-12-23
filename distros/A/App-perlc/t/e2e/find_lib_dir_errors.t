#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

use Config;
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::Path qw(path);

use Local::PerlcTest qw(
    has_git
    make_git_repo
    run_perlc_in
    skip_reason_for_perlcrc_in_inc
    temp_dir
);

# Running perlc where it can't choose the lib dir.  Each error says why, lists any
# candidates and says what to do, before the usage.  perlc looks in @INC before
# the cwd, so every error changes when @INC holds a .perlcrc.

if ( my $skip_reason = skip_reason_for_perlcrc_in_inc() ) {
    skip_all $skip_reason;
}

plan 5;

# Run from a checkout, perlc's own lib is in @INC, a candidate when it has a
# .perlcrc.  A distribution leaves the .perlcrc out.
my $HAS_OWN_LIB_IN_INC = path($Bin)->parent(2)->child( 'lib', '.perlcrc' )->exists;

subtest 'several lib directories with a .perlcrc from the cwd' => sub {
    plan 2;

    my $dir = temp_dir('cwd')->realpath;
    for my $lib_name (qw(b a)) {
        $dir->child( $lib_name, '.perlcrc' )->touchpath;
    }

    my $result = run_perlc_in($dir);

    isnt( $result->{exit}, 0, 'exits non-zero' );
    is( message( $result->{stderr} ),
        "Found several lib directories with a .perlcrc from the cwd:\n"
            . "    $dir/a\n"
            . "    $dir/b\n"
            . 'Choose one with --lib',
        'lists them, sorted, and what to do'
      );
};

subtest 'no lib directory with a majority of the modules in git' => sub {
    skip_all 'git is not available' if !has_git();

    plan 2;

    my $repo = make_git_repo(
        {   'a/lib/A.pm' => module('A'),
            'b/lib/B.pm' => module('B'),
        }
    )->realpath;

    my $result = run_perlc_in($repo);

    isnt( $result->{exit}, 0, 'exits non-zero' );
    is( message( $result->{stderr} ),
        "No lib directory holds most of the modules in the git repository at $repo:\n"
            . "    $repo/a/lib\n"
            . "    $repo/b/lib\n"
            . 'Choose one with --lib, and save it with perlc config add',
        'lists the lib directories, and what to do'
      );
};

subtest 'no lib directory from the modules in git' => sub {
    skip_all 'git is not available' if !has_git();

    plan 2;

    my $repo = make_git_repo( { 'README' => "Not perl\n" } )->realpath;

    my $result = run_perlc_in($repo);

    isnt( $result->{exit}, 0, 'exits non-zero' );
    is( message( $result->{stderr} ),
        "Found no lib directory from the modules in the git repository at $repo.\n" . 'Choose the lib directory with --lib',
        'says why, and what to do'
      );
};

# Root dir is in no git repo
subtest 'several lib directories with a .perlcrc in @INC' => sub {
    plan 2;

    my @lib_dirs = map { temp_dir('inc')->realpath } 1 .. 2;

    for my $lib_dir (@lib_dirs) {
        $lib_dir->child('Foo.pm')->spew_utf8( module('Foo') );
        $lib_dir->child('.perlcrc')->spew_utf8("namespaces:\n  - Foo\n");
    }

    my $result = run_perlc_with_inc( File::Spec->rootdir, @lib_dirs );

    my $heading = "Found several lib directories with a .perlcrc in \@INC, as none was found from the cwd:\n";
    my $rest    = join( '', map {"    $_\n"} @lib_dirs ) . 'Choose one with --lib';

    isnt( $result->{exit}, 0, 'exits non-zero' );

    # Allowing perlc's own lib first, when run from a checkout
    like( message( $result->{stderr} ), qr/\A\Q$heading\E (?:\ {4}.+\n)? \Q$rest\E\z/x, 'lists them, and what to do' );
};

subtest 'no lib directory from the cwd or @INC' => sub {
    skip_all q{perlc's own lib is in @INC when run from a checkout} if $HAS_OWN_LIB_IN_INC;

    plan 2;

    my $result = run_perlc_with_inc( File::Spec->rootdir );

    isnt( $result->{exit}, 0, 'exits non-zero' );
    is( message( $result->{stderr} ),
        "Found no lib directory from the cwd or in \@INC.\nChoose one with --lib",
        'says why, and what to do'
      );
};

# Source of a module declaring package $pkg
sub module {
    my $pkg = shift;

    return "package $pkg;\n1;\n";
}

# Error message in $stderr, before the pointer to --help
sub message {
    my $stderr = shift;

    ( my $message = $stderr ) =~ s/\n\nRun[ ]perlc[ ](?:config[ ])?--help[ ]for[ ]usage[.]\n\z//x;

    return $message;
}

# Result of perlc run in $dir, with @inc in front of PERL5LIB
sub run_perlc_with_inc {
    my ( $dir, @inc ) = @_;

    local $ENV{PERL5LIB} = join $Config{path_sep}, @inc, $ENV{PERL5LIB} || ();

    return run_perlc_in( $dir, qw(config list) );
}
