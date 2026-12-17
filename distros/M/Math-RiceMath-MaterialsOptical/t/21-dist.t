package main;
use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use Archive::Tar;
use JSON::PP qw(decode_json);
use CPAN::Meta::Validator;
use Cwd            qw(abs_path getcwd);
use File::Copy     qw(copy);
use File::Path     qw(make_path);
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin;
use lib File::Spec->catdir( $FindBin::Bin, File::Spec->updir, 'lib' );
use Math::RiceMath::MaterialsOptical;

my ($make) = grep { -f $_ && -x $_ }
    map { File::Spec->rel2abs( File::Spec->catfile( $_, 'make' ) ) } File::Spec->path;
plan skip_all => 'make is not installed' if !defined $make;

my $checkout = -e File::Spec->catfile( $FindBin::Bin, ( File::Spec->updir ) x 2, '.git' );
plan skip_all => 'repository checkout required' if !$checkout;

# Given the dist, when built in a temporary copy, then the checkout gets no build files.
my $root = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );
my $temp = tempdir( 'materials-optical-dist-XXXXXXXX', TMPDIR => 1, CLEANUP => 1 );
open my $manifest, '<', File::Spec->catfile( $root, 'MANIFEST' ) or croak "MANIFEST: $!";
my @files = <$manifest>;
close $manifest or croak "MANIFEST: $!";
for my $file (@files) {
    chomp $file;
    my $dest = File::Spec->catfile( $temp, $file );
    make_path( dirname($dest) );
    copy( File::Spec->catfile( $root, $file ), $dest ) or croak "copy $file: $!";
}
ok( -f File::Spec->catfile( $temp, 'examples', 'example.pl' ), 'example is packaged' );
my $library = abs_path( Math::RiceMath::MaterialsOptical::FFI::library_path() );
my $cwd     = getcwd();
chdir $temp or croak "chdir: $!";

sub run_checked {
    my (@command) = @_;
    open my $child, '-|', @command or croak "@command: $!";
    my @output  = <$child>;
    my $success = close $child;
    ok( $success, "@command succeeds" ) or diag @output;
    return join q{}, @output;
}

# Bound the complete packaging check to less than one minute.
local $SIG{ALRM} = sub { croak 'distribution check exceeded 50 seconds' };
alarm 50;
run_checked( $^X, 'Makefile.PL' );
my $check = run_checked( $make, 'distcheck' );
unlike( $check, qr/(?:Not[ ]in[ ]MANIFEST|No[ ]such[ ]file)/smx, 'distcheck has no missing files' );
run_checked( $make, 'dist' );
my @archives = glob 'Math-RiceMath-MaterialsOptical-*.tar.gz';
is( \@archives, ['Math-RiceMath-MaterialsOptical-v0.1.2.tar.gz'], 'strict archive version' );

if (@archives) {
    my $archive = Archive::Tar->new( $archives[0], 1 );
    my @members = $archive->list_files;
    my $json    = $archive->get_content('Math-RiceMath-MaterialsOptical-v0.1.2/META.json');
    ok( defined $json, 'JSON metadata is packaged' );
    my $data      = decode_json($json);
    my $validator = CPAN::Meta::Validator->new($data);
    ok( $validator->is_valid, 'metadata validates' ) or diag $validator->errors;
    is( $data->{'meta-spec'}{version}, 2, 'meta-spec version 2' );
    is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author metadata' );
    my %licenses = map { $_ => 1 } @{ $data->{license} };
    is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual license metadata' );
    my $base = 'https://github.com/ricemath/ricemath-materials-optical';
    is( $data->{resources},
        {   homepage   => "$base/blob/HEAD/docs/perl.md",
            repository => { type => 'git', url => "$base.git", web => $base },
            bugtracker => { web  => "$base/issues" },
        },
        'resource metadata'
    );

    for my $file (@files) {
        ok( scalar( grep {m{\A[^/]+/\Q$file\E\z}smx} @members ), "tarball contains $file" );
    }

    # Given an unpacked archive outside git, when tested, then standalone tests pass.
    my $unpack = tempdir( 'materials-optical-unpack-XXXXXXXX', TMPDIR => 1, CLEANUP => 1 );
    chdir $unpack                                 or croak "chdir unpack: $!";
    $archive->extract                             or croak 'extract tarball';
    chdir 'Math-RiceMath-MaterialsOptical-v0.1.2' or croak "chdir dist: $!";
    local $ENV{RICEMATH_MATOPTICAL_LIB}            = $library;
    local $ENV{RICEMATH_MATERIALS_OPTICAL_RESULTS} = undef;
    run_checked( $^X,   'Makefile.PL' );
    run_checked( $make, 'test' );
}
alarm 0;
chdir $cwd or croak "restore directory: $!";
done_testing;
1;
