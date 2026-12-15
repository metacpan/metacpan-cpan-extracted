#!/usr/bin/env perl

use strict;
use warnings;

BEGIN {
	require Test::More;
	Test::More::plan(skip_all => 'Author test: set AUTHOR_TESTING to run it') unless $ENV{AUTHOR_TESTING};
}

use Test::Most;
use Test::Needs 'Test::EOL';

Test::EOL->import();
all_perl_files_ok({ trailing_whitespace => 1 });
