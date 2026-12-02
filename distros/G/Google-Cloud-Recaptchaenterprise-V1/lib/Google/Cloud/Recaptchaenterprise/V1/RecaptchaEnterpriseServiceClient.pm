package Google::Cloud::Recaptchaenterprise::V1::RecaptchaEnterpriseServiceClient;

use strict;
use warnings;
use Moo;
use Google::gRPC::Client;
use Google::Cloud::REST::Client;
use Google::Auth;
use Carp qw(croak);

use Protobuf;
use Google::Api::Common;
use Google::Cloud::Recaptchaenterprise::V1::Recaptchaenterprise;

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

    my $target = 'recaptchaenterprise.googleapis.com:443';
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

sub create_assessment {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Recaptchaenterprise::V1::Recaptchaenterprise::CreateAssessmentRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Recaptchaenterprise::V1::Recaptchaenterprise::Assessment';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.recaptchaenterprise.v1.RecaptchaEnterpriseService/CreateAssessment',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.recaptchaenterprise.v1.RecaptchaEnterpriseService',
        method         => 'CreateAssessment',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub search_related_account_group_memberships {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Recaptchaenterprise::V1::Recaptchaenterprise::SearchRelatedAccountGroupMembershipsRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Recaptchaenterprise::V1::Recaptchaenterprise::SearchRelatedAccountGroupMembershipsResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.recaptchaenterprise.v1.RecaptchaEnterpriseService/SearchRelatedAccountGroupMemberships',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.recaptchaenterprise.v1.RecaptchaEnterpriseService',
        method         => 'SearchRelatedAccountGroupMemberships',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}
1; # End of Google::Cloud::Recaptchaenterprise::V1::RecaptchaEnterpriseServiceClient

__END__

=head1 NAME

Google::Cloud::Recaptchaenterprise::V1::RecaptchaEnterpriseServiceClient - Client library for Google Cloud Services

=head1 SYNOPSIS

    use Google::Cloud::Recaptchaenterprise::V1::RecaptchaEnterpriseServiceClient;
    use Google::Auth;

    my $auth = Google::Auth->default();

    # 1. High-performance gRPC Transport (Default)
    my $grpc_client = Google::Cloud::Recaptchaenterprise::V1::RecaptchaEnterpriseServiceClient->new(
        credentials => $auth,
        transport   => 'grpc', # Optional: 'grpc' is default
    );

    # 2. HTTP/REST Transport
    my $rest_client = Google::Cloud::Recaptchaenterprise::V1::RecaptchaEnterpriseServiceClient->new(
        credentials => $auth,
        transport   => 'rest',
    );

    # Execute service methods
    my $res = $grpc_client->some_method( %params );

=head1 DESCRIPTION

C<Google::Cloud::Recaptchaenterprise::V1::RecaptchaEnterpriseServiceClient> is an auto-generated client library for Google Cloud Services.

It provides a unified client interface supporting both high-performance HTTP/2 gRPC and HTTP/REST transports, with automatic Google Cloud Application Default Credentials (ADC) resolution and typed Protocol Buffers message handling.

=head1 SOURCE

Generated from the following Protocol Buffers schemas:

=over 4

=item * C<googleapis/google/cloud/recaptchaenterprise/v1/recaptchaenterprise.proto>



=back

=head1 CONSTRUCTOR

=head2 new

    my $client = Google::Cloud::Recaptchaenterprise::V1::RecaptchaEnterpriseServiceClient->new(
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

=item * B<create_assessment>

    my $response = $client->create_assessment(
        parent                   => $parent,
        assessment               => $assessment,
    );

Calls the RPC method C<CreateAssessment> on C<google.cloud.recaptchaenterprise.v1.RecaptchaEnterpriseService>.

Request: L<Google::Cloud::Recaptchaenterprise::V1::Recaptchaenterprise::CreateAssessmentRequest>

Returns: L<Google::Cloud::Recaptchaenterprise::V1::Recaptchaenterprise::Assessment>

Parameters:

=over 4

=item * C<parent> - C<string>

=item * C<assessment> - L<Google::Cloud::Recaptchaenterprise::V1::Recaptchaenterprise::Assessment>

=back

=item * B<search_related_account_group_memberships>

    my $response = $client->search_related_account_group_memberships(
        project                  => $project,
        account_id               => $account_id,
        hashed_account_id        => $hashed_account_id,
        page_size                => $page_size,
        page_token               => $page_token,
    );

Calls the RPC method C<SearchRelatedAccountGroupMemberships> on C<google.cloud.recaptchaenterprise.v1.RecaptchaEnterpriseService>.

Request: L<Google::Cloud::Recaptchaenterprise::V1::Recaptchaenterprise::SearchRelatedAccountGroupMembershipsRequest>

Returns: L<Google::Cloud::Recaptchaenterprise::V1::Recaptchaenterprise::SearchRelatedAccountGroupMembershipsResponse>

Parameters:

=over 4

=item * C<project> - C<string>

=item * C<account_id> - C<string>

=item * C<hashed_account_id> - C<bytes>

=item * C<page_size> - C<int32>

=item * C<page_token> - C<string>

=back

=back



=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
