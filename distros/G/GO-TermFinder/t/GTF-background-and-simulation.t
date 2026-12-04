use strict;
use warnings;
use File::Temp qw(tempfile);
use IPC::Open2 qw(open2);
use Test::More;
use GO::AnnotationProvider::AnnotationParser;
use GO::OntologyProvider::OboParser;
use GO::TermFinder;

my ($obo, $obo_path) = tempfile(SUFFIX => '.obo', UNLINK => 1);
print {$obo} <<'OBO';
format-version: 1.2

[Term]
id: GO:0008150
name: biological_process
namespace: biological_process

[Term]
id: GO:9000001
name: test process
namespace: biological_process
is_a: GO:0008150
OBO
close $obo or die $!;

my ($gaf, $gaf_path) = tempfile(SUFFIX => '.gaf', UNLINK => 1);
for my $gene (qw(A B C D)) {
    my $term = $gene eq 'A' || $gene eq 'B' ? 'GO:0008150' : 'GO:9000001';
    print {$gaf} join("\t", 'TEST', $gene, $gene, '', $term, 'PMID:1', 'TAS', '',
        'P', '', '', 'gene', 'taxon:4932', '20261202', 'TEST'), "\n";
}
close $gaf or die $!;

my $ontology = GO::OntologyProvider::OboParser->new(ontologyFile => $obo_path, aspect => 'P');
my $annotation = GO::AnnotationProvider::AnnotationParser->new(annotationFile => $gaf_path);
my %args = (ontologyProvider => $ontology, annotationProvider => $annotation, aspect => 'P');
local $GO::TermFinder::WARNINGS = 0;

my $quiet_population = GO::TermFinder->new(%args, totalNumGenes => 2);
is($quiet_population->totalNumGenes, 4, 'Quiet mode also raises an undersized background to the annotation count');

my $expanded = GO::TermFinder->new(%args, totalNumGenes => 8);
my ($expanded_root) = $expanded->findTerms(genes => [qw(A B)], correction => 'none');
is($expanded_root->{NODE}->goid, 'GO:0008150', 'Direct hits produce an aspect-root hypothesis');
is($expanded_root->{TOTAL_NUM_ANNOTATIONS}, 2, 'Extra unannotated background genes do not count toward the aspect root');
cmp_ok(abs($expanded_root->{PVALUE} - 1/28), '<', 1e-12, 'Expanded background gives the exact direct-hit p-value');

my $plain = GO::TermFinder->new(%args);
my @all = $plain->findTerms(genes => [qw(A B C D)], correction => 'none');
my ($full_root) = grep { $_->{NODE}->goid eq 'GO:0008150' } @all;
is_deeply([map { $_->{NODE}->goid } @all], [qw(GO:0008150 GO:9000001)],
    'Equal p-values sort by GO identifier');
is_deeply([map { $_->{PVALUE} } @all], [1, 1], 'Both all-population hypotheses have equal p-values');
is($full_root->{NUM_ANNOTATIONS}, 2, 'Only two query genes directly annotate the aspect root');
is_deeply($full_root->{ANNOTATED_GENES}, { A => 'A', B => 'B' }, 'Reported genes match the direct aspect-root hits');
my @oversized = $plain->findTerms(genes => [qw(A B C D UNKNOWN)], correction => 'none');
is_deeply(\@oversized, [], 'Oversized queries return no results');
my @after = $plain->findTerms(genes => [qw(C D)], correction => 'none');
is($after[0]{NODE}->goid, 'GO:9000001', 'A valid query works after an oversized query');

