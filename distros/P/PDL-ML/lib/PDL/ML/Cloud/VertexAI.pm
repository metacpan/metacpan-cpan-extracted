package PDL::ML::Cloud::VertexAI;

use 5.016;
use strict;
use warnings;
use parent qw(PDL::ML::Cloud::GCP);
use Carp qw(croak);
use PDL::Lite;
use Scalar::Util qw(blessed looks_like_number);

our $VERSION = '0.010';

sub CLONE_SKIP { 1 }

sub _service_label { return 'VertexAI'; }

sub _aiplatform_host {
    my ($self) = @_;
    my $loc = $self->{location};
    return $loc eq 'global'
        ? 'https://aiplatform.googleapis.com'
        : "https://$loc-aiplatform.googleapis.com";
}

sub _aiplatform_base {
    my ($self) = @_;
    my ($proj, $loc) = ($self->{project}, $self->{location});
    return $self->_aiplatform_host . "/v1/projects/$proj/locations/$loc";
}

sub upload_model {
    my ($self, %opts) = @_;
    my $url = $self->_aiplatform_base . '/models:upload';
    return $self->_request('POST', $url, \%opts);
}

sub list_models {
    my ($self) = @_;
    my $url = $self->_aiplatform_base . '/models';
    return $self->_request('GET', $url);
}

sub merge_version_aliases {
    my ($self, %opts) = @_;
    my $model_id = $self->_validate_resource_id(delete $opts{model_id}, 'model_id');
    my $url = $self->_aiplatform_base . "/models/$model_id:mergeVersionAliases";
    return $self->_request('POST', $url, \%opts);
}

sub _instances_to_array {
    my ($instances) = @_;
    if (blessed($instances) && $instances->isa('PDL')) {
        my $nd = $instances->ndims;
        croak 'PDL instances must be 1D or 2D' if $nd < 1 || $nd > 2;
        croak 'PDL instances must not be empty' if $instances->isempty;
        croak 'PDL instances must not contain BAD values'
            if $instances->badflag && $instances->isbad->any;
        croak 'PDL instances must contain only finite values'
            unless $instances->isfinite->all;
        return $nd == 1 ? [ $instances->unpdl ] : $instances->unpdl;
    }
    croak 'instances must be a non-empty arrayref or 1D/2D PDL ndarray'
        unless ref($instances) eq 'ARRAY' && @$instances;
    return $instances;
}

sub _predictions_to_pdl {
    my ($preds) = @_;
    return undef unless ref($preds) eq 'ARRAY' && @$preds;
    my $first = $preds->[0];
    if (defined $first && !ref($first)) {
        for my $v (@$preds) {
            return undef unless defined $v && !ref($v) && looks_like_number($v);
        }
        return PDL::double($preds);
    }
    if (ref($first) eq 'ARRAY' && @$first) {
        my $cols = scalar @$first;
        for my $row (@$preds) {
            return undef unless ref($row) eq 'ARRAY' && @$row == $cols;
            for my $v (@$row) {
                return undef unless defined $v && !ref($v) && looks_like_number($v);
            }
        }
        return PDL::double($preds);
    }
    return undef;
}

sub predict {
    my ($self, $endpoint_id, $instances, %opts) = @_;
    $self->_validate_resource_id($endpoint_id, 'endpoint_id');
    my $as_pdl = delete $opts{as_pdl};
    my $inst_arr = _instances_to_array($instances);
    my $url = $self->_aiplatform_base . "/endpoints/$endpoint_id:predict";
    my $res = $self->_request('POST', $url, { instances => $inst_arr, %opts });
    if ($as_pdl) {
        my $pdl = _predictions_to_pdl($res->{predictions});
        $res->{predictions_pdl} = $pdl if defined $pdl;
    }
    return $res;
}

sub explain {
    my ($self, $endpoint_id, $instances, %opts) = @_;
    $self->_validate_resource_id($endpoint_id, 'endpoint_id');
    croak 'instances must be an arrayref' unless ref($instances) eq 'ARRAY';
    my $url = $self->_aiplatform_base . "/endpoints/$endpoint_id:explain";
    return $self->_request('POST', $url, { instances => $instances, %opts });
}

sub generate_content {
    my ($self, $model, $contents, %opts) = @_;
    $self->_validate_resource_id($model, 'model');
    my $payload_contents;
    if (defined $contents && !ref($contents) && length $contents) {
        $payload_contents = [
            { role => 'user', parts => [ { text => $contents } ] },
        ];
    }
    elsif (ref($contents) eq 'ARRAY' && @$contents) {
        $payload_contents = $contents;
    }
    else {
        croak 'contents must be a non-empty string or non-empty arrayref';
    }
    my $url = $self->_aiplatform_base . "/publishers/google/models/$model:generateContent";
    return $self->_request('POST', $url, { contents => $payload_contents, %opts });
}

