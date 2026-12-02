package Google::Cloud::Translate::V3::TranslationServiceClient;

use strict;
use warnings;
use Moo;
use Google::gRPC::Client;
use Google::Cloud::REST::Client;
use Google::Auth;
use Carp qw(croak);

use Protobuf;
use Google::Api::Common;
use Google::Cloud::Translation::V3::Common;
use Google::Cloud::Translation::V3::AdaptiveMt;
use Google::Cloud::Translation::V3::AutomlTranslation;
use Google::Cloud::Translation::V3::TranslationService;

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

    my $target = 'translate.googleapis.com:443';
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

sub translate_text {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Translation::V3::TranslationService::TranslateTextRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Translation::V3::TranslationService::TranslateTextResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.translation.v3.TranslationService/TranslateText',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.translation.v3.TranslationService',
        method         => 'TranslateText',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}
1; # End of Google::Cloud::Translate::V3::TranslationServiceClient

__END__

=head1 NAME

Google::Cloud::Translate::V3::TranslationServiceClient - Client library for Google Cloud Services

=head1 SYNOPSIS

    use Google::Cloud::Translate::V3::TranslationServiceClient;
    use Google::Auth;

    my $auth = Google::Auth->default();

    # 1. High-performance gRPC Transport (Default)
    my $grpc_client = Google::Cloud::Translate::V3::TranslationServiceClient->new(
        credentials => $auth,
        transport   => 'grpc', # Optional: 'grpc' is default
    );

    # 2. HTTP/REST Transport
    my $rest_client = Google::Cloud::Translate::V3::TranslationServiceClient->new(
        credentials => $auth,
        transport   => 'rest',
    );

    # Execute service methods
    my $res = $grpc_client->some_method( %params );

=head1 DESCRIPTION

C<Google::Cloud::Translate::V3::TranslationServiceClient> is an auto-generated client library for Google Cloud Services.

It provides a unified client interface supporting both high-performance HTTP/2 gRPC and HTTP/REST transports, with automatic Google Cloud Application Default Credentials (ADC) resolution and typed Protocol Buffers message handling.

=head1 SOURCE

Generated from the following Protocol Buffers schemas:

=over 4

=item * C<googleapis/google/cloud/translate/v3/adaptive_mt.proto>

=item * C<googleapis/google/cloud/translate/v3/automl_translation.proto>

=item * C<googleapis/google/cloud/translate/v3/common.proto>

=item * C<googleapis/google/cloud/translate/v3/translation_service.proto>



=back

=head1 CONSTRUCTOR

=head2 new

    my $client = Google::Cloud::Translate::V3::TranslationServiceClient->new(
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

=item * B<translate_text>

    my $response = $client->translate_text(
        contents                 => [ ... ],
        mime_type                => $mime_type,
        source_language_code     => $source_language_code,
        target_language_code     => $target_language_code,
        parent                   => $parent,
        model                    => $model,
        glossary_config          => $glossary_config,
        transliteration_config   => $transliteration_config,
        labels                   => { ... },
    );

Calls the RPC method C<TranslateText> on C<google.cloud.translation.v3.TranslationService>.

Request: L<Google::Cloud::Translation::V3::TranslationService::TranslateTextRequest>

Returns: L<Google::Cloud::Translation::V3::TranslationService::TranslateTextResponse>

Parameters:

=over 4

=item * C<contents> - ArrayRef of C<string>

=item * C<mime_type> - C<string>

=item * C<source_language_code> - C<string>

=item * C<target_language_code> - C<string>

=item * C<parent> - C<string>

=item * C<model> - C<string>

=item * C<glossary_config> - L<Google::Cloud::Translation::V3::TranslationService::TranslateTextGlossaryConfig>

=item * C<transliteration_config> - L<Google::Cloud::Translation::V3::TranslationService::TransliterationConfig>

=item * C<labels> - C<map<string, string>> (HashRef)

=back

=back



=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
