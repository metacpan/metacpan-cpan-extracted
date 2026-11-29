use strict;
use Test::More tests => 2;
use XS::Tools;
my $ip = XS::Tools::get_local_ip();
note "Local IP : $ip\n";

ok(defined $ip, 'get_local_ip returns a defined value');
like($ip, qr/^\d{1,3}(\.\d{1,3}){3}$/, 'looks like an IPv4 address');
