use strict;
use warnings;
use Test::More;
use File::Find;
use Module::Metadata;

# The indexer and the META provides are built from what Module::Metadata
# finds in a file. It takes the name of a class that has its attributes on
# the next line for something shorter, which claims a package the dist does
# not own.

my @files;
find({ wanted => sub { push @files, $_ if /\.pm\z/ }, no_chdir => 1 }, 'lib');

foreach my $file (sort @files) {
    my $meta = Module::Metadata->new_from_file($file);
    (my $name = $file) =~ s{\Alib/}{};
    $name =~ s{\.pm\z}{};
    $name =~ s{/}{::}g;
    is_deeply([ $meta->packages_inside ], [$name], "$file declares $name and nothing else");
}

done_testing;
