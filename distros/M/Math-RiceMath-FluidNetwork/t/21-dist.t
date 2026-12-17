package main;
use strict;
use warnings;
use Test2::V0;
use Carp                         qw(croak);
use Cwd                          qw(getcwd);
use CPAN::Meta                   ();
use CPAN::Meta::Validator        ();
use ExtUtils::Manifest           ();
use File::Copy                   qw(copy);
use File::Path                   qw(make_path);
use File::Spec                   ();
use File::Temp                   qw(tempdir);
use FindBin                      ();
use Math::RiceMath::FluidNetwork ();

plan skip_all => 'repository checkout required' if !-e "$FindBin::Bin/../../.git";

my $make;
for my $directory ( File::Spec->path ) {
    my $candidate = File::Spec->catfile( $directory, 'make' );
    if ( -f $candidate && -x $candidate ) {
        $make = File::Spec->rel2abs($candidate);
        last;
    }
}
plan skip_all => 'make is not available on PATH' if !defined $make;

# Given the dist sources, when packaging runs, then all generated files stay outside the tree.
my $source    = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, File::Spec->updir ) );
my $temporary = tempdir( TMPDIR => 1, CLEANUP => 1 );
my $manifest  = ExtUtils::Manifest::maniread( File::Spec->catfile( $source, 'MANIFEST' ) );
for my $required (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
    ok( exists $manifest->{$required}, "$required is shipped" );
}
for my $file ( sort keys %{$manifest} ) {
    my ( $volume, $directories ) = File::Spec->splitpath($file);
    make_path( File::Spec->catdir( $temporary, $directories ) );
    copy( File::Spec->catfile( $source, $file ), File::Spec->catfile( $temporary, $file ) )
        or croak "copy $file: $!";
}
my $previous = getcwd();
chdir $temporary or croak "chdir temporary dist: $!";
is( system( $^X, 'Makefile.PL' ),        0,  'perl Makefile.PL succeeds' );
is( system( $make, 'distcheck' ),        0,  'make distcheck succeeds' );
is( [ ExtUtils::Manifest::manicheck() ], [], 'manifest has no missing files' );
is( [ ExtUtils::Manifest::filecheck() ], [], 'manifest has no unlisted source files' );
is( system( $make, 'dist' ),             0,  'make dist succeeds' );

# Given generated metadata, when validated, then meta-spec 2 and release fields agree.
is( system( $make, 'distmeta' ), 0, 'make distmeta succeeds' );
my $archive   = 'Math-RiceMath-FluidNetwork-v0.1.2.tar.gz';
my $metadata  = CPAN::Meta->load_file('Math-RiceMath-FluidNetwork-v0.1.2/META.json');
my $data      = $metadata->as_struct;
my $validator = CPAN::Meta::Validator->new($data);
ok( $validator->is_valid, 'META.json validates' );
is( $data->{'meta-spec'}{version}, 2,                                     'meta-spec 2' );
is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author' );
my %licenses = map { $_ => 1 } @{ $data->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual license' );
is( $data->{resources}{homepage},
    'https://github.com/ricemath/ricemath-fluid-network/blob/HEAD/docs/perl.md', 'homepage' );
is( $data->{resources}{repository},
    {   type => 'git',
        url  => 'https://github.com/ricemath/ricemath-fluid-network.git',
        web  => 'https://github.com/ricemath/ricemath-fluid-network',
    },
    'repository'
);
is( $data->{resources}{bugtracker}{web},
    'https://github.com/ricemath/ricemath-fluid-network/issues', 'bugtracker' );
ok( -s $archive, 'dist creates a nonempty tarball' );
chdir $previous or croak "restore working directory: $!";

done_testing;
1;
