use strict;
use warnings;
use utf8;
use Test::More;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/../lib", 'lib';
use AmberDB;

my $tmp_dir = tempdir( CLEANUP => 1 );

sub _write_file {
    my ( $path, $content ) = @_;
    open my $fh, '>:encoding(UTF-8)', $path or die "Cannot write $path: $!";
    print $fh $content;
    close $fh;
}

# ============================================================
# 1. Default schema_dir preload (.dbase, .table, .norm) + skip templates
# ============================================================
subtest '1. Default schema_dir preload and srv sharing' => sub {
    my $db_dir     = "$tmp_dir/db_default";
    my $schema_dir = "$db_dir/schema";
    my $table_dir  = "$db_dir/table";
    mkdir $db_dir;
    mkdir $schema_dir;
    mkdir $table_dir;

    _write_file( "$schema_dir/_dbase_scheme.dbase", qq{{ name => "Template DB" }} );
    _write_file( "$schema_dir/_table_scheme.table", qq{{ name => "Template Table", blocks => [ { id => "id", name => "ID" } ] }} );

    _write_file( "$schema_dir/catalog.dbase", qq{
{
    name         => "Catalog",
    keep_deleted => 1,
    log_owner    => 1,
}
});

    _write_file( "$schema_dir/catalog_product.table", qq{
{
    name         => "Products",
    record_index => 1,
    blocks       => [
        { id => "id",    name => "ID",    type => "auto_id" },
        { id => "title", name => "Title", type => "text" },
    ],
}
});

    _write_file( "$schema_dir/catalog_category.table", qq{
{
    name         => "Categories",
    record_index => 1,
    blocks       => [
        { id => "id",   name => "ID",   type => "auto_id" },
        { id => "name", name => "Name", type => "text" },
    ],
}
});

    _write_file( "$schema_dir/catalog_product.norm", qq{
{
    rules => [
        { field => "color", match => qr/color:\\s*(\\w+)/i },
    ],
}
});

    my $master = AmberDB->new(
        path => {
            dbase_dir  => $db_dir,
            schema_dir => $schema_dir,
            table_dir  => $table_dir,
        },
    );

    my $res = $master->load_schemas();
    is_deeply( $res, { dbase => 1, table => 2, norm => 1 }, 'Loaded 1 dbase, 2 tables, 1 norm (templates skipped)' );
    ok( !exists $master->{_dbase}{_dbase_scheme}, 'Template _dbase_scheme skipped' );
    ok( !exists $master->{_table}{_table_scheme}, 'Template _table_scheme skipped' );
    is( $master->{_table}{catalog_product}{keep_deleted}, 1, 'Inherited keep_deleted from catalog.dbase' );
    is( $master->{_table}{catalog_category}{log_owner},   1, 'Inherited log_owner from catalog.dbase' );
    ok( exists $master->{_norm}{catalog_product}, 'Preloaded .norm schema into _norm' );

    # Idempotent repeat call
    my $res2 = $master->load_schemas();
    is_deeply( $res2, { dbase => 0, table => 0, norm => 0 }, 'Second load_schemas call is a no-op' );

    # Remove disk files to prove PSGI request session (srv) reads strictly from preloaded memory
    unlink "$schema_dir/catalog.dbase", "$schema_dir/catalog_product.table",
      "$schema_dir/catalog_category.table", "$schema_dir/catalog_product.norm";

    my $req_adb = AmberDB->new( srv => $master );
    my $pinfo = $req_adb->table_info('catalog_product');
    is( $pinfo->{name},         'Products', 'Request session reads preloaded table_info from master srv' );
    is( $pinfo->{keep_deleted}, 1,          'Request session preserves inherited flags from master srv' );
    ok( $req_adb->has_schema('catalog_category'), 'has_schema works from preloaded master srv' );

    my $norm = $req_adb->norm_info('catalog_product');
    ok( $norm && ref($norm->{rules}) eq 'ARRAY', 'Request session reads preloaded norm_info from master srv' );
};

# ============================================================
# 2. Multi-directory priority & dbase-first inheritance
# ============================================================
subtest '2. Multi-directory priority order and dbase-first inheritance' => sub {
    my $db_dir   = "$tmp_dir/db_multi";
    my $dom_dir  = "$tmp_dir/dom_schema";
    my $base_dir = "$db_dir/schema";
    mkdir $db_dir;
    mkdir $dom_dir;
    mkdir $base_dir;
    mkdir "$db_dir/table";

    # Domain priority dbase sets use_counter => 1; base sets use_counter => 0
    _write_file( "$dom_dir/shop.dbase", qq{{ name => "Domain Shop", use_counter => 1, keep_deleted => 1 }} );
    _write_file( "$base_dir/shop.dbase", qq{{ name => "Base Shop", use_counter => 0, keep_deleted => 0 }} );

    # Domain priority table vs base table
    _write_file( "$dom_dir/shop_order.table", qq{{ name => "Domain Order", blocks => [ { id => "id", name => "ID", type => "auto_id" } ] }} );
    _write_file( "$base_dir/shop_order.table", qq{{ name => "Base Order", blocks => [ { id => "id", name => "ID", type => "auto_id" } ] }} );
    _write_file( "$base_dir/shop_invoice.table", qq{{ name => "Base Invoice", blocks => [ { id => "id", name => "ID", type => "auto_id" } ] }} );

    my $adb = AmberDB->new( path => { dbase_dir => $db_dir, schema_dir => $base_dir } );
    my $res = $adb->load_schemas( $dom_dir, $base_dir );

    is_deeply( $res, { dbase => 1, table => 2, norm => 0 }, 'Loaded unique schemas across priority directories' );
    is( $adb->table_info('shop_order')->{name},        'Domain Order', 'Priority directory table won over base directory' );
    is( $adb->table_info('shop_invoice')->{use_counter}, 1,              'Base directory table inherited priority domain .dbase' );
    is( $adb->dbase_info('shop')->{name},              'Domain Shop',  'Priority directory dbase won over base directory' );
};

# ============================================================
# 3. ArrayRef directory list, missing directories, and use_simple
# ============================================================
subtest '3. ArrayRef args, missing dir, and use_simple mode' => sub {
    my $db_dir     = "$tmp_dir/db_edge";
    my $schema_dir = "$db_dir/schema";
    mkdir $db_dir;
    mkdir $schema_dir;
    mkdir "$db_dir/table";

    _write_file( "$schema_dir/edge_item.table", qq{{ name => "Edge Item", blocks => [ { id => "id", name => "ID", type => "auto_id" } ] }} );

    my $adb_missing = AmberDB->new( path => { dbase_dir => $db_dir, schema_dir => "$tmp_dir/does_not_exist" } );
    is_deeply( $adb_missing->load_schemas(), { dbase => 0, table => 0, norm => 0 }, 'Missing schema_dir safely returns zero counts' );

    my $adb_simple = AmberDB->new(
        cfg  => { use_simple => 1 },
        path => { dbase_dir => $db_dir, schema_dir => $schema_dir },
    );
    is_deeply( $adb_simple->load_schemas(), { dbase => 0, table => 0, norm => 0 }, 'use_simple skips schema preloading' );

    my $adb_arr = AmberDB->new( path => { dbase_dir => $db_dir, schema_dir => $schema_dir } );
    is_deeply( $adb_arr->load_schemas( [$schema_dir] ), { dbase => 0, table => 1, norm => 0 }, 'ArrayRef directory list supported' );
};

done_testing();
