#!/usr/bin/env perl
use strict;
use warnings;
use Carp       qw(croak);
use Cwd        qw(getcwd);
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($RealBin);

require Test2::V0;
Test2::V0->import();
plan( skip_all => 'repository checkout required' ) if !-e "$RealBin/../../.git";

my ($make) = grep { -f $_ && -x _ }
    map { File::Spec->catfile( $_, 'make' ) } File::Spec->path();
plan( skip_all => 'make is not installed; cannot check distribution' ) if !$make;

my $source    = File::Spec->rel2abs("$RealBin/..");
my $temporary = tempdir( 'archgeom-perl-dist-XXXXXXXX', DIR => File::Spec->tmpdir(), CLEANUP => 1 );
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative    = File::Spec->abs2rel( $File::Find::name, $source );
            my $destination = File::Spec->catfile( $temporary, $relative );
            if ( -d $File::Find::name ) {
                make_path($destination);
            }
            else {
                copy( $File::Find::name, $destination ) or croak "Cannot copy $relative: $!";
            }
            return;
        },
    },
    $source,
);
my $original = getcwd();
chdir $temporary or croak "Cannot enter temporary copy: $!";
for my $command (
    [ $^X,   'Makefile.PL' ],
    [ $make, '-j', '2', 'distcheck' ],
    [ $make, '-j', '2', 'dist' ],
    [ $make, '-j', '2', 'distmeta' ]
    )
{
    open my $pipe, '-|', @{$command} or croak "Cannot start @{$command}: $!";
    my $output  = do { local $/ = undef; <$pipe> };
    my $success = close $pipe;
    ok( $success, "@{$command} succeeds in temporary copy" ) or diag( $output // q{} );
}

# Given generated metadata, when validated, then CPAN meta-spec 2 fields are present.
require CPAN::Meta;
my $metadata = CPAN::Meta->load_file('Math-RiceMath-ArchGeom-v0.1.2/META.json');
require CPAN::Meta::Validator;
my $validator = CPAN::Meta::Validator->new( $metadata->as_struct );
ok( $validator->is_valid, 'generated metadata validates' ) or diag( $validator->errors );
is( $metadata->meta_spec->{version}, 2,                            'metadata uses spec 2' );
is( [ $metadata->authors ], ['Kevin J. Rice <info@ricemath.com>'], 'metadata author' );
is( $metadata->licenses,    [qw(mit apache_2_0)],                  'dual license metadata' );
my $resources = $metadata->resources;
is( $resources->{homepage},
    'https://github.com/ricemath/ricemath-arch-geom/blob/HEAD/docs/perl.md', 'homepage' );
is( $resources->{repository},
    {   type => 'git',
        url  => 'https://github.com/ricemath/ricemath-arch-geom.git',
        web  => 'https://github.com/ricemath/ricemath-arch-geom',
    },
    'repository metadata'
);
is( $resources->{bugtracker}{web},
    'https://github.com/ricemath/ricemath-arch-geom/issues',
    'bug tracker'
);
require Archive::Tar;
my @tarballs = glob 'Math-RiceMath-ArchGeom-v0.1.2.tar.gz';
is( scalar @tarballs, 1, 'one distribution tarball created' );

if (@tarballs) {
    my $archive = Archive::Tar->new( $tarballs[0], 1 );
    for my $name (
        qw(examples/example.pl t/01-smoke.t t/20-docs.t t/21-dist.t Changes LICENSE README.md))
    {
        my @matches = grep {m{\A[^/]+/\Q$name\E\z}xms} $archive->list_files();
        is( scalar @matches, 1, "tarball includes $name" );
    }
}
chdir $original or croak "Cannot restore working directory: $!";
done_testing();