sub create_custom_job {
    my ($self, %opts) = @_;
    my $url = $self->_aiplatform_base . '/customJobs';
    return $self->_request('POST', $url, \%opts);
}

sub get_custom_job {
    my ($self, $job_id) = @_;
    $self->_validate_resource_id($job_id, 'job_id');
    my $url = $self->_aiplatform_base . "/customJobs/$job_id";
    return $self->_request('GET', $url);
}

sub create_training_pipeline {
    my ($self, %opts) = @_;
    my $url = $self->_aiplatform_base . '/trainingPipelines';
    return $self->_request('POST', $url, \%opts);
}

sub get_training_pipeline {
    my ($self, $pipeline_id) = @_;
    $self->_validate_resource_id($pipeline_id, 'pipeline_id');
    my $url = $self->_aiplatform_base . "/trainingPipelines/$pipeline_id";
    return $self->_request('GET', $url);
}

sub get_operation {
    my ($self, $op_name) = @_;
    croak 'operation name is required' unless defined $op_name && length $op_name;
    my ($proj, $loc) = ($self->{project}, $self->{location});
    my @segs = split m{/}, $op_name, -1;
    croak "Invalid operation name '$op_name'"
        if grep { $_ eq '.' || $_ eq '..' } @segs;
    croak "Invalid operation name '$op_name'"
        unless $op_name =~ m{\Aprojects/(?:\Q$proj\E|[0-9]+)/locations/\Q$loc\E/(?:[A-Za-z0-9._-]+/)*operations/[A-Za-z0-9._-]+\z};
    my $url = $self->_aiplatform_host . "/v1/$op_name";
    return $self->_request('GET', $url);
}

sub create_tuning_job {
    my ($self, %opts) = @_;
    my $url = $self->_aiplatform_base . '/hyperparameterTuningJobs';
    return $self->_request('POST', $url, \%opts);
}

sub suggest_trials {
    my ($self, $study_id, %opts) = @_;
    $self->_validate_resource_id($study_id, 'study_id');
    my $url = $self->_aiplatform_base . "/studies/$study_id/trials:suggest";
    return $self->_request('POST', $url, \%opts);
}

sub report_monitoring_alert {
    my ($self, %opts) = @_;
    my $url;
    if (defined $opts{job_id}) {
        my $job_id = $self->_validate_resource_id(delete $opts{job_id}, 'job_id');
        $url = $self->_aiplatform_base . "/modelDeploymentMonitoringJobs/$job_id:searchModelDeploymentMonitoringStatsAnomalies";
    }
    else {
        $url = $self->_aiplatform_base . '/modelDeploymentMonitoringJobs';
    }
    return $self->_request('POST', $url, \%opts);
}

sub sanitize_prompt {
    my ($self, $template, $text) = @_;
    $self->_validate_resource_id($template, 'template');
    croak 'text is required' unless defined $text;
    my ($proj, $loc) = ($self->{project}, $self->{location});
    my $url = "https://modelarmor.$loc.rep.googleapis.com/v1/projects/$proj/locations/$loc/templates/$template:sanitizeUserPrompt";
    return $self->_request('POST', $url, { userPromptData => { text => $text } });
}

sub sanitize_response {
    my ($self, $template, $text) = @_;
    $self->_validate_resource_id($template, 'template');
    croak 'text is required' unless defined $text;
    my ($proj, $loc) = ($self->{project}, $self->{location});
    my $url = "https://modelarmor.$loc.rep.googleapis.com/v1/projects/$proj/locations/$loc/templates/$template:sanitizeModelResponse";
    return $self->_request('POST', $url, { modelResponseData => { text => $text } });
}

sub deidentify_pii {
    my ($self, $text, %opts) = @_;
    croak 'text is required' unless defined $text;
    my ($proj, $loc) = ($self->{project}, $self->{location});
    my $url = "https://dlp.googleapis.com/v2/projects/$proj/locations/$loc/content:deidentify";
    return $self->_request('POST', $url, {
        item => { value => $text },
        %opts,
    });
}

1;
__END__

=head1 NAME

PDL::ML::Cloud::VertexAI - Optional Google Cloud Vertex AI, Model Armor, and DLP client

