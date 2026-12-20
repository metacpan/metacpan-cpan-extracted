use strict;
use warnings;
use lib 'lib';
use File::Temp qw(tempdir);
use Digest::SHA qw(sha256);
use IO::Compress::Gzip qw(gzip $GzipError);
use Path::Tiny qw(path);
use Test::Exception;
use Test::More;
use Pheno::Ranker;
use Pheno::Ranker::CLI;
use Pheno::Ranker::Compare::Encoding qw(binary_to_base64);
use Pheno::Ranker::Compare::Compact qw(load_reference);
use Pheno::Ranker::Compare::Packed qw(prepare_cohort);
use Pheno::Ranker::IO qw(read_json write_json);

my $dir = path(tempdir(CLEANUP => 1));
my $prefix = "$dir/cache";
my $compact = "$prefix.ref_binary_hash.compact.json";
my $cli = Pheno::Ranker::CLI->new(pod_file => 'bin/pheno-ranker');
my @source = ('-r', "$dir/source.json");
my @cached = ('--prp', $prefix);
my @patient = ('-t', "$dir/patient.json", '--sort-by', 'jaccard');

sub example {
    my ($id, @terms) = @_;
    return {
        id => $id, subject => {id => $id},
        phenotypicFeatures => [map {
            +{type => {id => sprintf('HP:%07d', $_), label => "Label $_"}}
        } @terms],
    };
}

# Nine positions cross a byte boundary. The last record is an all-zero vector.
write_json({filepath => $source[1], data => [
    example('R10', 1, 9), example('R2', 2 .. 8), example('R1', 1 .. 9),
    example('R3'),
]});
my $patient = example('target', 1, 2, 9, 10);
$patient->{phenotypicFeatures}[0]{type}{label} = 'Patient-only label';
write_json({filepath => $patient[1], data => $patient});

sub run_case {
    my ($name, @args) = @_;
    my $args = $cli->parse_args(@args, '--include-terms', 'phenotypicFeatures',
        '--out-file', "$dir/$name.txt");
    $args->{cli} = 0;
    Pheno::Ranker->new($args)->run;
}

sub same_file {
    my ($first, $second, $description) = @_;
    is path("$dir/$first")->slurp_raw, path("$dir/$second")->slurp_raw, $description;
}

run_case('fresh', @source, '--export', "$dir/standard");
run_case('compact', @source, '--export-compact', $prefix);
same_file('fresh.txt', 'compact.txt', 'compact export does not alter the matrix');
my @siblings = qw(glob_hash ref_hash coverage_stats labels);
for my $kind (@siblings) {
    same_file("standard.$kind.json", "cache.$kind.json", "$kind stays byte-identical");
}
ok !-e "$prefix.ref_binary_hash.json", 'compact export does not also write QR input';
my $data = read_json($compact);
is $data->{bit_length}, 9, 'bit length excludes padding';
is $data->{vectors}{R10}, binary_to_base64('100000001'), 'one packed vector per record';
is scalar keys %{$data->{vectors}}, 4, 'all records retained';

subtest 'precomputed shared counts are bound to ordered profiles' => sub {
    my ($rows) = load_reference(read_json($compact), read_json("$prefix.glob_hash.json"),
        read_json("$prefix.ref_hash.json"));
    my @ids = qw(R1 R2 R3 R10);
    my $identity = sha256(join '', map { $_ . "\0" . $rows->{$_}{packed} } @ids);
    my $pairs = pack 'C*', 7, 0, 2, 0, 0, 0;
    my $sidecar = "$prefix.intersections.bin.gz";
    my $save = sub { gzip \$_[0] => $sidecar or die $GzipError };
    for my $bad ('wrong format', 'PRIC1' . $identity . sha256($pairs) . substr($pairs, 1),
        'PRIC1' . $identity . sha256($pairs) . reverse($pairs),
        'PRIC1' . sha256('wrong order') . sha256($pairs) . $pairs) {
        $save->($bad);
        ok !prepare_cohort($rows, 'hamming', $compact)->{cached_pairs}, 'invalid cache ignored';
    }
    $save->('PRIC1' . $identity . sha256($pairs) . $pairs);
    my $log;
    {
        local *STDOUT;
        open STDOUT, '>', \$log or die $!;
        run_case('inverted', @cached, '--cohort-engine', 'inverted', '--verbose');
    }
    like $log, qr/Cohort engine: inverted/, 'explicit engine takes precedence over cached counts';
    like $log, qr/Feature matrix density: 50\.0000%/, 'verbose reports density before byte padding';
    unlike $log, qr/Using precomputed pair intersections/, 'pair cache is not used';
    same_file('fresh.txt', 'inverted.txt', 'index built from compact profiles matches fresh matrix');
    for my $metric (qw(hamming jaccard)) {
        my $cached = prepare_cohort($rows, $metric, $compact);
        my $plain = prepare_cohort($rows, $metric);
        ok $cached->{cached_pairs}, "$metric uses shared counts";
        for my $i (0 .. $#ids) {
            for my $j (0 .. $#ids) {
                next if $i == $j;
                is $cached->{score}->($i, $j), $plain->{score}->($i, $j), "$metric $i,$j";
            }
        }
    }
    local $rows->{R1} = $rows->{R2};
    ok !prepare_cohort($rows, 'hamming', $compact)->{cached_pairs}, 'changed profile rejected';
};

