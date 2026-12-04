use strict;
use warnings;
use Test::More;
use GO::Node;
use GO::TermFinderReport::Html;
use GO::TermFinderReport::Text;

my $result = {
    NODE => GO::Node->new(goid => 'GO:9000001', term => 'Test process'),
    PVALUE => 0.005,
    CORRECTED_PVALUE => 0.01,
    NUM_ANNOTATIONS => 2,
    TOTAL_NUM_ANNOTATIONS => 5,
    ANNOTATED_GENES => { DB1 => 'GENE1', DB2 => 'GENE2' },
    FDR_RATE => 0.125,
    EXPECTED_FALSE_POSITIVES => 0.25,
};

sub render {
    my ($report, %options) = @_;
    my $output = '';
    open my $handle, '>', \$output or die "Cannot open scalar output: $!";
    my $count = $report->print(pvalues => [$result], aspect => 'P',
        numGenes => 4, totalNum => 20, fh => $handle, %options);
    close $handle or die "Cannot close scalar output: $!";
    return ($count, $output);
}

my $html = GO::TermFinderReport::Html->new;
my ($html_count, $html_report) = render($html,
    goidUrl => 'https://example.invalid/term/<REPLACE_THIS>',
    geneUrl => 'https://example.invalid/gene/<REPLACE_THIS>');
is($html_count, 1, 'HTML emits the selected result');
like($html_report, qr{href="https://example[.]invalid/term/GO:9000001"}i, 'HTML links the GO identifier');
like($html_report, qr{href="https://example[.]invalid/gene/GENE1"}i, 'HTML links the first gene');
like($html_report, qr{href="https://example[.]invalid/gene/GENE2"}i, 'HTML links the second gene');
like($html_report, qr/FDR.*False Positives/s, 'HTML includes the FDR column headings');
like($html_report, qr/12[.]50%.*0[.]25/s, 'HTML prints the FDR and expected false positives');
my ($no_rows, $empty_html) = render($html, pvalueCutOff => 0.001);
is($no_rows, 0, 'HTML reports zero rows at a stricter cutoff');
is($empty_html, '', 'HTML omits the empty table');

my %without_fdr = %{$result};
delete @without_fdr{qw(FDR_RATE EXPECTED_FALSE_POSITIVES)};
$without_fdr{NODE} = GO::Node->new(goid => 'GO:9000002', term => 'Without FDR');
$without_fdr{CORRECTED_PVALUE} = 0.007;
my ($mixed_count, $mixed_html) = render($html, pvalues => [\%without_fdr, $result]);
is($mixed_count, 2, 'Both results appear when only one has FDR values');
my @html_rows = grep { /Test process|Without FDR/ } $mixed_html =~ m{<tr\b[^>]*>(.*?)</tr>}gsi;
my @cells = map { [m{<td\b[^>]*>(.*?)</td>}gsi] } @html_rows;
is_deeply([map { scalar @$_ } @cells], [7, 7], 'Mixed FDR rows have the same number of cells');
is_deeply([@{$cells[0]}[4, 5]], ['', ''], 'The row without FDR has blank cells in both FDR columns');
like($cells[0][6], qr/GENE1/, 'Genes stay in the last column');
my (undef, $undefined_fdr_html) = render($html,
    pvalues => [{ %without_fdr, FDR_RATE => undef }, $result]);
like($undefined_fdr_html, qr{Without FDR.*?</td>(?:<td>[^<]*</td>){3}<td></td><td></td><td>}si,
    'An explicitly undefined FDR also leaves the optional cells blank');
my ($filtered_count, $filtered_html) = render($html, pvalues => [\%without_fdr, $result], pvalueCutOff => 0.008);
is($filtered_count, 1, 'A cutoff can exclude the only FDR result');
unlike($filtered_html, qr/<th\b[^>]*>FDR<\/th>/i, 'A filtered-out FDR result does not add columns');

my $text = GO::TermFinderReport::Text->new;
my (undef, $plain) = render($text);
like($plain, qr/^FDR_RATE\t12[.]50%$/m, 'Text prints the FDR percentage');
like($plain, qr/^EXPECTED_FALSE_POSITIVES\t0[.]25$/m, 'Text prints the expected false positives');
my ($tsv_count, $tsv) = render($text, table => 1);
is($tsv_count, 1, 'TSV emits the selected result');
my ($header, $row) = split /\n/, $tsv;
my @fields = split /\t/, $row, -1;
is(scalar @fields, scalar(split /\t/, $header), 'TSV row matches the column count in its header');
is_deeply([@fields[4..9]], [2, 4, 5, 20, '12.50%', '0.25'],
    'TSV populates the count, population, and FDR columns');

subtest 'Reporters diagnose missing required arguments' => sub {
    my %required = (pvalues => [$result], aspect => 'P', numGenes => 4, totalNum => 20);
    for my $case ([$html, qw(pvalues aspect numGenes totalNum)], [$text, qw(pvalues numGenes totalNum)]) {
        my ($report, @keys) = @{$case};
        for my $key (@keys) {
            my %incomplete = %required;
            delete $incomplete{$key};
            eval { $report->print(%incomplete) };
            my $argument = $key eq 'numGenes' ? qr/numGenes?/ : qr/\Q$key\E/;
            like($@, qr/must supply a $argument argument/, ref($report) . " requires $key");
        }
    }
};

subtest 'HTML FDR results may omit the expected false positives' => sub {
    my %partial = %{$result};
    delete $partial{EXPECTED_FALSE_POSITIVES};
    my ($count, $output) = render($html, pvalues => [\%partial]);
    is($count, 1, 'The result with partial FDR fields is displayed');
    my ($genes) = $output =~ m{<td>12[.]50%</td><td></td><td>([^<]*)</td>}i;
    ok(defined $genes, 'The expected false-positive cell is blank');
    is_deeply([sort split /,\s*/, $genes // ''], [qw(GENE1 GENE2)],
        'Both genes stay in the last column');
};

subtest 'Reports default to standard output' => sub {
    for my $case ([$html, qr/Test process \(GO:9000001\)/], [$text, qr/^GOID\tGO:9000001$/m]) {
        my ($report, $content) = @{$case};
        my $output = '';
        open my $stdout, '>', \$output or die "Cannot capture output: $!";
        {
            local *STDOUT = $stdout;
            $report->print(pvalues => [$result], aspect => 'P', numGenes => 4, totalNum => 20);
        }
        like($output, $content, ref($report) . ' prints to standard output by default');
    }
};

subtest 'Text and TSV handle optional FDR values' => sub {
    my %partial = (%{$result}, EXPECTED_FALSE_POSITIVES => undef);
    my %unavailable = (%{$result}, FDR_RATE => undef);
    my @warnings;
    my ($partial_text, $tsv);
    {
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        (undef, $partial_text) = render($text, pvalues => [\%partial]);
        (undef, $tsv) = render($text, table => 1, pvalues => [\%partial, \%unavailable]);
    }
    like($partial_text, qr/^FDR_RATE\t12[.]50%$/m, 'A defined FDR is displayed');
    unlike($partial_text, qr/^EXPECTED_FALSE_POSITIVES\t/m, 'An unavailable count is omitted');
    my (undef, @rows) = split /\n/, $tsv;
    my @fdr_fields = map { my @fields = split /\t/, $_, -1; [@fields[8, 9]] } @rows;
    is_deeply(\@fdr_fields, [['12.50%', ''], ['', '']], 'TSV preserves blank optional cells');
    is_deeply(\@warnings, [], 'Optional missing values generate no warnings');
};

done_testing();
