#!perl -w

use strict;
use warnings;

use Test::DescribeMe qw(author);
use Test::Needs 'Test::Strict';

Test::Strict->import();

# A test that skips at compile time (Test::Needs, Test::DescribeMe) exits
# before "perl -c" prints "syntax OK", which Test::Strict reports as a
# syntax error.  So check "use strict" in every Perl file, but check the
# syntax only of the code that is installed.
{
	local $Test::Strict::TEST_SYNTAX = 0;
	all_perl_files_ok();
}
{
	local $Test::Strict::TEST_STRICT = 0;
	all_perl_files_ok('lib', 'bin');
}
warnings_ok('lib/CGI/Info.pm');
