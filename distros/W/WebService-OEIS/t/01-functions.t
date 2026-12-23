#!/usr/bin/env perl
use strict;
use warnings;

use Test::More;
use Test::Exception;

use_ok 'WebService::OEIS';

throws_ok { oeis() }
    qr/Too few arguments/, 'no args';

# live testing = No
# lives_ok { oeis(40, 1) }
#     'lives through oeis()';

done_testing();
