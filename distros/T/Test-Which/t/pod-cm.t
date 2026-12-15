#!/usr/bin/perl -w

use strict;
use warnings;

BEGIN {
	require Test::More;
	Test::More::plan(skip_all => 'Author test: set AUTHOR_TESTING to run it') unless $ENV{AUTHOR_TESTING};
}

use Test::Needs 'Test::Pod::Spelling::CommonMistakes';

Test::Pod::Spelling::CommonMistakes->import();
all_pod_files_ok();
