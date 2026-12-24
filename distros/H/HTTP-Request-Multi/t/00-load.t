#!perl
use strict;
use warnings;
use Test::More;

use_ok("HTTP::Request::Multi");
diag("Testing HTTP::Request::Multi $HTTP::Request::Multi::VERSION, Perl $], $^X");

done_testing;
