package Google::Cloud::Sql::V1::SqlDatabasesServiceClient;

use strict;
use warnings;
use Moo;
use Google::gRPC::Client;
use Google::Cloud::REST::Client;
use Google::Auth;
use Carp qw(croak);

use Protobuf;
use Google::Api::Common;
use Google::Cloud::Sql::V1::CloudSqlAvailableDatabaseVersions;
use Google::Cloud::Sql::V1::CloudSqlRegions;
use Google::Cloud::Sql::V1::CloudSqlInstanceNames;
use Google::Cloud::Sql::V1::CloudSqlTiers;
use Google::Cloud::Sql::V1::CloudSqlIamPolicies;
use Google::Cloud::Sql::V1::CloudSqlEvents;
use Google::Cloud::Sql::V1::CloudSqlFeatureEligibility;
use Google::Cloud::Sql::V1::CloudSqlResources;
use Google::Cloud::Sql::V1::CloudSqlInstances;
use Google::Cloud::Sql::V1::CloudSqlFlags;
use Google::Cloud::Sql::V1::CloudSqlConnect;
use Google::Cloud::Sql::V1::CloudSqlBackupRuns;
use Google::Cloud::Sql::V1::CloudSqlDatabases;
use Google::Cloud::Sql::V1::CloudSqlBlueGreenDeployments;
use Google::Cloud::Sql::V1::CloudSqlSslCerts;
use Google::Cloud::Sql::V1::CloudSqlWorkloadCaptures;
use Google::Cloud::Sql::V1::CloudSqlOperations;
use Google::Cloud::Sql::V1::CloudSqlUsers;
use Google::Cloud::Sql::V1::CloudSqlBackups;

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

    my $target = 'sqladmin.googleapis.com:443';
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

