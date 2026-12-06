use strict;
use warnings;
use Test::More;
use IPC::Cmd qw(can_run);
use Crypt::FNA;

is($Crypt::FNA::VERSION,'0.80','integrated version');
my $legacy=Crypt::FNA->new({});
my @expected = qw(554.4147 655.38646 453.16254 612.51725 376.66076 651.4887);
is_deeply([$legacy->encrypt_scalar('FNA')],\@expected,'FNA coordinate vector');
is($legacy->decrypt_scalar(@expected),'FNA','FNA decoding');
is($legacy->mac_scalar('FNA'),'376660766514887','FNA scalar fingerprint');
SKIP: {
    skip 'standalone salted mode needs openssl rand', 1 unless can_run('openssl');
    like(Crypt::FNA->new({magic=>4})->make_salt,qr/\A[0-9]{16}\z/,'standalone random decimal salt format');
}
is(Crypt::FNA::float(),5,'FNA precision');
is(Crypt::FNA::doublePI(),2*Crypt::FNA::PI(),'FNA doublePI');
is(Crypt::FNA::mod(-.75),-.75,'FNA signed remainder');

done_testing();
