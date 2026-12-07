use v5.36;
use Test::More;
use PXDE;
like($PXDE::VERSION, qr/\A\d+\.\d{3}\z/, 'project version has three decimal places');
ok(PXDE->VERSION('0.001'), 'minimum release version is available');
done_testing;
