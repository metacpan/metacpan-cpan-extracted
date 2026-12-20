use strict;
use warnings;
use lib qw(lib t/lib);
use File::Temp qw(tempdir);
use IO::Uncompress::Gunzip qw(gunzip $GunzipError);
use Path::Tiny qw(path);
use Test::Exception;
use Test::More;
use Test::PhenoRanker qw(fixture);
use Pheno::Ranker;
use Pheno::Ranker::CLI;
use Pheno::Ranker::Compare::Packed qw(prepare_cohort);
use Pheno::Ranker::Compare::Prepare qw(feature_matrix_stats);
use Pheno::Ranker::IO qw(read_json);

my $dir = path(tempdir(CLEANUP => 1));
my $cli = Pheno::Ranker::CLI->new(pod_file => 'bin/pheno-ranker');
my @source = ('-r', "$dir/records.json", '--config', "$dir/config.yaml", '--exclude-terms', 'id');
$dir->child('config.yaml')->spew_raw(<<'YAML');
format: JSON
primary_key: id
allowed_terms: [id, group, kind, ignored]
YAML
$dir->child('records.json')->spew_raw(<<'JSON');
[
  {"id":"R10","group":"x","kind":"a"},
  {"id":"R2","group":"x","kind":"b","ignored":"z"},
  {"id":"R3","group":"y","kind":"a"},
  {"id":"R4","ignored":"z"},
  {"id":"R5"}
]
JSON
$dir->child('weights.yaml')->spew_raw("group: 5\nkind: 2\nignored: 0\n");

sub run_case {
    my ($name, @args) = @_;
    my $args = $cli->parse_args(@args, '-o', "$dir/$name");
    $args->{cli} = 0;
    my $ranker = Pheno::Ranker->new($args);
    $ranker->run;
    return $ranker->run_summary;
}

sub content {
    my ($name) = @_;
    return $dir->child($name)->slurp_raw unless $name =~ /\.gz\z/;
    my $bytes;
    gunzip "$dir/$name" => \$bytes, Transparent => 0, Strict => 1 or die $GunzipError;
    return $bytes;
}

is(Pheno::Ranker->new({})->cohort_engine, 'auto', 'automatic selection is the default');
throws_ok { run_case('bad', @source, '--cohort-engine', 'other') }
    qr/--cohort-engine must be auto, packed or inverted/, 'unknown engine rejected';
throws_ok { run_case('bad', @source, '--cohort-engine', 'inverted', '-t', "$dir/records.json") }
    qr/only works in cohort mode/, 'patient mode rejects a cohort-only option';
ok !-e "$dir/bad", 'invalid flags write no results';

subtest 'distinct features, not weighted bits or pairwise scores' => sub {
    my $report = run_case('weighted', @source, '--weights', "$dir/weights.yaml", '--export', "$dir/stats");
    my $coverage = read_json("$dir/stats.coverage_stats.json");
    is $report->{cohort_engine}, 'packed', 'small dense reference uses packed';
    is $coverage->{cohort_size}, 5, 'original coverage remains available';
    is_deeply $coverage->{feature_matrix}, {
        records => 5, global_variables => 4, average_variables_per_record => 1.2,
        density_percent => 30, average_shared_variables_per_pair => 0.2,
    }, 'six present features and two shared positions over ten pairs, including empty records';
    is_deeply $report->{feature_matrix}, $coverage->{feature_matrix}, 'run and reference statistics agree';
    my $sample = run_case('sample', @source, '--weights', "$dir/weights.yaml",
        '--max-number-vars', 2, '--export', "$dir/subset");
    my $vectors = read_json("$dir/subset.ref_binary_hash.json");
    my $ones = 0;
    for (values %$vectors) { $ones += $_->{binary_digit_string} =~ tr/1/1/ }
    is $sample->{feature_matrix}{global_variables}, 2, 'only retained variables are counted';
    is $sample->{feature_matrix}{density_percent}, 100 * $ones / 10, 'sampled keys do not inflate density';
    my $single = feature_matrix_stats({}, {one=>{}});
    ok !defined $single->{average_shared_variables_per_pair}, 'one record has no pairs';
    ok !defined $single->{density_percent}, 'a zero-width matrix has no density';
    is feature_matrix_stats({a=>1}, {one=>{},two=>{}})->{density_percent}, 0, 'zero density is distinct from undefined';
};

