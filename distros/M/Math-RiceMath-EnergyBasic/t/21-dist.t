package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use Config;
use Cwd            qw(getcwd);
use File::Copy     qw(copy);
use File::Path     qw(make_path);
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use Archive::Tar;

my $make = $Config{make};
my ($make_path) = grep { -f $_ && -x _ }
    map { File::Spec->catfile( $_, $make ) } File::Spec->path;
plan skip_all => 'make is not available; distribution targets require make' if !$make_path;

my $source = File::Spec->rel2abs("$Bin/..");
plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catdir( $source, File::Spec->updir, '.git' );
open my $fh, '<', "$source/MANIFEST" or croak "Cannot read MANIFEST: $!";
my @manifest = <$fh>;
chomp @manifest;
close $fh;
my %listed = map { $_ => 1 } @manifest;

# Given the distribution, when packed, then it includes the checked example and both tests.
for my $path (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
    ok( $listed{$path}, "$path is in MANIFEST" );
}

# Given a temporary copy outside the checkout, when built, then distcheck and dist succeed.
my $temp = tempdir( 'energybasic-dist-XXXXXXXX', TMPDIR => 1, CLEANUP => 1 );
for my $path (@manifest) {
    next if $path eq q{};
    make_path( dirname("$temp/$path") );
    copy( "$source/$path", "$temp/$path" ) or croak "Cannot copy $path: $!";
}
my $original = getcwd();
chdir $temp or croak "Cannot enter temporary distribution: $!";
for my $command (
    [ $^X,        'Makefile.PL' ],
    [ $make_path, '-j', '2', 'distcheck' ],
    [ $make_path, '-j', '2', 'dist' ]
    )
{
    open my $pipe, '-|', @{$command} or croak "Cannot run @{$command}: $!";
    my $output = do { local $/ = undef; <$pipe> };
    close $pipe;
    is( $?, 0, "@{$command} succeeds" ) or diag $output;
    unlike( $output, qr/(?:not[ ]found|Not[ ]in[ ]MANIFEST)/xms, 'no missing distribution files' );
}
my @archives = glob 'Math-RiceMath-EnergyBasic-*.tar.gz';
is( \@archives, ['Math-RiceMath-EnergyBasic-v0.1.2.tar.gz'], 'the v0.1.2 tarball is built' );
if (@archives) {
    my $tar = Archive::Tar->new;
    ok( $tar->read( $archives[0], 1 ), 'distribution tarball can be read' );
    my @files = $tar->list_files;
    for my $path (@manifest) {
        next if $path eq q{};
        ok( scalar( grep {m{\A[^/]+/\Q$path\E\z}xms} @files ), "$path packed" );
    }
}
chdir $original or croak "Cannot restore working directory: $!";
done_testing;
1;
