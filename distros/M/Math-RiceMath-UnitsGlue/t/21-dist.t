package main;

use strict;
use warnings;
use Test2::V0;
use Carp           qw(croak);
use Cwd            qw(getcwd);
use File::Copy     qw(copy);
use File::Path     qw(make_path);
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use Archive::Tar;
use CPAN::Meta;
use CPAN::Meta::Validator;
use Math::RiceMath::UnitsGlue ();

plan skip_all => 'repository checkout required'
    if !-f File::Spec->catfile( $Bin, '..', '..', 'perl', 'Makefile.PL' );

my ($make) = grep { -f $_ && -x _ }
    map { File::Spec->catfile( $_, 'make' ) } File::Spec->path;
plan skip_all => 'make is not available' if !$make;
$make = File::Spec->rel2abs($make);
my $root = File::Spec->catdir( $Bin, File::Spec->updir );
open my $fh, '<', File::Spec->catfile( $root, 'MANIFEST' ) or croak "MANIFEST: $!";
chomp( my @manifest = <$fh> );
close $fh or croak "close MANIFEST: $!";
my %listed = map { $_ => 1 } @manifest;

for my $file (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
    ok( $listed{$file}, "$file is shipped" );
}

my $temp = tempdir( CLEANUP => 1, TMPDIR => 1 );
for my $file (@manifest) {
    my $target = File::Spec->catfile( $temp, $file );
    make_path( dirname($target) );
    copy( File::Spec->catfile( $root, $file ), $target ) or croak "copy $file: $!";
}

sub run_command {
    my (@command) = @_;
    open my $pipe, '-|', @command or croak "run $command[0]: $!";
    my @output = <$pipe>;
    close $pipe;
    my $status = $?;
    is( $status, 0, join q{ }, @command );
    diag @output if $status;
    return $status == 0;
}

sub check_metadata {
    my ($prefix)  = @_;
    my $meta      = CPAN::Meta->load_file( File::Spec->catfile( $prefix, 'META.json' ) );
    my $validator = CPAN::Meta::Validator->new( $meta->as_struct );
    ok( $validator->is_valid, 'metadata validates against meta-spec 2' );
    is( $meta->meta_spec->{version}, 2,                                     'meta-spec 2' );
    is( [ $meta->authors ],          ['Kevin J. Rice <info@ricemath.com>'], 'author metadata' );
    my %licenses = map { $_ => 1 } $meta->licenses;
    is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual license metadata' );
    my $web = 'https://github.com/ricemath/ricemath-units-glue';
    is( $meta->resources,
        {   homepage   => "$web/blob/HEAD/docs/perl.md",
            repository => { type => 'git', url => "$web.git", web => $web },
            bugtracker => { web  => "$web/issues" },
        },
        'project resources'
    );
    return;
}

sub test_unpacked {
    my ( $tar, $prefix ) = @_;
    local $ENV{HARNESS_OPTIONS} = 'j2';

    # Given an unpacked tarball outside the checkout, when tested, then replay passes.
    my $unpack = tempdir( CLEANUP => 1, TMPDIR => 1 );
    chdir $unpack                           or croak "chdir unpack directory: $!";
    $tar->extract                           or croak 'extract distribution tarball';
    chdir $prefix                           or croak "chdir unpacked distribution: $!";
    run_command( $^X, 'Makefile.PL' )       or croak 'standalone Makefile.PL failed';
    run_command( $make, '-j', '2', 'test' ) or croak 'standalone make test failed';
    return;
}

my $cwd = getcwd();
chdir $temp or croak "chdir temporary dist: $!";
my $completed = eval {
    run_command( $^X,   'Makefile.PL' ) or croak 'Makefile.PL failed';
    run_command( $make, 'distcheck' )   or croak 'distcheck failed';
    run_command( $make, 'distmeta' )    or croak 'distmeta failed';
    my $prefix = 'Math-RiceMath-UnitsGlue-' . $Math::RiceMath::UnitsGlue::VERSION;
    check_metadata($prefix);
    run_command( $make, 'dist' ) or croak 'dist failed';
    my @archives = glob 'Math-RiceMath-UnitsGlue-*.tar.gz';
    is( scalar @archives, 1,                                       'one distribution tarball' );
    is( $archives[0],     'Math-RiceMath-UnitsGlue-v0.1.1.tar.gz', 'strict tarball name' );
    my $tar = Archive::Tar->new;
    $tar->read( $archives[0], 1 ) or croak 'read distribution tarball';
    my %shipped = map { $_ => 1 } $tar->list_files;

    for my $file (@manifest) {
        ok( $shipped{"$prefix/$file"}, "tarball contains $file" );
    }

    test_unpacked( $tar, $prefix );
    1;
};
my $error = $@;
chdir $cwd or croak "restore working directory: $!";
ok( $completed, 'distribution built entirely outside checkout' );
diag $error if !$completed;

done_testing;

1;
