#!perl -w

use strict;
use warnings;

BEGIN {
	require Test::More;
	Test::More::plan(skip_all => 'Author test: set AUTHOR_TESTING to run it') unless $ENV{AUTHOR_TESTING};
}

use Test::Needs 'Test::Strict';

Test::Strict->import();
# Named folders, so that the generated stubs in xt/ are not checked
all_perl_files_ok('lib', 't');
warnings_ok('lib/Test/Which.pm');
