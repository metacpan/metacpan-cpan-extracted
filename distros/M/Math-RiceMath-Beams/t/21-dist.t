#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use Config;
use Cwd                qw(getcwd);
use English            qw(-no_match_vars);
use ExtUtils::Manifest qw(manicheck filecheck);
use File::Copy         qw(copy);
use File::Find         qw(find);
use File::Path         qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use Test2::V0;

BEGIN {
    my $top = "$FindBin::Bin/../..";
    if ( !-e "$top/.git" ) { plan( skip_all => 'repository checkout required' ); }
}

my $make  = $Config{make} || 'make';
my @paths = ( $make, map { File::Spec->catfile( $_, $make ) } File::Spec->path );
if ( !grep { -f $_ && -x $_ } @paths ) {
    skip_all 'make is not installed; distribution checks need make';
}

# Given a temporary copy, when packaging runs, then the source tree gains no build files.
my $source = File::Spec->rel2abs("$Bin/..");
my $temp   = tempdir( CLEANUP => 1, TMPDIR => 1 );
my @before;
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative = File::Spec->abs2rel( $File::Find::name, $source );
            my $target   = File::Spec->catfile( $temp, $relative );
            if    ( -d $File::Find::name ) { make_path($target); }
            elsif ( -f $File::Find::name ) {
                push @before, $relative;
                copy( $File::Find::name, $target ) or croak "Cannot copy $relative: $OS_ERROR";
            }
        },
    },
    $source
);
my $original = getcwd();
chdir $temp or croak "Cannot enter temporary distribution: $OS_ERROR";
is( [ manicheck() ],                           [], 'MANIFEST has no missing files' );
is( [ filecheck() ],                           [], 'MANIFEST omits no distribution files' );
is( system( $EXECUTABLE_NAME, 'Makefile.PL' ), 0,  'perl Makefile.PL succeeds' );
is( system( $make, 'distcheck' ),              0,  'make distcheck succeeds' );
is( system( $make, 'dist' ),                   0,  'make dist succeeds' );
ok( -s 'Math-RiceMath-Beams-v0.2.0.tar.gz', 'distribution tarball exists and is nonempty' );
chdir $original or croak "Cannot restore working directory: $OS_ERROR";
my @after;
find(
    {   no_chdir => 1,
        wanted   => sub {
            push @after, File::Spec->abs2rel( $File::Find::name, $source )
                if -f $File::Find::name;
        },
    },
    $source
);
is( [ sort @after ], [ sort @before ], 'packaging leaves no files in the source tree' );
done_testing;
