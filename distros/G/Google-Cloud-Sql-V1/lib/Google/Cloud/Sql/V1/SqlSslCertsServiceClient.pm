package Google::Cloud::Sql::V1::SqlSslCertsServiceClient;

use strict;
use warnings;
use Moo;
use Google::gRPC::Client;
use Google::Cloud::REST::Client;
use Google::Auth;
use Carp qw(croak);

use Protobuf;
use Google::Api::Common;
use Google::Cloud::Sql::V1::CloudSqlTiers;
use Google::Cloud::Sql::V1::CloudSqlIamPolicies;
use Google::Cloud::Sql::V1::CloudSqlFeatureEligibility;
use Google::Cloud::Sql::V1::CloudSqlEvents;
use Google::Cloud::Sql::V1::CloudSqlAvailableDatabaseVersions;
use Google::Cloud::Sql::V1::CloudSqlRegions;
use Google::Cloud::Sql::V1::CloudSqlInstanceNames;
use Google::Cloud::Sql::V1::CloudSqlResources;
use Google::Cloud::Sql::V1::CloudSqlSslCerts;
use Google::Cloud::Sql::V1::CloudSqlWorkloadCaptures;
use Google::Cloud::Sql::V1::CloudSqlOperations;
use Google::Cloud::Sql::V1::CloudSqlUsers;
use Google::Cloud::Sql::V1::CloudSqlConnect;
use Google::Cloud::Sql::V1::CloudSqlBackupRuns;
use Google::Cloud::Sql::V1::CloudSqlDatabases;
use Google::Cloud::Sql::V1::CloudSqlBlueGreenDeployments;
use Google::Cloud::Sql::V1::CloudSqlFlags;
use Google::Cloud::Sql::V1::CloudSqlInstances;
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

    my $request_class = 'Google::Cloud::Sql::V1::CloudSqlSslCerts::SqlSslCertsDeleteRequest';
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
            path           => '/google.cloud.sql.v1.SqlSslCertsService/Delete',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.sql.v1.SqlSslCertsService',
        method         => 'Delete',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub get {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Sql::V1::CloudSqlSslCerts::SqlSslCertsGetRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Sql::V1::CloudSqlResources::SslCert';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.sql.v1.SqlSslCertsService/Get',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.sql.v1.SqlSslCertsService',
        method         => 'Get',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub insert {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Sql::V1::CloudSqlSslCerts::SqlSslCertsInsertRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Sql::V1::CloudSqlSslCerts::SslCertsInsertResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.sql.v1.SqlSslCertsService/Insert',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.sql.v1.SqlSslCertsService',
        method         => 'Insert',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub list {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Sql::V1::CloudSqlSslCerts::SqlSslCertsListRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Sql::V1::CloudSqlSslCerts::SslCertsListResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.sql.v1.SqlSslCertsService/List',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.sql.v1.SqlSslCertsService',
        method         => 'List',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub update_customer_managed_certificate {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Sql::V1::CloudSqlSslCerts::UpdateCustomerManagedCertificateRequest';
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
            path           => '/google.cloud.sql.v1.SqlSslCertsService/UpdateCustomerManagedCertificate',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.sql.v1.SqlSslCertsService',
        method         => 'UpdateCustomerManagedCertificate',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub delete_customer_managed_certificate {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Sql::V1::CloudSqlSslCerts::DeleteCustomerManagedCertificateRequest';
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
            path           => '/google.cloud.sql.v1.SqlSslCertsService/DeleteCustomerManagedCertificate',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.sql.v1.SqlSslCertsService',
        method         => 'DeleteCustomerManagedCertificate',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub list_customer_managed_certificates {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Sql::V1::CloudSqlSslCerts::ListCustomerManagedCertificatesRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Sql::V1::CloudSqlSslCerts::ListCustomerManagedCertificatesResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.sql.v1.SqlSslCertsService/ListCustomerManagedCertificates',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.sql.v1.SqlSslCertsService',
        method         => 'ListCustomerManagedCertificates',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}
1; # End of Google::Cloud::Sql::V1::SqlSslCertsServiceClient

__END__

=head1 NAME

Google::Cloud::Sql::V1::SqlSslCertsServiceClient - Client library for Google Cloud Services

=head1 SYNOPSIS

    use Google::Cloud::Sql::V1::SqlSslCertsServiceClient;
    use Google::Auth;

    my $auth = Google::Auth->default();

    # 1. High-performance gRPC Transport (Default)
    my $grpc_client = Google::Cloud::Sql::V1::SqlSslCertsServiceClient->new(
        credentials => $auth,
        transport   => 'grpc', # Optional: 'grpc' is default
    );

    # 2. HTTP/REST Transport
    my $rest_client = Google::Cloud::Sql::V1::SqlSslCertsServiceClient->new(
        credentials => $auth,
        transport   => 'rest',
    );

    # Execute service methods
    my $res = $grpc_client->some_method( %params );

=head1 DESCRIPTION

C<Google::Cloud::Sql::V1::SqlSslCertsServiceClient> is an auto-generated client library for Google Cloud Services.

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

    my $client = Google::Cloud::Sql::V1::SqlSslCertsServiceClient->new(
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
        instance                 => $instance,
        project                  => $project,
        sha1_fingerprint         => $sha1_fingerprint,
    );

Calls the RPC method C<Delete> on C<google.cloud.sql.v1.SqlSslCertsService>.

Request: L<Google::Cloud::Sql::V1::CloudSqlSslCerts::SqlSslCertsDeleteRequest>

Returns: L<Google::Cloud::Sql::V1::CloudSqlResources::Operation>

Parameters:

=over 4

=item * C<instance> - C<string>

=item * C<project> - C<string>

=item * C<sha1_fingerprint> - C<string>

=back

=item * B<get>

    my $response = $client->get(
        instance                 => $instance,
        project                  => $project,
        sha1_fingerprint         => $sha1_fingerprint,
    );

Calls the RPC method C<Get> on C<google.cloud.sql.v1.SqlSslCertsService>.

Request: L<Google::Cloud::Sql::V1::CloudSqlSslCerts::SqlSslCertsGetRequest>

Returns: L<Google::Cloud::Sql::V1::CloudSqlResources::SslCert>

Parameters:

=over 4

=item * C<instance> - C<string>

=item * C<project> - C<string>

=item * C<sha1_fingerprint> - C<string>

=back

=item * B<insert>

    my $response = $client->insert(
        instance                 => $instance,
        project                  => $project,
        body                     => $body,
    );

Calls the RPC method C<Insert> on C<google.cloud.sql.v1.SqlSslCertsService>.

Request: L<Google::Cloud::Sql::V1::CloudSqlSslCerts::SqlSslCertsInsertRequest>

Returns: L<Google::Cloud::Sql::V1::CloudSqlSslCerts::SslCertsInsertResponse>

Parameters:

=over 4

=item * C<instance> - C<string>

=item * C<project> - C<string>

=item * C<body> - L<Google::Cloud::Sql::V1::CloudSqlSslCerts::SslCertsInsertRequest>

=back

=item * B<list>

    my $response = $client->list(
        instance                 => $instance,
        project                  => $project,
    );

Calls the RPC method C<List> on C<google.cloud.sql.v1.SqlSslCertsService>.

Request: L<Google::Cloud::Sql::V1::CloudSqlSslCerts::SqlSslCertsListRequest>

Returns: L<Google::Cloud::Sql::V1::CloudSqlSslCerts::SslCertsListResponse>

Parameters:

=over 4

=item * C<instance> - C<string>

=item * C<project> - C<string>

=back

=item * B<update_customer_managed_certificate>

    my $response = $client->update_customer_managed_certificate(
        instance                 => $instance,
        project                  => $project,
        customer_managed_certificate_config => $customer_managed_certificate_config,
        update_mask              => $update_mask,
        allow_missing            => $allow_missing,
        certificate_bundle       => $certificate_bundle,
    );

Calls the RPC method C<UpdateCustomerManagedCertificate> on C<google.cloud.sql.v1.SqlSslCertsService>.

Request: L<Google::Cloud::Sql::V1::CloudSqlSslCerts::UpdateCustomerManagedCertificateRequest>

Returns: L<Google::Cloud::Sql::V1::CloudSqlResources::Operation>

Parameters:

=over 4

=item * C<instance> - C<string>

=item * C<project> - C<string>

=item * C<customer_managed_certificate_config> - L<Google::Cloud::Sql::V1::CloudSqlResources::CustomerManagedCertificateConfig>

=item * C<update_mask> - L<Google::Protobuf::FieldMask::FieldMask>

=item * C<allow_missing> - C<bool>

=item * C<certificate_bundle> - C<string>

=back

=item * B<delete_customer_managed_certificate>

    my $response = $client->delete_customer_managed_certificate(
        instance                 => $instance,
        project                  => $project,
        certificate_bundle       => $certificate_bundle,
    );

Calls the RPC method C<DeleteCustomerManagedCertificate> on C<google.cloud.sql.v1.SqlSslCertsService>.

Request: L<Google::Cloud::Sql::V1::CloudSqlSslCerts::DeleteCustomerManagedCertificateRequest>

Returns: L<Google::Cloud::Sql::V1::CloudSqlResources::Operation>

Parameters:

=over 4

=item * C<instance> - C<string>

=item * C<project> - C<string>

=item * C<certificate_bundle> - C<string>

=back

=item * B<list_customer_managed_certificates>

    my $response = $client->list_customer_managed_certificates(
        instance                 => $instance,
        project                  => $project,
    );

Calls the RPC method C<ListCustomerManagedCertificates> on C<google.cloud.sql.v1.SqlSslCertsService>.

Request: L<Google::Cloud::Sql::V1::CloudSqlSslCerts::ListCustomerManagedCertificatesRequest>

Returns: L<Google::Cloud::Sql::V1::CloudSqlSslCerts::ListCustomerManagedCertificatesResponse>

Parameters:

=over 4

=item * C<instance> - C<string>

=item * C<project> - C<string>

=back

=back



=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
