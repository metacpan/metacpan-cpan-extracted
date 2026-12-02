use strict;
use warnings;
use Test::More;
use_ok('PDL::ML::Serve');
my $obj = PDL::ML::Serve->new;
isa_ok($obj, 'PDL::ML::Serve');
done_testing;
