use strict;
use warnings;
use Test::More tests => 6;
use File::Temp qw(tempdir);
use File::Spec;
use Archive::Tar;
use JSON::PP;
use AmberDB;
use AmberDB::Tools;

my $tmpdir = tempdir( CLEANUP => 1 );
$tmpdir =~ s{\\}{/}g;

my $adb = AmberDB->new(
    path => { dbase_dir => $tmpdir },
    cfg  => { user => "admin", language => "tr" },
);

ok( defined $adb, "AmberDB instance created for backup tests" );

# =========================================================================
# SUBTEST 1: recs_back Daily Base64-TSV Backup Stream (backup/YYYY/YYYY-MM-DD.backup)
# =========================================================================
subtest "1. Continuous Recovery Stream (recs_back -> YYYY-MM-DD.backup)" => sub {
    plan tests => 13;

    # Create a test table
    my $schema = {
        name         => 'audit_items',
        record_index => 1,
        search_block => [ 1 ],
        log_owner    => 1,
    };
    $adb->table_attr( 'audit_items', $schema );

    # Insert a record
    my $rid = $adb->insert_id( 'audit_items', undef, 'Keyboard', 450 );
    ok( $rid > 0, "Record inserted with ID $rid" );

    # Edit record
    $adb->modify_id( 'audit_items', $rid, 'Mechanical Keyboard', 550 );

    # Delete record
    $adb->delete_id( 'audit_items', $rid );

    # Verify backup directory structure
    my $year = $adb->{date}->{year};
    my $date_iso = "$adb->{date}->{year}-$adb->{date}->{month}-$adb->{date}->{day}";
    my $backup_file = "$tmpdir/backup/$year/$date_iso.backup";

    ok( -d "$tmpdir/backup/$year", "Year directory backup/$year created" );
    ok( -e $backup_file, "Daily backup journal file $backup_file created" );

    my @recs = $adb->journal_read($backup_file);
    ok( scalar(@recs) >= 3, "Backup journal contains at least 3 entries (add, edit, del)" );

    my ( $add_rec, $edit_rec, $del_rec ) = @recs[ -3 .. -1 ];
    is( $add_rec->{type},      'backup',      'Add entry type is backup' );
    is( $add_rec->{file_path}, 'admin',       'Add entry user recorded in file_path slot' );
    is( $add_rec->{tableid},   'audit_items', 'Add entry tableid matches' );
    is( $add_rec->{key},       $rid,          'Add entry key matches rid' );
    my @add_vals = $adb->db_decode( $add_rec->{payload} );
    is( $add_vals[0], 'Keyboard', 'Add entry ABR payload decodes losslessly' );

    my @edit_vals = $adb->db_decode( $edit_rec->{payload} );
    is( $edit_rec->{action}, 'edit',                'Edit entry action is edit' );
    is( $edit_vals[0],       'Mechanical Keyboard', 'Edit entry ABR payload decodes losslessly' );

    is( $del_rec->{action}, 'del', 'Last entry action is del' );
    ok( !defined $del_rec->{payload}, 'Del entry has null (__NULL__) payload' );
};

# =========================================================================
# SUBTEST 2: Tools->dump() Native .amberdb Archive Creation
# =========================================================================
subtest "2. Native Database Archive Dump (.amberdb)" => sub {
    plan tests => 10;

    # Set up test database with 2 tables and a .dbase group schema
    my $tools = AmberDB::Tools->new($adb);

    # Create schema/catalog.dbase
    my $schema_dir = $adb->path('schema_dir') || "$tmpdir/schema";
    unless ( -d $schema_dir ) {
        require File::Path;
        File::Path::make_path($schema_dir);
    }
    open my $dbfh, ">", "$schema_dir/catalog.dbase" or die "Cannot create catalog.dbase: $!";
    print $dbfh "{\n\tname => \"Product Catalog Group\",\n\ttype => 0,\n\tyear => 0,\n\tsection => 0,\n}\n";
    close $dbfh;

    open my $tblfh, ">", "$schema_dir/catalog_product.table" or die "Cannot create catalog_product.table: $!";
    print $tblfh "{\n\tname         => \"catalog_product\",\n\trecord_index => 1,\n\tsearch_block => [ 1, 2 ],\n\tmatch_block  => [ 2 ],\n}\n";
    close $tblfh;

    open my $ordfh, ">", "$schema_dir/orders.table" or die "Cannot create orders.table: $!";
    print $ordfh "{\n\tname         => \"orders\",\n\trecord_index => 1,\n}\n";
    close $ordfh;

    $adb->insert_id( 'catalog_product', undef, 'Laptop Pro', 'Electronics', 15000 );
    $adb->insert_id( 'catalog_product', undef, 'Desk Lamp', 'Furniture', 350 );
    $adb->insert_id( 'catalog_product', undef, 'Office Chair', 'Furniture', 1200 );

    # Create a unique/dictionary index (.unq) for block 2
    $adb->insert_strs( 'catalog_product', 2, [ 10, 'Electronics' ], [ 20, 'Furniture' ] );

    $adb->insert_id( 'orders', undef, 'Alice', 15350 );
    $adb->insert_id( 'orders', undef, 'Bob', 1200 );

    # Run full dump
    my $dump_file = "$tmpdir/backup/test_dump.amberdb";
    my ($outfile, $manifest) = $tools->dump( file => $dump_file );

    ok( defined $outfile, "dump() returned output path" );
    is( $outfile, $dump_file, "dump() created requested archive path" );
    ok( -e $dump_file, "Archive file exists on disk" );
    ok( -s $dump_file > 0, "Archive file is non-empty" );

    # Validate returned in-memory manifest structure
    ok( defined $manifest, "dump() returned manifest hashref" );
    is( $manifest->{format}, 'AmberDB Archive', "Manifest format is 'AmberDB Archive'" );
    is( $manifest->{format_version}, 2, "Format version is 2" );
    is( $manifest->{dbases}->{catalog}, 'schema/catalog.dbase', "Manifest records catalog.dbase" );
    ok( exists $manifest->{tables}->{catalog_product}, "Manifest contains catalog_product table metadata" );
    is( $manifest->{tables}->{catalog_product}->{records}, 3, "Manifest records 3 records for catalog_product" );
};