sub delete {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Sql::V1::CloudSqlDatabases::SqlDatabasesDeleteRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Sql::V1::CloudSqlResources::Operation';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.sql.v1.SqlDatabasesService/Delete',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.sql.v1.SqlDatabasesService',
        method         => 'Delete',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub get {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Sql::V1::CloudSqlDatabases::SqlDatabasesGetRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Sql::V1::CloudSqlResources::Database';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.sql.v1.SqlDatabasesService/Get',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.sql.v1.SqlDatabasesService',
        method         => 'Get',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub insert {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Sql::V1::CloudSqlDatabases::SqlDatabasesInsertRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Sql::V1::CloudSqlResources::Operation';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.sql.v1.SqlDatabasesService/Insert',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.sql.v1.SqlDatabasesService',
        method         => 'Insert',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub list {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Sql::V1::CloudSqlDatabases::SqlDatabasesListRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Sql::V1::CloudSqlDatabases::DatabasesListResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.sql.v1.SqlDatabasesService/List',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.sql.v1.SqlDatabasesService',
        method         => 'List',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub patch {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Sql::V1::CloudSqlDatabases::SqlDatabasesUpdateRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Sql::V1::CloudSqlResources::Operation';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.sql.v1.SqlDatabasesService/Patch',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.sql.v1.SqlDatabasesService',
        method         => 'Patch',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub update {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Sql::V1::CloudSqlDatabases::SqlDatabasesUpdateRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Sql::V1::CloudSqlResources::Operation';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.sql.v1.SqlDatabasesService/Update',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.sql.v1.SqlDatabasesService',
        method         => 'Update',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}
1; # End of Google::Cloud::Sql::V1::SqlDatabasesServiceClient

__END__

=head1 NAME

Google::Cloud::Sql::V1::SqlDatabasesServiceClient - Client library for Google Cloud Services

=head1 SYNOPSIS

    use Google::Cloud::Sql::V1::SqlDatabasesServiceClient;
    use Google::Auth;

    my $auth = Google::Auth->default();

    # 1. High-performance gRPC Transport (Default)
    my $grpc_client = Google::Cloud::Sql::V1::SqlDatabasesServiceClient->new(
        credentials => $auth,
        transport   => 'grpc', # Optional: 'grpc' is default
    );

    # 2. HTTP/REST Transport
    my $rest_client = Google::Cloud::Sql::V1::SqlDatabasesServiceClient->new(
        credentials => $auth,
        transport   => 'rest',
    );

    # Execute service methods
    my $res = $grpc_client->some_method( %params );

=head1 DESCRIPTION

C<Google::Cloud::Sql::V1::SqlDatabasesServiceClient> is an auto-generated client library for Google Cloud Services.

It provides a unified client interface supporting both high-performance HTTP/2 gRPC and HTTP/REST transports, with automatic Google Cloud Application Default Credentials (ADC) resolution and typed Protocol Buffers message handling.

=head1 SOURCE

Generated from the following Protocol Buffers schemas:

=over 4

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_available_database_versions.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_backup_runs.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_backups.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_blue_green_deployments.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_connect.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_databases.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_events.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_feature_eligibility.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_flags.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_iam_policies.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_instance_names.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_instances.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_operations.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_regions.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_resources.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_ssl_certs.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_tiers.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_users.proto>

=item * C<googleapis/google/cloud/sql/v1/cloud_sql_workload_captures.proto>



=back

=head1 CONSTRUCTOR

=head2 new

    my $client = Google::Cloud::Sql::V1::SqlDatabasesServiceClient->new(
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

=item * B<delete>

    my $response = $client->delete(
        database                 => $database,
        instance                 => $instance,
        project                  => $project,
        location                 => $location,
    );

Calls the RPC method C<Delete> on C<google.cloud.sql.v1.SqlDatabasesService>.

Request: L<Google::Cloud::Sql::V1::CloudSqlDatabases::SqlDatabasesDeleteRequest>

Returns: L<Google::Cloud::Sql::V1::CloudSqlResources::Operation>

Parameters:

=over 4

=item * C<database> - C<string>

=item * C<instance> - C<string>

=item * C<project> - C<string>

=item * C<location> - C<string>

=back

=item * B<get>

    my $response = $client->get(
        database                 => $database,
        instance                 => $instance,
        project                  => $project,
        location                 => $location,
    );

Calls the RPC method C<Get> on C<google.cloud.sql.v1.SqlDatabasesService>.

Request: L<Google::Cloud::Sql::V1::CloudSqlDatabases::SqlDatabasesGetRequest>

Returns: L<Google::Cloud::Sql::V1::CloudSqlResources::Database>

Parameters:

=over 4

=item * C<database> - C<string>

=item * C<instance> - C<string>

=item * C<project> - C<string>

=item * C<location> - C<string>

=back

=item * B<insert>

    my $response = $client->insert(
        instance                 => $instance,
        project                  => $project,
        body                     => $body,
        location                 => $location,
    );

Calls the RPC method C<Insert> on C<google.cloud.sql.v1.SqlDatabasesService>.

Request: L<Google::Cloud::Sql::V1::CloudSqlDatabases::SqlDatabasesInsertRequest>

Returns: L<Google::Cloud::Sql::V1::CloudSqlResources::Operation>

Parameters:

=over 4

=item * C<instance> - C<string>

=item * C<project> - C<string>

=item * C<body> - L<Google::Cloud::Sql::V1::CloudSqlResources::Database>

=item * C<location> - C<string>

=back

=item * B<list>

    my $response = $client->list(
        instance                 => $instance,
        project                  => $project,
        location                 => $location,
    );

Calls the RPC method C<List> on C<google.cloud.sql.v1.SqlDatabasesService>.

Request: L<Google::Cloud::Sql::V1::CloudSqlDatabases::SqlDatabasesListRequest>

Returns: L<Google::Cloud::Sql::V1::CloudSqlDatabases::DatabasesListResponse>

Parameters:

=over 4

=item * C<instance> - C<string>

=item * C<project> - C<string>

=item * C<location> - C<string>

=back

=item * B<patch>

    my $response = $client->patch(
        database                 => $database,
        instance                 => $instance,
        project                  => $project,
        body                     => $body,
        location                 => $location,
    );

Calls the RPC method C<Patch> on C<google.cloud.sql.v1.SqlDatabasesService>.

Request: L<Google::Cloud::Sql::V1::CloudSqlDatabases::SqlDatabasesUpdateRequest>

Returns: L<Google::Cloud::Sql::V1::CloudSqlResources::Operation>

Parameters:

=over 4

=item * C<database> - C<string>

=item * C<instance> - C<string>

=item * C<project> - C<string>

=item * C<body> - L<Google::Cloud::Sql::V1::CloudSqlResources::Database>

=item * C<location> - C<string>

=back

=item * B<update>

    my $response = $client->update(
        database                 => $database,
        instance                 => $instance,
        project                  => $project,
        body                     => $body,
        location                 => $location,
    );

Calls the RPC method C<Update> on C<google.cloud.sql.v1.SqlDatabasesService>.

Request: L<Google::Cloud::Sql::V1::CloudSqlDatabases::SqlDatabasesUpdateRequest>

Returns: L<Google::Cloud::Sql::V1::CloudSqlResources::Operation>

Parameters:

=over 4

=item * C<database> - C<string>

=item * C<instance> - C<string>

=item * C<project> - C<string>

=item * C<body> - L<Google::Cloud::Sql::V1::CloudSqlResources::Database>

=item * C<location> - C<string>

=back

=back



=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
