use strict;
use warnings;

use Test::More tests => 3;

package SENSITIVE;

use Getargs::Long;

sub f { return getargs(@_, { -strict => 0 }, qw(x X)) }

package INSENSITIVE;

use Getargs::Long qw(ignorecase);

sub f { return getargs(@_, { -strict => 0 }, qw(x Y)) }

package OPTION;

use Getargs::Long;

sub f { return getargs(@_, { -strict => 0, -ignorecase => 1 }, qw(x Y)) }

package main;

is_deeply([SENSITIVE::f(-x => 1, -X => 2)], [1, 2], 'case-sensitive by default');
is_deeply([INSENSITIVE::f(-x => 1, -y => 2)], [1, 2], "case-insensitive with 'ignorecase' import");
is_deeply([OPTION::f(-x => 1, -y => 2)], [1, 2], 'case-insensitive with -ignorecase');
