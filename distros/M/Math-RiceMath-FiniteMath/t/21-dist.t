package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use Cwd        ();
use CPAN::Meta ();
use File::Copy ();
use File::Find ();
use File::Path qw(make_path);
use File::Spec ();
use File::Temp qw(tempdir);
use FindBin    qw($Bin);

my $make = $ENV{MAKE} || 'make';
skip_all('make is missing') if system("$make --version >/dev/null 2>&1") != 0;

my $root = Cwd::abs_path( File::Spec->catdir( $Bin, File::Spec->updir ) );

skip_all(q{repository checkout required})
    if !-e File::Spec->catfile( $root, File::Spec->updir, q{docs}, q{perl.md} )
    || !-e File::Spec->catfile( $root, q{Makefile.PL} );
my $tmp = tempdir( CLEANUP => 1 );

# Copy perl/ into a temporary directory outside the tree.
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            my $rel = File::Spec->abs2rel( $File::Find::name, $root );
            return if $rel eq q{.};
            my $to = File::Spec->catfile( $tmp, $rel );
            if ( -d $File::Find::name ) { make_path($to); return }
            File::Copy::copy( $File::Find::name, $to ) or croak "copy $rel: $!";
        },
    },
    $root
);

my $start = Cwd::getcwd();
chdir $tmp or croak "chdir: $!";
my $perl = $^X;
is( system( $perl, 'Makefile.PL' ), 0, 'perl Makefile.PL works' ) or diag('Makefile.PL failed');
is( system( $make, 'distcheck' ),   0, 'make distcheck works' );
is( system( $make, 'distdir', 'distmeta' ), 0, 'make distmeta works' );

# Given the distribution, when its metadata is loaded, then it validates with the release fields.
my $meta = CPAN::Meta->load_file('Math-RiceMath-FiniteMath-v0.1.1/META.json');
is( $meta->meta_spec_version, 2,        'metadata uses meta-spec 2' );
is( $meta->version,           'v0.1.1', 'metadata has the strict release version' );
is( [ $meta->authors ],       ['Kevin J. Rice <info@ricemath.com>'], 'metadata has the author' );
my %licenses = map { $_ => 1 } $meta->licenses;
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'metadata has both licences' );
my $repo = 'https://github.com/ricemath/ricemath-finite-math';
is( $meta->resources,
    {   homepage   => "$repo/blob/HEAD/docs/perl.md",
        repository => { type => 'git', url => "$repo.git", web => $repo },
        bugtracker => { web  => "$repo/issues" },
    },
    'metadata has the homepage, repository and bug tracker'
);

is( system( $make, 'dist' ), 0, 'make dist works' );
my @tar = glob 'Math-RiceMath-FiniteMath-v0.1.1.tar.gz';
is( scalar @tar, 1, 'make dist wrote one tarball' );
chdir $start or croak "chdir: $!";

done_testing;

1;
