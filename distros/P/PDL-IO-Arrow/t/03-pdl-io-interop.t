
use strict;
use warnings;
use utf8;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use Storable qw(nfreeze thaw);
use PDL::LiteF;
use PDL::Bad;
use PDL::IO::Storable;
use PDL::IO::FastRaw qw(writefraw readfraw);
use PDL::IO::FlexRaw qw(writeflex readflex);
use PDL::IO::Misc qw(wcols rcols);
use PDL::IO::Arrow qw(rarrow warrow rparquet wparquet open_parquet_stream);

my $dir = tempdir(CLEANUP => 1);

sub _approx_eq {
    my ($a, $b, $tol) = @_;
    $tol //= 1e-6;
    return 0 unless $a->nelem == $b->nelem;
    return all(abs($a - $b) <= $tol) ? 1 : 0;
}

subtest 'PDL::IO::Storable <-> Parquet & Arrow IPC (dtypes + BAD values)' => sub {
    my $with_bad = double([ 1.25, 2.5, 3.75, 5.0 ]);
    $with_bad = $with_bad->setbadif(byte([ 0, 1, 0, 1 ]));

    my %orig = (
        u8  => byte([ 0, 7, 128, 255 ]),
        i16 => short([ -32000, -1, 0, 32000 ]),
        i32 => long([ -100000, 0, 42, 100000 ]),
        i64 => longlong([ -10000000000, 0, 1, 10000000000 ]),
        f32 => float([ -1.5, 0.0, 2.25, 9.5 ]),
        f64 => double([ -1e-9, 0.0, 3.14159265358979, 1e9 ]),
        nul => $with_bad,
    );

    # Freeze and thaw through PDL::IO::Storable first (Storable preserves the
    # raw buffer and badvalue sentinels, but not the badflag bit itself)
    my $frozen = nfreeze(\%orig);
    my $thawed = thaw($frozen);
    $thawed->{nul}->badflag(1);

    my $pq_path = File::Spec->catfile($dir, 'storable.parquet');
    my $ar_path = File::Spec->catfile($dir, 'storable.arrow');
    ok(wparquet($thawed, $pq_path), 'wparquet from Storable-thawed table');
    ok(warrow($thawed,   $ar_path), 'warrow from Storable-thawed table');

    for my $case (
        [ 'parquet', rparquet($pq_path) ],
        [ 'arrow',   rarrow($ar_path)   ],
    ) {
        my ($fmt, $got) = @$case;
        my $refrozen = thaw(nfreeze($got));

        for my $col (qw(u8 i16 i32 i64 f32 f64)) {
            is($refrozen->{$col}->type->ioname, $orig{$col}->type->ioname,
                "$fmt -> Storable preserves dtype for $col");
            ok(all($refrozen->{$col} == $orig{$col}),
                "$fmt -> Storable preserves exact values for $col");
        }

        ok($got->{nul}->badflag, "$fmt read preserves badflag directly");
        is_deeply([ $got->{nul}->isbad->list ], [ 0, 1, 0, 1 ],
            "$fmt read preserves BAD mask directly");

        # Re-enabling badflag after Storable thaw recovers the BAD sentinels
        $refrozen->{nul}->badflag(1);
        is_deeply([ $refrozen->{nul}->isbad->list ], [ 0, 1, 0, 1 ],
            "$fmt -> Storable preserves BAD sentinels after badflag(1)");
        ok(abs($refrozen->{nul}->at(0) - 1.25) < 1e-12
           && abs($refrozen->{nul}->at(2) - 3.75) < 1e-12,
            "$fmt -> Storable preserves good values alongside BAD");
    }
};

