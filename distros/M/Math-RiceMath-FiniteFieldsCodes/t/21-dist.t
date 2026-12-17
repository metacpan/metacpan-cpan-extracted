package main;

use strict;
use warnings;
use Carp qw(croak);
use Config;
use Cwd        qw(getcwd);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
require Test2::V0;
use CPAN::Meta            ();
use CPAN::Meta::Validator ();

Test2::V0::plan( skip_all => 'repository checkout required' )
    if !-f File::Spec->catfile( 'perl', 'Makefile.PL' );

my $make       = $Config{make} || 'make';
my @candidates = map { File::Spec->catfile( $_, $make ) } File::Spec->path;
Test2::V0::skip_all('make is missing; distribution checks require make')
    if !-x $make && !grep { -x $_ && !-d $_ } @candidates;
my $dist = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
open my $manifest, '<', File::Spec->catfile( $dist, 'MANIFEST' )
    or croak "Cannot open MANIFEST: $!";
my @entries = <$manifest>;
close $manifest or croak "Cannot close MANIFEST: $!";
chomp @entries;

for my $required (
    'examples/example.pl', 't/20-docs.t', 't/21-dist.t', 'Changes',
    'LICENSE',             'README.md',   't/fixtures/values.tsv'
    )
{
    Test2::V0::ok( scalar( grep { $_ eq $required } @entries ), "MANIFEST includes $required" );
}
my $temporary = tempdir( CLEANUP => 1, TMPDIR => 1 );
for my $entry (@entries) {
    my ( $volume, $directory, undef ) = File::Spec->splitpath($entry);
    make_path( File::Spec->catpath( $volume, File::Spec->catdir( $temporary, $directory ), q{} ) );
    copy( File::Spec->catfile( $dist, $entry ), File::Spec->catfile( $temporary, $entry ) )
        or croak "Cannot copy $entry: $!";
}
my $original = getcwd();
chdir $temporary or croak "Cannot enter temporary distribution: $!";
for my $command ( [ $^X, 'Makefile.PL' ], [ $make, 'distcheck' ], [ $make, 'distmeta' ], ) {
    open my $run, '-|', @{$command} or croak "Cannot run @{$command}: $!";
    my $output  = do { local $/ = undef; <$run> };
    my $success = close $run;
    Test2::V0::ok( $success, "@{$command} succeeds in temporary copy" );
    Test2::V0::diag($output) if !$success;
}
my $metadata = CPAN::Meta->load_file(
    File::Spec->catfile( 'Math-RiceMath-FiniteFieldsCodes-v0.1.2', 'META.json' ) );
my $meta      = $metadata->as_struct;
my $validator = CPAN::Meta::Validator->new($meta);
Test2::V0::ok( $validator->is_valid, 'META.json validates against its declared spec' );
Test2::V0::is( $meta->{'meta-spec'}{version}, 2,                       'Metadata uses spec 2' );
Test2::V0::is( $meta->{author}, ['Kevin J. Rice <info@ricemath.com>'], 'Metadata author' );

# MakeMaker merges the primary LICENSE with the META_MERGE license list.
my %licenses = map { $_ => 1 } @{ $meta->{license} };
Test2::V0::is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'Metadata licenses' );
my $project = 'https://github.com/ricemath/ricemath-finite-fields-codes';
Test2::V0::is(
    $meta->{resources},
    {   homepage   => "$project/blob/HEAD/docs/perl.md",
        repository => { type => 'git', url => "$project.git", web => $project },
        bugtracker => { web  => "$project/issues" },
    },
    'Metadata resources'
);
Test2::V0::is( system( $make, 'dist' ), 0, 'make dist succeeds in temporary copy' );
my @archives = glob '*.tar.gz';
Test2::V0::is(
    \@archives,
    ['Math-RiceMath-FiniteFieldsCodes-v0.1.2.tar.gz'],
    'Strict version names the distribution tarball'
);
Test2::V0::is( scalar @archives, 1, 'One distribution tarball was built' );
Test2::V0::ok( -s $archives[0], 'Distribution tarball is nonempty' ) if @archives;
chdir $original or croak "Cannot restore working directory: $!";
Test2::V0::done_testing();

1;
