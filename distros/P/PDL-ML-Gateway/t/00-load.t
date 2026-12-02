use strict;
use warnings;
use Test::More;
use_ok('PDL::ML::Gateway');
my $obj = PDL::ML::Gateway->new;
isa_ok($obj, 'PDL::ML::Gateway');
done_testing;
