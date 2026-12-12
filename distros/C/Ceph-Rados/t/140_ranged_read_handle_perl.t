use strict;
use warnings;

use Test::More tests => 3;
use Ceph::Rados;

{ package FakeHandle; sub new { bless { buf => '' } } sub write { $_[0]{buf} .= $_[1] } }

my @rnd = ('a'..'z',0..9);
my $pool = $ENV{CEPH_POOL} || 'test_' . join '', map { $rnd[rand @rnd] } 0..9;
my $client = $ENV{CEPH_CLIENT} || 'admin';
my $oid = "test_ranged.$$";
# read_handle_perl reads in chunks of this size
my $chunk = 90 * 1024 * 1024;
my $pad = 1024;

my $pool_created_p = system "ceph osd pool create $pool 1"
    unless $ENV{CEPH_POOL};
SKIP: {
    skip "Can't create $pool pool", 3 if $pool_created_p;

    my $cluster = Ceph::Rados->new($client);
    $cluster->set_config_file;
    $cluster->set_config_option(keyring => "/etc/ceph/ceph.client.$client.keyring");
    $cluster->connect;
    my $io = $cluster->io($pool);

    my $data = ('a' x $pad) . ('b' x $chunk) . ('c' x $pad);
    ok( $io->write($oid, $data), "Write $oid" );

    my $handle = FakeHandle->new;
    is( $io->read_handle($oid, $handle, $chunk, $pad), $chunk,
        "Ranged read_handle_perl returns requested length" );
    ok( $handle->{buf} eq 'b' x $chunk, "Ranged read returns requested range" );

    $io->remove($oid);
    system "ceph osd pool delete $pool $pool --yes-i-really-really-mean-it"
        unless $ENV{CEPH_POOL};
}
