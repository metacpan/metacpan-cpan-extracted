package Google::Cloud::Bigquery::V2::TableServiceClient;

use strict;
use warnings;
use Moo;
use Google::gRPC::Client;
use Google::Cloud::REST::Client;
use Google::Auth;
use Carp qw(croak);

use Protobuf;
use Google::Api::Common;
use Google::Cloud::Bigquery::V2::Clustering;
use Google::Cloud::Bigquery::V2::MapTargetType;
use Google::Cloud::Bigquery::V2::LocationMetadata;
use Google::Cloud::Bigquery::V2::Error;
use Google::Cloud::Bigquery::V2::ManagedTableType;
use Google::Cloud::Bigquery::V2::JsonExtension;
use Google::Cloud::Bigquery::V2::Arrow;
use Google::Cloud::Bigquery::V2::GenAiStats;
use Google::Cloud::Bigquery::V2::DecimalTargetTypes;
use Google::Cloud::Bigquery::V2::FileSetSpecificationType;
use Google::Cloud::Bigquery::V2::UdfResource;
use Google::Cloud::Bigquery::V2::ModelReference;
use Google::Cloud::Bigquery::V2::RowAccessPolicyReference;
use Google::Cloud::Bigquery::V2::StandardSql;
use Google::Cloud::Bigquery::V2::ExternalCatalogDatasetOptions;
use Google::Cloud::Bigquery::V2::JobStatus;
use Google::Cloud::Bigquery::V2::DataFormatOptions;
use Google::Cloud::Bigquery::V2::TableSchema;
use Google::Cloud::Bigquery::V2::RangePartitioning;
use Google::Cloud::Bigquery::V2::RestrictionConfig;
use Google::Cloud::Bigquery::V2::RoutineReference;
use Google::Cloud::Bigquery::V2::JobReference;
use Google::Cloud::Bigquery::V2::BiglakeConfig;
use Google::Cloud::Bigquery::V2::SessionInfo;
use Google::Cloud::Bigquery::V2::JobCreationReason;
use Google::Cloud::Bigquery::V2::TimePartitioning;
use Google::Cloud::Bigquery::V2::EncryptionConfig;
use Google::Cloud::Bigquery::V2::PropertyGraphReference;
use Google::Cloud::Bigquery::V2::ExternalDatasetReference;
use Google::Cloud::Bigquery::V2::QueryParameter;
use Google::Cloud::Bigquery::V2::HivePartitioning;
use Google::Cloud::Bigquery::V2::TableReference;
use Google::Cloud::Bigquery::V2::PrivacyPolicy;
use Google::Cloud::Bigquery::V2::DatasetReference;
use Google::Cloud::Bigquery::V2::ExternalCatalogTableOptions;
use Google::Cloud::Bigquery::V2::PartitioningDefinition;
use Google::Cloud::Bigquery::V2::Project;
use Google::Cloud::Bigquery::V2::RowAccessPolicy;
use Google::Cloud::Bigquery::V2::SystemVariable;
use Google::Cloud::Bigquery::V2::Routine;
use Google::Cloud::Bigquery::V2::ExternalDataConfig;
use Google::Cloud::Bigquery::V2::TableConstraints;
use Google::Cloud::Bigquery::V2::Model;
use Google::Cloud::Bigquery::V2::Dataset;
use Google::Cloud::Bigquery::V2::JobConfig;
use Google::Cloud::Bigquery::V2::Table;
use Google::Cloud::Bigquery::V2::JobStats;
use Google::Cloud::Bigquery::V2::Job;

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

    my $target = 'bigquery.googleapis.com:443';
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

