package Google::Cloud::Dialogflow::V2::SessionsClient;

use strict;
use warnings;
use Moo;
use Google::gRPC::Client;
use Google::Cloud::REST::Client;
use Google::Auth;
use Carp qw(croak);

use Protobuf;
use Google::Api::Common;
use Google::Cloud::Dialogflow::V2::ValidationResult;
use Google::Cloud::Dialogflow::V2::EncryptionSpec;
use Google::Cloud::Dialogflow::V2::Gcs;
use Google::Cloud::Dialogflow::V2::Grounding;
use Google::Cloud::Dialogflow::V2::Operations;
use Google::Cloud::Dialogflow::V2::Agent;
use Google::Cloud::Dialogflow::V2::Fulfillment;
use Google::Cloud::Dialogflow::V2::KnowledgeBase;
use Google::Cloud::Dialogflow::V2::EntityType;
use Google::Cloud::Dialogflow::V2::AgentCoachingInstruction;
use Google::Cloud::Dialogflow::V2::Context;
use Google::Cloud::Dialogflow::V2::AudioConfig;
use Google::Cloud::Dialogflow::V2::Version;
use Google::Cloud::Dialogflow::V2::Tool;
use Google::Cloud::Dialogflow::V2::ToolCall;
use Google::Cloud::Dialogflow::V2::SipTrunk;
use Google::Cloud::Dialogflow::V2::ConversationModel;
use Google::Cloud::Dialogflow::V2::ConversationDataset;
use Google::Cloud::Dialogflow::V2::Document;
use Google::Cloud::Dialogflow::V2::SessionEntityType;
use Google::Cloud::Dialogflow::V2::Intent;
use Google::Cloud::Dialogflow::V2::Environment;
use Google::Cloud::Dialogflow::V2::CesApp;
use Google::Cloud::Dialogflow::V2::Toolset;
use Google::Cloud::Dialogflow::V2::CesTool;
use Google::Cloud::Dialogflow::V2::Session;
use Google::Cloud::Dialogflow::V2::Generator;
use Google::Cloud::Dialogflow::V2::CompanionAgent;
use Google::Cloud::Dialogflow::V2::Webhook;
use Google::Cloud::Dialogflow::V2::GeneratorEvaluation;
use Google::Cloud::Dialogflow::V2::Participant;
use Google::Cloud::Dialogflow::V2::ConversationEvent;
use Google::Cloud::Dialogflow::V2::HumanAgentAssistantEvent;
use Google::Cloud::Dialogflow::V2::AnswerRecord;
use Google::Cloud::Dialogflow::V2::ConversationProfile;
use Google::Cloud::Dialogflow::V2::Conversation;

our $VERSION = '0.061';

has credentials => ( is => 'ro', required => 0 );
has transport   => ( is => 'rw' );

sub BUILD {
    my ($self) = @_;

    my $auth = $self->credentials;
    if (!defined $auth) {
        $auth = Google::Auth->default();
    } elsif (!eval { $auth->can('get_token') }) {
        croak 'Invalid credentials object: must implement get_token()';
    }
    my $token = $auth->get_token();

    my $target = 'dialogflow.googleapis.com:443';
    my $t = $self->transport || 'grpc';

    if (ref($t) && eval { $t->can('call') }) {
        # Already a transport object
    } elsif (lc($t) eq 'rest') {
        my $client = Google::Cloud::REST::Client->new(
            target     => $target,
            auth_token => $token,
        );
        $self->transport($client);
    } else {
        my $client = Google::gRPC::Client->new(
            target     => $target,
            auth_token => $token,
        );
        $self->transport($client);
    }
}

