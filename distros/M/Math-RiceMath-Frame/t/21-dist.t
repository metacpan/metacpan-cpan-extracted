package main;
use 5.020;
use strict;
use warnings;
use Carp       qw(croak);
use autodie    qw(open close);
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use Test2::V0;
use Archive::Tar;
use CPAN::Meta;
use CPAN::Meta::Validator;

plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' );

# Given a copy of the distribution outside the tree, when it is built, then distcheck and dist work.
my @found = grep { -x File::Spec->catfile( $_, q{make} ) } File::Spec->path;
skip_all(q{make is not installed}) if !@found;
my $src = File::Spec->catdir( $Bin, '..' );
my $tmp = tempdir( CLEANUP => 1 );
my $dir = File::Spec->catdir( $tmp, 'perl' );
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $rel = File::Spec->abs2rel( $File::Find::name, $src );
            my $to  = File::Spec->catfile( $dir, $rel );
            if ( -d $File::Find::name ) { make_path($to) }
            else { copy( $File::Find::name, $to ) or croak "copy failed: $!" }
            return;
        },
    },
    $src
);

sub run_in {
    my (@command) = @_;
    my $pid = fork;
    croak 'fork failed' if !defined $pid;
    if ( !$pid ) {
        chdir $dir or exit 126;
        open STDOUT, '>', File::Spec->devnull;
        open STDERR, '>', File::Spec->devnull;
        exec @command or exit 127;
    }
    waitpid $pid, 0;
    return $?;
}
is( run_in( $^X, 'Makefile.PL' ), 0, 'perl Makefile.PL works' );
is( run_in(qw(make distcheck)),   0, 'make distcheck works' );
is( run_in(qw(make dist)),        0, 'make dist works' );
is( run_in(qw(make distmeta)),    0, 'make distmeta works' );

# Given generated metadata, when validated, then meta-spec 2 and release resources agree.
my $meta = CPAN::Meta->load_file(
    File::Spec->catfile( $dir, 'Math-RiceMath-Frame-v0.1.2', 'META.json' ) );
my $data      = $meta->as_struct;
my $validator = CPAN::Meta::Validator->new($data);
ok( $validator->is_valid, 'CPAN metadata validates' );
is( $data->{'meta-spec'}{version}, 2,                                     'meta-spec 2' );
is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author' );

# MakeMaker appends META_MERGE licenses to LICENSE. Check the license set.
my %licenses = map { ( $_ => 1 ) } @{ $data->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual license' );
is( $data->{resources},
    {   homepage   => 'https://github.com/ricemath/ricemath-frame/blob/HEAD/docs/perl.md',
        repository => {
            type => 'git',
            url  => 'https://github.com/ricemath/ricemath-frame.git',
            web  => 'https://github.com/ricemath/ricemath-frame'
        },
        bugtracker => { web => 'https://github.com/ricemath/ricemath-frame/issues' },
    },
    'release resources'
);
my @tar = glob File::Spec->catfile( $dir, '*.tar.gz' );
is( scalar @tar, 1, 'make dist made one tarball' );
ok( -f File::Spec->catfile( $dir, 'Math-RiceMath-Frame-v0.1.2.tar.gz' ),
    'strict version tarball name' );

# Given an unpacked tarball, when it runs outside the checkout, then its tests pass.
# Retain supplied native results to also exercise replay without repository-only probes.
{
    my $tarball = Archive::Tar->new( $tar[0] );
    my $cwd     = File::Spec->rel2abs( File::Spec->curdir );
    chdir $tmp or croak "cannot enter temporary directory: $!";
    ok( $tarball->extract, 'tarball extracts outside the checkout' );
    chdir $cwd or croak "cannot restore directory: $!";
    $dir = File::Spec->catdir( $tmp, 'Math-RiceMath-Frame-v0.1.2' );
    is( run_in( $^X, 'Makefile.PL' ), 0, 'standalone configuration works' );
    is( run_in(qw(make test)),        0, 'standalone tests pass with supplied native inputs' );
}
done_testing;

1;
