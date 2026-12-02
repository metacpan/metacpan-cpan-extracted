package Google::Cloud::Bigtable::Admin::V2;

use strict;
use warnings;
use Moo;
use Google::gRPC::Client;
use Google::Cloud::REST::Client;
use Google::Auth;
use Carp qw(croak);

use Protobuf;
use Google::Api::Common;
use Google::Bigtable::Admin::V2::Common;
use Google::Bigtable::Admin::V2::Types;
use Google::Bigtable::Admin::V2::Instance;
use Google::Bigtable::Admin::V2::Table;
use Google::Bigtable::Admin::V2::BigtableInstanceAdmin;
use Google::Bigtable::Admin::V2::BigtableTableAdmin;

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

    my $target = 'bigtableadmin.googleapis.com:443';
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

sub create_instance {
    my ($self, %params) = @_;

    my $request_class = 'Google::Bigtable::Admin::V2::BigtableInstanceAdmin::CreateInstanceRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Longrunning::Operations::Operation';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.bigtable.admin.v2.BigtableInstanceAdmin/CreateInstance',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.bigtable.admin.v2.BigtableInstanceAdmin',
        method         => 'CreateInstance',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub list_memory_layers {
    my ($self, %params) = @_;

    my $request_class = 'Google::Bigtable::Admin::V2::BigtableInstanceAdmin::ListMemoryLayersRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Bigtable::Admin::V2::BigtableInstanceAdmin::ListMemoryLayersResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.bigtable.admin.v2.BigtableInstanceAdmin/ListMemoryLayers',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.bigtable.admin.v2.BigtableInstanceAdmin',
        method         => 'ListMemoryLayers',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub create_app_profile {
    my ($self, %params) = @_;

    my $request_class = 'Google::Bigtable::Admin::V2::BigtableInstanceAdmin::CreateAppProfileRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Bigtable::Admin::V2::Instance::AppProfile';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.bigtable.admin.v2.BigtableInstanceAdmin/CreateAppProfile',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.bigtable.admin.v2.BigtableInstanceAdmin',
        method         => 'CreateAppProfile',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub create_table {
    my ($self, %params) = @_;

    my $request_class = 'Google::Bigtable::Admin::V2::BigtableTableAdmin::CreateTableRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Bigtable::Admin::V2::Table::Table';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.bigtable.admin.v2.BigtableTableAdmin/CreateTable',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.bigtable.admin.v2.BigtableTableAdmin',
        method         => 'CreateTable',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}
1; # End of Google::Cloud::Bigtable::Admin::V2

__END__

=head1 NAME

Google::Cloud::Bigtable::Admin::V2 - Client library for Google Cloud Services

=head1 SYNOPSIS

    use Google::Cloud::Bigtable::Admin::V2;
    use Google::Auth;

    my $auth = Google::Auth->default();

    # 1. High-performance gRPC Transport (Default)
    my $grpc_client = Google::Cloud::Bigtable::Admin::V2->new(
        credentials => $auth,
        transport   => 'grpc', # Optional: 'grpc' is default
    );

    # 2. HTTP/REST Transport
    my $rest_client = Google::Cloud::Bigtable::Admin::V2->new(
        credentials => $auth,
        transport   => 'rest',
    );

    # Execute service methods
    my $res = $grpc_client->some_method( %params );

=head1 DESCRIPTION

C<Google::Cloud::Bigtable::Admin::V2> is an auto-generated client library for Google Cloud Services.

It provides a unified client interface supporting both high-performance HTTP/2 gRPC and HTTP/REST transports, with automatic Google Cloud Application Default Credentials (ADC) resolution and typed Protocol Buffers message handling.

=head1 SOURCE

Generated from the following Protocol Buffers schemas:

=over 4

=item * C<googleapis/google/bigtable/admin/v2/bigtable_instance_admin.proto>

=item * C<googleapis/google/bigtable/admin/v2/bigtable_table_admin.proto>

=item * C<googleapis/google/bigtable/admin/v2/common.proto>

=item * C<googleapis/google/bigtable/admin/v2/instance.proto>

=item * C<googleapis/google/bigtable/admin/v2/table.proto>

=item * C<googleapis/google/bigtable/admin/v2/types.proto>



=back

=head1 CONSTRUCTOR

=head2 new

    my $client = Google::Cloud::Bigtable::Admin::V2->new(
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

=item * B<create_instance>

    my $response = $client->create_instance(
        parent                   => $parent,
        instance_id              => $instance_id,
        instance                 => $instance,
        clusters                 => { ... },
    );

Calls the RPC method C<CreateInstance> on C<google.bigtable.admin.v2.BigtableInstanceAdmin>.

Request: L<Google::Bigtable::Admin::V2::BigtableInstanceAdmin::CreateInstanceRequest>

Returns: L<Google::Longrunning::Operations::Operation>

Parameters:

=over 4

=item * C<parent> - C<string>

=item * C<instance_id> - C<string>

=item * C<instance> - L<Google::Bigtable::Admin::V2::Instance::Instance>

=item * C<clusters> - C<map<string, Cluster>> (HashRef)

=back

=item * B<list_memory_layers>

    my $response = $client->list_memory_layers(
        parent                   => $parent,
        page_size                => $page_size,
        page_token               => $page_token,
    );

Calls the RPC method C<ListMemoryLayers> on C<google.bigtable.admin.v2.BigtableInstanceAdmin>.

Request: L<Google::Bigtable::Admin::V2::BigtableInstanceAdmin::ListMemoryLayersRequest>

Returns: L<Google::Bigtable::Admin::V2::BigtableInstanceAdmin::ListMemoryLayersResponse>

Parameters:

=over 4

=item * C<parent> - C<string>

=item * C<page_size> - C<int32>

=item * C<page_token> - C<string>

=back

=item * B<create_app_profile>

    my $response = $client->create_app_profile(
        parent                   => $parent,
        app_profile_id           => $app_profile_id,
        app_profile              => $app_profile,
        ignore_warnings          => $ignore_warnings,
    );

Calls the RPC method C<CreateAppProfile> on C<google.bigtable.admin.v2.BigtableInstanceAdmin>.

Request: L<Google::Bigtable::Admin::V2::BigtableInstanceAdmin::CreateAppProfileRequest>

Returns: L<Google::Bigtable::Admin::V2::Instance::AppProfile>

Parameters:

=over 4

=item * C<parent> - C<string>

=item * C<app_profile_id> - C<string>

=item * C<app_profile> - L<Google::Bigtable::Admin::V2::Instance::AppProfile>

=item * C<ignore_warnings> - C<bool>

=back

=item * B<create_table>

    my $response = $client->create_table(
        parent                   => $parent,
        table_id                 => $table_id,
        table                    => $table,
        initial_splits           => [ ... ],
    );

Calls the RPC method C<CreateTable> on C<google.bigtable.admin.v2.BigtableTableAdmin>.

Request: L<Google::Bigtable::Admin::V2::BigtableTableAdmin::CreateTableRequest>

Returns: L<Google::Bigtable::Admin::V2::Table::Table>

Parameters:

=over 4

=item * C<parent> - C<string>

=item * C<table_id> - C<string>

=item * C<table> - L<Google::Bigtable::Admin::V2::Table::Table>

=item * C<initial_splits> - ArrayRef of L<Google::Bigtable::Admin::V2::BigtableTableAdmin::Split>

=back

=back



=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
