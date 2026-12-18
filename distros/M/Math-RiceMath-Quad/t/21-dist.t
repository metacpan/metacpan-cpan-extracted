package main;
use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use Config;
use Cwd        qw(getcwd);
use File::Copy qw(copy);
use File::Find;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);

BEGIN {
    plan( skip_all => 'repository checkout required' )
        if !-e File::Spec->catfile( $Bin, File::Spec->updir, File::Spec->updir, '.git' );
}
use Archive::Tar;
use ExtUtils::Manifest qw(manicheck filecheck);

my $make  = $Config{make} || 'make';
my @paths = File::Spec->path;
plan skip_all => 'make is not installed'
    if !grep { -x File::Spec->catfile( $_, $make ) } @paths;

my $root = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $temp = tempdir( TMPDIR => 1, CLEANUP => 1 );
my @original;
find(
    {   wanted => sub {
            return if !-f $File::Find::name;
            my $relative = File::Spec->abs2rel( $File::Find::name, $root );
            push @original, $relative;
            my $dest = File::Spec->catfile( $temp, $relative );
            my ( $volume, $dirs ) = File::Spec->splitpath($dest);
            make_path( File::Spec->catpath( $volume, $dirs, q{} ) );
            copy( $File::Find::name, $dest ) or croak "copy $relative: $!";
        },
        no_chdir => 1,
    },
    $root
);

sub run_command {
    my (@command) = @_;
    open my $pipe, '-|', @command or croak "run @command: $!";
    my $output  = do { local $/ = undef; <$pipe> };
    my $success = close $pipe;
    ok( $success, "Temporary dist: @command" ) or diag $output;
    return $output;
}

my $cwd = getcwd;
chdir $temp or croak "chdir $temp: $!";
is( [ manicheck() ], [], 'Every manifest entry exists' );
is( [ filecheck() ], [], 'Every distribution file is in the manifest' );
run_command( $^X, 'Makefile.PL' );
my $check = run_command( $make, 'distcheck' );
unlike( $check, qr{(?:Not\ in\ MANIFEST|No\ such\ file)}msx, 'The manifest is complete' );
run_command( $make, 'dist' );
my @archives = glob 'Math-RiceMath-Quad-v0.1.2.tar.gz';
is( scalar @archives, 1, 'One distribution tarball was built' );

if (@archives) {
    my $tar   = Archive::Tar->new( $archives[0], 1 );
    my @files = $tar->list_files;
    for my $file (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
        ok( scalar( grep {m{ /\Q$file\E\z }msx} @files ), "Tarball includes $file" );
    }
}
chdir $cwd or croak "restore directory: $!";
my @after;
find(
    {   wanted => sub {
            push @after, File::Spec->abs2rel( $File::Find::name, $root )
                if -f $File::Find::name;
        },
        no_chdir => 1,
    },
    $root
);
is( [ sort @after ], [ sort @original ], 'The dist check leaves no files in the source tree' );
done_testing;
1;
