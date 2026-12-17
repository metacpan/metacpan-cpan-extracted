package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use Archive::Tar;
use Config;
use Cwd        qw(getcwd);
use File::Copy qw(copy);
use File::Find;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);

if ( !-e File::Spec->catfile( $Bin, File::Spec->updir, File::Spec->updir, '.git' ) ) {
    plan( skip_all => 'repository checkout required' );
}
my $make = $Config{make} || 'make';
my ($executable) = grep { -f $_ && -x _ }
    map { File::Spec->catfile( $_, $make ) } File::Spec->path();
skip_all('make is missing; distribution checks require make') if !$executable;

# Keep the packaging check below the one-minute test budget.
local $SIG{ALRM} = sub { croak 'distribution check exceeded 50 seconds' };
alarm 50;
my $root      = File::Spec->catdir( $Bin, File::Spec->updir );
my $temporary = tempdir( CLEANUP => 1 );
my $original  = getcwd();
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $source   = $File::Find::name;
            my $relative = File::Spec->abs2rel( $source, $root );
            my $target   = File::Spec->catfile( $temporary, $relative );
            if ( -d $source ) {
                make_path($target);
                return;
            }
            copy( $source, $target ) or croak "copy $relative: $!";
        },
    },
    $root,
);

sub run_command {
    my (@command) = @_;
    open my $child, '-|', @command or croak "start @command: $!";
    my @output  = <$child>;
    my $success = close $child;
    ok( $success, "@command succeeds" );
    diag(@output) if !$success;
    return;
}

chdir $temporary or croak "chdir temporary directory: $!";
run_command( $^X,         'Makefile.PL' );
run_command( $executable, 'distcheck' );
run_command( $executable, 'dist' );
my @archives = glob 'Math-RiceMath-FluidFriction-*.tar.gz';
is( \@archives,
    ['Math-RiceMath-FluidFriction-v0.1.2.tar.gz'],
    'make dist creates the v0.1.2 tarball'
);
if ( @archives == 1 ) {
    my $tar = Archive::Tar->new( $archives[0], 1 );
    ok( $tar, 'tarball can be read' );
    if ($tar) {
        my @files = $tar->list_files();
        for my $required (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
            ok( scalar( grep {m{ /\Q$required\E\z }xms} @files ), "tarball includes $required" );
        }
    }
}
chdir $original or croak "restore working directory: $!";
alarm 0;

done_testing;

1;
