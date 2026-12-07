use v5.36;
use Test::More;
use_ok('PXDE::X11');
use_ok('PXDE::X11::Client');
use_ok('PXDE::X11::Worker');
is($PXDE::X11::VERSION, '0.004', 'distribution version');
is($PXDE::X11::Client::VERSION, $PXDE::X11::VERSION, 'client version matches');
done_testing;