my $restricted = GO::TermFinder->new(%args, population => [qw(A B UNKNOWN1 UNKNOWN2)]);
my @pool = $restricted->__samplingPopulation;
{
    no warnings qw(redefine once);
    local *GO::TermFinder::__listOfRandomGenes = sub {
        my (undef, $names) = @_;
        return [grep { /^(?:A|B)$|UNKNOWN1$/ } @$names];
    };
    my ($mixed) = $restricted->__runOneSimulation(\@pool, 3, scalar @pool);
    cmp_ok(abs($mixed->{PVALUE} - 0.5), '<', 1e-12, 'A mixed draw retains its unannotated member');
}
{
    no warnings qw(redefine once);
    local *GO::TermFinder::__listOfRandomGenes = sub {
        my (undef, $names) = @_;
        return [grep { /UNKNOWN[12]$/ } @$names];
    };
    my ($real) = $restricted->findTerms(genes => [qw(A B)], calculateFDR => 1);
    is($real->{FDR_RATE}, 1, 'All-unannotated simulation draws contribute at the same cutoff');
    is_deeply([sort $restricted->genesDatabaseIds], [qw(A B)], 'FDR restores the original query');
}

subtest 'A reused finder switches correction modes and recovers after a rejected query' => sub {
    my $finder = GO::TermFinder->new(%args, population => [qw(A B UNKNOWN1 UNKNOWN2)]);
    my ($bonferroni) = $finder->findTerms(genes => [qw(A B)], correction => 'bonferroni');
    cmp_ok(abs($bonferroni->{CORRECTED_PVALUE} - 1/6), '<', 1e-12,
        'Initial Bonferroni result has the exact one-hypothesis p-value');

    my ($simulated, $draws);
    $draws = 0;
    {
        no warnings qw(redefine once);
        local *GO::TermFinder::__listOfRandomGenes = sub {
            my (undef, $names) = @_;
            $draws++;
            return [grep { /^(?:A|B)$/ } @$names] if $draws % 2;
            return [grep { /^A$|UNKNOWN1$/ } @$names];
        };
        ($simulated) = $finder->findTerms(genes => [qw(A B OUTSIDE)],
            correction => 'simulation', calculateFDR => 1);
    }
    is($draws, 1050, 'Simulation correction and FDR each use their expected draw count');
    is($simulated->{NUM_OBSERVATIONS}, 500, 'Exactly half the correction draws meet the raw cutoff');
    is($simulated->{CORRECTED_PVALUE}, 0.5, 'Simulation correction supersedes Bonferroni');
    is($simulated->{FDR_OBSERVATIONS}, 0.5, 'The mean simulated discovery count is one half');
    is($simulated->{FDR_RATE}, 0.5, 'The same finder returns the expected FDR');
    is($simulated->{EXPECTED_FALSE_POSITIVES}, 0.5, 'The result includes the expected false positives');
    is_deeply([sort $finder->genesDatabaseIds], [qw(A B)], 'Simulations restore the real query IDs');
    is_deeply([$finder->discardedGenes], ['OUTSIDE'], 'Simulations restore the real discarded genes');

    my ($raw) = $finder->findTerms(genes => [qw(UNKNOWN1 UNKNOWN2)], correction => 'none');
    is($raw->{NODE}->goid, 'GO:XXXXXXX', 'The next query tests the unannotated node');
    cmp_ok(abs($raw->{PVALUE} - 1/6), '<', 1e-12, 'The raw probability uses the new query');
    my @stale_fields = grep { exists $raw->{$_} }
        qw(CORRECTED_PVALUE NUM_OBSERVATIONS FDR_OBSERVATIONS FDR_RATE EXPECTED_FALSE_POSITIVES);
    is_deeply(\@stale_fields, [], 'Uncorrected results carry no fields from the preceding simulation');
    is_deeply([$finder->discardedGenes], [], 'A fresh query clears the discarded gene list');

    my $returned = eval { $finder->findTerms(genes => ['OUTSIDE']); 1 };
    my $error = $@;
    ok(!$returned, 'An entirely out-of-population query is rejected');
    like($error, qr/None of the genes provided.*background population/, 'The rejection explains why');

    my ($recovered) = $finder->findTerms(genes => [qw(A B)]);
    is_deeply($recovered, $bonferroni, 'Default Bonferroni analysis works again after the rejected query');
    is($simulated->{CORRECTED_PVALUE}, 0.5, 'Later queries leave the earlier simulation result intact');
};

