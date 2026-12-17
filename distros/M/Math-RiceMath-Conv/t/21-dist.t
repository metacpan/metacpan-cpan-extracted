#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;
use autodie;
use Test2::V0;
use Cwd        qw(getcwd);
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec ();
use File::Temp qw(tempdir);
use FindBin    qw($RealBin);

plan( skip_all => 'repository checkout required' ) if !-e "$RealBin/../../.git";
use IPC::Cmd qw(can_run run);

my $dist = File::Spec->rel2abs("$RealBin/..");

plan( skip_all => 'make is not installed' ) if !can_run('make');

my $work = tempdir( CLEANUP => 1 );
my $copy = "$work/perl";
make_path($copy);
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $name = $File::Find::name;
            ( my $relative = $name ) =~ s{\A\Q$dist\E/?}{}x;
            return if $relative eq q{};
            if ( -d $name ) { make_path("$copy/$relative"); return; }
            copy( $name, "$copy/$relative" );
        },
    },
    $dist,
);

sub in_copy {
    my @command = @_;
    my $here    = getcwd();
    chdir $copy;
    my ( $success, undef, undef, $stdout, $stderr ) = run( command => \@command );
    chdir $here;
    return ( $success, join q{}, @{ $stdout // [] }, @{ $stderr // [] } );
}

subtest 'Given a copy of the dist, when built, then the dist checks pass' => sub {
    for my $step ( [ $^X, 'Makefile.PL' ], [ 'make', 'distcheck' ], [ 'make', 'dist' ] ) {
        my ( $success, $text ) = in_copy( @{$step} );
        ok $success, join( q{ }, @{$step} ) or diag $text;
    }
    my @tarballs = glob "$copy/Math-RiceMath-Conv-*.tar.gz";
    is scalar @tarballs, 1, 'make dist wrote one tarball';
    like $tarballs[0], qr{/Math-RiceMath-Conv-v0\.1\.2\.tar\.gz\z}x, 'tarball is named for v0.1.2';
};

done_testing;
