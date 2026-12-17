package main;
use 5.020;
use strict;
use warnings;
use autodie    qw(open close chdir);
use Carp       ();
use CPAN::Meta ();
use Cwd        qw(abs_path);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Spec ();
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use Test2::V0;
use Archive::Tar ();

skip_all('repository checkout required') if !-e "$Bin/../../.git";

my $make  = 'make';
my @dirs  = File::Spec->path;
my ($exe) = grep { -f $_ && -x _ } map { File::Spec->catfile( $_, $make ) } @dirs;
skip_all('make is not installed; cannot check the distribution') if !$exe;
$exe = abs_path($exe);
my $dist = abs_path("$Bin/..");
my $temp = tempdir( TMPDIR => 1, CLEANUP => 1 );
open my $manifest, '<', "$dist/MANIFEST";
my @listed = <$manifest>;
close $manifest;
chomp @listed;

for my $required (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
    ok( scalar( grep { $_ eq $required } @listed ), "MANIFEST includes $required" );
}
for my $file (@listed) {
    my ( $volume, $dirs ) = File::Spec->splitpath("$temp/$file");
    make_path( File::Spec->catpath( $volume, $dirs, q{} ) );
    copy( "$dist/$file", "$temp/$file" ) or Carp::croak("copy $file: $!");
}

sub run {
    my @command = @_;
    open my $in, '-|', @command;
    my $output  = do { local $/ = undef; <$in> };
    my $success = close $in;
    ok( $success, "@command succeeds" ) or diag $output;
    return $output;
}

# Given a copy outside the tree, when MakeMaker builds it, then the tarball is complete.
chdir $temp;
run( $^X, 'Makefile.PL' );
my $check = run( $exe, 'distcheck' );
unlike( $check, qr/(?:Not[ ]in[ ]MANIFEST|No[ ]such[ ]file)/xms, 'distcheck has no missing files' );
run( $exe, 'dist' );
my @archives = glob '*.tar.gz';
is( \@archives, ['Math-RiceMath-Sections-v0.1.2.tar.gz'], 'versioned distribution tarball' );

if (@archives) {
    my $tar = Archive::Tar->new;
    ok( $tar->read( $archives[0], 1 ), 'tarball can be read' );
    my ($meta_file) = grep {m{/META\.json\z}xms} $tar->list_files;
    my $meta = CPAN::Meta->load_json_string( $tar->get_content($meta_file) );
    ok( $meta, 'META.json validates as CPAN metadata' );
    my $data = $meta->as_struct;
    is( $data->{'meta-spec'}{version}, 2,        'meta-spec 2' );
    is( $data->{version},              'v0.1.2', 'strict metadata version' );
    is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'metadata author' );
    my %licenses = map { $_ => 1 } @{ $data->{license} };
    is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual license metadata' );
    my $url = 'https://github.com/ricemath/ricemath-sections';
    is( $data->{resources},
        {   homepage   => "$url/blob/HEAD/docs/perl.md",
            repository => {
                type => 'git',
                url  => "$url.git",
                web  => $url,
            },
            bugtracker => { web => "$url/issues" },
        },
        'metadata resource links'
    );
    my @files = map { $_->full_path } grep { $_->is_file } $tar->get_files;
    s{\A [^/]+ /}{}xms for @files;
    is( [ sort @files ],
        [ sort @listed, 'META.json', 'META.yml' ],
        'tarball contains the manifest files and generated metadata'
    );

    # Given an unpacked tarball, when tested outside git, then its smoke tests pass.
    my $unpack = tempdir( TMPDIR => 1, CLEANUP => 1 );
    chdir $unpack;
    ok( $tar->extract, 'standalone tarball extracted' );
    chdir 'Math-RiceMath-Sections-v0.1.2';
    local $ENV{RICEMATH_SECTIONS_RESULTS} = undef;
    run( $^X, 'Makefile.PL' );
    run( $exe, '-j', '2', 'test' );

}
chdir $dist;
done_testing;
1;
