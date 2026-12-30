use 5.016;
use strict;
use warnings;
use Test::More;
use Test::PDL;
use JSON::PP ();
use PDL::LiteF;
use PDL::ML::Cloud::VertexAI;

my @calls;
my $next_response;
my $mock_http = sub {
    my ($method, $url, $opts) = @_;
    push @calls, { method => $method, url => $url, opts => $opts };
    my $payload = defined $next_response
        ? $next_response
        : { ok => 1, method => $method, url => $url };
    $next_response = undef;
    return {
        success => 1,
        status  => 200,
        reason  => 'OK',
        content => JSON::PP::encode_json($payload),
    };
};

my $client = PDL::ML::Cloud::VertexAI->new(
    project      => 'my-gcp-proj',
    location     => 'us-central1',
    access_token => 'secret-token-xyz',
    http_client  => $mock_http,
);

my $lm = $client->list_models;
is($lm->{ok}, 1, 'list_models succeeded');
like($calls[-1]{url}, qr{\Ahttps://us-central1-aiplatform\.googleapis\.com/v1/projects/my-gcp-proj/locations/us-central1/models\z},
    'list_models hits expected Vertex AI URL');
is($calls[-1]{opts}{headers}{Authorization}, 'Bearer secret-token-xyz', 'Authorization header sent');

$client->upload_model(model => { displayName => 'm1' });
like($calls[-1]{url}, qr{/models:upload\z}, 'upload_model URL');

$client->merge_version_aliases(model_id => '12345', versionAliases => ['production']);
like($calls[-1]{url}, qr{/models/12345:mergeVersionAliases\z}, 'merge_version_aliases URL');

$client->explain('ep-1', [ { x => 1 } ]);
like($calls[-1]{url}, qr{/endpoints/ep-1:explain\z}, 'explain URL');

$client->create_tuning_job(displayName => 'hpt-1');
like($calls[-1]{url}, qr{/hyperparameterTuningJobs\z}, 'create_tuning_job URL');

$client->suggest_trials('study-9', suggestionCount => 2);
like($calls[-1]{url}, qr{/studies/study-9/trials:suggest\z}, 'suggest_trials URL');

$client->report_monitoring_alert(displayName => 'mon-1');
like($calls[-1]{url}, qr{/modelDeploymentMonitoringJobs\z}, 'report_monitoring_alert URL');

$client->sanitize_prompt('tmpl-1', 'hello');
like($calls[-1]{url}, qr{modelarmor\.us-central1\.rep\.googleapis\.com/.*/templates/tmpl-1:sanitizeUserPrompt\z},
    'sanitize_prompt URL');

$client->sanitize_response('tmpl-1', 'world');
like($calls[-1]{url}, qr{:sanitizeModelResponse\z}, 'sanitize_response URL');

$client->deidentify_pii('alice@example.com');
like($calls[-1]{url}, qr{dlp\.googleapis\.com/v2/projects/my-gcp-proj/locations/us-central1/content:deidentify\z},
    'deidentify_pii URL');

# predict with 2D PDL ndarray and as_pdl => 1
$next_response = { predictions => [ [0.1, 0.9], [0.8, 0.2] ] };
my $X = pdl(double, [ [1, 2], [3, 4] ]);
my $pred = $client->predict('ep-2', $X, as_pdl => 1, parameters => { threshold => 0.5 });
like($calls[-1]{url}, qr{/endpoints/ep-2:predict\z}, 'predict URL');
my $sent = JSON::PP::decode_json($calls[-1]{opts}{content});
ok(!exists $sent->{as_pdl}, 'as_pdl stripped from JSON payload');
is_deeply($sent->{instances}, [ [1, 2], [3, 4] ], '2D PDL converted to row-major instances');
is($sent->{parameters}{threshold}, 0.5, 'parameters forwarded');
ok(defined $pred->{predictions_pdl}, 'predictions_pdl attached');
is_pdl($pred->{predictions_pdl}, pdl(double, [ [0.1, 0.9], [0.8, 0.2] ]), '2D predictions_pdl matches');

# predict with 1D PDL ndarray and non-numeric AutoML predictions
$next_response = { predictions => [ { classes => ['cat'], scores => [0.95] } ] };
my $pred_automl = $client->predict('ep-2', pdl(double, [1, 2, 3]), as_pdl => 1);
$sent = JSON::PP::decode_json($calls[-1]{opts}{content});
is_deeply($sent->{instances}, [ [1, 2, 3] ], '1D PDL wrapped as single row');
ok(!exists $pred_automl->{predictions_pdl}, 'non-numeric predictions omits predictions_pdl');

# predict validation: 0D, BAD, NaN, empty arrayref
ok(!eval { $client->predict('ep-2', pdl(42)); 1 }, '0D PDL rejected');
my $bad = pdl(double, [1, 2])->setbadat(0);
ok(!eval { $client->predict('ep-2', $bad); 1 }, 'BAD PDL rejected');
ok(!eval { $client->predict('ep-2', pdl(double, [1, 'nan'])); 1 }, 'NaN PDL rejected');
ok(!eval { $client->predict('ep-2', []); 1 }, 'empty arrayref rejected');

# generate_content (regional & global)
$client->generate_content('gemini-2.5-flash', 'Hello Gemini', generationConfig => { temperature => 0.2 });
like($calls[-1]{url}, qr{/publishers/google/models/gemini-2\.5-flash:generateContent\z}, 'generate_content URL');
$sent = JSON::PP::decode_json($calls[-1]{opts}{content});
is($sent->{contents}[0]{parts}[0]{text}, 'Hello Gemini', 'string prompt wrapped');
is($sent->{generationConfig}{temperature}, 0.2, 'generationConfig forwarded');

my $global_client = PDL::ML::Cloud::VertexAI->new(
    project     => 'my-gcp-proj',
    location    => 'global',
    http_client => $mock_http,
);
$global_client->generate_content('gemini-2.5-flash', 'Hi global');
like($calls[-1]{url}, qr{\Ahttps://aiplatform\.googleapis\.com/v1/projects/my-gcp-proj/locations/global/publishers/google/models/gemini-2\.5-flash:generateContent\z},
    'global location uses aiplatform.googleapis.com host');
ok(!exists $calls[-1]{opts}{headers}{Authorization}, 'Authorization omitted when no token in http_client mode');

# customJobs & trainingPipelines
$client->create_custom_job(displayName => 'cj-1', jobSpec => {});
like($calls[-1]{url}, qr{/customJobs\z}, 'create_custom_job URL');
$client->get_custom_job('cj-123');
like($calls[-1]{url}, qr{/customJobs/cj-123\z}, 'get_custom_job URL');

$client->create_training_pipeline(displayName => 'tp-1');
like($calls[-1]{url}, qr{/trainingPipelines\z}, 'create_training_pipeline URL');
$client->get_training_pipeline('tp-456');
like($calls[-1]{url}, qr{/trainingPipelines/tp-456\z}, 'get_training_pipeline URL');

# get_operation: project ID, numeric project number, path-traversal rejection
$client->get_operation('projects/my-gcp-proj/locations/us-central1/operations/op-1');
like($calls[-1]{url}, qr{\Ahttps://us-central1-aiplatform\.googleapis\.com/v1/projects/my-gcp-proj/locations/us-central1/operations/op-1\z},
    'get_operation with project ID');
$client->get_operation('projects/123456789012/locations/us-central1/models/99/operations/op-2');
like($calls[-1]{url}, qr{/v1/projects/123456789012/locations/us-central1/models/99/operations/op-2\z},
    'get_operation with numeric project number');
ok(!eval { $client->get_operation('projects/my-gcp-proj/locations/us-central1/../other/operations/op-1'); 1 },
    'get_operation rejects .. segment');
ok(!eval { $client->get_operation('projects/my-gcp-proj/locations/us-central1/./operations/op-1'); 1 },
    'get_operation rejects . segment');

# Validation checks
ok(!eval { PDL::ML::Cloud::VertexAI->new(project => 'BAD_PROJ', http_client => $mock_http); 1 },
    'invalid project croaks');
ok(!eval { $client->explain('../escape', []); 1 },
    'invalid endpoint_id croaks');

# Error handling must never leak access_token
my $err_client = PDL::ML::Cloud::VertexAI->new(
    project      => 'my-gcp-proj',
    access_token => 'super-secret-tok',
    http_client  => sub {
        return { success => 0, status => 403, reason => 'Forbidden', content => 'denied super-secret-tok' };
    },
);
eval { $err_client->list_models };
my $err = $@;
like($err, qr/403/, 'non-2xx croaks with HTTP status');
unlike($err, qr/super-secret-tok/, 'error message never leaks access_token');

done_testing;
