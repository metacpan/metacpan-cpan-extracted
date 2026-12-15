#!/usr/bin/perl

# t/amberdb_ramdisk_identity.t - RAM-disk directory is keyed by the canonical dbase_dir path.
# Covers: canonical path keys, identity in config/connect.pl, .origin marker, directory move
# (RAM-disk renamed, nothing lost), directory copy (fresh RAM-disk, original untouched),
# foreign/stale RAM-disk refusal, connect() bootstrap keeping identity, unwritable config dir.

use 5.016000;
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Copy qw(copy);
use JSON::PP;

use lib 'lib';
use AmberDB;

delete local $ENV{AMBERDB_TEST_RAMDISK};

my $root = tempdir( CLEANUP => 1 );
my $shm  = "$root/shm";
make_path($shm);

# Builds an AmberDB object on $dir without touching the real RAM-disk (no_mkdir skips auto setup)
# and mounts the RAM-disk base explicitly.
sub open_db {
    my ( $dir, $with_config ) = @_;
    make_path( $with_config ? "$dir/config" : $dir );
    my $adb  = AmberDB->new( path => { dbase_dir => $dir }, cfg => { no_mkdir => 1 } );
    my $info = $adb->ramdisk_setup( ramdisk_base => $shm );
    return ( $adb, $info->{ramdisk_dir} );
}

sub read_json {
    my ($file) = @_;
    open my $fh, '<', $file or die "$file: $!";
    local $/;
    return decode_json(<$fh>);
}

subtest 'Canonical path key' => sub {
    my ( $a1, $r1 ) = open_db( "$root/db_a", 1 );
    like( $r1, qr{/amberdb_[0-9a-f]{12}$}, 'RAM-disk dir is amberdb_<12 hex>' );
    ok( -d $r1, 'RAM-disk dir created' );

    make_path("$root/db_a/sub");
    my ( $a2, $r2 ) = open_db("$root/db_a/sub/../././");
    is( $r2, $r1, 'path/to/./x/../ forms resolve to the same RAM-disk' );

    my ( $a3, $r3 ) = open_db( "$root/db_b", 1 );
    isnt( $r3, $r1, 'different path gets a different RAM-disk' );
};

subtest 'Identity in connect.pl and .origin' => sub {
    my $cfg = read_json("$root/db_a/config/connect.pl");
    like( $cfg->{instance_id}, qr/^[0-9a-f]{32}$/, 'instance_id stored' );
    like( $cfg->{ramdisk_key}, qr/^[0-9a-f]{12}$/, 'ramdisk_key stored' );
    ok( length $cfg->{ramdisk_path}, 'ramdisk_path stored' );

    my ( undef, $rd ) = open_db( "$root/db_a", 1 );
    my $origin = read_json("$rd/.origin");
    is( $origin->{instance_id}, $cfg->{instance_id}, '.origin carries the same instance_id' );
    is( $origin->{path}, $cfg->{ramdisk_path}, '.origin carries the canonical path' );
};

subtest 'connect() keeps identity fields' => sub {
    my ( $adb ) = open_db( "$root/db_c", 1 );
    my $before = read_json("$root/db_c/config/connect.pl")->{instance_id};
    ok( $adb->connect( database => 'conn_test', username => 'admin', password => 'secret' ), 'connect succeeds' );
    my $after = read_json("$root/db_c/config/connect.pl");
    is( $after->{instance_id}, $before, 'instance_id survives connect bootstrap' );
    is( $after->{database}, 'conn_test', 'database written by connect' );
    ok( exists $after->{users}->{admin}, 'users written by connect' );
};

subtest 'Moved directory keeps its RAM-disk' => sub {
    my ( $adb, $old_rd ) = open_db( "$root/mv_src", 1 );
    make_path("$old_rd/table");
    open my $fh, '>', "$old_rd/table/probe.txt" or die $!;
    print $fh "dirty data";
    close $fh;
    my $id = read_json("$root/mv_src/config/connect.pl")->{instance_id};

    rename "$root/mv_src", "$root/mv_dst" or die $!;
    my ( $adb2, $new_rd ) = open_db("$root/mv_dst");

    isnt( $new_rd, $old_rd, 'new path gives a new RAM-disk key' );
    ok( !-d $old_rd, 'old RAM-disk dir was renamed away' );
    ok( -f "$new_rd/table/probe.txt", 'RAM-disk content preserved after move' );
    my $cfg = read_json("$root/mv_dst/config/connect.pl");
    is( $cfg->{instance_id}, $id, 'instance_id unchanged' );
    like( $new_rd, qr/amberdb_\Q$cfg->{ramdisk_key}\E$/, 'ramdisk_key updated to the new path' );
    is( read_json("$new_rd/.origin")->{path}, $cfg->{ramdisk_path}, '.origin path updated' );
};

subtest 'Copied directory gets its own RAM-disk' => sub {
    my ( $adb, $orig_rd ) = open_db( "$root/cp_src", 1 );
    open my $fh, '>', "$orig_rd/orig_marker.txt" or die $!;
    close $fh;
    my $orig_id = read_json("$root/cp_src/config/connect.pl")->{instance_id};

    make_path("$root/cp_dst/config");
    copy( "$root/cp_src/config/connect.pl", "$root/cp_dst/config/connect.pl" ) or die $!;
    my ( $adb2, $copy_rd ) = open_db("$root/cp_dst");

    isnt( $copy_rd, $orig_rd, 'copy uses a different RAM-disk' );
    ok( -f "$orig_rd/orig_marker.txt", 'original RAM-disk untouched' );
    ok( !-f "$copy_rd/orig_marker.txt", 'copy did not steal original RAM-disk content' );
    my $copy_id = read_json("$root/cp_dst/config/connect.pl")->{instance_id};
    isnt( $copy_id, $orig_id, 'copy received a new instance_id' );
    is( read_json("$orig_rd/.origin")->{instance_id}, $orig_id, 'original .origin unchanged' );
};

subtest 'Foreign or stale RAM-disk is refused' => sub {
    my ( $adb, $rd ) = open_db( "$root/fo_a", 1 );
    open my $fh, '>', "$rd/.origin" or die $!;
    print $fh encode_json( { instance_id => 'f' x 32, path => '/somewhere/else' } );
    close $fh;

    my $adb2 = AmberDB->new( path => { dbase_dir => "$root/fo_a" }, cfg => { no_mkdir => 1 } );
    eval { $adb2->ramdisk_setup( ramdisk_base => $shm ) };
    like( $@, qr/belongs to another database/, 'croaks instead of reusing a foreign RAM-disk' );
};

subtest 'No writable config dir: key by path, no identity file' => sub {
    my ( $adb, $rd ) = open_db("$root/nocfg");
    like( $rd, qr{/amberdb_[0-9a-f]{12}$}, 'RAM-disk still keyed by path' );
    ok( !-e "$root/nocfg/config/connect.pl", 'no connect.pl created' );
    is( read_json("$rd/.origin")->{instance_id}, '', '.origin has no instance_id' );
};

done_testing();