=head1 SYNOPSIS

    use PDL::ML::Cloud::VertexAI;

    my $client = PDL::ML::Cloud::VertexAI->new(
        project      => 'my-gcp-project',
        location     => 'us-central1',
        access_token => $token,
    );
    my $models = $client->list_models;
    my $pred   = $client->predict('ep-1', $X_pdl, as_pdl => 1);
    my $reply  = $client->generate_content('gemini-2.5-flash', 'Hello');

=head1 DESCRIPTION

C<PDL::ML::Cloud::VertexAI> is an optional, zero-hard-dependency REST client
for Google Cloud Vertex AI (Model Registry, Online Prediction, Gemini
C<generateContent>, Custom Jobs, AutoML Training Pipelines, LRO polling,
Explainable AI, Hyperparameter Tuning / Vizier, Model Monitoring), Model Armor,
and Cloud DLP.

Inherits authentication, HTTPS transport, and token redaction from
L<PDL::ML::Cloud::GCP>.

=head1 METHODS

=head2 new

=for ref

Create a Vertex AI cloud client for a GCP project and location.

=for usage

    my $c = PDL::ML::Cloud::VertexAI->new(
        project => $proj, location => 'us-central1',
        access_token => $tok, http_client => $cb, timeout => 30);

Supports regional locations (e.g. C<'us-central1'>) as well as C<'global'>
(which routes to C<https://aiplatform.googleapis.com>).

=head2 upload_model

=for ref

Upload a model to Vertex AI Model Registry.

=for usage

    my $op = $c->upload_model(model => { displayName => 'fraud-v1' });

=head2 list_models

=for ref

List models in the Vertex AI Model Registry.

=for usage

    my $res = $c->list_models;

=head2 merge_version_aliases

=for ref

Update version aliases on a registered Vertex AI model.

=for usage

    my $res = $c->merge_version_aliases(
        model_id => '12345', versionAliases => ['production']);

=head2 predict

=for ref

Run online prediction against a Vertex AI endpoint with arrayref or PDL ndarray instances.

=for usage

    my $res = $c->predict($endpoint_id, $instances, as_pdl => 1, %opts);

Accepts a non-empty arrayref or a finite, non-BAD 1D C<(n_features)> or 2D
C<(n_features, n_samples)> PDL ndarray. When C<< as_pdl => 1 >> is set and
C<predictions> is numeric, attaches C<predictions_pdl> as a C<PDL::double>
ndarray.

=head2 explain

=for ref

Request feature attributions from a Vertex AI Explainable AI endpoint.

=for usage

    my $res = $c->explain($endpoint_id, \@instances, %opts);

=head2 generate_content

=for ref

Invoke a Gemini model on Vertex AI via C<generateContent>.

=for usage

    my $res = $c->generate_content('gemini-2.5-flash', 'Summarize this', %opts);

=head2 create_custom_job

=for ref

Submit a Vertex AI Custom Training job.

=for usage

    my $job = $c->create_custom_job(displayName => 'train-1', jobSpec => \%spec);

=head2 get_custom_job

=for ref

Fetch status and metadata for a Vertex AI Custom Training job.

=for usage

    my $job = $c->get_custom_job($job_id);

=head2 create_training_pipeline

=for ref

Submit a Vertex AI AutoML or managed Training Pipeline.

=for usage

    my $pipe = $c->create_training_pipeline(displayName => 'automl-1', %spec);

=head2 get_training_pipeline

=for ref

Fetch status and metadata for a Vertex AI Training Pipeline.

=for usage

    my $pipe = $c->get_training_pipeline($pipeline_id);

=head2 get_operation

=for ref

Poll a Vertex AI long-running operation by resource name.

=for usage

    my $op = $c->get_operation($op_name);

=head2 create_tuning_job

=for ref

Create a Vertex AI Hyperparameter Tuning job.

=for usage

    my $job = $c->create_tuning_job(displayName => 'hpt-1', %spec);

=head2 suggest_trials

=for ref

Request trial suggestions from a Vertex AI Vizier study.

=for usage

    my $res = $c->suggest_trials($study_id, suggestionCount => 4);

=head2 report_monitoring_alert

=for ref

Create a Vertex AI Model Monitoring job or query monitoring anomalies.

=for usage

    my $res = $c->report_monitoring_alert(%opts);

=head2 sanitize_prompt

=for ref

Sanitize a user prompt using a Google Cloud Model Armor template.

=for usage

    my $res = $c->sanitize_prompt($template, $text);

=head2 sanitize_response

=for ref

Sanitize a model response using a Google Cloud Model Armor template.

=for usage

    my $res = $c->sanitize_response($template, $text);

=head2 deidentify_pii

=for ref

De-identify PII in text using Google Cloud DLP.

=for usage

    my $res = $c->deidentify_pii($text, deidentifyConfig => \%cfg);

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
