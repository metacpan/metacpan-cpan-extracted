#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;

use Carp       qw(croak);
use Cwd        qw(abs_path getcwd);
use English    qw(-no_match_vars);
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);

require Test2::V0;
Test2::V0->import();
plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catdir( $Bin, '..', '..', '.git' );

my ($make) = grep { -f $_ && -x _ }
    map { File::Spec->catfile( $_, 'make' ) } File::Spec->path();
plan( skip_all => 'make is not installed; distribution checks need make' ) if !$make;
$make = abs_path($make);

# Given the distribution, when built in a temporary copy, then no build file enters the tree.
my $dist = abs_path( File::Spec->catdir( $Bin, '..' ) );
my $temp = tempdir( 'ricemath-perl-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $source = $File::Find::name;
            my $target = File::Spec->catfile( $temp, File::Spec->abs2rel( $source, $dist ) );
            if ( -d $source ) {
                make_path($target);
            }
            elsif ( -f $source ) {
                copy( $source, $target ) or croak "Cannot copy $source: $OS_ERROR";
            }
        },
    },
    $dist
);

sub run {
    my (@command) = @_;
    open my $child, '-|', @command or croak "Cannot run $command[0]: $OS_ERROR";
    my @output  = <$child>;
    my $success = close $child;
    ok( $success, join q{ }, @command ) or diag(@output);
    return;
}

my $original = getcwd();
chdir $temp or croak "Cannot enter temporary copy: $OS_ERROR";
require ExtUtils::Manifest;
my $manifest = ExtUtils::Manifest::maniread();
for my $file (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
    ok( exists $manifest->{$file}, "Distribution includes $file" );
}
is( [ ExtUtils::Manifest::manicheck() ], [], 'MANIFEST has no missing files' );
is( [ ExtUtils::Manifest::filecheck() ], [], 'MANIFEST has no unlisted files' );
run( $EXECUTABLE_NAME, 'Makefile.PL' );
run( $make,            'distcheck' );
run( $make,            'distmeta' );

# Given distribution metadata, when validated, then meta-spec 2 and release resources agree.
require CPAN::Meta;
require CPAN::Meta::Validator;
my $meta      = CPAN::Meta->load_file('Math-RiceMath-PlatesShells-v0.1.2/META.json')->as_struct;
my $validator = CPAN::Meta::Validator->new($meta);
ok( $validator->is_valid(), 'META.json validates' ) or diag( $validator->errors() );
is( $meta->{'meta-spec'}{version}, 2, 'Metadata uses meta-spec 2' );
is( $meta->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'Metadata author' );
my %licenses = map { $_ => 1 } @{ $meta->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'Metadata licenses' );
my $project = 'https://github.com/ricemath/ricemath-plates-shells';
is( $meta->{resources},
    {   homepage   => "$project/blob/HEAD/docs/perl.md",
        repository => { type => 'git', url => "$project.git", web => $project },
        bugtracker => { web  => "$project/issues" },
    },
    'Metadata resources'
);
run( $make, 'dist' );
my @archives = glob 'Math-RiceMath-PlatesShells-v0.1.2.tar.gz';
is( scalar @archives, 1, 'One distribution tarball was made' );

for my $archive (@archives) {
    ok( -s $archive, 'Distribution tarball is nonempty' );
}
chdir $original or croak "Cannot restore working directory: $OS_ERROR";

done_testing();
