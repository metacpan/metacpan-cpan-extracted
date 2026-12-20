
use strict;
use warnings;
use utf8;
use Test::More;
use File::Temp qw(tempfile);
use PDL::LiteF;
use PDL::Bad;
use PDL::IO::Arrow qw(
    rarrow warrow rparquet wparquet
    open_arrow_stream open_parquet_stream
);

subtest 'UTF-8 string columns and nullable numeric PDL badvals (Parquet & Arrow IPC)' => sub {
    my ($pfh, $pq_path) = tempfile(SUFFIX => '.parquet', UNLINK => 1); close $pfh;
    my ($afh, $ar_path) = tempfile(SUFFIX => '.arrow',   UNLINK => 1); close $afh;

    my $scores = double([ 1.5, 2.5, 3.5, 4.5 ]);
    $scores = $scores->setbadif(byte([ 0, 1, 0, 0 ]));

    my $tbl = {
        id     => long([ 10, 20, 30, 40 ]),
        score  => $scores,
        label  => [ 'alpha', undef, "caf\x{e9}", 'delta' ],
    };

    ok(wparquet($tbl, $pq_path), 'wparquet with UTF-8 strings + badvals');
    my $pq = rparquet($pq_path);
    is_deeply($pq->{label}, [ 'alpha', undef, "caf\x{e9}", 'delta' ], 'Parquet UTF-8 + undef round-trip');
    ok($pq->{score}->badflag, 'Parquet nullable numeric sets badflag');
    ok($pq->{score}->isbad->at(1),  'Parquet index 1 is BAD');
    ok($pq->{score}->isgood->at(0), 'Parquet index 0 is good');
    ok(abs($pq->{score}->at(2) - 3.5) < 1e-6, 'Parquet non-null value preserved');

    ok(warrow($tbl, $ar_path), 'warrow with UTF-8 strings + badvals');
    my $ar = rarrow($ar_path);
    is_deeply($ar->{label}, [ 'alpha', undef, "caf\x{e9}", 'delta' ], 'Arrow IPC UTF-8 + undef round-trip');
    ok($ar->{score}->badflag, 'Arrow IPC nullable numeric sets badflag');
    ok($ar->{score}->isbad->at(1), 'Arrow IPC index 1 is BAD');
};

subtest 'Column projection in rparquet and rarrow' => sub {
    my ($pfh, $pq_path) = tempfile(SUFFIX => '.parquet', UNLINK => 1); close $pfh;
    wparquet({ a => long([1, 2]), b => float([3, 4]), c => [ 'x', 'y' ] }, $pq_path);

    my $proj = rparquet($pq_path, columns => [ 'a', 'c' ]);
    is_deeply([ sort keys %$proj ], [ 'a', 'c' ], 'column projection returns only requested columns');
    is_deeply($proj->{c}, [ 'x', 'y' ], 'projected string column intact');

    eval { rparquet($pq_path, columns => [ 'nonexistent' ]) };
    like($@, qr/Column not found/, 'unknown projected column croaks');
};

subtest 'RecordBatch streaming (Parquet & Arrow IPC) and C Data Interface export' => sub {
    my ($pfh, $pq_path) = tempfile(SUFFIX => '.parquet', UNLINK => 1); close $pfh;
    my ($afh, $ar_path) = tempfile(SUFFIX => '.arrow',   UNLINK => 1); close $afh;

    my $tbl = {
        id   => sequence(long, 10),
        text => [ map { "row-$_" } (0 .. 9) ],
        val  => sequence(float, 10) * 0.5,
    };
    wparquet($tbl, $pq_path);
    warrow($tbl, $ar_path);

    for my $case (
        [ 'parquet', sub { open_parquet_stream($pq_path, columns => [ 'id', 'text' ], batch_size => 3) } ],
        [ 'arrow',   sub { open_arrow_stream($ar_path,   columns => [ 'id', 'text' ], batch_size => 3) } ],
    ) {
        my ($label, $opener) = @$case;
        my $st = $opener->();
        my (@sizes, @seen_ids, @seen_text);
        while (my $batch = $st->next_batch) {
            is_deeply([ sort keys %$batch ], [ 'id', 'text' ], "$label batch projected to id+text");
            push @sizes,     $batch->{id}->nelem;
            push @seen_ids,  $batch->{id}->list;
            push @seen_text, @{ $batch->{text} };
        }
        is_deeply(\@sizes,     [ 3, 3, 3, 1 ],                  "$label streamed in batches of 3,3,3,1");
        is_deeply(\@seen_ids,  [ 0 .. 9 ],                      "$label all 10 ids streamed in order");
        is_deeply(\@seen_text, [ map { "row-$_" } (0 .. 9) ],   "$label all 10 strings streamed in order");
        ok($st->close, "$label stream closed cleanly");
    }

    # Export Arrow C Data Interface ArrowArrayStream pointer
    my $st2   = open_parquet_stream($pq_path, batch_size => 5);
    my $c_ptr = $st2->export_c_stream;
    ok(defined $c_ptr && $c_ptr != 0, 'export_c_stream returned non-zero ArrowArrayStream pointer');
    ok(PDL::IO::Arrow::Stream->free_c_stream($c_ptr), 'free_c_stream released exported stream');
    $st2->close;

    eval { open_parquet_stream('/nonexistent/file.parquet') };
    like($@, qr/Failed to open/, 'missing file croaks on stream open');
};

done_testing();
