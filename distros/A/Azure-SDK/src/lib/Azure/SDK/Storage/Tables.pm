use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core;
use Azure::SDK::Core::ClientOptions;
use Azure::SDK::Core::Pager;
use Azure::SDK::Core::Request;
use Azure::SDK::Core::Credential::Sas;
use Azure::SDK::Storage::Tables::ConnectionString;
use Azure::SDK::Storage::Tables::Entity;
use Azure::SDK::Storage::Tables::EntityContinuation;
use Azure::SDK::Storage::Tables::Filter;
use Azure::SDK::Storage::Tables::Serializer;
use Azure::SDK::Storage::Tables::SharedKey;
use Azure::SDK::Storage::Tables::Transaction;
use Azure::SDK::Storage::Tables::Uri;

class Azure::SDK::Storage::Tables {
    use Carp qw(croak);
    use Scalar::Util qw(blessed);
    use URI ();

    use constant API_VERSION => '2025-11-05';

    field $connection_string :param = undef;
    field $endpoint          :param = undef;
    field $credential        :param = undef;
    field $options           :param = undef;

    field $connection :reader = undef;
    field $uri        :reader = undef;
    field $serializer :reader = undef;
    field $core       :reader = undef;

    ADJUST {
        croak 'Table connection_string cannot be combined with endpoint or credential'
            if defined $connection_string && (defined $endpoint || defined $credential);

        my $auth_credential;
        my @signers;
        if (defined $connection_string) {
            $connection = blessed($connection_string)
                && $connection_string->isa('Azure::SDK::Storage::Tables::ConnectionString')
                ? $connection_string
                : Azure::SDK::Storage::Tables::ConnectionString->parse($connection_string);
            $uri = Azure::SDK::Storage::Tables::Uri->from_connection_string($connection);
            $auth_credential = $connection->credential;
            push @signers, Azure::SDK::Storage::Tables::SharedKey->new(
                credential  => $auth_credential,
                api_version => API_VERSION,
            ) if $auth_credential->isa('Azure::SDK::Core::Credential::SharedKey');
        }
        else {
            croak 'Table endpoint is required for SAS authentication'
                unless defined $endpoint && length $endpoint;
            my $sas_url = URI->new($endpoint);
            my $sas_token = $sas_url->query;
            croak 'Table SAS URL cannot be combined with a credential'
                if defined $sas_token && defined $credential;
            if (defined $sas_token) {
                $sas_url->query(undef);
                $auth_credential = Azure::SDK::Core::Credential::Sas->new(token => $sas_token);
                $endpoint = $sas_url->as_string;
            }
            else {
                croak 'Table endpoint requires a SAS credential'
                    unless blessed($credential)
                        && $credential->isa('Azure::SDK::Core::Credential::Sas');
                $auth_credential = $credential;
            }
            $uri = Azure::SDK::Storage::Tables::Uri->new(endpoint => $endpoint);
        }
        $auth_credential = $auth_credential->bound_to($uri->endpoint)
            if $auth_credential->isa('Azure::SDK::Core::Credential::Sas');
        $serializer = Azure::SDK::Storage::Tables::Serializer->new;

        my $base = $options // Azure::SDK::Core::ClientOptions->new;
        croak 'Azure::SDK::Storage::Tables options must be ClientOptions'
            unless blessed($base) && $base->isa('Azure::SDK::Core::ClientOptions');

        my %default_headers = (
            'Accept'                => 'application/json;odata=nometadata',
            'DataServiceVersion'    => '3.0;NetFx',
            'MaxDataServiceVersion' => '3.0;NetFx',
            'x-ms-version'         => API_VERSION,
            $base->default_headers->%*,
        );

        my $client_options = Azure::SDK::Core::ClientOptions->new(
            api_version         => API_VERSION,
            diagnostics_enabled => $base->diagnostics_enabled,
            user_agent          => $base->user_agent,
            max_retries         => $base->max_retries,
            base_delay          => $base->base_delay,
            default_headers     => \%default_headers,
            transport           => $base->transport,
            credential          => $auth_credential,
            logger              => $base->logger,
            max_response_bytes  => $base->max_response_bytes,
            per_call_policies   => $base->per_call_policies,
            per_try_policies    => [ $base->per_try_policies->@*, @signers ],
        );

        $core = Azure::SDK::Core->new(
            endpoint => $uri->endpoint,
            options  => $client_options,
        );
    }