sub get_table {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Bigquery::V2::Table::GetTableRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Bigquery::V2::Table::Table';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.bigquery.v2.TableService/GetTable',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.bigquery.v2.TableService',
        method         => 'GetTable',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub insert_table {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Bigquery::V2::Table::InsertTableRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Bigquery::V2::Table::Table';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.bigquery.v2.TableService/InsertTable',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.bigquery.v2.TableService',
        method         => 'InsertTable',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub patch_table {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Bigquery::V2::Table::UpdateOrPatchTableRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Bigquery::V2::Table::Table';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.bigquery.v2.TableService/PatchTable',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.bigquery.v2.TableService',
        method         => 'PatchTable',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub update_table {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Bigquery::V2::Table::UpdateOrPatchTableRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Bigquery::V2::Table::Table';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.bigquery.v2.TableService/UpdateTable',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.bigquery.v2.TableService',
        method         => 'UpdateTable',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub delete_table {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Bigquery::V2::Table::DeleteTableRequest';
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
            path           => '/google.cloud.bigquery.v2.TableService/DeleteTable',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.bigquery.v2.TableService',
        method         => 'DeleteTable',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub list_tables {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Bigquery::V2::Table::ListTablesRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Bigquery::V2::Table::TableList';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.bigquery.v2.TableService/ListTables',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.bigquery.v2.TableService',
        method         => 'ListTables',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}
1; # End of Google::Cloud::Bigquery::V2::TableServiceClient

__END__

=head1 NAME

Google::Cloud::Bigquery::V2::TableServiceClient - Client library for Google Cloud Services

=head1 SYNOPSIS

    use Google::Cloud::Bigquery::V2::TableServiceClient;
    use Google::Auth;

    my $auth = Google::Auth->default();

    # 1. High-performance gRPC Transport (Default)
    my $grpc_client = Google::Cloud::Bigquery::V2::TableServiceClient->new(
        credentials => $auth,
        transport   => 'grpc', # Optional: 'grpc' is default
    );

    # 2. HTTP/REST Transport
    my $rest_client = Google::Cloud::Bigquery::V2::TableServiceClient->new(
        credentials => $auth,
        transport   => 'rest',
    );

    # Execute service methods
    my $res = $grpc_client->some_method( %params );

=head1 DESCRIPTION

C<Google::Cloud::Bigquery::V2::TableServiceClient> is an auto-generated client library for Google Cloud Services.

It provides a unified client interface supporting both high-performance HTTP/2 gRPC and HTTP/REST transports, with automatic Google Cloud Application Default Credentials (ADC) resolution and typed Protocol Buffers message handling.

=head1 SOURCE

Generated from the following Protocol Buffers schemas:

=over 4

=item * C<googleapis/google/cloud/bigquery/v2/arrow.proto>

=item * C<googleapis/google/cloud/bigquery/v2/biglake_config.proto>

=item * C<googleapis/google/cloud/bigquery/v2/clustering.proto>

=item * C<googleapis/google/cloud/bigquery/v2/data_format_options.proto>

=item * C<googleapis/google/cloud/bigquery/v2/dataset.proto>

=item * C<googleapis/google/cloud/bigquery/v2/dataset_reference.proto>

=item * C<googleapis/google/cloud/bigquery/v2/decimal_target_types.proto>

=item * C<googleapis/google/cloud/bigquery/v2/encryption_config.proto>

=item * C<googleapis/google/cloud/bigquery/v2/error.proto>

=item * C<googleapis/google/cloud/bigquery/v2/external_catalog_dataset_options.proto>

=item * C<googleapis/google/cloud/bigquery/v2/external_catalog_table_options.proto>

=item * C<googleapis/google/cloud/bigquery/v2/external_data_config.proto>

=item * C<googleapis/google/cloud/bigquery/v2/external_dataset_reference.proto>

=item * C<googleapis/google/cloud/bigquery/v2/file_set_specification_type.proto>

=item * C<googleapis/google/cloud/bigquery/v2/gen_ai_stats.proto>

=item * C<googleapis/google/cloud/bigquery/v2/hive_partitioning.proto>

=item * C<googleapis/google/cloud/bigquery/v2/job.proto>

=item * C<googleapis/google/cloud/bigquery/v2/job_config.proto>

=item * C<googleapis/google/cloud/bigquery/v2/job_creation_reason.proto>

=item * C<googleapis/google/cloud/bigquery/v2/job_reference.proto>

=item * C<googleapis/google/cloud/bigquery/v2/job_stats.proto>

=item * C<googleapis/google/cloud/bigquery/v2/job_status.proto>

=item * C<googleapis/google/cloud/bigquery/v2/json_extension.proto>

=item * C<googleapis/google/cloud/bigquery/v2/location_metadata.proto>

=item * C<googleapis/google/cloud/bigquery/v2/managed_table_type.proto>

=item * C<googleapis/google/cloud/bigquery/v2/map_target_type.proto>

=item * C<googleapis/google/cloud/bigquery/v2/model.proto>

=item * C<googleapis/google/cloud/bigquery/v2/model_reference.proto>

=item * C<googleapis/google/cloud/bigquery/v2/partitioning_definition.proto>

=item * C<googleapis/google/cloud/bigquery/v2/privacy_policy.proto>

=item * C<googleapis/google/cloud/bigquery/v2/project.proto>

=item * C<googleapis/google/cloud/bigquery/v2/property_graph_reference.proto>

=item * C<googleapis/google/cloud/bigquery/v2/query_parameter.proto>

=item * C<googleapis/google/cloud/bigquery/v2/range_partitioning.proto>

=item * C<googleapis/google/cloud/bigquery/v2/restriction_config.proto>

=item * C<googleapis/google/cloud/bigquery/v2/routine.proto>

=item * C<googleapis/google/cloud/bigquery/v2/routine_reference.proto>

=item * C<googleapis/google/cloud/bigquery/v2/row_access_policy.proto>

=item * C<googleapis/google/cloud/bigquery/v2/row_access_policy_reference.proto>

=item * C<googleapis/google/cloud/bigquery/v2/session_info.proto>

=item * C<googleapis/google/cloud/bigquery/v2/standard_sql.proto>

=item * C<googleapis/google/cloud/bigquery/v2/system_variable.proto>

=item * C<googleapis/google/cloud/bigquery/v2/table.proto>

=item * C<googleapis/google/cloud/bigquery/v2/table_constraints.proto>

=item * C<googleapis/google/cloud/bigquery/v2/table_reference.proto>

=item * C<googleapis/google/cloud/bigquery/v2/table_schema.proto>

=item * C<googleapis/google/cloud/bigquery/v2/time_partitioning.proto>

=item * C<googleapis/google/cloud/bigquery/v2/udf_resource.proto>



=back

=head1 CONSTRUCTOR

=head2 new

    my $client = Google::Cloud::Bigquery::V2::TableServiceClient->new(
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

=item * B<get_table>

    my $response = $client->get_table(
        project_id               => $project_id,
        dataset_id               => $dataset_id,
        table_id                 => $table_id,
        selected_fields          => $selected_fields,
        view                     => $view,
    );

Calls the RPC method C<GetTable> on C<google.cloud.bigquery.v2.TableService>.

Request: L<Google::Cloud::Bigquery::V2::Table::GetTableRequest>

Returns: L<Google::Cloud::Bigquery::V2::Table::Table>

Parameters:

=over 4

=item * C<project_id> - C<string>

=item * C<dataset_id> - C<string>

=item * C<table_id> - C<string>

=item * C<selected_fields> - C<string>

=item * C<view> - L<Google::Cloud::Bigquery::V2::Table::TableMetadataView>

=back

=item * B<insert_table>

    my $response = $client->insert_table(
        project_id               => $project_id,
        dataset_id               => $dataset_id,
        table                    => $table,
    );

Calls the RPC method C<InsertTable> on C<google.cloud.bigquery.v2.TableService>.

Request: L<Google::Cloud::Bigquery::V2::Table::InsertTableRequest>

Returns: L<Google::Cloud::Bigquery::V2::Table::Table>

Parameters:

=over 4

=item * C<project_id> - C<string>

=item * C<dataset_id> - C<string>

=item * C<table> - L<Google::Cloud::Bigquery::V2::Table::Table>

=back

=item * B<patch_table>

    my $response = $client->patch_table(
        project_id               => $project_id,
        dataset_id               => $dataset_id,
        table_id                 => $table_id,
        table                    => $table,
        autodetect_schema        => $autodetect_schema,
    );

Calls the RPC method C<PatchTable> on C<google.cloud.bigquery.v2.TableService>.

Request: L<Google::Cloud::Bigquery::V2::Table::UpdateOrPatchTableRequest>

Returns: L<Google::Cloud::Bigquery::V2::Table::Table>

Parameters:

=over 4

=item * C<project_id> - C<string>

=item * C<dataset_id> - C<string>

=item * C<table_id> - C<string>

=item * C<table> - L<Google::Cloud::Bigquery::V2::Table::Table>

=item * C<autodetect_schema> - C<bool>

=back

=item * B<update_table>

    my $response = $client->update_table(
        project_id               => $project_id,
        dataset_id               => $dataset_id,
        table_id                 => $table_id,
        table                    => $table,
        autodetect_schema        => $autodetect_schema,
    );

Calls the RPC method C<UpdateTable> on C<google.cloud.bigquery.v2.TableService>.

Request: L<Google::Cloud::Bigquery::V2::Table::UpdateOrPatchTableRequest>

Returns: L<Google::Cloud::Bigquery::V2::Table::Table>

Parameters:

=over 4

=item * C<project_id> - C<string>

=item * C<dataset_id> - C<string>

=item * C<table_id> - C<string>

=item * C<table> - L<Google::Cloud::Bigquery::V2::Table::Table>

=item * C<autodetect_schema> - C<bool>

=back

=item * B<delete_table>

    my $response = $client->delete_table(
        project_id               => $project_id,
        dataset_id               => $dataset_id,
        table_id                 => $table_id,
    );

Calls the RPC method C<DeleteTable> on C<google.cloud.bigquery.v2.TableService>.

Request: L<Google::Cloud::Bigquery::V2::Table::DeleteTableRequest>

Returns: L<Google::Protobuf::Empty::Empty>

Parameters:

=over 4

=item * C<project_id> - C<string>

=item * C<dataset_id> - C<string>

=item * C<table_id> - C<string>

=back

=item * B<list_tables>

    my $response = $client->list_tables(
        project_id               => $project_id,
        dataset_id               => $dataset_id,
        max_results              => $max_results,
        page_token               => $page_token,
    );

Calls the RPC method C<ListTables> on C<google.cloud.bigquery.v2.TableService>.

Request: L<Google::Cloud::Bigquery::V2::Table::ListTablesRequest>

Returns: L<Google::Cloud::Bigquery::V2::Table::TableList>

Parameters:

=over 4

=item * C<project_id> - C<string>

=item * C<dataset_id> - C<string>

=item * C<max_results> - L<Google::Protobuf::UInt32Value::UInt32Value>

=item * C<page_token> - C<string>

=back

=back



=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