subtest 'PDL::IO::FastRaw & PDL::IO::FlexRaw <-> Parquet & Arrow IPC' => sub {
    my %orig = (
        u8  => byte([ 1, 2, 3, 4, 5 ]),
        i32 => long([ -50, -10, 0, 10, 50 ]),
        f32 => float([ 0.5, 1.5, 2.5, 3.5, 4.5 ]),
        f64 => double([ 1.1, 2.2, 3.3, 4.4, 5.5 ]),
    );

    # FastRaw -> Parquet -> FastRaw
    my %from_fraw;
    for my $k (sort keys %orig) {
        my $f = File::Spec->catfile($dir, "in_$k.fraw");
        writefraw($orig{$k}, $f);
        $from_fraw{$k} = readfraw($f);
    }

    my $pq_path = File::Spec->catfile($dir, 'fastraw.parquet');
    ok(wparquet(\%from_fraw, $pq_path), 'wparquet from FastRaw ndarrays');
    my $pq = rparquet($pq_path);

    for my $k (sort keys %orig) {
        my $out_f = File::Spec->catfile($dir, "out_$k.fraw");
        writefraw($pq->{$k}, $out_f);
        my $back = readfraw($out_f);
        is($back->type->ioname, $orig{$k}->type->ioname, "FastRaw <-> Parquet dtype $k");
        ok(all($back == $orig{$k}), "FastRaw <-> Parquet values $k");
    }

    # FlexRaw -> Arrow IPC -> FlexRaw
    my $flex_in = File::Spec->catfile($dir, 'in.flex');
    my @keys = sort keys %orig;
    my $hdr = writeflex($flex_in, @orig{@keys});
    my @flex_read = readflex($flex_in, $hdr);
    my %from_flex;
    @from_flex{@keys} = @flex_read;

    my $ar_path = File::Spec->catfile($dir, 'flexraw.arrow');
    ok(warrow(\%from_flex, $ar_path), 'warrow from FlexRaw ndarrays');
    my $ar = rarrow($ar_path);

    my $flex_out = File::Spec->catfile($dir, 'out.flex');
    my $hdr2 = writeflex($flex_out, @{$ar}{@keys});
    my @flex_back = readflex($flex_out, $hdr2);
    for my $i (0 .. $#keys) {
        my $k = $keys[$i];
        is($flex_back[$i]->type->ioname, $orig{$k}->type->ioname, "FlexRaw <-> Arrow dtype $k");
        ok(all($flex_back[$i] == $orig{$k}), "FlexRaw <-> Arrow values $k");
    }
};

subtest 'PDL::IO::Misc (wcols/rcols) <-> Parquet & Arrow IPC' => sub {
    my $txt_in  = File::Spec->catfile($dir, 'cols_in.txt');
    my $txt_out = File::Spec->catfile($dir, 'cols_out.txt');
    my $pq_path = File::Spec->catfile($dir, 'cols.parquet');

    my $x = double([ 1.0, 2.0, 3.0, 4.0 ]);
    my $y = double([ 10.5, 20.5, 30.5, 40.5 ]);
    wcols($x, $y, $txt_in);

    my ($rx, $ry) = rcols($txt_in);
    ok(wparquet({ x => $rx, y => $ry }, $pq_path), 'wparquet from rcols');
    my $pq = rparquet($pq_path);

    wcols($pq->{x}, $pq->{y}, $txt_out);
    my ($bx, $by) = rcols($txt_out);
    ok(_approx_eq($bx, $x, 1e-9), 'wcols/rcols <-> Parquet column x preserved');
    ok(_approx_eq($by, $y, 1e-9), 'wcols/rcols <-> Parquet column y preserved');
};

