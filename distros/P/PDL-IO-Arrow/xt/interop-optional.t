use strict;
use warnings;
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;
BEGIN {
    for my $mod (qw(PDL::IO::Arrow PDL::IO::DuckDB PDL::IO::Safetensors)) {
        eval "require $mod; 1" or plan skip_all => "$mod not available";
    }
}
use PDL::LiteF;
use PDL::IO::Arrow qw(rparquet wparquet open_parquet_stream);
use PDL::IO::DuckDB qw(duckdb_connect);
use PDL::IO::Safetensors;

my $dir = tempdir(CLEANUP => 1);

sub _approx_eq {
    my ($a, $b, $tol) = @_;
    $tol //= 1e-6;
    return 0 unless $a->nelem == $b->nelem;
    return (($a->double - $b->double)->abs->max->sclr <= $tol) ? 1 : 0;
}

subtest 'Cross-library Parquet spec check with PDL::IO::DuckDB' => sub {
    my $pq_from_arrow  = File::Spec->catfile($dir, 'arrow_to_duckdb.parquet');
    my $pq_from_duckdb = File::Spec->catfile($dir, 'duckdb_to_arrow.parquet');

    my $vals = double([ 10.5, 20.5, 30.5, 40.5 ]);
    $vals = $vals->setbadif(byte([ 0, 0, 1, 0 ]));

    ok(wparquet({
        id   => long([ 1, 2, 3, 4 ]),
        val  => $vals,
        name => [ 'one', 'two', undef, 'four' ],
    }, $pq_from_arrow), 'Arrow wrote Parquet for DuckDB');

    my $db = duckdb_connect(':memory:');
    my $res = $db->query_pdl(
        "SELECT id, val FROM read_parquet('$pq_from_arrow') WHERE val IS NOT NULL ORDER BY id"
    );
    is_deeply([ $res->{id}->list ], [ 1, 2, 4 ], 'DuckDB read Arrow Parquet non-null ids');
    ok(_approx_eq($res->{val}, double([ 10.5, 20.5, 40.5 ]), 1e-9),
        'DuckDB read Arrow Parquet double values');

    $db->exec(
        "COPY (SELECT CAST(i AS INTEGER) AS id, "
        . "CASE WHEN i = 2 THEN NULL ELSE CAST(i * 1.5 AS DOUBLE) END AS score, "
        . "'row_' || CAST(i AS VARCHAR) AS tag "
        . "FROM range(1, 6) t(i)) TO '$pq_from_duckdb' (FORMAT PARQUET)"
    );

    my $ar_tbl = rparquet($pq_from_duckdb);
    is_deeply([ $ar_tbl->{id}->list ], [ 1, 2, 3, 4, 5 ], 'Arrow read DuckDB Parquet int column');
    ok($ar_tbl->{score}->badflag && $ar_tbl->{score}->isbad->at(1),
        'Arrow mapped DuckDB Parquet NULL to PDL BAD');
    is_deeply($ar_tbl->{tag}, [ 'row_1', 'row_2', 'row_3', 'row_4', 'row_5' ],
        'Arrow read DuckDB Parquet VARCHAR column');

    my $st = open_parquet_stream($pq_from_duckdb, batch_size => 2);
    my @streamed_ids;
    while (my $b = $st->next_batch) {
        push @streamed_ids, $b->{id}->list;
    }
    $st->close;
    is_deeply(\@streamed_ids, [ 1, 2, 3, 4, 5 ], 'Arrow streamed DuckDB Parquet file');
};

subtest 'Cross-library ndarray check with PDL::IO::Safetensors' => sub {
    my $st_in   = File::Spec->catfile($dir, 'in.safetensors');
    my $st_out  = File::Spec->catfile($dir, 'out.safetensors');
    my $pq_path = File::Spec->catfile($dir, 'st.parquet');

    my %ndarrays = (
        w => float([ 0.1, -0.2, 0.3, 0.4 ]),
        b => double([ 1.0, 2.0, 3.0, 4.0 ]),
    );
    PDL::IO::Safetensors::wsafetensors($st_in, \%ndarrays);
    my $loaded = PDL::IO::Safetensors::rsafetensors($st_in);

    ok(wparquet($loaded, $pq_path), 'wparquet from Safetensors ndarrays');
    my $pq = rparquet($pq_path);

    PDL::IO::Safetensors::wsafetensors($st_out, $pq);
    my $back = PDL::IO::Safetensors::rsafetensors($st_out);
    ok(_approx_eq($back->{w}, $ndarrays{w}, 1e-6), 'Safetensors <-> Parquet float ndarray exact');
    ok(_approx_eq($back->{b}, $ndarrays{b}, 1e-12), 'Safetensors <-> Parquet double ndarray exact');
};

done_testing();
