package main;

use strict;
use warnings;
use Test2::V0;
use Carp               qw(croak);
use Config             qw(%Config);
use ExtUtils::Manifest ();
use File::Copy         qw(copy);
use File::Find         ();
use File::Path         qw(make_path);
use File::Spec         ();
use File::Temp         qw(tempdir);
use FindBin            ();
use Text::ParseWords   qw(shellwords);

plan( skip_all => 'repository checkout required' )
    if !-f File::Spec->catfile( $FindBin::Bin, File::Spec->updir, File::Spec->updir, 'Cargo.toml' );

my @make = shellwords( $Config{make} || 'make' );
my $make_path;
for my $dir ( File::Spec->path ) {
    my $candidate = File::Spec->catfile( $dir, $make[0] );
    if ( -f $candidate && -x $candidate ) { $make_path = $candidate; last }
}
skip_all('make is not available; distribution commands need make') if !$make_path;
$make[0] = $make_path;

my $source = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, File::Spec->updir ) );
my $tmp    = tempdir( 'chemprops-dist-XXXXXX', DIR => File::Spec->tmpdir, CLEANUP => 1 );

# Given the source dist, when packaging, then all writes stay in an external temporary copy.
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative = File::Spec->abs2rel( $File::Find::name, $source );
            my $target   = File::Spec->catfile( $tmp, $relative );
            if ( -d $File::Find::name ) { make_path($target); return }
            copy( $File::Find::name, $target ) or croak "copy $relative: $!";
        },
    },
    $source,
);
for my $file ( 'examples/example.pl', 't/01-smoke.t', 't/20-docs.t', 't/21-dist.t' ) {
    ok( -f File::Spec->catfile( $tmp, $file ), "distribution includes $file" );
}

sub run_command {
    my (@command) = @_;
    open my $child, '-|', @command or croak "run @command: $!";
    my $output = do { local $/ = undef; <$child> };
    my $closed = close $child;
    my $status = $?;
    is( $status, 0, "@command exits successfully" ) or diag($output);
    ok( $closed, "@command pipe closes successfully" );
    return $output // q{};
}

chdir $tmp or croak "chdir temporary copy: $!";
run_command( $^X, 'Makefile.PL' );
run_command( @make, '-j', '2', 'distcheck' );
my ( $missing, $extra ) = ExtUtils::Manifest::fullcheck();
is( $missing, [], 'distcheck has no missing files' );
is( $extra,   [], 'distcheck has no unlisted files' );
run_command( @make, '-j', '2', 'dist' );
my @archives = glob 'Math-RiceMath-ChemProps-v0.1.2.tar.gz';
is( scalar @archives, 1, 'make dist produced one tarball' );
ok( -s $archives[0], 'distribution tarball is nonempty' ) if @archives;
chdir $source or croak "restore directory: $!";

done_testing;

1;
