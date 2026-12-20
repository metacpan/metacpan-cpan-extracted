use strict;
use warnings;
use lib 'lib';
use File::Temp qw(tempdir);
use IO::Uncompress::Gunzip qw(gunzip $GunzipError);
use Path::Tiny qw(path);
use Test::Exception;
use Test::More;
use Pheno::Ranker;
use Pheno::Ranker::CLI;
use Pheno::Ranker::IO qw(write_json);

my $dir = path(tempdir(CLEANUP => 1));
my $cli = Pheno::Ranker::CLI->new(pod_file => 'bin/pheno-ranker');
my @records = map { +{id => "R\x{3b1}$_", subject => {id => "R$_"},
    phenotypicFeatures => [{type => {id => "HP:000000$_", label => "Label $_"}}]} } 1 .. 3;
# Avoid ties when comparing the output of two independent rankings byte for byte.
push @{ $records[1]{phenotypicFeatures} }, $records[0]{phenotypicFeatures}[0];
write_json({filepath => "$dir/source.json", data => \@records});
write_json({filepath => "$dir/target.json", data => $records[0]});
my @ref = ('-r', "$dir/source.json");

sub run_case {
    my ($name, @args) = @_;
    my $args = $cli->parse_args(@args, '--include-terms', 'phenotypicFeatures', '-o', "$dir/$name");
    $args->{cli} = 0;
    Pheno::Ranker->new($args)->run;
}

sub matches {
    my ($plain, $compressed) = @_;
    my $raw;
    gunzip "$dir/$compressed" => \$raw, Transparent => 0, Strict => 1 or die $GunzipError;
    my $expected = path($dir, $plain)->slurp_raw;
    if ($^O eq 'MSWin32' && $plain =~ /\.json\z/) {
        s/\r\n/\n/g for $raw, $expected;
    }
    is $raw, $expected, "$compressed decompresses to $plain";
}

for my $format (qw(dense mtx)) {
    for my $metric (qw(hamming jaccard)) {
        my @args = (@ref, '--matrix-format', $format, '--similarity-metric-cohort', $metric);
        run_case('matrix', @args);
        run_case('matrix.gz', @args, '--max-matrix-records-in-ram', 0);
        matches('matrix', 'matrix.gz');
    }
}
my @patient = (@ref, '-t', "$dir/target.json");
run_case('rank.txt', @patient, '--export', "$dir/plain");
run_case('rank.txt.gz', @patient, '--export', "$dir/compressed", '--gzip-exports');
matches('rank.txt', 'rank.txt.gz');
for my $kind (qw(glob_hash ref_hash coverage_stats labels ref_binary_hash tar_binary_hash tar_hash)) {
    matches("plain.$kind.json", "compressed.$kind.json.gz");
    ok !-e "$dir/compressed.$kind.json", "no redundant $kind file";
}
run_case('dense', @ref, '--export-compact', "$dir/cache", '--gzip-exports');
run_case('reused.gz', '--prp', "$dir/cache", '--gzip-exports', '--export', "$dir/qr");
matches('dense', 'reused.gz');
run_case('expanded', '--prp', "$dir/qr");
is path($dir, 'expanded')->slurp_raw, path($dir, 'dense')->slurp_raw,
   'gzipped compact references expand to reusable standard exports';
matches('plain.ref_binary_hash.json', 'qr.ref_binary_hash.json.gz');
throws_ok { run_case('invalid', @ref, '--gzip-exports') } qr/requires --export/, 'no silent no-op';
throws_ok { run_case('invalid', @ref, '--gzip-exports', '--export', "$dir/plain") }
    qr/separate prefixes/, 'older plain data cannot shadow compressed files';
done_testing;
