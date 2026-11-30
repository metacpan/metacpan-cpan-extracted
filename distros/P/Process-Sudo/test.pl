#!/usr/bin/perl
# vim: ts=2 sw=2 ft=perl
eval 'exec perl -x -wS $0 ${1+"$@"}'
  if 0;
use strict;
$|++;
use Test::More;
use lib 't/lib', 'lib';
use List::Util qw(sum min max uniq);
use Nobody::Util;
use lib qw(lib);
our(@VERSION) = qw( 0 1 0 );
BEGIN {
use_ok('Nobody::Util');
system("id");
use_ok("Process::Sudo");
system("id");
}
done_testing();
