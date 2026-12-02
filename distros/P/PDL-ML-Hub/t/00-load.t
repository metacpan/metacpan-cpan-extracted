use strict;
use warnings;
use Test::More;
use_ok('PDL::ML::Hub');
my $obj = PDL::ML::Hub->new;
isa_ok($obj, 'PDL::ML::Hub');
done_testing;
