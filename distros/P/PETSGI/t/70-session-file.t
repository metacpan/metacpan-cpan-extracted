use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);

use PETSGI::Session::File;

my $store = PETSGI::Session::File->new(root => tempdir(CLEANUP => 1));
my $token = $store->identify('BRETT');
like $token, qr/\A[0-9a-f]{12}\z/, 'compact session token created';
is $store->username($token), 'BRETT', 'claimed identity stored';
is $store->set($token, 'screen', 'menu'), 'menu', 'state write returns value';
is $store->get($token, 'screen'), 'menu', 'state persists';
ok !defined $store->username('not-a-token'), 'invalid token rejected';

done_testing;
