use 5.016;
use strict;
use warnings;
use Test::More;

my $project = $ENV{PDL_ML_GCP_PROJECT};
if (!defined $project || !length $project) {
    plan skip_all => 'Set PDL_ML_GCP_PROJECT to run live GCP smoke tests';
}

use PDL::ML::Cloud::VertexAI;
use PDL::ML::Cloud::BigQueryML;
use PDL::ML::Cloud::Pretrained;

my %auth_opts = (project => $project);
if (defined $ENV{PDL_ML_GCP_ACCESS_TOKEN} && length $ENV{PDL_ML_GCP_ACCESS_TOKEN}) {
    $auth_opts{access_token} = $ENV{PDL_ML_GCP_ACCESS_TOKEN};
}

my $vertex = PDL::ML::Cloud::VertexAI->new(%auth_opts);
my $models = $vertex->list_models;
is(ref($models), 'HASH', 'VertexAI->list_models returned hashref');

my $bq = PDL::ML::Cloud::BigQueryML->new(%auth_opts);
my $bq_res = $bq->query_to_pdl('SELECT 1 AS n, 2.5 AS x');
is($bq_res->{total_rows}, 1, 'BigQueryML->query_to_pdl returned 1 row');
is($bq_res->{columns}{n}->at(0), 1, 'n == 1');
is($bq_res->{columns}{x}->at(0), 2.5, 'x == 2.5');

if (defined $ENV{PDL_ML_GCP_GEMINI_MODEL} && length $ENV{PDL_ML_GCP_GEMINI_MODEL}) {
    my $gen = $vertex->generate_content($ENV{PDL_ML_GCP_GEMINI_MODEL}, 'Reply with OK.');
    is(ref($gen), 'HASH', 'VertexAI->generate_content returned hashref');
}

if ($ENV{PDL_ML_GCP_TEST_TRANSLATE}) {
    my $pre = PDL::ML::Cloud::Pretrained->new(%auth_opts);
    my $tr  = $pre->translate_text('Hello', 'es', source_language => 'en');
    is(ref($tr), 'HASH', 'Pretrained->translate_text returned hashref');
}

done_testing;
