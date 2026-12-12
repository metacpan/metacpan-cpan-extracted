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
use Test::More tests => 1;
use Ceph::Rados;
use Ceph::Rados::Striper;

my @rnd = ('a'..'z',0..9);
my $pool = $ENV{CEPH_POOL} || 'test_' . join '', map { $rnd[rand @rnd] } 0..9;
my $client = $ENV{CEPH_CLIENT} || 'admin';
my $soid = "test_threads.$$";

my $pool_created_p = system "ceph osd pool create $pool 1"
    unless $ENV{CEPH_POOL};
SKIP: {
    skip "Can't create $pool pool", 1 if $pool_created_p;

    my $cluster = Ceph::Rados->new($client);
    $cluster->set_config_file;
    $cluster->set_config_option(keyring => "/etc/ceph/ceph.client.$client.keyring");
    $cluster->connect;
    my $striper = Ceph::Rados::Striper->new($cluster->io($pool));
    $striper->write($soid, 'data');

    threads->create(sub { 1 })->join;
    is( $striper->read($soid), 'data', "Striper usable after a thread exits" );
    $striper->remove($soid);

    system "ceph osd pool delete $pool $pool --yes-i-really-really-mean-it"
        unless $ENV{CEPH_POOL};
}
