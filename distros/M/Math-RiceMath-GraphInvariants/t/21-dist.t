package main;
use strict;
use warnings;

BEGIN {
    if ( eval { require Test2::V0; 1; } ) {
        Test2::V0->import;
    }
    else { require Test::More; Test::More::plan( skip_all => 'Test2::V0 is not installed' ); }
}
use Carp qw(croak);
use Config;
use Cwd        qw(getcwd);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Spec;
use File::Temp            qw(tempdir);
use FindBin               qw($RealBin);
use Archive::Tar          ();
use CPAN::Meta::Validator ();
use JSON::PP              qw(decode_json);

plan skip_all => 'repository checkout required'
    if !-f File::Spec->catfile( 'perl', 'Makefile.PL' );

my $make      = $Config{make} || 'make';
my $available = grep { -x File::Spec->catfile( $_, $make ) } File::Spec->path;
plan skip_all => "make is missing ($make)" if !$available;

my $dist = File::Spec->catdir( $RealBin, '..' );
open my $manifest, '<', "$dist/MANIFEST" or croak "Cannot read MANIFEST: $!";
my @files = <$manifest>;
chomp @files;
close $manifest or croak "Cannot close MANIFEST: $!";

# Given the distribution, when packaged, then the example and its checks are shipped.
for my $required (
    qw(examples/example.pl t/20-docs.t t/21-dist.t Changes LICENSE README.md
    t/fixtures/exact.tsv t/fixtures/values.tsv t/fixtures/values_f32.tsv)
    )
{
    ok( scalar( grep { $_ eq $required } @files ), "MANIFEST ships $required" );
}

# Given a temporary copy outside the checkout, when built, then distcheck and dist work.
my $temp = tempdir( 'graphinv-dist-XXXXXXXX', TMPDIR => 1, CLEANUP => 1 );
for my $file (@files) {
    my ( $volume, $dirs ) = File::Spec->splitpath($file);
    make_path( File::Spec->catdir( $temp, $dirs ) );
    copy( "$dist/$file", "$temp/$file" ) or croak "Cannot copy $file: $!";
}
my $original = getcwd();
chdir $temp or croak "Cannot enter temporary dist: $!";
for my $command (
    [ $^X,   'Makefile.PL' ],
    [ $make, 'distcheck' ],
    [ $make, 'distmeta' ],
    [ $make, 'dist' ]
    )
{
    open my $pipe, '-|', @{$command} or croak "Cannot run @{$command}: $!";
    my @output  = <$pipe>;
    my $success = close $pipe;
    ok( $success, "@{$command} succeeds" ) or diag @output;
    unlike(
        join( q{}, @output ),
        qr/Not\ in\ MANIFEST|No\ such\ file|not\ found/xms,
        "@{$command} reports no missing files"
    );
}
my @archives = glob 'Math-RiceMath-GraphInvariants-*.tar.gz';
is( \@archives, ['Math-RiceMath-GraphInvariants-v0.1.1.tar.gz'], 'strict-version tarball built' );
if (@archives) {
    my $archive = Archive::Tar->new( $archives[0], 1 );
    ok( $archive, 'tarball can be read' );
    my @members = $archive->list_files;

    # Given generated metadata, when validated, then spec 2 and all resources agree.
    my ($meta_file) = grep {m{/META[.]json\z}xms} @members;
    ok( defined $meta_file, 'tarball includes META.json' );
    my $meta      = decode_json( $archive->get_content($meta_file) );
    my $validator = CPAN::Meta::Validator->new($meta);
    ok( $validator->is_valid, 'META.json validates' ) or diag $validator->errors;
    is( $meta->{'meta-spec'}{version}, 2,        'metadata uses spec 2' );
    is( $meta->{version},              'v0.1.1', 'metadata uses strict version' );
    is( $meta->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'metadata author' );
    my %licenses = map { $_ => 1 } @{ $meta->{license} };
    is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'metadata licences' );
    my $repo = 'https://github.com/ricemath/ricemath-graph-invariants';
    is( $meta->{resources},
        {   homepage   => "$repo/blob/HEAD/docs/perl.md",
            repository => { type => 'git', url => "$repo.git", web => $repo },
            bugtracker => { web  => "$repo/issues" },
        },
        'metadata resources'
    );

    for my $file (@files) {
        ok( scalar( grep {m{ /\Q$file\E\z }xms} @members ), "tarball contains $file" );
    }
}
chdir $original or croak "Cannot restore working directory: $!";
done_testing();
1;
