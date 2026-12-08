#!perl -w

use strict;
use warnings;

use Test::DescribeMe qw(author);
use Test::Needs 'Test::Strict';

Test::Strict->import();
# Syntax and "use strict" are checked by t/strict.t
all_cover_ok(80);	# at least 80% coverage
