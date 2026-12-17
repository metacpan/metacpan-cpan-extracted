package main;

use 5.020;
use strict;
use warnings;

use Archive::Tar;
use Carp           qw(croak);
use Cwd            qw(getcwd);
use English        qw(-no_match_vars);
use File::Basename qw(dirname);
use File::Copy     qw(copy);
use File::Find     qw(find);
use File::Path     qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use IPC::Cmd   qw(can_run);
require Test2::V0;
Test2::V0->import;

skip_all('repository checkout required') if !-e "$Bin/../../.git";

skip_all('make is missing') if !can_run('make');

my $repo     = File::Spec->rel2abs("$Bin/../..");
my $source   = File::Spec->rel2abs("$Bin/..");
my $original = getcwd() // croak "Cannot read the working directory: $OS_ERROR";

sub files_under {
    my ($root) = @_;
    my @found;
    find(
        {   no_chdir => 1,
            wanted   => sub {
                return if !-f $File::Find::name;
                push @found, $File::Find::name;
            },
        },
        $root,
    );
    return [ sort @found ];
}

sub copy_tree {
    my ( $from, $to ) = @_;
    find(
        {   no_chdir => 1,
            wanted   => sub {
                return if !-f $File::Find::name;
                my $relative = File::Spec->abs2rel( $File::Find::name, $from );
                my $target   = File::Spec->catfile( $to, $relative );
                make_path( dirname($target) );
                copy( $File::Find::name, $target )
                    or croak "Cannot copy $File::Find::name to $target: $OS_ERROR";
            },
        },
        $from,
    );
    return;
}

my $before = files_under($source);
my $temp   = tempdir( DIR => '/tmp', CLEANUP => 1 );
my $copy   = File::Spec->rel2abs($temp);
croak 'temporary copy is inside the repository'
    if $copy eq $repo || index( $copy, "$repo/" ) == 0;
copy_tree( $source, $copy );

local $ENV{PERL_MM_USE_DEFAULT} = 1;
local $ENV{MAKEFLAGS}           = q{};

# Given a copy outside the tree, when the dist commands run, then they pass.
my $ran = eval {
    chdir $copy or croak "Cannot enter $copy: $OS_ERROR";
    is( system( $EXECUTABLE_NAME, 'Makefile.PL' ), 0, 'perl Makefile.PL' );
    is( system( 'make',           'distcheck' ),   0, 'make distcheck' );
    is( system( 'make',           'dist' ),        0, 'make dist' );
    my @archives = glob '*.tar.gz';
    is( \@archives, ['Math-RiceMath-Paraxial-v0.1.2.tar.gz'], 'release tarball name' );

    # Given the tarball outside git, when installed and tested, then it passes.
    my $unpacked = tempdir( DIR => '/tmp', CLEANUP => 1 );
    my $archive  = Archive::Tar->new( $archives[0], 1 );
    chdir $unpacked                       or croak "Cannot enter $unpacked: $OS_ERROR";
    $archive->extract()                   or croak 'Cannot unpack the distribution';
    chdir 'Math-RiceMath-Paraxial-v0.1.2' or croak "Cannot enter distribution: $OS_ERROR";
    local $ENV{RICEMATH_PARAXIAL_RESULTS} = undef;
    is( system( $EXECUTABLE_NAME, 'Makefile.PL' ), 0, 'unpacked perl Makefile.PL' );
    is( system( 'make',           'test' ),        0, 'unpacked make test' );
    1;
};
my $build_error = $EVAL_ERROR;
chdir $original or croak "Cannot return to $original: $OS_ERROR";
croak $build_error if !$ran;

# Given the repository, when the dist commands finish, then no file was added.
is( files_under($source), $before, 'dist test left no file in the tree' );

done_testing();

1;
