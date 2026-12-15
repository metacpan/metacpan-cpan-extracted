package main;
use strict;
use warnings;
use Test2::V0;
use Carp         qw(croak);
use File::Copy   qw(copy);
use File::Find   ();
use File::Path   qw(make_path);
use File::Spec   ();
use File::Temp   qw(tempdir);
use FindBin      ();
use Archive::Tar ();

my $make      = 'make';
my @path      = File::Spec->path;
my $available = -x $make || grep { -x File::Spec->catfile( $_, $make ) } @path;
plan skip_all => 'make is not installed; distribution checks require make' if !$available;

my $source = File::Spec->catdir( $FindBin::Bin, '..' );
if (   !-f File::Spec->catfile( $source, File::Spec->updir, 'docs', 'perl.md' )
    || !-f File::Spec->catfile( $source, 'Makefile.PL' ) )
{
    plan( skip_all => 'repository checkout required' );
}
my $temp = tempdir( CLEANUP => 1 );
open my $mf, '<', File::Spec->catfile( $source, 'MANIFEST' ) or croak "MANIFEST: $!";
my @manifest = map {s/\s+\z//xmsr} <$mf>;
close $mf or croak "MANIFEST: $!";
for my $required (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
    ok( scalar( grep { $_ eq $required } @manifest ), "MANIFEST includes $required" );
}
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $_;
            my $file = File::Spec->abs2rel( $_, $source );
            my $dest = File::Spec->catfile( $temp, $file );
            my ( $volume, $dir ) = File::Spec->splitpath($dest);
            make_path( File::Spec->catpath( $volume, $dir, q{} ) );
            copy( $_, $dest ) or croak "copy $file: $!";
        },
    },
    $source
);

sub run_in_copy {
    my (@command) = @_;
    my $pid       = open my $child, '-|';
    croak "pipe: $!" if !defined $pid;
    if ( !$pid ) {
        chdir $temp or croak "temporary copy: $!";
        open STDERR, '>&', \*STDOUT or croak "redirect stderr: $!";
        exec @command or croak "exec $command[0]: $!";
    }
    my $output  = do { local $/ = undef; <$child> };
    my $success = close $child;
    ok( $success, join q{ }, @command ) or diag($output);
    return $output;
}

# Given a temporary distribution copy, when MakeMaker runs, then checks and packing succeed.
run_in_copy( $^X, 'Makefile.PL' );
my $check = run_in_copy( $make, 'distcheck' );
unlike(
    $check,
    qr{(?:Not\s+in\s+MANIFEST|No\s+such\s+file)}xms,
    'distcheck reports no missing files'
);
run_in_copy( $make, 'dist' );
my @archives = glob File::Spec->catfile( $temp, '*.tar.gz' );
is( scalar @archives, 1, 'one distribution tarball' );
is( [ map { ( File::Spec->splitpath($_) )[2] } @archives ],
    ['Math-RiceMath-Knots-v0.1.1.tar.gz'],
    'tarball name'
);

if (@archives) {
    my $tar = Archive::Tar->new( $archives[0], 1 );
    ok( $tar, 'tarball can be read' );
    if ($tar) {
        my @files = $tar->list_files;
        for my $file (@manifest) {
            ok( scalar( grep {m{\A[^/]+/\Q$file\E\z}xms} @files ), "tarball contains $file" );
        }
    }
}

done_testing;
1;
