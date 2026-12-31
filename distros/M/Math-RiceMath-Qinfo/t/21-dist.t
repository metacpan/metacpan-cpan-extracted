#!/usr/bin/env perl
use strict;
use warnings;
use Test2::V0;
use Archive::Tar       ();
use Carp               qw(croak);
use Cwd                qw(getcwd);
use File::Copy         qw(copy);
use File::Basename     qw(dirname);
use File::Path         qw(make_path);
use File::Spec         ();
use File::Temp         qw(tempdir);
use ExtUtils::Manifest qw(fullcheck);
use FindBin            ();

# An unpacked tarball has no repository around it.
plan( skip_all => 'repository checkout required' )
    if !-f File::Spec->catfile( $FindBin::Bin, File::Spec->updir, File::Spec->updir, 'Cargo.toml' );

my $make       = 'make';
my @candidates = map { File::Spec->catfile( $_, $make ) } File::Spec->path;
skip_all('make is not installed') if !grep { -f $_ && -x $_ } @candidates;
my $source = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, '..' ) );

# The licence file of the distribution carries the full text of both licences.
{
    my $licence_path = File::Spec->catfile( $source, 'LICENSE' );
    open my $licence, '<', $licence_path or croak "open $licence_path: $!";
    my $licence_text = do { local $/ = undef; <$licence> };
    close $licence or croak "close $licence_path: $!";
    my @lines          = split /\n/msx, $licence_text;
    my $apache_heading = 'TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION';
    ok( scalar( grep { $_ eq $apache_heading } @lines ),
        'LICENSE has the full Apache License 2.0 terms'
    );
    ok( scalar( grep { index( $_, 'Permission is hereby granted, free of charge' ) == 0 } @lines ),
        'LICENSE has the full MIT licence'
    );
}
my $temp = tempdir( 'qinfo-perl-dist-XXXXXXXX', TMPDIR => 1, CLEANUP => 1 );

# Copy distribution sources only, so a local make run cannot leak build products.
open my $manifest, '<', File::Spec->catfile( $source, 'MANIFEST' )
    or croak "open MANIFEST: $!";
while ( my $line = <$manifest> ) {
    chomp $line;
    next if $line eq q{};
    my $dest = File::Spec->catfile( $temp, $line );
    make_path( dirname($dest) );
    copy( File::Spec->catfile( $source, $line ), $dest ) or croak "copy $line: $!";
}
close $manifest or croak "close MANIFEST: $!";
my $cwd = getcwd();
chdir $temp or croak "chdir $temp: $!";
my ( $missing, $extra ) = fullcheck();
is( $missing, [], 'all manifest entries exist in the copy' );
is( $extra,   [], 'every copied file is in the manifest' );
{
    local $SIG{ALRM} = sub { croak 'distribution check exceeded 50 seconds' };
    alarm 50;
    for my $command ( [ $^X, 'Makefile.PL' ], [ $make, 'distcheck' ], [ $make, 'dist' ] ) {
        open my $run, '-|', @{$command} or croak "run @{$command}: $!";
        my $output = do { local $/ = undef; <$run> };
        ok( close($run), "@{$command} succeeds" );
        unlike(
            $output,
            qr/(?:Not[ ]in[ ]MANIFEST|No[ ]such[ ]file)/msx,
            "@{$command} has no missing distribution files"
        );
    }
    alarm 0;
}
my @archives = glob 'Math-RiceMath-Qinfo-v0.2.0.tar.gz';
is( scalar @archives, 1, 'one distribution tarball was made' );
if (@archives) {
    my $tar   = Archive::Tar->new( $archives[0], 1 );
    my @files = $tar->list_files;
    for my $path (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
        ok( scalar( grep {m{/\Q$path\E\z}msx} @files ), "tarball contains $path" );
    }
}
chdir $cwd or croak "restore directory: $!";
done_testing;

1;
