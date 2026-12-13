#!perl

use Data::Frame::Setup;

use Path::Tiny;
use Test2::V0;
use Test2::Tools::DataFrame;

use Data::Frame;
use PDL::Core qw(pdl);

subtest from_rows => sub {
    my $df = Data::Frame->from_rows(
        [
            { a => 1, b => 2.5, label => 'cat' },
            { a => 3, b => 4.5, label => 'dog' },
        ],
        col_names => [qw(a b label)],
    );
    is( $df->nrow, 2, 'nrow == 2' );
    is( $df->ncol, 3, 'ncol == 3' );
    is( $df->column_names, [qw(a b label)], 'preserves col_names order' );
    is( $df->column('a')->unpdl, [ 1, 3 ], 'numeric column a' );
    is( $df->column('label')->at(1), 'dog', 'string column label' );

    my $empty = Data::Frame->from_rows( [] );
    is( $empty->ncol, 0, 'empty rows produces 0-column Data::Frame' );
};

subtest from_jsonl => sub {
    my $tmp = Path::Tiny->tempfile( SUFFIX => '.jsonl' );
    $tmp->spew_utf8(
        qq({"x":10,"y":20}\n\n{"x":30,"y":40}\n)
    );
    my $df = Data::Frame->from_jsonl($tmp);
    is( $df->nrow, 2, 'skips blank lines and reads 2 JSONL rows' );
    is( $df->column('x')->unpdl, [ 10, 30 ], 'column x parsed' );
    is( $df->column('y')->unpdl, [ 20, 40 ], 'column y parsed' );
};

subtest to_pdl => sub {
    my $df = Data::Frame->from_rows(
        [
            { a => 1, b => 2, name => 'r1' },
            { a => 3, b => 4, name => 'r2' },
            { a => 5, b => 6, name => 'r3' },
        ],
        col_names => [qw(a b name)],
    );

    my $m_all = $df->to_pdl();
    is( [ $m_all->dims ], [ 3, 2 ], 'to_pdl() selects numeric columns [3, 2]' );
    is( $m_all->at( 2, 1 ), 6, 'element (2,1) == 6' );

    my $m_sel = $df->to_pdl('b');
    is( [ $m_sel->dims ], [ 3, 1 ], 'to_pdl("b") produces [3, 1]' );
};

subtest optional_parquet_and_duckdb_validation => sub {
    like(
        dies { Data::Frame->from_parquet('/nonexistent/file.parquet') },
        qr/from_parquet requires an existing file path/,
        'from_parquet validates path'
    );
    like(
        dies { Data::Frame->from_duckdb('') },
        qr/from_duckdb requires a SQL query string/,
        'from_duckdb validates SQL'
    );
};

done_testing;
