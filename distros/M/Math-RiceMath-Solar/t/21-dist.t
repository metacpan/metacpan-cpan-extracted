package main;

use 5.020;
use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use Cwd  qw(getcwd);
use CPAN::Meta;
use CPAN::Meta::Validator;
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);

BEGIN {
    plan( skip_all => 'repository checkout required' ) if !-e "$Bin/../../.git";
}
use ExtUtils::Manifest qw(fullcheck maniread);

my ($make) = grep { -f $_ && -x $_ }
    map { File::Spec->catfile( $_, 'make' ) } File::Spec->path;
plan skip_all => 'make is missing; cannot check distribution' if !defined $make;
$make = File::Spec->rel2abs($make);
my $temporary = tempdir( CLEANUP => 1, TMPDIR => 1 );
my $source    = File::Spec->rel2abs("$Bin/..");
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $path        = $File::Find::name;
            my $relative    = File::Spec->abs2rel( $path, $source );
            my $destination = File::Spec->catfile( $temporary, $relative );
            if    ( -d $path ) { make_path($destination); }
            elsif ( -f $path ) { copy( $path, $destination ) or croak "Cannot copy $path: $!"; }
            return;
        },
    },
    $source,
);

# Given an isolated copy, when MakeMaker builds a dist, then it has a complete manifest and tarball.
my $original = getcwd();
my $success  = eval {
    chdir $temporary or croak "Cannot enter temporary copy: $!";
    my $manifest = maniread();
    for my $file (qw(examples/example.pl t/20-docs.t t/21-dist.t t/01-smoke.t)) {
        ok( exists $manifest->{$file} && -f $file, "distribution includes $file" );
    }
    my ( $missing, $extra ) = fullcheck();
    is( $missing, [], 'no missing distribution files' );
    is( $extra,   [], 'no unlisted distribution files' );
    local $ENV{MAKEFLAGS} = '-j2';
    is( system( $^X, 'Makefile.PL' ), 0, 'perl Makefile.PL succeeds' );
    is( system( 'nice', '-n', '10', $make, '-j', '2', 'distcheck' ), 0, 'make distcheck succeeds' );
    is( system( 'nice', '-n', '10', $make, '-j', '2', 'distmeta' ),  0, 'make distmeta succeeds' );
    my $metadata = CPAN::Meta->load_file('Math-RiceMath-Solar-v0.1.2/META.json');
    my $data     = $metadata->as_struct;
    ok( CPAN::Meta::Validator->new($data)->is_valid, 'generated CPAN metadata validates' );
    is( $data->{'meta-spec'}{version}, 2,        'meta-spec 2' );
    is( $data->{version},              'v0.1.2', 'strict distribution version' );
    is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author metadata' );
    my %licenses = map { $_ => 1 } @{ $data->{license} };
    is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual licence metadata' );
    my $repository = 'https://github.com/ricemath/ricemath-solar';
    is( $data->{resources},
        {   homepage   => "$repository/blob/HEAD/docs/perl.md",
            repository => { type => 'git', url => "$repository.git", web => $repository },
            bugtracker => { web  => "$repository/issues" },
        },
        'homepage, repository and bugtracker metadata'
    );
    is( system( 'nice', '-n', '10', $make, '-j', '2', 'dist' ), 0, 'make dist succeeds' );
    my @archives = glob 'Math-RiceMath-Solar-v0.1.2.tar.gz';
    is( \@archives,
        [q{Math-RiceMath-Solar-v0.1.2.tar.gz}],
        q{tarball is Math-RiceMath-Solar-v0.1.2.tar.gz}
    );
    ok( @archives && -s $archives[0], 'distribution tarball is not empty' );
    1;
};
my $error = $@;
chdir $original or croak "Cannot restore working directory: $!";
croak $error if !$success;
done_testing;
1;