subtest 'auto uses weighted density and overlap, not padded width' => sub {
    my %rows;
    for my $i (0 .. 99) {
        my $bits = '0' x 100;
        substr($bits, ($i % 20) * 5, 5) = '11111';
        $rows{"R$i"} = {binary_digit_string_weighted => $bits};
    }
    for my $metric (qw(hamming jaccard)) {
        my $auto = prepare_cohort(\%rows, $metric);
        is $auto->{engine}, 'inverted', "$metric: sparse at exactly 5%";
        my $packed = prepare_cohort(\%rows, $metric, undef, 'packed');
        is $packed->{engine}, 'packed', 'explicit override wins';
        my $scores = $auto->{row}->(0,0);
        is_deeply $scores, [$auto->{diagonal}, map {$packed->{score}->(0,$_)} 1..99],
            'automatic row matches packed scores';
    }
    substr($rows{R0}{binary_digit_string_weighted}, 5, 1) = '1';
    is prepare_cohort(\%rows,'hamming')->{engine}, 'packed', 'one position above 5% excludes four padding bits';
    $_->{binary_digit_string_weighted} = '1111' . ('0' x 96) for values %rows;
    is prepare_cohort(\%rows,'hamming')->{engine}, 'packed', 'four ubiquitous positions outweigh low density';
    is prepare_cohort(\%rows,'hamming',undef,'inverted')->{engine}, 'inverted', 'explicit index override wins';
};

subtest 'CLI log reports actual engine without exports' => sub {
    my $log = "$dir/cli.json";
    is system($^X, 'bin/pheno-ranker', @source, '--log', $log, '-o', "$dir/log.txt"), 0, 'CLI completes';
    my $summary = read_json($log)->{summary};
    is $summary->{feature_matrix}{records}, 5, 'record count in CLI log';
    is $summary->{cohort_engine}, 'packed', 'reports resolved engine rather than auto';
};

subtest 'the new engine indexes final weighted positions' => sub {
    my $records = {
        R2 => {binary_digit_string_weighted => '111110011'},
        R10 => {binary_digit_string_weighted => '111111100'},
        R1 => {binary_digit_string_weighted => '000000000'},
    };
    my $index = prepare_cohort($records, 'hamming', undef, 'inverted');
    is_deeply $index->{ids}, [qw(R1 R2 R10)], 'same natural ID order';
    is_deeply $index->{row}->(1, 0), [7, 0, 4], 'five shared weighted positions';
    my $other = prepare_cohort($records, 'jaccard', undef, 'inverted');
    is_deeply $other->{row}->(1, 0), ['0.000000', 1, '0.555556'], 'Jaccard is five ninths';
    is_deeply $index->{row}->(0, 0), [0, 7, 7], 'no shared counts leak between rows';
    local $records->{R2}{binary_digit_string_weighted} = '11';
    throws_ok { prepare_cohort($records, 'hamming', undef, 'inverted') }
        qr/same length/, 'unequal lengths rejected';
};

for my $metric (qw(hamming jaccard)) {
    my @metric = ('--similarity-metric-cohort', $metric);
    for my $case (qw(weighted sampled multi)) {
        subtest "$metric: $case" => sub {
            my @args = $case eq 'multi'
              ? ('-r', fixture('individuals.json'), fixture('individuals.json'),
                  '--append-prefixes', 'left', 'right', '--include-terms', 'phenotypicFeatures')
              : (@source, '--weights', "$dir/weights.yaml");
            push @args, '--max-number-vars', 2 if $case eq 'sampled';
            my @filter = $metric eq 'hamming' ? ('--graph-max-weight', 4) : ('--graph-min-weight', 0.3);
            for my $engine (qw(packed inverted)) {
                run_case("$engine.txt.gz", @args, @metric, '--cohort-engine', $engine,
                    '--cytoscape-json', "$dir/$engine.graph.json", @filter,
                    '--export', "$dir/$engine", '--gzip-exports');
                run_case("$engine.mtx.gz", '--prp', "$dir/$engine", @metric,
                    '--cohort-engine', $engine, '--matrix-format', 'mtx');
            }
            for my $suffix (qw(txt.gz mtx.gz graph.json glob_hash.json.gz ref_hash.json.gz
                               coverage_stats.json.gz labels.json.gz ref_binary_hash.json.gz)) {
                is content("inverted.$suffix"), content("packed.$suffix"), "$suffix matches packed";
            }
        };
    }
}

subtest 'compact exports and graph statistics' => sub {
    for my $engine (qw(packed inverted)) {
        run_case("$engine.txt", @source, '--cohort-engine', $engine,
            '--export-compact', "$dir/$engine-cache", '--cytoscape-json', "$dir/$engine.json",
            '--graph-stats', "$dir/$engine.stats");
        run_case("$engine.reused", '--prp', "$dir/$engine-cache", '--cohort-engine', $engine);
        is content("$engine.reused"), content("$engine.txt"), "$engine uses compact reference";
    }
    is content('inverted.txt'), content('packed.txt'), 'compact source matrix';
    is content('inverted.json'), content('packed.json'), 'unfiltered graph';
    is content('inverted-cache.ref_binary_hash.compact.json'),
       content('packed-cache.ref_binary_hash.compact.json'), 'compact vectors identical';
    # Graph may enumerate tied paths in a different order.
    for my $engine (qw(packed inverted)) {
        like content("$engine.stats"), qr/^Number of edges: 10\s*$/m, "$engine graph statistics";
    }
};

done_testing;
