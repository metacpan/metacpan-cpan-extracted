use strict;
use warnings;

use File::Find;
use FindBin;
use Perl::Tidy;
use Test2::V0;

my $root = "$FindBin::Bin/../..";
my @files;
find( sub { push @files, $File::Find::name if /\.(?:pm|t|pl)\z/ }, map { "$root/$_" } qw(lib t xt examples) );
push @files, "$root/Makefile.PL";

for my $file ( sort @files ) {
    my $tidied;
    my $error = Perl::Tidy::perltidy(
        source      => $file,
        destination => \$tidied,
        perltidyrc  => "$root/.perltidyrc",
        argv        => q{},
    );
    open my $fh, '<', $file or die "Cannot read $file: $!";
    my $original = do { local $/; <$fh> };
    ok( !$error && $tidied eq $original, "$file is tidy" ) or diag 'run: perltidy -b -bext=/ ' . $file;
}

done_testing;