for my $metric (qw(hamming jaccard)) {
    for my $format (qw(dense mtx)) {
        my @opts = ('--similarity-metric-cohort', $metric, '--matrix-format', $format);
        run_case('direct', @source, @opts, '--cytoscape-json', "$dir/direct.json");
        run_case('cached', @cached, @opts, '--cytoscape-json', "$dir/cached.json");
        same_file('direct.txt', 'cached.txt', "$metric $format matrix");
        same_file('direct.json', 'cached.json', "$metric $format graph");
    }
}

run_case('expanded', @cached, '--export', "$dir/expanded");
for my $kind (@siblings, 'ref_binary_hash') {
    same_file("standard.$kind.json", "expanded.$kind.json", "$kind restored for standard consumers");
}

run_case('prepared', @source, @patient, '--export-compact', "$dir/prepared", '--align', "$dir/a");
ok !-e "$dir/prepared.tar_binary_hash.json" && !-e "$dir/prepared.alignment_hash.json",
    'patient and alignment not exported into the cache';
same_file('prepared.labels.json', 'cache.labels.json', 'target cannot replace cached reference labels');
same_file('prepared.ref_binary_hash.compact.json', 'cache.ref_binary_hash.compact.json',
    'patient and cohort export the same compact vectors');
gzip $compact => "$compact.gz" or die $GzipError;
unlink $compact or die $!;
run_case('cached-patient', @cached, @patient, '--align', "$dir/b", '--export', "$dir/qr");
run_case('direct-patient', @source, @patient, '--align', "$dir/c", '--export', "$dir/full");
run_case('rank-only', @cached, @patient);
same_file('cached-patient.txt', 'direct-patient.txt', 'gzipped compact ranking');
same_file('rank-only.txt', 'direct-patient.txt', 'packed overlap counts without alignment');
same_file("b.$_", "c.$_", "$_ alignment from compact reference") for qw(txt csv target.csv);
for my $kind (@siblings, qw(ref_binary_hash tar_hash tar_binary_hash alignment_hash)) {
    same_file("full.$kind.json", "qr.$kind.json", "$kind identical in patient mode");
}

subtest 'invalid or ambiguous inputs fail before scoring' => sub {
    my $glob = read_json("$prefix.glob_hash.json");
    my $ref = read_json("$prefix.ref_hash.json");
    for my $case (
        ['format', sub { $_[0]{format} = 'unknown' }, qr/format/],
        ['different width, same byte count', sub { $_[0]{bit_length}++ }, qr/dictionary/],
        ['different vocabulary', sub { $_[0]{feature_sha256} = 'bad' }, qr/dictionary/],
        ['missing ID', sub { delete $_[0]{vectors}{R1} }, qr/record IDs/],
        ['bad Base64', sub { $_[0]{vectors}{R1} .= '!' }, qr/Invalid compact vector/],
        ['short packed vector', sub { $_[0]{vectors}{R1} = binary_to_base64('1') }, qr/Invalid compact vector/],
        ['long packed vector', sub { $_[0]{vectors}{R1} = binary_to_base64('1' x 8000) }, qr/Invalid compact vector/],
        ['nonzero padding', sub { $_[0]{vectors}{R10} = binary_to_base64('1000000011') }, qr/does not match reference/],
        ['shifted bit', sub { $_[0]{vectors}{R10} = binary_to_base64('010000001') }, qr/does not match reference/],
    ) {
        my ($name, $edit, $message) = @$case;
        my $broken = read_json("$compact.gz");
        $edit->($broken);
        throws_ok { load_reference($broken, $glob, $ref) } $message, $name;
    }
    throws_ok { run_case('bad', @source, '--export', '--export-compact', "$dir/mixed") }
        qr/either --export/, 'cannot request both export formats';
    throws_ok { run_case('bad', @source, '--export-compact', "$dir/standard") }
        qr/separate prefixes/, 'standard files protected';
    throws_ok { run_case('bad', @cached, '--export', $prefix) }
        qr/separate prefixes/, 'gzipped compact files protected';
    throws_ok { run_case('bad', @source, '--weights', $source[1], '--export-compact', "$dir/weighted") }
        qr/unweighted/, 'no silent loss of weights';
    throws_ok { run_case('bad', @source, '--max-number-vars', 2, '--export-compact', "$dir/sampled") }
        qr/increase --max-number-vars/, 'no silent loss of sampled features';
    path("$prefix.ref_binary_hash.json")->spew_raw('{}');
    throws_ok { run_case('bad', @cached) } qr/Both standard and compact/, 'ambiguous prefix rejected';
};

done_testing;
