#!/usr/bin/env perl
use strict;
use warnings;
use lib 't/lib';
use Test::More;
use FakeSSHD;
use Net::LibSSH;

# error() is undef when there is nothing to say, and a connect() that worked
# has nothing to say. libssh never clears its error text on success, so a
# message left by an earlier call -- here a rejected option(), on some
# distributions' libssh something raised inside the connect itself -- stayed
# behind and error() reported it after a connection that was fine. Only the
# text that stood there when connect() succeeded is left out; a failure after
# that is reported as before.

my $probe = FakeSSHD->start;
plan skip_all => 'no C compiler: cannot build t/lib/fake-sshd.c' unless $probe;
undef $probe;

my $srv = FakeSSHD->start;
my $ssh = Net::LibSSH->new;
$ssh->option(host       => $srv->host);
$ssh->option(port       => $srv->port);
$ssh->option(user       => 'switch');
$ssh->option(knownhosts => $srv->known_hosts);
$ssh->option(timeout    => 10);

eval { $ssh->option(kex => 'no-such-algorithm') };
like $@, qr/\ANet::LibSSH::option: /, 'libssh rejects an algorithm it does not know';
ok defined $ssh->error, 'the rejection is what error() reports before connecting';

ok $ssh->connect, 'connect() succeeds all the same' or diag $ssh->error;
ok !defined $ssh->error, 'error() has nothing to say after a connect() that worked'
    or diag 'error(): ' . $ssh->error;

# A new failure has a text of its own and is reported in full.
eval { $ssh->option(hmac_c_s => 'no-such-mac') };
like $@, qr/\ANet::LibSSH::option: /, 'libssh rejects a second, different value';
like $ssh->error // '', qr/no-such-mac/,
    'error() reports that failure: only the text left from before is left out';

done_testing;