my ($genes, $genes_path) = tempfile(UNLINK => 1);
print {$genes} "C\nD\nD\n";
close $genes or die $!;
my $client = open2(my $output, my $input, $^X, '-Mblib', 'examples/termFinderClient.pl');
print {$input} join("\n", $obo_path, 'P', $gaf_path, $genes_path, 8, '');
close $input or die $!;
my $report = do { local $/; <$output> };
close $output or die $!;
waitpid($client, 0);
is($?, 0, 'The example client completes with duplicate input genes');
like($report, qr/^NUM_ANNOTATIONS\t2 of 2 in the list, vs 2 of 8 in the genome$/m,
    'The example client reports the effective query and background sizes');

subtest 'Invalid constructor and query arguments give actionable diagnostics' => sub {
    for my $key (sort keys %args) {
        my %incomplete = %args;
        delete $incomplete{$key};
        eval { GO::TermFinder->new(%incomplete) };
        like($@, qr/did not provide a \Q$key\E argument/, "Missing $key is diagnosed");
        eval { GO::TermFinder->new(%args, $key => undef) };
        like($@, qr/\Q$key\E argument is not defined/, "Undefined $key is diagnosed");
    }
    eval { GO::TermFinder->new(%args, population => ['A'], totalNumGenes => 4) };
    like($@, qr/mutually exclusive/, 'Population and total cannot both be specified');
    eval { $plain->findTerms() };
    like($@, qr/provide a genes argument/, 'Missing genes are diagnosed');
    eval { $plain->findTerms(genes => undef) };
    like($@, qr/genes argument is undefined/, 'Undefined genes are diagnosed');
    eval { $plain->findTerms(genes => ['A'], correction => 'invalid') };
    like($@, qr/invalid is not an allowed correction method/, 'Unknown correction is diagnosed');
    my @recovered = $plain->findTerms(genes => [qw(A B)], correction => 'none');
    ok(@recovered,
        'A valid query still works after validation errors');
};

subtest 'Warning mode describes how the background and query are reconciled' => sub {
    local $GO::TermFinder::WARNINGS = 1;
    my ($out, $err) = ('', '');
    open my $stdout, '>', \$out or die "Cannot capture output: $!";
    open my $stderr, '>', \$err or die "Cannot capture diagnostics: $!";
    my ($adjusted, @oversized, @retained);
    {
        local *STDOUT = $stdout;
        local *STDERR = $stderr;
        $adjusted = GO::TermFinder->new(%args, totalNumGenes => 2);
        @oversized = $adjusted->findTerms(genes => [qw(A A A a B C D UNKNOWN)], correction => 'none');
        @retained = $restricted->findTerms(genes => [qw(A B C)], correction => 'none');
    }
    is($adjusted->totalNumGenes, 4, 'The background expands to fit the annotation provider');
    is_deeply(\@oversized, [], 'The oversized query yields no terms');
    ok(@retained, 'The restricted query still reports terms for retained genes');
    like($err, qr/provider indicates there are 4, while the client indicated only 2/,
        'The diagnostic includes both population sizes');
    like($err, qr/counterpart in the background population.*\bC\b/s,
        'The diagnostic names genes outside the background');
    my @duplicate_warnings = $out =~ /gene name 'A' was used more than once/g;
    is(scalar @duplicate_warnings, 1, 'Repeated spellings generate one warning');
    like($out, qr/A represented by A, a/, 'Alternate spellings resolve to the same database ID');
    like($out, qr/name 'UNKNOWN' did not correspond/, 'The unknown gene is diagnosed');
    like($out, qr/No probabilities can be calculated/, 'The oversized query is diagnosed');
};

done_testing();
