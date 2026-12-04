#!perl -w

use strict;
use warnings;

use Test::DescribeMe qw(author);
use Test::Needs 'Test::Strict';

Test::Strict->import();
# Shipped code only: t/ files that skip at compile time, and the generated
# stubs in xt/, cannot pass a syntax check
all_perl_files_ok('lib', 'bin');
warnings_ok('lib/Config/Abstraction.pm');