    method create_table ($table, %options) {
        _reject_unknown_options(\%options, 'if_not_exists');
        $uri->validate_table_name($table);
        my $target = $uri->for_tables;
        my $body = $serializer->serialize_table($table);

        my $response = eval {
            $self->_send(
                method  => 'POST',
                target  => $target,
                headers => {
                    'Content-Length' => length($body),
                    'Content-Type'   => 'application/json',
                    'Prefer'         => 'return-no-content',
                },
                body => $body,
            );
        };
        my $error = $@;
        if ($error) {
            return undef
                if $options{if_not_exists}
                && blessed($error)
                && $error->isa('Azure::SDK::Core::Error')
                && ($error->code // '') eq 'TableAlreadyExists';
            die $error;
        }
        return $response;
    }

    method delete_table ($table, %options) {
        _reject_unknown_options(\%options, 'if_exists');
        return $self->_send(
            method        => 'DELETE',
            target        => $uri->for_table($table),
            headers       => { 'Content-Type' => 'application/json' },
            ignored_codes => $options{if_exists}
                ? [qw(TableNotFound ResourceNotFound)]
                : undef,
        );
    }

    method list_tables (%options) {
        _reject_unknown_options(
            \%options,
            qw(filter max_results next_table_name),
        );

        my %query;
        $query{'$filter'} = _query_value('list_tables filter', $options{filter})
            if defined $options{filter};
        $query{NextTableName} = _query_value(
            'list_tables next_table_name',
            $options{next_table_name},
        ) if defined $options{next_table_name};
        if (defined $options{max_results}) {
            $query{'$top'} = _integer_between(
                'list_tables max_results',
                $options{max_results},
                1,
                1000,
            );
        }

        my $response = $self->_send(
            method => 'GET',
            target => $uri->for_tables(\%query),
        );
        return $serializer->parse_table_list(
            $response->body,
            $response->header('x-ms-continuation-NextTableName'),
        );
    }

    method list_tables_pager (%options) {
        _reject_unknown_options(
            \%options,
            qw(filter max_results next_table_name),
        );

        my $continuation_token = delete $options{next_table_name};
        return Azure::SDK::Core::Pager->new(
            continuation_token => $continuation_token,
            fetch_page => sub ($token) {
                my %page_options = %options;
                $page_options{next_table_name} = $token if defined $token;
                return $self->list_tables(%page_options);
            },
        );
    }

    method list_all_tables (%options) {
        my $pager = $self->list_tables_pager(%options);
        my @items;
        while (defined(my $item = $pager->next_item)) {
            push @items, $item;
        }
        return \@items;
    }

    method insert_entity ($table, $entity, %options) {
        _reject_unknown_options(\%options, 'if_not_exists');
        _require_entity($entity);
        my $body = $serializer->serialize_entity($entity);

        my $response = eval {
            $self->_send(
                method  => 'POST',
                target  => $uri->for_insert($table),
                headers => _entity_body_headers($body),
                body    => $body,
            );
        };
        my $error = $@;
        if ($error) {
            return undef
                if $options{if_not_exists}
                && blessed($error)
                && $error->isa('Azure::SDK::Core::Error')
                && ($error->code // '') eq 'EntityAlreadyExists';
            die $error;
        }
        return $entity->with_etag($response->header('ETag'));
    }

    method get_entity ($table, $partition_key, $row_key, %options) {
        _reject_unknown_options(\%options, 'select');
        my %query;
        $query{'$select'} = _select($options{select})
            if defined $options{select};
        my $response = $self->_send(
            method  => 'GET',
            target  => $uri->for_entity($table, $partition_key, $row_key, \%query),
            headers => { Accept => 'application/json;odata=fullmetadata' },
        );
        return $serializer->parse_entity($response->body, $response->header('ETag'));
    }

    method replace_entity ($table, $entity, %options) {
        return $self->_mutate_entity('PUT', $table, $entity, \%options);
    }

    method merge_entity ($table, $entity, %options) {
        return $self->_mutate_entity('MERGE', $table, $entity, \%options);
    }

    method delete_entity ($table, $partition_key, $row_key, %options) {
        _reject_unknown_options(\%options, qw(if_exists if_match));
        my $if_match = _if_match($options{if_match});
        return $self->_send(
            method  => 'DELETE',
            target  => $uri->for_entity($table, $partition_key, $row_key),
            headers => { 'If-Match' => $if_match },
            ignored_codes => $options{if_exists}
                ? [qw(EntityNotFound ResourceNotFound)]
                : undef,
        );
    }

    method query_entities ($table, %options) {
        my $query = _entity_query(\%options);
        my $response = $self->_send(
            method  => 'GET',
            target  => $uri->for_entities($table, $query),
            headers => { Accept => 'application/json;odata=fullmetadata' },
        );
        return $serializer->parse_entity_list(
            $response->body,
            $response->header('x-ms-continuation-NextPartitionKey'),
            $response->header('x-ms-continuation-NextRowKey'),
        );
    }

    method query_entities_pager ($table, %options) {
        _reject_unknown_options(
            \%options,
            qw(continuation_token filter max_results next_partition_key next_row_key select),
        );
        _entity_query(\%options);

        my $continuation_token = delete $options{continuation_token};
        if (!defined $continuation_token && defined $options{next_partition_key}) {
            $continuation_token = Azure::SDK::Storage::Tables::EntityContinuation->encode(
                delete $options{next_partition_key},
                delete $options{next_row_key},
            );
        }
        return Azure::SDK::Core::Pager->new(
            continuation_token => $continuation_token,
            fetch_page => sub ($token) {
                my %page_options = %options;
                if (defined $token) {
                    my ($partition, $row)
                        = Azure::SDK::Storage::Tables::EntityContinuation->decode($token);
                    $page_options{next_partition_key} = $partition;
                    $page_options{next_row_key} = $row if defined $row;
                }
                return $self->query_entities($table, %page_options);
            },
        );
    }

    method list_all_entities ($table, %options) {
        my $pager = $self->query_entities_pager($table, %options);
        my @items;
        while (defined(my $item = $pager->next_item)) {
            push @items, $item;
        }
        return \@items;
    }

    method submit_transaction ($table, $transaction) {
        croak 'Table transaction requires an Azure::SDK::Storage::Tables::Transaction'
            unless blessed($transaction)
            && $transaction->isa('Azure::SDK::Storage::Tables::Transaction');
        $uri->validate_table_name($table);
        my ($body, $boundary) = $serializer->serialize_transaction(
            $uri,
            $table,
            $transaction,
        );
        my $response = $self->_send(
            method  => 'POST',
            target  => $uri->for_batch,
            headers => {
                'Accept'         => 'multipart/mixed',
                'Content-Length' => length($body),
                'Content-Type'   => "multipart/mixed; boundary=$boundary",
            },
            body => $body,
        );
        return $serializer->parse_transaction_response(
            $response->body,
            $response->header('Content-Type'),
            $transaction->count,
        );
    }

    method _mutate_entity ($http_method, $table, $entity, $options) {
        _reject_unknown_options($options, 'if_match');
        _require_entity($entity);
        my $if_match = _if_match($options->{if_match} // $entity->etag);
        my $body = $serializer->serialize_entity($entity);
        my $headers = _entity_body_headers($body);
        $headers->{'If-Match'} = $if_match;

        my $response = $self->_send(
            method => $http_method,
            target => $uri->for_entity(
                $table,
                $entity->partition_key,
                $entity->row_key,
            ),
            headers => $headers,
            body    => $body,
        );
        return $entity->with_etag($response->header('ETag') // $entity->etag);
    }

    method _send (%args) {
        my $request = Azure::SDK::Core::Request->new(
            method  => $args{method},
            url     => $args{target}{url},
            headers => $args{headers} // {},
            body    => $args{body},
        );

        my $response = eval { $core->send($request) };
        my $error = $@;
        if ($error) {
            return undef
                if defined $args{ignored_codes}
                && blessed($error)
                && $error->isa('Azure::SDK::Core::Error')
                && grep {
                    ($error->code // '') eq $_
                } $args{ignored_codes}->@*;
            die $error;
        }
        return $response;
    }

    sub _query_value ( $label, $value ) {
        croak "$label must be a scalar"
            if ref $value;
        croak "$label must not contain control characters"
            if $value =~ /[\x00-\x1f\x7f]/;
        return "$value";
    }

    sub _entity_body_headers ($body) {
        return {
            'Content-Length' => length($body),
            'Content-Type'   => 'application/json',
            'Prefer'         => 'return-no-content',
        };
    }

    sub _entity_query ($options) {
        _reject_unknown_options(
            $options,
            qw(continuation_token filter max_results next_partition_key next_row_key select),
        );
        croak 'query_entities continuation_token cannot be combined with continuation key options'
            if defined $options->{continuation_token}
            && (defined $options->{next_partition_key} || defined $options->{next_row_key});
        croak 'query_entities next_row_key requires next_partition_key'
            if defined $options->{next_row_key}
            && !defined $options->{next_partition_key};

        my ($next_partition_key, $next_row_key)
            = ($options->{next_partition_key}, $options->{next_row_key});
        if (defined $options->{continuation_token}) {
            ($next_partition_key, $next_row_key)
                = Azure::SDK::Storage::Tables::EntityContinuation->decode(
                    $options->{continuation_token},
                );
        }

        my %query;
        if (defined $options->{filter}) {
            my $filter = blessed($options->{filter})
                && $options->{filter}->isa('Azure::SDK::Storage::Tables::Filter')
                ? $options->{filter}->to_string
                : _query_value('query_entities filter', $options->{filter});
            $query{'$filter'} = $filter;
        }
        $query{'$select'} = _select($options->{select})
            if defined $options->{select};
        $query{'$top'} = _integer_between(
            'query_entities max_results',
            $options->{max_results},
            1,
            1000,
        ) if defined $options->{max_results};
        $query{NextPartitionKey} = _query_value(
            'query_entities next_partition_key',
            $next_partition_key,
        ) if defined $next_partition_key;
        $query{NextRowKey} = _query_value(
            'query_entities next_row_key',
            $next_row_key,
        ) if defined $next_row_key;
        return \%query;
    }

    sub _select ($select) {
        croak 'query_entities select must be an array reference'
            unless ref $select eq 'ARRAY' && $select->@*;
        my %seen;
        my @names;
        for my $name ($select->@*) {
            croak 'query_entities select property is invalid'
                unless defined $name && !ref $name;
            if ($name ne 'PartitionKey' && $name ne 'RowKey' && $name ne 'Timestamp') {
                eval { Azure::SDK::Storage::Tables::Entity->validate_property_name($name) };
                croak 'query_entities select property is invalid' if $@;
            }
            push @names, $name unless $seen{$name}++;
        }
        push @names, 'PartitionKey' unless $seen{PartitionKey};
        push @names, 'RowKey' unless $seen{RowKey};
        return join ',', @names;
    }

    sub _if_match ($value) {
        croak 'Table entity if_match is required; use "*" for an unconditional mutation'
            unless defined $value && !ref $value && length $value;
        croak 'Table entity if_match must not contain control characters'
            if $value =~ /[\x00-\x1f\x7f]/;
        return $value;
    }

    sub _require_entity ($entity) {
        croak 'Table entity operation requires an Azure::SDK::Storage::Tables::Entity'
            unless blessed($entity)
            && $entity->isa('Azure::SDK::Storage::Tables::Entity');
        return $entity;
    }

    sub _integer_between ( $label, $value, $minimum, $maximum ) {
        croak "$label must be between $minimum and $maximum"
            unless defined $value
            && !ref $value
            && $value =~ /\A[0-9]+\z/
            && $value >= $minimum
            && $value <= $maximum;
        return 0 + $value;
    }

    sub _reject_unknown_options ( $options, @allowed ) {
        my %allowed = map { $_ => 1 } @allowed;
        my @unknown = sort grep { !$allowed{$_} } keys %{$options};
        croak 'Unknown Table operation option(s): ' . join(', ', @unknown)
            if @unknown;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables - Azure Table Storage client

=head1 SYNOPSIS

  my $client = Azure::SDK::Storage::Tables->new(
      connection_string => $ENV{TABLES_CONNECTIONSTRING},
  );

  $client->create_table('Inventory', if_not_exists => 1);
    my $transaction = Azure::SDK::Storage::Tables::Transaction->new
            ->insert($first_entity)
            ->insert($second_entity);
    my $result = $client->submit_transaction('Inventory', $transaction);
  $client->delete_table('Inventory', if_exists => 1);

=head1 DESCRIPTION

Provides Table lifecycle, typed entity CRUD, conditional mutations, bound
filters, lazy paging, and atomic entity group transactions through
L<Azure::SDK::Core>. Requests use JSON OData payloads and the Table-specific
Shared Key signing formula or a precomputed SAS.

=head1 CONSTRUCTOR

Accepts C<connection_string> containing C<AccountKey> or
C<SharedAccessSignature>, or C<endpoint> with a
L<Azure::SDK::Core::Credential::Sas>. A SAS-bearing service C<endpoint> is also
accepted. Do not combine these inputs. Optional C<options> must be an
L<Azure::SDK::Core::ClientOptions>.

=head1 PAGING

C<list_tables> returns one L<Azure::SDK::Storage::Tables::TablePage>.
C<list_tables_pager> returns a lazy L<Azure::SDK::Core::Pager> and accepts an
opaque C<next_table_name> token for resuming traversal.

C<query_entities_pager> returns entities lazily and preserves the paired
partition/row continuation headers in one opaque continuation token.

=head1 TRANSACTIONS

C<submit_transaction> accepts one
L<Azure::SDK::Storage::Tables::Transaction>. All operations must target unique
entities in one partition. Transactions are limited to 100 operations and a
4 MiB framed payload. Inner failures throw
L<Azure::SDK::Storage::Tables::TransactionError> even when the outer batch
response is HTTP 202.

=cut