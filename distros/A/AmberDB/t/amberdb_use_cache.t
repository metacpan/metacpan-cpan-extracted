use strict;
use warnings;
use utf8;
use Test::More;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/../lib", 'lib';

use AmberDB;

my $tmp_dir = tempdir( CLEANUP => 1 );
my $db_dir  = "$tmp_dir/db";
my $sch_dir = "$tmp_dir/schema";
mkdir $_ for ( $db_dir, $sch_dir, "$db_dir/table" );

sub write_schema {
    my ( $name, $body ) = @_;
    open my $fh, '>', "$sch_dir/$name.table" or die $!;
    print $fh $body;
    close $fh;
}

write_schema( 'cached_t', <<'SCHEMA' );
{
    use_cache => 1,
    blocks => [ { name => "id", type => "number" }, { name => "title", type => "string" } ],
}
SCHEMA

write_schema( 'plain_t', <<'SCHEMA' );
{
    blocks => [ { name => "id", type => "number" }, { name => "title", type => "string" } ],
}
SCHEMA

my $adb = AmberDB->new( path => { dbase_dir => $db_dir, schema_dir => $sch_dir } );

# use_cache is an L1 memory flag and must never imply use_ramdisk
my $ci = $adb->table_info('cached_t');
is( $ci->{use_cache}, 1, 'use_cache kept in schema' );
ok( !$ci->{use_ramdisk}, 'use_cache does not turn on use_ramdisk' );

$adb->insert_id( 'cached_t', 1, 'one' );
$adb->insert_id( 'cached_t', 2, 'two' );
$adb->insert_id( 'plain_t',  1, 'one' );

subtest 'read_id L1 cache' => sub {
    my @a = $adb->read_id( 'cached_t', 1 );
    is_deeply( [ @a[ 0, 1 ] ], [ 1, 'one' ], 'first read from disk' );
    ok( defined $adb->get_cache( 'rec:cached_t', 1 ), 'record stored via set_cache' );

    $adb->set_cache( 'rec:cached_t', 1, [ 1, 'from-cache' ] );
    my @b = $adb->read_id( 'cached_t', 1 );
    is( $b[1], 'from-cache', 'second read served from L1 cache' );

    @b = ();
    my @c = $adb->read_id( 'cached_t', 1 );
    is( $c[1], 'from-cache', 'returned list is a copy (cache not mutated)' );

    my @p = $adb->read_id( 'plain_t', 1 );
    ok( !defined $adb->get_cache( 'rec:plain_t', 1 ), 'table without use_cache is not cached' );
};

subtest 'write invalidates cache' => sub {
    $adb->del_cache('rec:cached_t');
    $adb->read_id( 'cached_t', 1 );
    ok( defined $adb->get_cache( 'rec:cached_t', 1 ), 'cached before update' );
    $adb->update_id( 'cached_t', 1, 'one-updated' );
    ok( !defined $adb->get_cache( 'rec:cached_t', 1 ), 'cache dropped after update_id' );
    my @r = $adb->read_id( 'cached_t', 1 );
    is( $r[1], 'one-updated', 'fresh value read after update' );

    $adb->delete_id( 'cached_t', 2 );
    my @gone = $adb->read_id( 'cached_t', 2 );
    ok( !@gone, 'deleted record not served from cache' );
};

subtest 'read_list L1 cache' => sub {
    $adb->del_cache('rec:cached_t');
    my @l1 = $adb->read_list( 'cached_t', [1] );
    is( scalar @l1, 1, 'read_list returns record' );
    ok( defined $adb->get_cache( 'rec:cached_t', 1 ), 'read_list populated cache' );

    $adb->insert_id( 'cached_t', 3, 'three' );
    $adb->read_id( 'cached_t', 3 );
    my @l2 = $adb->read_list( 'cached_t', [ 3, 1 ] );
    is_deeply( [ map { $_->[0] } @l2 ], [ 3, 1 ], 'mixed cached ids keep requested order' );
    my @l3 = $adb->read_list( 'cached_t', [ 3, 99, 1 ] );
    is_deeply( [ map { $_->[0] } @l3 ], [ 3, 1 ], 'missing ids skipped, order kept' );
};

done_testing();