sub detect_intent {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Dialogflow::V2::Session::DetectIntentRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Dialogflow::V2::Session::DetectIntentResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.dialogflow.v2.Sessions/DetectIntent',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.dialogflow.v2.Sessions',
        method         => 'DetectIntent',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub streaming_detect_intent {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Dialogflow::V2::Session::StreamingDetectIntentRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Dialogflow::V2::Session::StreamingDetectIntentResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.dialogflow.v2.Sessions/StreamingDetectIntent',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.dialogflow.v2.Sessions',
        method         => 'StreamingDetectIntent',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}
1; # End of Google::Cloud::Dialogflow::V2::SessionsClient

__END__

=head1 NAME

Google::Cloud::Dialogflow::V2::SessionsClient - Client library for Google Cloud Services

=head1 SYNOPSIS

    use Google::Cloud::Dialogflow::V2::SessionsClient;
    use Google::Auth;

    my $auth = Google::Auth->default();

    # 1. High-performance gRPC Transport (Default)
    my $grpc_client = Google::Cloud::Dialogflow::V2::SessionsClient->new(
        credentials => $auth,
        transport   => 'grpc', # Optional: 'grpc' is default
    );

    # 2. HTTP/REST Transport
    my $rest_client = Google::Cloud::Dialogflow::V2::SessionsClient->new(
        credentials => $auth,
        transport   => 'rest',
    );

    # Execute service methods
    my $res = $grpc_client->some_method( %params );

=head1 DESCRIPTION

C<Google::Cloud::Dialogflow::V2::SessionsClient> is an auto-generated client library for Google Cloud Services.

It provides a unified client interface supporting both high-performance HTTP/2 gRPC and HTTP/REST transports, with automatic Google Cloud Application Default Credentials (ADC) resolution and typed Protocol Buffers message handling.

=head1 SOURCE

Generated from the following Protocol Buffers schemas:

=over 4

=item * C<googleapis/google/cloud/dialogflow/v2/agent.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/agent_coaching_instruction.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/answer_record.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/audio_config.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/ces_app.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/ces_tool.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/companion_agent.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/context.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/conversation.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/conversation_dataset.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/conversation_event.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/conversation_model.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/conversation_profile.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/document.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/encryption_spec.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/entity_type.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/environment.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/fulfillment.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/gcs.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/generator.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/generator_evaluation.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/grounding.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/human_agent_assistant_event.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/intent.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/knowledge_base.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/operations.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/participant.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/session.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/session_entity_type.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/sip_trunk.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/tool.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/tool_call.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/toolset.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/validation_result.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/version.proto>

=item * C<googleapis/google/cloud/dialogflow/v2/webhook.proto>



=back

=head1 CONSTRUCTOR

=head2 new

    my $client = Google::Cloud::Dialogflow::V2::SessionsClient->new(
        credentials => $auth,   # Optional: Google::Auth object (defaults to ADC)
        transport   => 'grpc', # Optional: 'grpc' (default) or 'rest'
    );

=head1 ATTRIBUTES

=head2 credentials

Returns or accepts the L<Google::Auth> credentials object.

=head2 transport

Returns or accepts the active transport object (L<Google::gRPC::Client> or L<Google::Cloud::REST::Client>).

=head1 METHODS

=head2 METHODS

The following RPC methods are available in this client:

=over 4

=item * B<detect_intent>

    my $response = $client->detect_intent(
        session                  => $session,
        query_params             => $query_params,
        query_input              => $query_input,
        output_audio_config      => $output_audio_config,
        output_audio_config_mask => $output_audio_config_mask,
        input_audio              => $input_audio,
    );

Calls the RPC method C<DetectIntent> on C<google.cloud.dialogflow.v2.Sessions>.

Request: L<Google::Cloud::Dialogflow::V2::Session::DetectIntentRequest>

Returns: L<Google::Cloud::Dialogflow::V2::Session::DetectIntentResponse>

Parameters:

=over 4

=item * C<session> - C<string>

=item * C<query_params> - L<Google::Cloud::Dialogflow::V2::Session::QueryParameters>

=item * C<query_input> - L<Google::Cloud::Dialogflow::V2::Session::QueryInput>

=item * C<output_audio_config> - L<Google::Cloud::Dialogflow::V2::AudioConfig::OutputAudioConfig>

=item * C<output_audio_config_mask> - L<Google::Protobuf::FieldMask::FieldMask>

=item * C<input_audio> - C<bytes>

=back

=item * B<streaming_detect_intent>

    my $response = $client->streaming_detect_intent(
        session                  => $session,
        query_params             => $query_params,
        query_input              => $query_input,
        single_utterance         => $single_utterance,
        output_audio_config      => $output_audio_config,
        output_audio_config_mask => $output_audio_config_mask,
        input_audio              => $input_audio,
        enable_debugging_info    => $enable_debugging_info,
    );

Calls the RPC method C<StreamingDetectIntent> on C<google.cloud.dialogflow.v2.Sessions>.

Request: L<Google::Cloud::Dialogflow::V2::Session::StreamingDetectIntentRequest>

Returns: L<Google::Cloud::Dialogflow::V2::Session::StreamingDetectIntentResponse>

Parameters:

=over 4

=item * C<session> - C<string>

=item * C<query_params> - L<Google::Cloud::Dialogflow::V2::Session::QueryParameters>

=item * C<query_input> - L<Google::Cloud::Dialogflow::V2::Session::QueryInput>

=item * C<single_utterance> - C<bool>

=item * C<output_audio_config> - L<Google::Cloud::Dialogflow::V2::AudioConfig::OutputAudioConfig>

=item * C<output_audio_config_mask> - L<Google::Protobuf::FieldMask::FieldMask>

=item * C<input_audio> - C<bytes>

=item * C<enable_debugging_info> - C<bool>

=back

=back



=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
