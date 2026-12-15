#!/usr/bin/perl

# t/amberdb_journal.t - Unit tests for journal encoding, append, read, rotate, and scan

use 5.016000;
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/../lib", 'lib';
use AmberDB;

my $tmpdir = tempdir( CLEANUP => 1 );
my $adb = AmberDB->new(
    path => { dbase_dir => $tmpdir },
);

subtest '1. Journal encode & decode' => sub {
    plan tests => 13;

    # Test 1: Record without pos
    my $line1 = $adb->journal_encode( 'recs', 'catalog_product', '/db/product.db', 1001, 'add', '', "Sample data|123", 1741512300 );
    like( $line1, qr/^1741512300\trecs\tcatalog_product\t\/db\/product\.db\t1001\tadd\t\t/, 'Line1 encoded properly with empty pos' );

    my $dec1 = $adb->journal_decode($line1);
    is( $dec1->{epoch}, 1741512300, 'Epoch decoded' );
    is( $dec1->{type}, 'recs', 'Type decoded' );
    is( $dec1->{tableid}, 'catalog_product', 'Tableid decoded' );
    is( $dec1->{file_path}, '/db/product.db', 'File path decoded' );
    is( $dec1->{key}, 1001, 'Key decoded' );
    is( $dec1->{action}, 'add', 'Action decoded' );
    ok( !defined $dec1->{pos}, 'Empty pos decoded as undef' );
    is( $dec1->{payload}, "Sample data|123", 'Payload restored from Base64' );

    # Test 2: Index with fixed byte offset (pos = 8000000)
    my $packed_id = $adb->bin_encode([1000001]);
    my $line2 = $adb->journal_encode( 'index', 'catalog_product', '/db/product.inx', 'keys', 'append', 8000000, $packed_id, 1741512305 );
    my $dec2 = $adb->journal_decode($line2);
    is( $dec2->{pos}, 8000000, 'Fixed pos 8000000 decoded as number' );
    is( $dec2->{payload}, $packed_id, 'Binary payload matches raw bytes' );

    # Test 3: Null payload (e.g. del)
    my $line3 = $adb->journal_encode( 'recs', 'catalog_product', '/db/product.db', 1001, 'del', '', undef, 1741512310 );
    my $dec3 = $adb->journal_decode($line3);
    is( $dec3->{action}, 'del', 'Del action' );
    ok( !defined $dec3->{payload}, 'Null payload decoded as undef' );
};

subtest '2. Journal append, read, rotate, and scan' => sub {
    plan tests => 9;

    my $entry1 = [ 'recs', 'test_tbl', '/db/test.db', 1, 'add', '', "Item 1", 1741512300 ];
    my $entry2 = [ 'recs', 'test_tbl', '/db/test.db', 2, 'add', '', "Item 2", 1741512301 ];

    # Append to slot "sync_ramdisk" -> dbstore/journal/sync_ramdisk
    ok( $adb->journal_append( 'sync_ramdisk', $entry1, $entry2 ), 'Appended 2 entries to sync_ramdisk' );

    # Read back
    my @read = $adb->journal_read('sync_ramdisk');
    is( scalar(@read), 2, 'Read 2 entries back' );
    is( $read[0]->{key}, 1, 'First entry key' );
    is( $read[1]->{key}, 2, 'Second entry key' );

    # Rotate
    my $rotated = $adb->journal_rotate( 'sync_ramdisk', 1741512300 );
    ok( defined $rotated && -e $rotated, "Rotated file exists: $rotated" );
    like( $rotated, qr/sync_ramdisk_1741512300$/, 'Rotated file matches exact naming pattern' );

    # Scan rotated files
    my @scanned = $adb->journal_scan('sync_ramdisk_');
    is( scalar(@scanned), 1, 'Found 1 rotated sync journal' );
    is( $scanned[0], $rotated, 'Scanned path matches rotated path' );

    # Delete rotated file
    $adb->journal_delete($rotated);
    ok( !-e $rotated, 'Rotated journal deleted successfully' );
};

subtest '3. KV Base64-TSV codec (binary, tabs/newlines, undef, empty)' => sub {
    my $raw_bin = "Tab\tNewline\nCR\r\0Nul\x01\xff";
    my $kv_line = $adb->journal_encode( 'row_1', $raw_bin );
    my ( $dk, $dv ) = $adb->journal_decode( $kv_line, 'kv' );
    is( $dk, 'row_1',  'KV key preserved' );
    is( $dv, $raw_bin, 'KV binary payload with tabs/newlines/NUL round-tripped cleanly' );
    ok( !defined $adb->journal_decode($kv_line), '2-col KV line does not mis-decode as 8-col event' );

    my ( $nk, $nv ) = $adb->journal_decode( $adb->journal_encode( 'row_2', undef ), 'kv' );
    is( $nk, 'row_2', 'Null KV key preserved' );
    ok( !defined $nv, 'Null KV value decoded as undef' );

    my ( $ek, $ev ) = $adb->journal_decode( $adb->journal_encode( 'row_3', '' ), 'kv' );
    is( $ek, 'row_3', 'Empty KV key preserved' );
    is( $ev, '',      'Empty string KV value decoded as empty string (not undef)' );

    my $abr_raw = $adb->db_encode( 'a', 'b' );
    is( $adb->db_encode($abr_raw), $abr_raw, 'db_encode is idempotent on already-encoded ABR payload' );
};

subtest '4. Torn-tail crash safety, streaming scan, compact, and lock preservation' => sub {
    my $jpath = $adb->journal_slot('crash_test');
    $adb->journal_append( 'crash_test', [ 'recs', 't1', '/db/t1.db', 10, 'add', '', 'ValidPayload', 1741512400 ] );

    # Append invalid base64 line and incomplete torn tail (no trailing \n)
    open my $raw_fh, '>>', $jpath or die "open $jpath: $!";
    binmode($raw_fh);
    print {$raw_fh} "1741512401\trecs\tt1\t/db/t1.db\t11\tadd\t\t!!!BAD_B64!!!\n";
    print {$raw_fh} "1741512402\trecs\tt1\t/db/t1.db\t12\tadd\t\tVGVzdA";
    close $raw_fh;

    my @scanned;
    my $cnt = $adb->journal_scan_records( 'crash_test', sub { push @scanned, $_[0] } );
    is( $cnt, 1, 'journal_scan_records skipped corrupt Base64 and torn tail without newline' );
    is( $scanned[0]->{key}, 10, 'valid record decoded intact before torn tail' );

    my $ok_compact = $adb->journal_compact(
        'crash_test',
        sub {
            my ($emit) = @_;
            for my $rec (@scanned) {
                $emit->( [ $rec->{type}, $rec->{tableid}, $rec->{file_path}, $rec->{key}, $rec->{action}, $rec->{pos}, $rec->{payload}, $rec->{epoch} ] );
            }
        }
    );
    ok( $ok_compact, 'journal_compact succeeded atomically' );

    my @after_compact = $adb->journal_read('crash_test');
    is( scalar(@after_compact), 1, 'compact preserved only valid live record' );
    is( $after_compact[0]->{payload}, 'ValidPayload', 'compacted payload intact' );

    ok( -e "${jpath}.lock", '.lock sidecar exists after operations' );
    $adb->journal_delete('crash_test');
    ok( !-e $jpath, 'journal_delete removed journal file' );
    ok( -e "${jpath}.lock", 'journal_delete preserved .lock sidecar to avoid lock-inode races' );
};

done_testing();
