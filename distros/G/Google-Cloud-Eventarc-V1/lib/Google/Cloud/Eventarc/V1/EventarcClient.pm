package Google::Cloud::Eventarc::V1::EventarcClient;

use strict;
use warnings;
use Moo;
use Google::gRPC::Client;
use Google::Cloud::REST::Client;
use Google::Auth;
use Carp qw(croak);

use Protobuf;
use Google::Api::Common;
use Google::Cloud::Eventarc::V1::Discovery;
use Google::Cloud::Eventarc::V1::LoggingConfig;
use Google::Cloud::Eventarc::V1::GoogleChannelConfig;
use Google::Cloud::Eventarc::V1::ChannelConnection;
use Google::Cloud::Eventarc::V1::Enrollment;
use Google::Cloud::Eventarc::V1::Channel;
use Google::Cloud::Eventarc::V1::NetworkConfig;
use Google::Cloud::Eventarc::V1::MessageBus;
use Google::Cloud::Eventarc::V1::Pipeline;
use Google::Cloud::Eventarc::V1::GoogleApiSource;
use Google::Cloud::Eventarc::V1::Trigger;
use Google::Cloud::Eventarc::V1::Eventarc;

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

    my $target = 'eventarc.googleapis.com:443';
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

sub get_trigger {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Eventarc::V1::Eventarc::GetTriggerRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Eventarc::V1::Trigger::Trigger';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.eventarc.v1.Eventarc/GetTrigger',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.eventarc.v1.Eventarc',
        method         => 'GetTrigger',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}
1; # End of Google::Cloud::Eventarc::V1::EventarcClient

__END__

=head1 NAME

Google::Cloud::Eventarc::V1::EventarcClient - Client library for Google Cloud Services

=head1 SYNOPSIS

    use Google::Cloud::Eventarc::V1::EventarcClient;
    use Google::Auth;

    my $auth = Google::Auth->default();

    # 1. High-performance gRPC Transport (Default)
    my $grpc_client = Google::Cloud::Eventarc::V1::EventarcClient->new(
        credentials => $auth,
        transport   => 'grpc', # Optional: 'grpc' is default
    );

    # 2. HTTP/REST Transport
    my $rest_client = Google::Cloud::Eventarc::V1::EventarcClient->new(
        credentials => $auth,
        transport   => 'rest',
    );

    # Execute service methods
    my $res = $grpc_client->some_method( %params );

=head1 DESCRIPTION

C<Google::Cloud::Eventarc::V1::EventarcClient> is an auto-generated client library for Google Cloud Services.

It provides a unified client interface supporting both high-performance HTTP/2 gRPC and HTTP/REST transports, with automatic Google Cloud Application Default Credentials (ADC) resolution and typed Protocol Buffers message handling.

=head1 SOURCE

Generated from the following Protocol Buffers schemas:

=over 4

=item * C<googleapis/google/cloud/eventarc/v1/channel.proto>

=item * C<googleapis/google/cloud/eventarc/v1/channel_connection.proto>

=item * C<googleapis/google/cloud/eventarc/v1/discovery.proto>

=item * C<googleapis/google/cloud/eventarc/v1/enrollment.proto>

=item * C<googleapis/google/cloud/eventarc/v1/eventarc.proto>

=item * C<googleapis/google/cloud/eventarc/v1/google_api_source.proto>

=item * C<googleapis/google/cloud/eventarc/v1/google_channel_config.proto>

=item * C<googleapis/google/cloud/eventarc/v1/logging_config.proto>

=item * C<googleapis/google/cloud/eventarc/v1/message_bus.proto>

=item * C<googleapis/google/cloud/eventarc/v1/network_config.proto>

=item * C<googleapis/google/cloud/eventarc/v1/pipeline.proto>

=item * C<googleapis/google/cloud/eventarc/v1/trigger.proto>



=back

=head1 CONSTRUCTOR

=head2 new

    my $client = Google::Cloud::Eventarc::V1::EventarcClient->new(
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

=item * B<get_trigger>

    my $response = $client->get_trigger(
        name                     => $name,
    );

Calls the RPC method C<GetTrigger> on C<google.cloud.eventarc.v1.Eventarc>.

Request: L<Google::Cloud::Eventarc::V1::Eventarc::GetTriggerRequest>

Returns: L<Google::Cloud::Eventarc::V1::Trigger::Trigger>

Parameters:

=over 4

=item * C<name> - C<string>

=back

=back



=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
