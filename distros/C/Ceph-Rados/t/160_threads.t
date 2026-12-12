use strict;
use warnings;

use Config;
BEGIN {
    unless ($Config{useithreads}) {
        print "1..0 # SKIP perl built without ithreads\n";
        exit 0;
    }
}
use threads;
use Test::More tests => 2;
use Ceph::Rados;

my @rnd = ('a'..'z',0..9);
my $pool = $ENV{CEPH_POOL} || 'test_' . join '', map { $rnd[rand @rnd] } 0..9;
my $client = $ENV{CEPH_CLIENT} || 'admin';
my $oid = "test_threads.$$";

my $pool_created_p = system "ceph osd pool create $pool 1"
    unless $ENV{CEPH_POOL};
SKIP: {
    skip "Can't create $pool pool", 2 if $pool_created_p;

    my $cluster = Ceph::Rados->new($client);
    $cluster->set_config_file;
    $cluster->set_config_option(keyring => "/etc/ceph/ceph.client.$client.keyring");
    $cluster->connect;
    my $io = $cluster->io($pool);
    $io->write($oid, 'data');
    my $list = $io->list;

    threads->create(sub { 1 })->join;
    is( $io->read($oid), 'data', "io context usable after a thread exits" );
    my $match = 0;
    while (defined(my $entry = $list->next)) {
        $match = 1 if $entry eq $oid;
    }
    ok( $match, "List usable after a thread exits" );
    $io->remove($oid);

    system "ceph osd pool delete $pool $pool --yes-i-really-really-mean-it"
        unless $ENV{CEPH_POOL};
}
