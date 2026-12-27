#!/usr/bin/env perl

use strict;
use warnings;

## no critic (RequireExtendedFormatting) the patterns match literal messages

use Test2::V0;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::PerlcTest qw(has_git make_git_repo run_perlc_in);

skip_all 'git is not available' if !has_git();

plan 4;

my $FOUND_FROM_GIT_RE = qr/found from the modules in the git repository at/;

# Running perlc within a git repo with no .perlcrc

subtest 'the lib directory is found from the modules' => sub {
    plan 9;

    my $repo = make_git_repo(
        {   'lib/Foo.pm'      => module('Foo'),
            'lib/Foo/Bar.pm'  => module('Foo::Bar'),
            't/lib/Helper.pm' => "package Helper;\ndie 'not compile checked';\n",
        }
    );

    my $result = run_perlc_in( $repo->child( 'lib', 'Foo' ), '--verbose' );
    is( $result->{exit}, 0, 'the compile check passes' ) or diag $result->{stderr};
    like( $result->{stdout}, qr/Foo::Bar/, 'the lib directory is compile checked' );
    like(
        $result->{stderr},
        qr/^Using the lib directory lib, $FOUND_FROM_GIT_RE \S+\.\n/m,
        'says how it was found, naming the lib directory within the repository'
    );
    like( $result->{stderr}, qr/^To save it, run:\n {4}perlc config add\n/m, 'and the command to save it, on its own line' );

    # From where the notice was shown, as the user would
    $result = run_perlc_in( $repo->child( 'lib', 'Foo' ), qw(config add) );
    is( $result->{exit}, 0, 'perlc config add exits 0' ) or diag $result->{stderr};
    ok( $repo->child( 'lib', '.perlcrc' )->exists, 'saves the .perlcrc in the lib directory' );
    unlike( $result->{stderr}, qr/found from the modules/, 'without the notice, as it is being saved' );

    $result = run_perlc_in( $repo->child( 'lib', 'Foo' ) );
    is( $result->{exit}, 0, 'the compile check passes once saved' ) or diag $result->{stderr};
    unlike( $result->{stderr}, qr/found from the modules/, 'found from the .perlcrc, without the notice' );
};

# Relative to the repository, the root would be "."
subtest 'the lib directory is the root of the git repository' => sub {
    plan 2;

    my $repo = make_git_repo( { 'Foo.pm' => module('Foo') } );

    my $result = run_perlc_in($repo);
    is( $result->{exit}, 0, 'the compile check passes' ) or diag $result->{stderr};
    like( $result->{stderr}, qr/^Using the lib directory (\S+), $FOUND_FROM_GIT_RE \1\.\n/m, 'names the root in full' );
};

# No directory holds most of the modules, so perlc says to choose one and save it
subtest 'the root of the git repository, once saved' => sub {
    plan 6;

    my $repo = make_git_repo(
        {   'Foo.pm'     => module('Foo'),
            'sub/Bar.pm' => module('Bar'),
        }
    );

    my $result = run_perlc_in($repo);
    isnt( $result->{exit}, 0, 'fails before it is saved' );

    $result = run_perlc_in( $repo, qw(config add --lib .) );
    is( $result->{exit}, 0, 'perlc config add --lib . exits 0' ) or diag $result->{stderr};

    for my $dir ( $repo, $repo->child('sub') ) {
        $result = run_perlc_in( $dir, '--verbose' );

        my $from = $dir eq $repo ? 'the root' : 'a directory below it';
        is( $result->{exit}, 0, "from $from: the compile check passes" ) or diag $result->{stderr};
        like( $result->{stdout}, qr/\bFoo\b/, "from $from: the root is compile checked" );
    }
};

# Its .perlcrc is too deep for the search to find: only git's modules lead to it
subtest 'a lib directory deep in the git repository, once saved' => sub {
    plan 4;

    my $repo = make_git_repo(
        {   'a/x/lib/Foo.pm' => module('Foo'),
            'b/y/lib/Bar.pm' => module('Bar'),
        }
    );

    my $result = run_perlc_in($repo);
    like( $result->{stderr}, qr/^Choose one with --lib, and save it with perlc config add\n/m, 'fails, saying to save one' );

    $result = run_perlc_in( $repo, qw(config add --lib a/x/lib) );
    is( $result->{exit}, 0, 'perlc config add --lib exits 0' ) or diag $result->{stderr};

    $result = run_perlc_in( $repo, '--verbose' );
    is( $result->{exit}, 0, 'the compile check passes once saved' ) or diag $result->{stderr};
    like( $result->{stdout}, qr/\bFoo\b/, 'the saved lib directory is compile checked' );
};

# Source of a strict module declaring package $pkg
sub module {
    my $pkg = shift;

    return "package $pkg;\nuse strict;\nuse warnings;\n1;\n";
}
