package main;

use strict;
use warnings;
use Test2::V0;
use Carp           qw(croak);
use Cwd            qw(getcwd);
use File::Basename qw(dirname);
use File::Copy     qw(copy);
use File::Find;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin;
use IPC::Cmd qw(can_run);

use IPC::Open3 qw(open3);

my $make = can_run('make');
skip_all('make is not installed') if !$make;

my $root = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, File::Spec->updir ) );
plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $root, File::Spec->updir, 'docs', 'perl.md' )
    || !-e File::Spec->catfile( $root, 'Makefile.PL' );
my $copy = tempdir( 'ricemath-perl-dist-XXXXXX', TMPDIR => 1, CLEANUP => 1 );

find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $File::Find::name;
            my $rel    = File::Spec->abs2rel( $File::Find::name, $root );
            my $target = File::Spec->catfile( $copy, $rel );
            make_path( dirname($target) );
            copy( $File::Find::name, $target ) or croak "cannot copy $rel: $!";
        },
    },
    $root
);

sub run {
    my (@command) = @_;
    my $pid = open3( my $in, my $out, undef, @command );
    close $in or croak "cannot close input: $!";
    my $text = do { local $/ = undef; <$out> };
    waitpid $pid, 0;
    return ( $? >> 8, $text );
}

my $start = getcwd();
chdir $copy or croak "cannot enter $copy: $!";

my ( $status, $text ) = run( $^X, 'Makefile.PL' );
is( $status, 0, 'perl Makefile.PL works' ) or diag $text;

( $status, $text ) = run( $make, 'distcheck' );
is( $status, 0, 'make distcheck exits with status 0' ) or diag $text;
unlike( $text, qr{Not\ in\ MANIFEST|No\ such\ file}x, 'make distcheck reports no file problem' )
    or diag $text;

( $status, $text ) = run( $make, 'dist' );
is( $status, 0, 'make dist works' ) or diag $text;
my @tarballs = glob File::Spec->catfile( $copy, 'Math-RiceMath-Uncertain-v0.1.2.tar.gz' );
is( scalar @tarballs, 1, 'make dist writes one tarball' );

chdir $start or croak "cannot return to $start: $!";

done_testing;

1;
