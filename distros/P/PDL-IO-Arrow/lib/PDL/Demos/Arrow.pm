package PDL::Demos::Arrow;

use strict;
use warnings;

sub info { ('arrow', 'Apache Arrow IPC & Parquet I/O for PDL ndarrays') }

my @demo = (
[comment => q|
Welcome to the PDL::IO::Arrow demo!

PDL::IO::Arrow reads and writes Apache Arrow IPC (.arrow / .feather)
and Apache Parquet (.parquet) columnar tables directly as PDL ndarrays.
|],

[act => q|
use PDL;
use PDL::IO::Arrow qw(rarrow warrow rparquet wparquet);
use File::Temp qw(tempdir);

my $dir = tempdir(CLEANUP => 1);
my $table = {
    id    => long(1, 2, 3, 4, 5),
    score => double(0.91, 0.84, 0.77, 0.95, 0.88),
};

my $arrow_file = "$dir/scores.arrow";
warrow($arrow_file, $table);
my $loaded = rarrow($arrow_file);
print "Arrow IPC round-trip:\n";
print "  id    = $loaded->{id}\n";
print "  score = $loaded->{score}\n";
|],

[act => q|
# Parquet works the same way for compressed columnar storage:
my $pq_file = "$dir/scores.parquet";
wparquet($pq_file, $table);
my $pq = rparquet($pq_file);
print "Parquet round-trip:\n";
print "  id    = $pq->{id}\n";
print "  score = $pq->{score}\n";
print "  mean score = ", $pq->{score}->avg, "\n";
|],

[comment => q|
BigQuery workflow tip: export any BigQuery table or query directly to
Parquet and load it straight into PDL ndarrays:

  bq extract --destination_format=PARQUET \
    my_project:my_dataset.telemetry gs://my-bucket/telemetry-*.parquet
  gcloud storage cp gs://my-bucket/telemetry-000000000000.parquet ./
  perl -MPDL -MPDL::IO::Arrow=rparquet \
    -e 'my $t = rparquet("telemetry-000000000000.parquet"); print $t->{latency_ms}->avg, "\n"'

See examples/bigquery_parquet.pl and `perldoc PDL::IO::Arrow` for more!
|],
);

sub demo { @demo }

1;
