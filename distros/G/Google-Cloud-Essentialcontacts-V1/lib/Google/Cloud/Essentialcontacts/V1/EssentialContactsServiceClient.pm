package Google::Cloud::Essentialcontacts::V1::EssentialContactsServiceClient;

use strict;
use warnings;
use Moo;
use Google::gRPC::Client;
use Google::Cloud::REST::Client;
use Google::Auth;
use Carp qw(croak);

use Protobuf;
use Google::Api::Common;
use Google::Cloud::Essentialcontacts::V1::Enums;
use Google::Cloud::Essentialcontacts::V1::Service;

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

    my $target = 'essentialcontacts.googleapis.com:443';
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

sub create_contact {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Essentialcontacts::V1::Service::CreateContactRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Essentialcontacts::V1::Service::Contact';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.essentialcontacts.v1.EssentialContactsService/CreateContact',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.essentialcontacts.v1.EssentialContactsService',
        method         => 'CreateContact',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub compute_contacts {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Essentialcontacts::V1::Service::ComputeContactsRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Essentialcontacts::V1::Service::ComputeContactsResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.essentialcontacts.v1.EssentialContactsService/ComputeContacts',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.essentialcontacts.v1.EssentialContactsService',
        method         => 'ComputeContacts',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub send_test_message {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Essentialcontacts::V1::Service::SendTestMessageRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Protobuf::Empty::Empty';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.essentialcontacts.v1.EssentialContactsService/SendTestMessage',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.essentialcontacts.v1.EssentialContactsService',
        method         => 'SendTestMessage',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}
1; # End of Google::Cloud::Essentialcontacts::V1::EssentialContactsServiceClient

__END__

=head1 NAME

Google::Cloud::Essentialcontacts::V1::EssentialContactsServiceClient - Client library for Google Cloud Services

=head1 SYNOPSIS

    use Google::Cloud::Essentialcontacts::V1::EssentialContactsServiceClient;
    use Google::Auth;

    my $auth = Google::Auth->default();

    # 1. High-performance gRPC Transport (Default)
    my $grpc_client = Google::Cloud::Essentialcontacts::V1::EssentialContactsServiceClient->new(
        credentials => $auth,
        transport   => 'grpc', # Optional: 'grpc' is default
    );

    # 2. HTTP/REST Transport
    my $rest_client = Google::Cloud::Essentialcontacts::V1::EssentialContactsServiceClient->new(
        credentials => $auth,
        transport   => 'rest',
    );

    # Execute service methods
    my $res = $grpc_client->some_method( %params );

=head1 DESCRIPTION

C<Google::Cloud::Essentialcontacts::V1::EssentialContactsServiceClient> is an auto-generated client library for Google Cloud Services.

It provides a unified client interface supporting both high-performance HTTP/2 gRPC and HTTP/REST transports, with automatic Google Cloud Application Default Credentials (ADC) resolution and typed Protocol Buffers message handling.

=head1 SOURCE

Generated from the following Protocol Buffers schemas:

=over 4

=item * C<googleapis/google/cloud/essentialcontacts/v1/enums.proto>

=item * C<googleapis/google/cloud/essentialcontacts/v1/service.proto>



=back

=head1 CONSTRUCTOR

=head2 new

    my $client = Google::Cloud::Essentialcontacts::V1::EssentialContactsServiceClient->new(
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

=item * B<create_contact>

    my $response = $client->create_contact(
        parent                   => $parent,
        contact                  => $contact,
    );

Calls the RPC method C<CreateContact> on C<google.cloud.essentialcontacts.v1.EssentialContactsService>.

Request: L<Google::Cloud::Essentialcontacts::V1::Service::CreateContactRequest>

Returns: L<Google::Cloud::Essentialcontacts::V1::Service::Contact>

Parameters:

=over 4

=item * C<parent> - C<string>

=item * C<contact> - L<Google::Cloud::Essentialcontacts::V1::Service::Contact>

=back

=item * B<compute_contacts>

    my $response = $client->compute_contacts(
        parent                   => $parent,
        notification_categories  => [ ... ],
        page_size                => $page_size,
        page_token               => $page_token,
    );

Calls the RPC method C<ComputeContacts> on C<google.cloud.essentialcontacts.v1.EssentialContactsService>.

Request: L<Google::Cloud::Essentialcontacts::V1::Service::ComputeContactsRequest>

Returns: L<Google::Cloud::Essentialcontacts::V1::Service::ComputeContactsResponse>

Parameters:

=over 4

=item * C<parent> - C<string>

=item * C<notification_categories> - ArrayRef of L<Google::Cloud::Essentialcontacts::V1::Service::NotificationCategory>

=item * C<page_size> - C<int32>

=item * C<page_token> - C<string>

=back

=item * B<send_test_message>

    my $response = $client->send_test_message(
        contacts                 => [ ... ],
        resource                 => $resource,
        notification_category    => $notification_category,
    );

Calls the RPC method C<SendTestMessage> on C<google.cloud.essentialcontacts.v1.EssentialContactsService>.

Request: L<Google::Cloud::Essentialcontacts::V1::Service::SendTestMessageRequest>

Returns: L<Google::Protobuf::Empty::Empty>

Parameters:

=over 4

=item * C<contacts> - ArrayRef of C<string>

=item * C<resource> - C<string>

=item * C<notification_category> - L<Google::Cloud::Essentialcontacts::V1::Service::NotificationCategory>

=back

=back



=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
