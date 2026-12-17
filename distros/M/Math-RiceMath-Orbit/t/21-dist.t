package main;

use 5.020;
use strict;
use warnings;

use Carp qw(croak);
use CPAN::Meta;
use CPAN::Meta::Validator;
use Archive::Tar;
use Cwd                qw(abs_path getcwd);
use ExtUtils::Manifest qw(maniread manicopy);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);

# Load at runtime so perl -c also works without the optional test dependency.
require Test2::V0;
Test2::V0->import();
plan( skip_all => 'repository checkout required' ) if !-e "$Bin/../../.git";

my $dist = abs_path( File::Spec->catdir( $Bin, '..' ) );

# Given a copy of perl/ outside the tree, when the dist steps run, then each succeeds.
my $scratch = tempdir( 'ricemath-perl-dist-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
my $copy    = File::Spec->catdir( $scratch, 'perl' );
my $here    = getcwd();
chdir $dist or croak "Cannot enter $dist: $!";
manicopy( maniread(), $copy, 'cp' );
chdir $copy or croak "Cannot enter $copy: $!";
my @steps = ( [ $^X, 'Makefile.PL' ], [ 'make', 'distcheck' ], [ 'make', 'dist' ] );

for my $step (@steps) {
    open my $saved, '>&', \*STDOUT              or croak "Cannot save STDOUT: $!";
    open STDOUT,    '>',  File::Spec->devnull() or croak "Cannot silence STDOUT: $!";
    my $status = system @{$step};
    open STDOUT, '>&', $saved or croak "Cannot restore STDOUT: $!";
    close $saved or croak "Cannot close saved STDOUT: $!";
    is( $status, 0, join q{ }, 'dist step works:', map { $_ eq $^X ? 'perl' : $_ } @{$step} );
}

# Given generated metadata, when validated, then CPAN schema 2 and release fields hold.
my $archive
    = Archive::Tar->new( File::Spec->catfile( $copy, 'Math-RiceMath-Orbit-v0.1.2.tar.gz' ) );
my $meta
    = CPAN::Meta->load_json_string( $archive->get_content('Math-RiceMath-Orbit-v0.1.2/META.json') );
my $data      = $meta->as_struct();
my $validator = CPAN::Meta::Validator->new($data);
ok( $validator->is_valid(), 'META.json validates' );
is( $data->{'meta-spec'}{version}, 2,                                     'meta-spec version 2' );
is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author metadata' );
my %licenses = map { $_ => 1 } @{ $data->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual license metadata' );
my $url = 'https://github.com/ricemath/ricemath-orbit';
is( $data->{resources}{homepage}, "$url/blob/HEAD/docs/perl.md", 'homepage' );
is( $data->{resources}{repository},
    { type => 'git', url => "$url.git", web => $url }, 'repository' );
is( $data->{resources}{bugtracker}{web}, "$url/issues", 'bugtracker' );

# Given the tarball outside the repository, when tested, then its tests pass.
my $unpack = tempdir( 'ricemath-perl-test-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
chdir $unpack                      or croak "Cannot enter $unpack: $!";
$archive->extract()                or croak 'Cannot extract distribution';
chdir 'Math-RiceMath-Orbit-v0.1.2' or croak "Cannot enter distribution: $!";
local $ENV{RICEMATH_ORBIT_RESULTS} = undef;
is( system( $^X, 'Makefile.PL' ), 0, 'standalone configuration' );
is( system('make test'),          0, 'standalone tests' );
chdir $here or croak "Cannot return to $here: $!";

done_testing();

1;
