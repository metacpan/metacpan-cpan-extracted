package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use Cwd        qw(getcwd);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Spec ();
use File::Temp qw(tempdir);
use FindBin    ();

my $make = 'make';
my ($make_path) = grep { -f $_ && -x _ }
    map { File::Spec->catfile( $_, $make ) } File::Spec->path;
plan skip_all => "make is missing ($make)" if !$make_path;

my $checkout = File::Spec->catdir( $FindBin::Bin, File::Spec->updir, File::Spec->updir );
plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $checkout, '.git' );

my $source    = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );
my $temporary = tempdir( 'ricemath-perl-dist-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
open my $manifest, '<', File::Spec->catfile( $source, 'MANIFEST' ) or croak "MANIFEST: $!";
my @entries = <$manifest>;
close $manifest or croak "MANIFEST: $!";
my %listed;
for my $line (@entries) {
    chomp $line;
    next if $line !~ /\S/msx;
    $listed{$line} = 1;
    my @parts     = split m{/}msx, $line;
    my $file      = pop @parts;
    my $directory = File::Spec->catdir( $temporary, @parts );
    make_path($directory);
    copy( File::Spec->catfile( $source, $line ), File::Spec->catfile( $directory, $file ) )
        or croak "copy $line: $!";
}
for my $required (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
    ok( $listed{$required}, "distribution includes $required" );
}
my $original = getcwd();
chdir $temporary or croak "chdir temporary directory: $!";

sub command_ok {
    my (@command) = @_;
    my $pid       = open my $output, '-|';
    croak "pipe: $!" if !defined $pid;
    if ( !$pid ) {
        open STDERR, '>&', \*STDOUT or croak "redirect stderr: $!";
        exec { $command[0] } @command or croak "exec $command[0]: $!";
    }
    my $text    = do { local $/ = undef; <$output> };
    my $success = close $output;
    ok( $success, join q{ }, @command ) or diag $text;
    return;
}

command_ok( $^X,        'Makefile.PL' );
command_ok( $make_path, 'distcheck' );
command_ok( $make_path, 'dist' );
my @archives = glob 'Math-RiceMath-Sky-v0.1.2.tar.gz';
is( scalar @archives, 1, 'one distribution tarball was made' );
ok( @archives && -s $archives[0], 'distribution tarball is nonempty' );
chdir $original or croak "restore directory: $!";

done_testing;

1;
