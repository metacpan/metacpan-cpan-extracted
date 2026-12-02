package Google::Cloud::Pubsub::V1;

use strict;
use warnings;
use Moo;
use Google::gRPC::Client;
use Google::Cloud::REST::Client;
use Google::Auth;
use Carp qw(croak);

use Protobuf;
use Google::Api::Common;
use Google::Pubsub::V1::Schema;
use Google::Pubsub::V1::Pubsub;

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

    my $target = 'pubsub.googleapis.com:443';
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

sub create_topic {
    my ($self, %params) = @_;

    my $request_class = 'Google::Pubsub::V1::Pubsub::Topic';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Pubsub::V1::Pubsub::Topic';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.pubsub.v1.Publisher/CreateTopic',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.pubsub.v1.Publisher',
        method         => 'CreateTopic',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub create_schema {
    my ($self, %params) = @_;

    my $request_class = 'Google::Pubsub::V1::Schema::CreateSchemaRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Pubsub::V1::Schema::Schema';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.pubsub.v1.SchemaService/CreateSchema',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.pubsub.v1.SchemaService',
        method         => 'CreateSchema',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub validate_schema {
    my ($self, %params) = @_;

    my $request_class = 'Google::Pubsub::V1::Schema::ValidateSchemaRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Pubsub::V1::Schema::ValidateSchemaResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.pubsub.v1.SchemaService/ValidateSchema',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.pubsub.v1.SchemaService',
        method         => 'ValidateSchema',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub validate_message {
    my ($self, %params) = @_;

    my $request_class = 'Google::Pubsub::V1::Schema::ValidateMessageRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Pubsub::V1::Schema::ValidateMessageResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.pubsub.v1.SchemaService/ValidateMessage',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.pubsub.v1.SchemaService',
        method         => 'ValidateMessage',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}
1; # End of Google::Cloud::Pubsub::V1

__END__

=head1 NAME

Google::Cloud::Pubsub::V1 - Client library for Google Cloud Services

=head1 SYNOPSIS

    use Google::Cloud::Pubsub::V1;
    use Google::Auth;

    my $auth = Google::Auth->default();

    # 1. High-performance gRPC Transport (Default)
    my $grpc_client = Google::Cloud::Pubsub::V1->new(
        credentials => $auth,
        transport   => 'grpc', # Optional: 'grpc' is default
    );

    # 2. HTTP/REST Transport
    my $rest_client = Google::Cloud::Pubsub::V1->new(
        credentials => $auth,
        transport   => 'rest',
    );

    # Execute service methods
    my $res = $grpc_client->some_method( %params );

=head1 DESCRIPTION

C<Google::Cloud::Pubsub::V1> is an auto-generated client library for Google Cloud Services.

It provides a unified client interface supporting both high-performance HTTP/2 gRPC and HTTP/REST transports, with automatic Google Cloud Application Default Credentials (ADC) resolution and typed Protocol Buffers message handling.

=head1 SOURCE

Generated from the following Protocol Buffers schemas:

=over 4

=item * C<googleapis/google/pubsub/v1/pubsub.proto>

=item * C<googleapis/google/pubsub/v1/schema.proto>



=back

=head1 CONSTRUCTOR

=head2 new

    my $client = Google::Cloud::Pubsub::V1->new(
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

=item * B<create_topic>

    my $response = $client->create_topic();

Calls the RPC method C<CreateTopic> on C<google.pubsub.v1.Publisher>.

Request: L<Google::Pubsub::V1::Pubsub::Topic>

Returns: L<Google::Pubsub::V1::Pubsub::Topic>

=item * B<create_schema>

    my $response = $client->create_schema(
        parent                   => $parent,
        schema                   => $schema,
        schema_id                => $schema_id,
    );

Calls the RPC method C<CreateSchema> on C<google.pubsub.v1.SchemaService>.

Request: L<Google::Pubsub::V1::Schema::CreateSchemaRequest>

Returns: L<Google::Pubsub::V1::Schema::Schema>

Parameters:

=over 4

=item * C<parent> - C<string>

=item * C<schema> - L<Google::Pubsub::V1::Schema::Schema>

=item * C<schema_id> - C<string>

=back

=item * B<validate_schema>

    my $response = $client->validate_schema(
        parent                   => $parent,
        schema                   => $schema,
    );

Calls the RPC method C<ValidateSchema> on C<google.pubsub.v1.SchemaService>.

Request: L<Google::Pubsub::V1::Schema::ValidateSchemaRequest>

Returns: L<Google::Pubsub::V1::Schema::ValidateSchemaResponse>

Parameters:

=over 4

=item * C<parent> - C<string>

=item * C<schema> - L<Google::Pubsub::V1::Schema::Schema>

=back

=item * B<validate_message>

    my $response = $client->validate_message(
        parent                   => $parent,
        message                  => $message,
        encoding                 => $encoding,
    );

Calls the RPC method C<ValidateMessage> on C<google.pubsub.v1.SchemaService>.

Request: L<Google::Pubsub::V1::Schema::ValidateMessageRequest>

Returns: L<Google::Pubsub::V1::Schema::ValidateMessageResponse>

Parameters:

=over 4

=item * C<parent> - C<string>

=item * C<message> - C<bytes>

=item * C<encoding> - L<Google::Pubsub::V1::Schema::Encoding>

=back

=back



=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
