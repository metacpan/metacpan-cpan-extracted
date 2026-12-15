use strict;
use warnings;
use Test::More tests => 2;

use_ok('WebService::Kavel');
my $c = WebService::Kavel->new;
isa_ok($c, 'WebService::Kavel');