# =========================================================================
# SUBTEST 3: Archive Package Inspection (.tar Extraction & Index Exclusion)
# =========================================================================
subtest "3. Archive Package Inspection & Integrity" => sub {
    plan tests => 8;

    my $dump_file = "$tmpdir/backup/test_dump.amberdb";
    my $tar = Archive::Tar->new();
    ok( $tar->read($dump_file), "Archive is a valid tar archive" );

    my @files = $tar->list_files();
    ok( grep { $_ eq 'manifest.json' } @files, "Archive contains manifest.json" );
    ok( grep { $_ eq 'schema/catalog.dbase' } @files, "Archive contains schema/catalog.dbase" );
    ok( grep { $_ eq 'schema/catalog_product.table' } @files, "Archive contains schema/catalog_product.table" );
    ok( grep { $_ eq 'table/catalog_product.dumpdb' } @files, "Archive contains table/catalog_product.dumpdb" );
    ok( grep { $_ eq 'table/orders.dumpdb' } @files, "Archive contains table/orders.dumpdb" );

    # Verify that derived index files are NOT packaged in the archive
    my @inx_files = grep { /\.inx$|\.src$|\.fac$|\.fld$|\.srt$/ } @files;
    is( scalar(@inx_files), 0, "Derived index files (.inx, .src, .fac, .srt) are NOT in archive" );

    # Validate embedded manifest checksum
    my $manifest_content = $tar->get_content('manifest.json');
    my $manifest = JSON::PP::decode_json($manifest_content);
    my $sha = $manifest->{tables}->{catalog_product}->{sha256}->{'table/catalog_product.dumpdb'};
    ok( defined $sha && length($sha) == 64, "Manifest contains valid 64-character SHA-256 hash" );
};

# =========================================================================
# SUBTEST 4: Tools->restore() and Deterministic Index Rebuilding
# =========================================================================
subtest "4. Database Restore and Index Reconstruction" => sub {
    plan tests => 17;

    my $dump_file = "$tmpdir/backup/test_dump.amberdb";

    # 4.1 Safety check: Restore into non-empty database without force should fail
    my $tools = AmberDB::Tools->new($adb);
    my $blocked_res = $tools->restore( file => $dump_file, force => 0 );
    ok( !defined $blocked_res, "restore() without force on non-empty database returns undef" );

    # 4.2 Create a completely clean staging database directory
    my $stagedir = tempdir( CLEANUP => 1 );
    $stagedir =~ s{\\}{/}g;

    my $stage_adb = AmberDB->new(
        path => { dbase_dir => $stagedir },
        cfg  => { user => "admin", language => "tr" },
    );
    my $stage_tools = AmberDB::Tools->new($stage_adb);

    # 4.3 Restore archive with automatic reindexing into staging DB
    my $res = $stage_tools->restore( file => $dump_file, reindex => 1 );
    ok( defined $res, "restore() succeeded on clean database directory" );
    is( $res->{ok}, 1, "Result ok is 1" );
    is( $res->{reindexed}, 1, "Reindexing completed successfully" );

    # 4.4 Verify .dbase, .table, and .unq files were restored
    my $stage_schema_dir = $stage_adb->path('schema_dir') || "$stagedir/schema";
    ok( -e "$stage_schema_dir/catalog.dbase", "catalog.dbase restored to schema directory" );
    ok( -e "$stagedir/table/catalog_product.unq", "catalog_product.unq restored to tables directory" );

    my $restored_dbase = $stage_adb->dbase_info('catalog');
    ok( defined $restored_dbase, "catalog dbase_info loaded" );
    is( $restored_dbase->{name}, 'Product Catalog Group', "dbase name matches original" );

    my $restored_schema = $stage_adb->table_info('catalog_product');
    ok( defined $restored_schema, "catalog_product schema restored" );
    is( $restored_schema->{name}, 'catalog_product', "Schema name is 'catalog_product'" );

    # 4.5 Verify record count and read_id
    is( scalar( $stage_adb->table_keys('catalog_product') ), 3, "catalog_product table count is 3" );
    my @rec1 = $stage_adb->read_id( 'catalog_product', 1 );
    is( $rec1[1], 'Laptop Pro', "Record 1 name is 'Laptop Pro'" );
    is( $rec1[2], 'Electronics', "Record 1 category is 'Electronics'" );

    # 4.6 Verify match index (.fld) was reconstructed and works
    my @matched = $stage_adb->field_fetch( 'catalog_product', 2, 'Furniture' );
    is( scalar(@matched), 2, "field_fetch('Furniture') returns 2 records after restore" );

    # 4.7 Verify full-text search index (.src) was reconstructed and works
    my @search_results = $stage_adb->search_table( 'catalog_product', 'Laptop' );
    is( scalar(@search_results), 1, "search_table('Laptop') returns 1 result" );
    is( $search_results[0]->[0], 1, "search_table returned record ID 1" );
    is( $search_results[0]->[1], 'Laptop Pro', "search_table returned matching product name" );
};