subtest 'PDL::IO::FITS <-> Parquet & Arrow IPC' => sub {
    my $has_fits = eval { require PDL::IO::FITS; 1 };
    plan skip_all => 'PDL::IO::FITS not available' unless $has_fits;

    my $fits_in  = File::Spec->catfile($dir, 'in.fits');
    my $fits_out = File::Spec->catfile($dir, 'out.fits');
    my $pq_path  = File::Spec->catfile($dir, 'fits.parquet');
    my $ar_path  = File::Spec->catfile($dir, 'fits.arrow');

    my $flux = float([ 0.25, 1.5, 3.75, 8.0 ]);
    PDL::IO::FITS::wfits($flux, $fits_in);
    my $from_fits = PDL::IO::FITS::rfits($fits_in);

    ok(wparquet({ flux => $from_fits }, $pq_path), 'wparquet from FITS ndarray');
    ok(warrow({ flux => $from_fits },   $ar_path), 'warrow from FITS ndarray');

    my $pq = rparquet($pq_path);
    my $ar = rarrow($ar_path);

    PDL::IO::FITS::wfits($pq->{flux}, $fits_out);
    my $back = PDL::IO::FITS::rfits($fits_out);
    ok(_approx_eq($back, $flux, 1e-6), 'FITS <-> Parquet round-trip exact');
    ok(_approx_eq($ar->{flux}, $flux, 1e-6), 'FITS -> Arrow IPC exact');
};

subtest 'Cross-library Parquet spec check with PDL::IO::DuckDB (if installed)' => sub {
    my $has_duckdb = eval { require PDL::IO::DuckDB; 1 };
    plan skip_all => 'PDL::IO::DuckDB not installed' unless $has_duckdb;

    my $pq_from_arrow  = File::Spec->catfile($dir, 'arrow_to_duckdb.parquet');
    my $pq_from_duckdb = File::Spec->catfile($dir, 'duckdb_to_arrow.parquet');

    my $vals = double([ 10.5, 20.5, 30.5, 40.5 ]);
    $vals = $vals->setbadif(byte([ 0, 0, 1, 0 ]));

    ok(wparquet({
        id   => long([ 1, 2, 3, 4 ]),
        val  => $vals,
        name => [ 'one', 'two', undef, 'four' ],
    }, $pq_from_arrow), 'Arrow wrote Parquet for DuckDB');

    my $db = PDL::IO::DuckDB->new;
    my $res = $db->query_pdl(
        "SELECT id, val FROM read_parquet('$pq_from_arrow') WHERE val IS NOT NULL ORDER BY id"
    );
    is_deeply([ $res->{id}->list ], [ 1, 2, 4 ], 'DuckDB read Arrow Parquet non-null ids');
    ok(_approx_eq($res->{val}, double([ 10.5, 20.5, 40.5 ]), 1e-9),
        'DuckDB read Arrow Parquet double values');

    # Reverse direction: DuckDB writes Parquet -> Arrow reads + streams it
    $db->execute(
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

subtest 'Cross-library tensor check with PDL::IO::Safetensors (if installed)' => sub {
    my $has_st = eval { require PDL::IO::Safetensors; 1 };
    plan skip_all => 'PDL::IO::Safetensors not installed' unless $has_st;

    my $st_in  = File::Spec->catfile($dir, 'in.safetensors');
    my $st_out = File::Spec->catfile($dir, 'out.safetensors');
    my $pq_path = File::Spec->catfile($dir, 'st.parquet');

    my %tensors = (
        w => float([ 0.1, -0.2, 0.3, 0.4 ]),
        b => double([ 1.0, 2.0, 3.0, 4.0 ]),
    );
    PDL::IO::Safetensors::wsafetensors(\%tensors, $st_in);
    my $loaded = PDL::IO::Safetensors::rsafetensors($st_in);

    ok(wparquet($loaded, $pq_path), 'wparquet from Safetensors ndarrays');
    my $pq = rparquet($pq_path);

    PDL::IO::Safetensors::wsafetensors($pq, $st_out);
    my $back = PDL::IO::Safetensors::rsafetensors($st_out);
    ok(_approx_eq($back->{w}, $tensors{w}, 1e-6), 'Safetensors <-> Parquet float tensor exact');
    ok(_approx_eq($back->{b}, $tensors{b}, 1e-12), 'Safetensors <-> Parquet double tensor exact');
};

done_testing();
