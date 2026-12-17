package main;

use 5.020;
use strict;
use warnings;
use autodie;

use Test2::V0;
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use Cwd        qw(getcwd);
use CPAN::Meta;

my $make = $ENV{MAKE} // 'make';
my $have = system("$make --version >/dev/null 2>&1") == 0;
skip_all('make is missing') if !$have;

skip_all('repository checkout required')
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' );

my $dist = File::Spec->catdir( $Bin, '..' );
my $tmp  = tempdir( CLEANUP => 1 );
my $copy = File::Spec->catdir( $tmp, 'perl' );

# Given a copy of the dist outside the tree, when built, then distcheck and dist work.
system( 'cp', '-R', $dist, $copy );
my $start = getcwd();
chdir $copy;
is( system( $^X,   'Makefile.PL' ) >> 8, 0, 'perl Makefile.PL' );
is( system( $make, 'distcheck' ) >> 8,   0, 'make distcheck' );
is( system( $make, 'distmeta' ) >> 8,    0, 'make distmeta' );

# Given generated metadata, when validated, then CPAN meta-spec 2 fields are present.
my $meta = CPAN::Meta->load_file('Math-RiceMath-Special-v0.1.2/META.json');
ok( $meta, 'metadata validates' );
my $data = $meta->as_struct;
is( $data->{'meta-spec'}{version}, 2,                                     'meta-spec 2' );
is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author' );
my %licenses = map { $_ => 1 } @{ $data->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual license' );
my $url = 'https://github.com/ricemath/ricemath-special';
is( $data->{resources},
    {   homepage   => "$url/blob/HEAD/docs/perl.md",
        repository => { type => 'git', url => "$url.git", web => $url },
        bugtracker => { web  => "$url/issues" }
    },
    'CPAN resources'
);
is( $data->{prereqs}{runtime}{requires}{'FFI::Platypus'}, '2.00', 'FFI prerequisite' );
is( [ sort keys %{ $data->{prereqs}{runtime}{requires} } ],
    [ 'FFI::Platypus', 'perl' ],
    'no extra runtime prerequisites'
);
is( system( $make, 'dist' ) >> 8, 0, 'make dist' );
my @tarballs = glob 'Math-RiceMath-Special-*.tar.gz';
is( \@tarballs, ['Math-RiceMath-Special-v0.1.2.tar.gz'], 'release tarball made' );
chdir $start;

done_testing;

1;
