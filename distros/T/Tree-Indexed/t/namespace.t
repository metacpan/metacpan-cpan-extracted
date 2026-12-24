use strict;
use warnings;
use Test::More;
use File::Find;

# Every module of this distribution lives below Tree::Indexed. A file from an
# older version, left in lib/, would be installed too and hide a module of
# another distribution.
my @modules;
find({ no_chdir => 1, wanted => sub { push @modules, $_ if /\.pm\z/ } }, 'lib');

ok(@modules, 'modules found');
like($_, qr{\Alib/Tree/Indexed(?:/|\.pm\z)}, "$_ is below Tree::Indexed") for sort @modules;

done_testing;
