package main;

use 5.020;
use strict;
use warnings;

use Test2::V0;
use Carp qw(croak);
use Config;
use CPAN::Meta::Validator;
use JSON::PP       qw(decode_json);
use Cwd            qw(abs_path getcwd);
use File::Basename qw(dirname);
use File::Copy     qw(copy);
use File::Find     qw(find);
use File::Spec;
use File::Temp         qw(tempdir);
use ExtUtils::Manifest qw(manicheck filecheck);
use Text::ParseWords   qw(shellwords);

my $root = abs_path( File::Spec->catdir( dirname(__FILE__), '..', '..' ) );
plan skip_all => 'repository checkout required'
    if !-f File::Spec->catfile( $root, 'perl', 'Makefile.PL' );

my @make      = shellwords( $Config{make} // 'make' );
my $available = scalar grep { -x File::Spec->catfile( $_, $make[0] ) } File::Spec->path;
plan skip_all => 'make is not available' if !$available;

my $source    = abs_path( File::Spec->catdir( dirname(__FILE__), '..' ) );
my $temporary = tempdir( TMPDIR => 1, CLEANUP => 1 );
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative = File::Spec->abs2rel( $File::Find::name, $source );
            return if $relative eq File::Spec->curdir;
            my $target = File::Spec->catfile( $temporary, $relative );
            if ( -d $File::Find::name ) {
                mkdir $target or croak "Cannot create $target: $!";
            }
            else {
                copy( $File::Find::name, $target ) or croak "Cannot copy $relative: $!";
            }
        },
    },
    $source
);
my $original = getcwd;
chdir $temporary or croak "Cannot enter temporary distribution: $!";
is( [ manicheck() ],              [], 'all manifest entries exist in the copy' );
is( [ filecheck() ],              [], 'all copied files are in the manifest' );
is( system( $^X, 'Makefile.PL' ), 0,  'temporary distribution configures' );
is( system( @make, 'distcheck' ), 0,  'temporary distribution passes distcheck' );
is( system( @make, 'distmeta' ),  0,  'temporary distribution builds metadata' );
my $release       = 'Math-RiceMath-Algebras-v0.1.2';
my $metadata_path = File::Spec->catfile( $release, 'META.json' );
open my $metadata, '<:raw', $metadata_path or croak "Cannot read $metadata_path: $!";
my $data = do { local $/ = undef; decode_json(<$metadata>) };
close $metadata or croak "Cannot close $metadata_path: $!";
my $validator = CPAN::Meta::Validator->new($data);
ok( $validator->is_valid, 'release metadata validates against meta-spec 2' );
is( $data->{'meta-spec'}{version}, 2,                       'metadata uses spec 2' );
is( $data->{author}, ['Kevin J. Rice <info@ricemath.com>'], 'metadata names the author' );
my %licenses = map { $_ => 1 } @{ $data->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'metadata lists both licenses' );
is( $data->{resources},
    {   homepage   => 'https://github.com/ricemath/ricemath-algebras/blob/HEAD/docs/perl.md',
        repository => {
            type => 'git',
            url  => 'https://github.com/ricemath/ricemath-algebras.git',
            web  => 'https://github.com/ricemath/ricemath-algebras',
        },
        bugtracker => { web => 'https://github.com/ricemath/ricemath-algebras/issues' },
    },
    'metadata contains the public resources'
);
is( system( @make, 'dist' ), 0, 'temporary distribution builds a tarball' );
my @archives = glob '*.tar.gz';
is( \@archives, ['Math-RiceMath-Algebras-v0.1.2.tar.gz'], 'versioned tarball was created' );
ok( -s $archives[0], 'distribution tarball is nonempty' ) if @archives;
chdir $original or croak "Cannot return to test directory: $!";

done_testing;

1;
