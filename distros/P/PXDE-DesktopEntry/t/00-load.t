use v5.36;
use Test::More;
use_ok('PXDE::DesktopEntry');
is($PXDE::DesktopEntry::VERSION, '0.001', 'initial version');
done_testing;
