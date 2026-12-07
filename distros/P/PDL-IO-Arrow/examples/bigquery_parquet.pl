#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use PDL;
use PDL::IO::Arrow qw(rparquet wparquet);

# BigQuery Parquet Export -> PDL::IO::Arrow example
#
# To export a BigQuery table or query result directly to Parquet:
#   bq extract --destination_format=PARQUET \
#     my_project:my_dataset.telemetry gs://my-bucket/telemetry-*.parquet
#   gcloud storage cp gs://my-bucket/telemetry-000000000000.parquet ./
#   perl examples/bigquery_parquet.pl ./telemetry-000000000000.parquet

my $pq_file = shift @ARGV;
my $dir;

if (!defined $pq_file) {
    # Self-contained synthetic BigQuery-style telemetry Parquet file
    $dir     = tempdir(CLEANUP => 1);
    $pq_file = "$dir/bq_telemetry.parquet";
    wparquet($pq_file, {
        event_ts   => long(1732900000, 1732900060, 1732900120, 1732900180),
        latency_ms => double(12.4, 18.7, 9.2, 41.5),
        bytes_sent => long(4096, 8192, 2048, 16384),
    });
    print "No Parquet path supplied; generated synthetic BigQuery export at $pq_file\n";
}

my $tbl = rparquet($pq_file);
print "Loaded columns: ", join(', ', sort keys %$tbl), "\n";
if (exists $tbl->{latency_ms}) {
    my $lat = $tbl->{latency_ms};
    print "latency_ms: count=", $lat->nelem,
          " avg=", sprintf('%.2f', $lat->avg),
          " max=", sprintf('%.2f', $lat->max), "\n";
}
