#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::CLI;
use App::perlc::Path qw(path);

use Local::NamedArgs;
use Local::PerlcTest qw(git_in has_git make_git_repo new_perlc temp_dir);

skip_all 'git is not available' if !has_git();

plan 5;

# Generated script's id, from the git checkout's dir and branch when no
# --script-id

# Each case checks out its branch in a new repo.  Branch and script_id
# templates, DIR for the repo's dir name.
my @cases = (
    { name => 'main is left out',        branch => 'main',        script_id => 'DIR' },
    { name => 'master is left out',      branch => 'master',      script_id => 'DIR' },
    { name => 'a feature branch',        branch => 'issue-68',    script_id => 'DIR_issue-68' },
    { name => 'a slash becomes a dash',  branch => 'feature/foo', script_id => 'DIR_feature-foo' },
    { name => 'dots and underscores',    branch => 'v1.2_rc',     script_id => 'DIR_v1.2_rc' },
    { name => 'a branch within the dir', branch => 'DIR',         script_id => 'DIR' },
);

subtest 'script ids from the branch' => sub {
    plan scalar @cases;

    for my $case (@cases) {
        my $args            = Local::NamedArgs->new(%$case);
        my $name            = $args->get_r('name');
        my $branch_template = $args->get_r('branch');
        my $id_template     = $args->get_r('script_id');

        $args->done;

        subtest $name => sub {
            plan 1;

            my $repo = make_git_repo( { 'lib/Foo.pm' => "package Foo;\n1;\n" } );
            my $dir  = $repo->basename;

            ( my $branch = $branch_template ) =~ s/DIR/$dir/;
            ( my $want   = $id_template )     =~ s/DIR/$dir/;

            git_in( $repo, 'symbolic-ref', 'HEAD', "refs/heads/$branch" );

            is( script_id($repo), $want, "on $branch" );
        };
    }
};

subtest 'a detached HEAD leaves out the branch' => sub {
    plan 1;

    my $repo = make_git_repo( { 'lib/Foo.pm' => "package Foo;\n1;\n" } );
    git_in( $repo, qw(checkout -q -b feature) );
    git_in( $repo, qw(commit -q -m init) );
    git_in( $repo, qw(checkout -q --detach) );

    is( script_id($repo), $repo->basename, 'the dir name alone' );
};

subtest 'a .git file, as in a worktree or submodule' => sub {
    plan 1;

    my $repo = make_git_repo( files => { 'lib/Foo.pm' => "package Foo;\n1;\n" }, separate_git_dir => 1 );
    git_in( $repo, qw(checkout -q -b feature) );

    is( script_id($repo), $repo->basename . '_feature', 'the dir and branch' );
};

subtest 'not a git checkout' => sub {
    plan 1;

    my $dir = temp_dir('not_a_repo');
    $dir->child('lib')->mkdir;

    is( script_id($dir), undef, 'none, so a random name is used' );
};

subtest '--script-id wins over the branch' => sub {
    plan 1;

    my $repo = make_git_repo( { 'lib/Foo.pm' => "package Foo;\n1;\n" } );
    git_in( $repo, qw(checkout -q -b feature) );

    is( script_id( $repo, qw(--script-id mine) ), 'mine', 'the given id' );
};

# Generated script's id for $repo, run with @argv
sub script_id {
    my ( $repo, @argv ) = @_;

    my $perlc = new_perlc( $repo->child('lib'), @argv );
    $perlc->cli_final( App::perlc::CLI->new_from_argv( argv => \@argv ) );

    return $perlc->determine_script_id;
}
