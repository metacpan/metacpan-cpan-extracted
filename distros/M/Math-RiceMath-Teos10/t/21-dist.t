package main;

use 5.020;
use strict;
use warnings;
use Carp         qw(croak);
use Cwd          qw(getcwd);
use File::Copy   qw(copy);
use File::Find   qw(find);
use File::Path   qw(make_path);
use File::Spec   ();
use File::Temp   qw(tempdir);
use FindBin      qw($Bin);
use Archive::Tar ();
require Test2::V0;
Test2::V0->import;

plan( skip_all => q{repository checkout required} ) if !-e "$Bin/../../.git";

my ($make) = grep { -f $_ && -x $_ }
    map { File::Spec->catfile( $_, q{make} ) } File::Spec->path;
plan( skip_all => q{make is not installed} ) if !defined $make;

# Given the distribution, when built in a temporary copy, then no products enter the checkout.
my $source = "$Bin/..";
my $temp   = tempdir( CLEANUP => 1 );
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if $File::Find::name =~ /[.]tdy\z/xms;
            my $relative = substr $File::Find::name, length($source);
            my $target   = "$temp$relative";
            if ( -d $File::Find::name ) {
                make_path($target);
            }
            elsif ( -f $File::Find::name ) {
                copy( $File::Find::name, $target ) or croak "Cannot copy $relative: $!";
            }
            return;
        },
    },
    $source,
);
my $cwd = getcwd();
chdir $temp or croak "Cannot enter temporary directory: $!";
is( system( $^X,   q{Makefile.PL} ), 0, q{perl Makefile.PL succeeds} );
is( system( $make, q{distcheck} ),   0, q{make distcheck succeeds} );
require ExtUtils::Manifest;
is( [ ExtUtils::Manifest::manicheck() ], [], q{no missing MANIFEST entries} );
is( [ ExtUtils::Manifest::filecheck() ], [], q{no unlisted distribution files} );
is( system( $make, q{dist} ),            0,  q{make dist succeeds} );

# Given the tarball, when inspected, then it contains the checked example and both tests.
my @archives = glob q{*.tar.gz};
is( \@archives, [q{Math-RiceMath-Teos10-v0.1.2.tar.gz}], q{one distribution tarball} );
if (@archives) {
    my $archive = Archive::Tar->new( $archives[0], 1 );
    ok( $archive, q{tarball is readable} );
    my @members = $archive->list_files;
    for my $path (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
        ok( scalar( grep {m{ / \Q$path\E \z }xms} @members ), "tarball contains $path" );
    }
}
chdir $cwd or croak "Cannot restore working directory: $!";
done_testing();
1;