# =========================================================================
# SUBTEST 5: no_backup Exclusion (Per-Table Schema & Global Config)
# =========================================================================
subtest "5. no_backup Exclusion (Per-Table Schema & Global Config)" => sub {
    plan tests => 6;

    my $tbl_dir = tempdir( CLEANUP => 1 );
    $tbl_dir =~ s{\\}{/}g;

    my $tbl_adb = AmberDB->new(
        path => { dbase_dir => $tbl_dir },
        cfg  => { user => "auditor", language => "en" },
    );

    $tbl_adb->table_attr( 'temp_logs',        { name => 'temp_logs',        no_backup => 1, no_transact => 1 } );
    $tbl_adb->table_attr( 'persistent_audit', { name => 'persistent_audit', record_index => 1 } );

    my $rid_tmp = $tbl_adb->insert_id( 'temp_logs', undef, 'ephemeral', '1' );
    ok( $rid_tmp, "Per-table no_backup table allows single insert" );
    $tbl_adb->modify_id( 'temp_logs', $rid_tmp, 'ephemeral2', '2' );
    $tbl_adb->delete_id( 'temp_logs', $rid_tmp );
    $tbl_adb->insert_list( 'temp_logs', [ 10, 'b1', '10' ], [ 11, 'b2', '11' ] );
    $tbl_adb->modify_list( 'temp_logs', [ 10, 'b1x', '100' ] );
    $tbl_adb->delete_list( 'temp_logs', 10, 11 );

    my $year        = $tbl_adb->{date}->{year};
    my $date_iso    = "$year-$tbl_adb->{date}->{month}-$tbl_adb->{date}->{day}";
    my $backup_file = "$tbl_dir/backup/$year/$date_iso.backup";

    ok( !-e $backup_file, "Per-table no_backup => 1 creates no daily backup across single & bulk CRUD" );

    my $rid_perm = $tbl_adb->insert_id( 'persistent_audit', undef, 'important', '99' );
    ok( -e $backup_file, "Normal table in same DB still creates daily backup file" );

    my @recs = $tbl_adb->journal_read($backup_file);
    my @tmp_recs  = grep { $_->{tableid} eq 'temp_logs' } @recs;
    my @perm_recs = grep { $_->{tableid} eq 'persistent_audit' && $_->{key} eq $rid_perm } @recs;
    is( scalar(@tmp_recs),  0, "Zero temp_logs entries exist in shared backup journal" );
    is( scalar(@perm_recs), 1, "persistent_audit entry recorded normally" );

    my $glob_dir = tempdir( CLEANUP => 1 );
    $glob_dir =~ s{\\}{/}g;
    my $glob_adb = AmberDB->new(
        path => { dbase_dir => $glob_dir },
        cfg  => { no_backup => 1, user => "auditor" },
    );
    $glob_adb->table_attr( 'orders', { name => 'orders', record_index => 1 } );
    my $gid = $glob_adb->insert_id( 'orders', undef, 'A', '10' );
    $glob_adb->modify_id( 'orders', $gid, 'B', '20' );
    $glob_adb->delete_id( 'orders', $gid );
    $glob_adb->insert_list( 'orders', [ 2, 'C', '30' ] );
    $glob_adb->modify_list( 'orders', [ 2, 'D', '40' ] );
    $glob_adb->delete_list( 'orders', 2 );

    ok( !-d "$glob_dir/backup/$year" && !-e "$glob_dir/backup/$year/$date_iso.backup",
        "Global cfg no_backup => 1 creates no daily backup across single & bulk CRUD" );
};
