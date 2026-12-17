package main;

use 5.020;
use strict;
use warnings;
use Carp qw(croak);

use Test2::V0;
use Archive::Tar;
use Config;
use CPAN::Meta;
use CPAN::Meta::Validator;
use Cwd        qw(getcwd);
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use IPC::Open3 qw(open3);
use Symbol     qw(gensym);
use autodie    qw(open close chdir);

my $make = $Config{make} || 'make';
my ($executable) = grep { -f $_ && -x _ }
    map { File::Spec->catfile( $_, $make ) } File::Spec->path();
$executable = $make if File::Spec->file_name_is_absolute($make) && -x $make;
plan skip_all => 'make is not installed' if !defined $executable;

plan skip_all => 'repository checkout required'
    if !-e File::Spec->catfile( $Bin, qw(.. .. .git) );

my $dist      = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $temporary = tempdir( CLEANUP => 1, TMPDIR => 1 );
my $copy      = File::Spec->catdir( $temporary, 'perl' );

# Given the dist, when packaged, then all writes stay in a temporary copy outside the tree.
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative = File::Spec->abs2rel( $File::Find::name, $dist );
            my $target   = File::Spec->catfile( $copy, $relative );
            if ( -d $File::Find::name ) {
                make_path($target);
            }
            elsif ( -f $File::Find::name ) {
                copy( $File::Find::name, $target ) or croak "Cannot copy $relative: $!";
            }
        },
    },
    $dist
);

sub command {
    my (@args) = @_;
    my $child  = gensym;
    my $pid    = open3( undef, $child, $child, @args );
    my $output = do { local $/ = undef; <$child> };
    close $child;
    waitpid $pid, 0;
    is( $?, 0, "@args succeeds" ) or diag $output;
    return $output;
}

my $original = getcwd();
chdir $copy;
command( $^X, 'Makefile.PL' );
my $check = command( $executable, 'distcheck' );
unlike( $check, qr/(?:Not\ in\ MANIFEST|No\ such\ file)/xms, 'distcheck reports no missing files' );
command( $executable, 'distmeta' );
my $metadata  = CPAN::Meta->load_file('Math-RiceMath-Stability-v0.1.2/META.json');
my $data      = $metadata->as_struct;
my $validator = CPAN::Meta::Validator->new($data);
ok( $validator->is_valid, 'META.json validates against meta-spec 2' )
    or diag join q{; }, $validator->errors;
is( $data->{'meta-spec'}{version}, 2,                                     'metadata version 2' );
is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author' );
my %licenses = map { $_ => 1 } @{ $data->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual license' );

is( $data->{resources},
    {   homepage   => 'https://github.com/ricemath/ricemath-stability/blob/HEAD/docs/perl.md',
        repository => {
            type => 'git',
            url  => 'https://github.com/ricemath/ricemath-stability.git',
            web  => 'https://github.com/ricemath/ricemath-stability',
        },
        bugtracker => { web => 'https://github.com/ricemath/ricemath-stability/issues' },
    },
    'project resources'
);
command( $executable, 'dist' );

# Given the tarball, when read, then it includes the checked example and both tests.
my @archives = glob 'Math-RiceMath-Stability-v0.1.2.tar.gz';
is( scalar @archives, 1, 'one distribution tarball was built' );
my $archive = Archive::Tar->new;
ok( $archive->read( $archives[0], 1 ), 'distribution tarball can be read' );
my @files = $archive->list_files;
for my $required (
    qw(Changes LICENSE README.md examples/example.pl t/01-smoke.t t/20-docs.t t/21-dist.t))
{
    ok( scalar( grep {m{ /\Q$required\E\z }xms} @files ), "$required is in the tarball" );
}
chdir $original;

done_testing;

1;
