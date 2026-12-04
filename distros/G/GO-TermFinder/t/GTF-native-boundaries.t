use strict;
use warnings;
use Test::More;
use GO::AnnotationProvider::AnnotationParser;
use GO::OntologyProvider::OboParser;
use GO::TermFinder;

sub rejects {
    my ($operation, $message, $label) = @_;
    my $returned = eval { $operation->(); 1 };
    ok(!$returned, "$label raises a Perl error");
    like($@, $message, "$label reports the invalid argument");
}

my $class = 'GO::TermFinder::Native::Distributions';
my $distribution = $class->new(10);
rejects(sub { $class->new(-1) }, qr/nonnegative/, 'Negative cache size');
for my $value (1.5, 'NaN', 'Inf', 'not numeric', undef, 2147483648) {
    rejects(sub { $class->new($value) }, qr/integer/, 'Invalid cache size');
}

rejects(sub { $distribution->logFactorial(-1) }, qr/outside the cache/, 'Negative factorial index');
rejects(sub { $distribution->logFactorial(11) }, qr/outside the cache/, 'Factorial above cache');
rejects(sub { $distribution->logNCr(11, 2) }, qr/within the factorial cache/, 'Combination above cache');
rejects(sub { $distribution->logNCr(-1, 0) }, qr/within the factorial cache/, 'Combination with negative n');
rejects(sub { $distribution->logNCr(4, 5) }, qr/0 <= r <= n/, 'Combination with r greater than n');
rejects(sub { $distribution->logNCr(4, -1) }, qr/0 <= r <= n/, 'Combination with negative r');
my $combination = $distribution->logNCr(7, 3);
cmp_ok(abs($combination - log(35)), '<', 1e-12, 'Combination has its expected value');
is($distribution->logNCr(7, 3), $combination, 'Repeated combination returns the cached value');

for my $method (qw(hypergeometric pValueByHypergeometric)) {
    rejects(sub { $distribution->$method(1, 2, 3, 11) }, qr/outside the factorial cache/, "$method population above cache");
    rejects(sub { $distribution->$method(1, 2, 3, -1) }, qr/outside the factorial cache/, "$method negative population");
    rejects(sub { $distribution->$method(1, 11, 3, 10) }, qr/Hypergeometric arguments/, "$method sample larger than population");
    rejects(sub { $distribution->$method(1, 2, 11, 10) }, qr/Hypergeometric arguments/, "$method successes exceed population");
    rejects(sub { $distribution->$method(1, -2, 3, 10) }, qr/Hypergeometric arguments/, "$method negative sample");
    rejects(sub { $distribution->$method(1, 2, -1, 10) }, qr/Hypergeometric arguments/, "$method negative successes");
    rejects(sub { $distribution->$method(-1, 2, 3, 10) }, qr/Hypergeometric arguments/, "$method negative count");
    rejects(sub { $distribution->$method(1, 2.5, 3, 10) }, qr/integer/, "$method fractional sample");
}

is($distribution->hypergeometric(0, 4, 8, 10), 0, 'Exact count below support has probability zero');
is($distribution->hypergeometric(5, 4, 8, 10), 0, 'Exact count above sample size has probability zero');
is($distribution->hypergeometric(4, 5, 3, 10), 0, 'Exact count above successes has probability zero');
is($distribution->pValueByHypergeometric(0, 4, 8, 10), 1, 'Upper tail below support is one');
is($distribution->pValueByHypergeometric(2, 4, 8, 10), 1, 'Upper tail at minimum is one');
is($distribution->pValueByHypergeometric(5, 4, 8, 10), 0, 'Upper tail beyond sample size is zero');
is($distribution->pValueByHypergeometric(4, 5, 3, 10), 0, 'Upper tail beyond successes is zero');
cmp_ok(abs($distribution->pValueByHypergeometric(4, 4, 8, 10) - 1/3), '<', 1e-12,
    'Upper tail at maximum agrees with exact probability after errors');
my $large_distribution = $class->new(1000);
for my $sample (80, 100, 128) {
    my $near_one = $large_distribution->pValueByHypergeometric(1, $sample, 500, 1000);
    cmp_ok($near_one, '<=', 1, "A near-certain tail for sample $sample cannot exceed one");
    cmp_ok($near_one, '>', 1 - 1e-10, "The tail for sample $sample remains close to one");
}

my $annotation = GO::AnnotationProvider::AnnotationParser->new(annotationFile => 't/gene_association.test');
my $ontology = GO::OntologyProvider::OboParser->new(ontologyFile => 't/gene_ontology_edit.obo', aspect => 'P');
my %finder_args = (annotationProvider => $annotation, ontologyProvider => $ontology, aspect => 'P');
for my $value (-1, 1.5, 'NaN', 'Inf', 'not numeric', undef, 2147483648) {
    rejects(sub { GO::TermFinder->new(%finder_args, totalNumGenes => $value) },
        qr/totalNumGenes must be a nonnegative integer/, 'Invalid explicit population size');
}
rejects(sub { GO::TermFinder->new(%finder_args, totalNumGenes => [100]) },
    qr/totalNumGenes must be a nonnegative integer/, 'A reference is not a population size');
my $finder = GO::TermFinder->new(%finder_args, totalNumGenes => '100000');
is($finder->totalNumGenes, 100000, 'A valid integer string remains accepted');

done_testing();
