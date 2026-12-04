use strict;
use warnings;
use Test::More;
use GO::Node;
use GO::TermFinderReport::Html;
use GO::TermFinderReport::Text;

my @results = map {
    my ($id, $term, $value, $observations) = @$_;
    {
        NODE => GO::Node->new(goid => $id, term => $term),
        PVALUE => $value,
        CORRECTED_PVALUE => $value,
        NUM_OBSERVATIONS => $observations,
        NUM_ANNOTATIONS => 2,
        TOTAL_NUM_ANNOTATIONS => 2,
        ANNOTATED_GENES => { DB1 => 'GENE1', DB2 => 'GENE2' },
    };
} (
    ['GO:9000001', 'Exact zero', 0, undef],
    ['GO:9000002', 'Simulation limit', 0.001, 0],
    ['GO:9000003', 'Observed hits', 0.002, 2],
    ['GO:9000004', 'Full precision', 0.0123456789, undef],
);

sub render {
    my ($report, %args) = @_;
    my $output = '';
    open my $handle, '>', \$output or die "Cannot open scalar output: $!";
    my $count = $report->print(
        pvalues => \@results, aspect => 'P', numGenes => 2, totalNum => 8,
        fh => $handle, %args,
    );
    close $handle or die "Cannot close scalar output: $!";
    return ($count, $output);
}

my $html = GO::TermFinderReport::Html->new;
my $text = GO::TermFinderReport::Text->new;

for my $format ([$html, 'pvalueCutOff'], [$text, 'cutoff']) {
    my ($report, $key) = @$format;
    my ($zero_count, $zero_output) = render($report, $key => 0);
    is($zero_count, 1, "$key zero includes only the exact zero");
    like($zero_output, qr/Exact zero/, "$key retains exact zero");
    unlike($zero_output, qr/Simulation limit/, "$key excludes positive results at zero cutoff");
    my ($boundary_count) = render($report, $key => 0.001);
    is($boundary_count, 2, "$key includes a result equal to the cutoff");
    my ($default_count) = render($report);
    is($default_count, 4, "$key omitted retains the default");
}

my (undef, $html_output) = render($html);
like($html_output, qr/&lt;0[.]001/, 'HTML retains the simulation limit');
my (undef, $plain) = render($text);
like($plain, qr/^CORRECTED P-VALUE\t<0[.]001$/m, 'Text displays the simulation limit');
like($plain, qr/^CORRECTED P-VALUE\t0[.]002$/m, 'Text displays observed simulations without a marker');
like($plain, qr/^CORRECTED P-VALUE\t0[.]0123456789$/m, 'Text preserves ordinary numeric precision');
my (undef, $tsv) = render($text, table => 1);
like($tsv, qr/^GO:9000002\tSimulation limit\t0[.]001\t/m, 'TSV retains a numeric corrected p-value');

my %raw = %{$results[-1]};
delete $raw{CORRECTED_PVALUE};
my $raw_results = [\%raw];
my @warnings;
{
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    for my $format ([$html, 'pvalueCutOff'], [$text, 'cutoff']) {
        my ($report, $key) = @$format;
        my ($above_cutoff) = render($report, pvalues => $raw_results, $key => 0.01);
        is($above_cutoff, 0, "$key filters an uncorrected p-value");
        my ($at_cutoff) = render($report, pvalues => $raw_results, $key => 0.0123456789);
        is($at_cutoff, 1, "$key includes an uncorrected p-value equal to the cutoff");
    }
    my (undef, $raw_html) = render($html, pvalues => $raw_results);
    like($raw_html, qr/0[.]01234 \(uncorrected\)/, 'HTML labels a raw p-value');
    my (undef, $raw_text) = render($text, pvalues => $raw_results);
    like($raw_text, qr/^UNCORRECTED P-VALUE\t0[.]0123456789$/m, 'Text displays a raw p-value');
    unlike($raw_text, qr/^CORRECTED P-VALUE/m, 'Text omits an unavailable corrected p-value');
    my (undef, $raw_tsv) = render($text, pvalues => $raw_results, table => 1);
    like($raw_tsv, qr/^GO:9000004\tFull precision\t\t0[.]0123456789\t/m, 'TSV leaves the corrected field empty');
}
is_deeply(\@warnings, [], 'Uncorrected report rows emit no warnings');

done_testing();
