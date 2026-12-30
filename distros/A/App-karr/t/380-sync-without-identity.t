#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );

# k380: `karr sync` in a clone without git user.email printed a hint, pulled and
# pushed nothing and exited 0. Every writing command already pushes under the
# fallback identity karr / karr@localhost, and the transport needs none, so sync
# runs the same way.
#
# "No identity" has to hold for libgit2, not only for the git CLI: libgit2 finds
# its global and XDG config through HOME / XDG_CONFIG_HOME and reads them once
# per process. So the environment is replaced before anything is loaded, which
# covers this process and its karr children alike, and the premise is asserted
# through karr's own config reader, here and in a fresh process. One `sync
# --push` stays a real bin/karr run. This has to stay a file of its own.
BEGIN {
    require File::Temp;
    my $home = File::Temp::tempdir( CLEANUP => 1 );
    open my $fh, '>', "$home/empty-gitconfig" or die "empty config: $!";
    close $fh;
    $ENV{HOME} = $ENV{USERPROFILE} = $ENV{XDG_CONFIG_HOME} = $home;
    $ENV{GIT_CONFIG_GLOBAL} = $ENV{GIT_CONFIG_SYSTEM} = "$home/empty-gitconfig";
    $ENV{GIT_CONFIG_NOSYSTEM} = 1;
    delete @ENV{qw( EMAIL GIT_AUTHOR_EMAIL GIT_AUTHOR_NAME
        GIT_COMMITTER_EMAIL GIT_COMMITTER_NAME )};
}

use lib 't/lib';
use TestGit qw( require_git_c );
use TestShell ();
require_git_c();
use TestKarr qw( run_karr run_karr_subproc );
use App::karr::Git;

my $work   = tempdir( CLEANUP => 1 );
my $origin = "$work/origin.git";
my ( $alice, $bob ) = ( "$work/a", "$work/b" );

sub git_ok {
    my (@cmd) = @_;
    system( 'git', @cmd ) == 0 or die "git @cmd failed";
    return;
}
git_ok( 'init', '-q', '--bare', $origin );
git_ok( 'clone', '-q', $origin, $_ ) for $alice, $bob;

# What karr itself reads, in a fresh process.
sub config_seen_by_karr {
    my ( $dir, $method ) = @_;
    my $out = TestShell::capture( $^X, '-MApp::karr::Git', '-e',
        "print App::karr::Git->new(dir => \$ARGV[0])->$method", $dir );
    die "child for $method failed" if $?;
    return $out;
}

for my $dir ( $alice, $bob ) {
    for my $method (qw( git_user_email git_user_name )) {
        my $seen = config_seen_by_karr( $dir, $method );
        $seen = App::karr::Git->new( dir => $dir )->$method
            unless length $seen;
        plan skip_all => "this machine's git config gives $method '$seen'"
            if length $seen;
    }
}

sub ref_oid {
    my ( $repo, $ref ) = @_;
    my $out = `git -C "$repo" for-each-ref "--format=%(objectname)" "$ref"`;
    chomp $out;
    return $out;
}

sub ok_run {
    my ( $dir, @argv ) = @_;
    my $run = run_karr( $dir, @argv );
    is( $run->{exit}, 0, "@argv exits 0" ) or diag $run->{stderr};
    return $run;
}

# sync says what it does on STDERR; anything else there is a warning.
sub sync_ok {
    my ( $dir, $identity, @argv ) = @_;
    return check_sync( ok_run( $dir, 'sync', @argv ), $identity, @argv );
}

sub check_sync {
    my ( $run, $identity, @argv ) = @_;
    my $rest = $run->{stderr};
    $rest =~ s{^(?:Pulling|Pushing) refs/karr(?:-foundation)?/ (?:from|to) remote\.\.\.\r?\n}{}mg;
    is( $rest, '', "sync @argv warns about nothing" );
    like( $run->{stdout}, qr/^User: \Q$identity\E\r?$/m,
        "sync @argv names the identity in use" );
    return $run;
}

my $fallback = 'karr <karr@localhost>';

ok_run( $alice, 'init', '--name', 'No Identity' );

subtest 'sync --push publishes' => sub {
    ok_run( $alice, 'create', '--title', 'First', '--local-only' );
    is( ref_oid( $origin, 'refs/karr/tasks/1/data' ), '', 'not published yet' );
    my $run = run_karr_subproc( $alice, 'sync', '--push' );    # a process of its own
    is( $run->{exit}, 0, 'sync --push exits 0' ) or diag $run->{stderr};
    check_sync( $run, $fallback, '--push' );
    isnt( ref_oid( $alice, 'refs/karr/tasks/1/data' ), '', 'card is local' );
    is( ref_oid( $origin, 'refs/karr/tasks/1/data' ),
        ref_oid( $alice, 'refs/karr/tasks/1/data' ), 'card reached the remote' );
};

subtest 'sync --pull fetches the other clone\'s card' => sub {
    is( ref_oid( $bob, 'refs/karr/tasks/1/data' ), '', 'not there yet' );
    sync_ok( $bob, $fallback, '--pull' );
    is( ref_oid( $bob, 'refs/karr/tasks/1/data' ),
        ref_oid( $origin, 'refs/karr/tasks/1/data' ), 'card arrived' );
};

subtest 'plain sync pulls and pushes' => sub {
    # A role of its own for bob: clones without an identity all write
    # refs/karr/log/<role>/unknown, and the conflict two of them raise on it is
    # the activity log's, not what this file is about.
    local $ENV{KARR_ROLE} = 'agent';
    ok_run( $bob, 'create', '--title', 'From Bob', '--local-only' );
    {
        local $ENV{KARR_ROLE} = 'user';
        ok_run( $alice, 'edit', '1', '--title', 'First, edited' );
    }
    my $edited = ref_oid( $origin, 'refs/karr/tasks/1/data' );
    isnt( ref_oid( $bob, 'refs/karr/tasks/1/data' ), $edited, 'bob is behind' );

    sync_ok( $bob, $fallback );
    is( ref_oid( $bob, 'refs/karr/tasks/1/data' ), $edited, 'pulled the edit' );
    isnt( ref_oid( $origin, 'refs/karr/tasks/2/data' ), '', 'pushed its card' );
};

subtest 'half an identity is completed by the fallback' => sub {
    git_ok( '-C', $alice, 'config', 'user.name', 'Only Name' );
    sync_ok( $alice, 'Only Name <karr@localhost>' );
    git_ok( '-C', $alice, 'config', '--unset', 'user.name' );
    git_ok( '-C', $alice, 'config', 'user.email', 'only@karr.test' );
    sync_ok( $alice, 'karr <only@karr.test>' );
};

done_testing;
