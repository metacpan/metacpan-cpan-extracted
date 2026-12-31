use strict;
use warnings;

use Test::More;

use FindBin qw ($Bin);
use lib "$Bin/lib";

use DemoHook;

is_deeply ('DemoHook'->run (qw (compile -Ia --name x -DB=1 f.F90 -Ic -- -Dkept)),
           [{I => [qw (-Ia -Ic)], D => ['-DB=1'], method => 'compile', name => 'x', help => undef}, 'f.F90', '-Dkept'],
           'before hook, arguments after -- are left alone');

is_deeply ('DemoHook'->run ('compile'), [{I => [], D => [], method => 'compile', name => 'bob', help => undef}], 'no -I, no -D');

ok (! eval { 'DemoHook'->run (qw (compile 1 2 3)); 1 }, 'after hook dies');
is ($@, "Too many files\n", 'after hook message');

ok (! eval { &Getopt::Click::clickHook (during => sub {}); 1 }, 'unknown hook');
like ($@, qr/Unknown hook `during'/, 'unknown hook message');

ok (! eval { &Getopt::Click::clickHook (before => 1); 1 }, 'hook which is not a sub');

&done_testing ();
