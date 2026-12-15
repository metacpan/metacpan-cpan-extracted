package main;
use strict;
use warnings;
use Carp         qw(croak);
use Archive::Tar ();
use Test2::V0;
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Spec ();
use File::Temp qw(tempdir);
use Cwd        qw(getcwd);
use FindBin    ();

my ($make) = grep { -f $_ && -x _ }
    map { File::Spec->catfile( $_, 'make' ) } File::Spec->path;
plan skip_all => 'make is not available' if !defined $make;
my $root = File::Spec->catdir( $FindBin::Bin, '..' );
plan skip_all => 'repository checkout required'
    if !-f File::Spec->catfile( $root, 'Makefile.PL' )
    || !-f File::Spec->catfile( $root, '..', 'docs', 'perl.md' );
my $temp = tempdir( CLEANUP => 1 );
open my $manifest, '<', File::Spec->catfile( $root, 'MANIFEST' ) or croak "MANIFEST: $!";
my @files = map {s/\s+\z//msxr} <$manifest>;
close $manifest or croak "close MANIFEST: $!";

for my $required (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
    ok( scalar( grep { $_ eq $required } @files ), "$required in distribution" );
}
for my $file (@files) {
    my $dest = File::Spec->catfile( $temp, $file );
    my ( $volume, $dirs ) = File::Spec->splitpath($dest);
    make_path( File::Spec->catpath( $volume, $dirs, q{} ) );
    copy( File::Spec->catfile( $root, $file ), $dest ) or croak "copy $file: $!";
}
my $cwd = getcwd();
chdir $temp or croak "chdir temp: $!";
for my $command (
    [ $^X,   'Makefile.PL' ],
    [ $make, '-j', '2', 'distcheck' ],
    [ $make, '-j', '2', 'dist' ]
    )
{
    open my $run, '-|', @{$command} or croak "run @{$command}: $!";
    my @output  = <$run>;
    my $success = close $run;
    ok( $success, "@{$command} succeeds in a temporary copy" );
    diag @output if !$success;
}
my @archives = glob 'Math-RiceMath-Padic-*.tar.gz';
is( \@archives,
    ['Math-RiceMath-Padic-v0.1.1.tar.gz'],
    'one distribution tarball v0.1.1 produced outside the source tree'
);
my $archive = Archive::Tar->new;
if ( $archive->read( $archives[0], 1 ) ) {
    my %packed = map { $_ => 1 } $archive->list_files;
    my $prefix = $archives[0] =~ s/\.tar\.gz\z//msxr;
    ok( $packed{"$prefix/$_"}, "$_ included in tarball" ) for @files;
}
else {
    fail('distribution tarball is readable');
}
chdir $cwd or croak "restore directory: $!";
done_testing;
1;
