use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Tables::Serializer {
    use Carp qw(croak);
    use bytes ();
    use Digest::SHA qw(sha256_hex);
    use JSON::PP ();
    use MIME::Base64 qw(decode_base64);
    use Scalar::Util qw(blessed);
    use Time::HiRes qw(time);
    use Azure::SDK::Storage::Tables::Entity;
    use Azure::SDK::Storage::Tables::EntityContinuation;
    use Azure::SDK::Storage::Tables::EntityPage;
    use Azure::SDK::Storage::Tables::EntityProperty;
    use Azure::SDK::Storage::Tables::TableItem;
    use Azure::SDK::Storage::Tables::TablePage;
    use Azure::SDK::Storage::Tables::Transaction;
    use Azure::SDK::Storage::Tables::TransactionError;
    use Azure::SDK::Storage::Tables::TransactionResult;
    use Azure::SDK::Storage::Tables::TransactionResultItem;

    use constant DEFAULT_MAX_BYTES => 8 * 1024 * 1024;
    use constant MAX_ENTITY_BODY_BYTES => 1024 * 1024;
    use constant MAX_TRANSACTION_BYTES => 4 * 1024 * 1024;

    field $max_bytes :param :reader = DEFAULT_MAX_BYTES;
    field $json = undef;
    field $boundary_sequence = 0;

    ADJUST {
        croak 'Azure::SDK::Storage::Tables::Serializer max_bytes must be a positive integer'
            unless defined $max_bytes
            && !ref $max_bytes
            && $max_bytes =~ /\A[0-9]+\z/
            && $max_bytes > 0;
        $json = JSON::PP->new->utf8->canonical;
    }

    method serialize_table ($table_name) {
        croak 'Table name is required'
            unless defined $table_name && !ref $table_name && length $table_name;
        return $json->encode({ TableName => $table_name });
    }

    method serialize_entity ($entity) {
        croak 'Table entity serialization requires an Entity'
            unless blessed($entity)
            && $entity->isa('Azure::SDK::Storage::Tables::Entity');

        my %document = (
            PartitionKey => $entity->partition_key,
            RowKey       => $entity->row_key,
        );
        for my $name (keys $entity->properties->%*) {
            next unless defined $entity->properties->{$name};
            my $property = Azure::SDK::Storage::Tables::EntityProperty->new(
                type  => $entity->property_type($name),
                value => $entity->properties->{$name},
            );
            $document{$name} = $property->json_value;
            $document{"$name\@odata.type"} = $property->type
                unless $property->type eq 'Edm.String';
        }

        my $body = $json->encode(\%document);
        croak 'Table entity JSON body exceeds 1 MiB'
            if bytes::length($body) > MAX_ENTITY_BODY_BYTES;
        return $body;
    }

    method serialize_transaction ($uri, $table, $transaction) {
        croak 'Table transaction serialization requires a Transaction'
            unless blessed($transaction)
            && $transaction->isa('Azure::SDK::Storage::Tables::Transaction');
        croak 'Table transaction must contain at least one operation'
            unless $transaction->count;
        $uri->validate_table_name($table);

        my $batch_boundary = $self->_boundary('batch');
        my $change_boundary = $self->_boundary('changeset');
        my @lines = (
            "--$batch_boundary",
            "Content-Type: multipart/mixed; boundary=$change_boundary",
            '',
        );

        my $content_id = 0;
        for my $operation ($transaction->operations->@*) {
            $content_id++;
            my $entity = $operation->entity;
            my ($method, $target, $body);
            if ($operation->action eq 'insert') {
                $method = 'POST';
                $target = $uri->for_insert($table)->{url};
                $body = $self->serialize_entity($entity);
            }
            else {
                $method = $operation->action eq 'replace'
                    || $operation->action eq 'insert_or_replace'
                    ? 'PUT'
                    : $operation->action eq 'delete' ? 'DELETE' : 'MERGE';
                $target = $uri->for_entity(
                    $table,
                    $entity->partition_key,
                    $entity->row_key,
                )->{url};
                $body = $self->serialize_entity($entity)
                    unless $operation->action eq 'delete';
            }

            push @lines,
                "--$change_boundary",
                'Content-Type: application/http',
                'Content-Transfer-Encoding: binary',
                '',
                "$method $target HTTP/1.1",
                "Content-ID: $content_id",
                'Accept: application/json;odata=nometadata',
                'DataServiceVersion: 3.0;';
            push @lines, 'If-Match: ' . $operation->if_match
                if defined $operation->if_match;
            if (defined $body) {
                push @lines,
                    'Content-Type: application/json',
                    'Content-Length: ' . bytes::length($body);
                push @lines, 'Prefer: return-no-content'
                    if $operation->action eq 'insert';
            }
            push @lines, '', (defined $body ? $body : ());
        }

        push @lines,
            "--$change_boundary--",
            "--$batch_boundary--",
            '';
        my $payload = join "\r\n", @lines;
        croak 'Table transaction payload exceeds 4 MiB'
            if bytes::length($payload) > MAX_TRANSACTION_BYTES;
        return ($payload, $batch_boundary);
    }

    method parse_transaction_response ($body, $content_type, $expected_count) {
        croak 'Table transaction response body is empty'
            unless defined $body && length $body;
        croak 'Table transaction response body exceeds ' . $max_bytes . ' bytes'
            if bytes::length($body) > $max_bytes;
        croak 'Table transaction expected result count must be a positive integer'
            unless defined $expected_count
            && !ref($expected_count)
            && $expected_count =~ /\A[0-9]+\z/
            && $expected_count > 0;

        my $batch_boundary = _multipart_boundary(
            $content_type,
            'Table transaction response Content-Type',
        );
        croak 'Table transaction response does not contain its batch boundary'
            unless $body =~ /(?:\A|\r?\n)--\Q$batch_boundary\E(?:--)?(?:\r?\n|\z)/;

        my ($nested_content_type) = $body =~
            /(?:\A|\r?\n)Content-Type:[ \t]*([^\r\n]*multipart\/mixed[^\r\n]*)/i;
        my $change_boundary = _multipart_boundary(
            $nested_content_type,
            'Table transaction changeset Content-Type',
        );
        my @segments = split(
            /(?:\A|\r?\n)--\Q$change_boundary\E(?:--)?[ \t]*(?:\r?\n|\z)/,
            $body,
        );

        my @items;
        for my $segment (@segments) {
            next unless $segment =~ /(?:\A|\r?\n)HTTP\/1\.[01][ \t]+([0-9]{3})[^\r\n]*\r?\n/s;
            my $status = 0 + $1;
            my $response_start = $+[0];
            my $response = substr($segment, $response_start);
            my ($header_block, $part_body) = split /\r?\n\r?\n/, $response, 2;
            croak 'Table transaction inner response has malformed headers'
                unless defined $header_block;
            my %headers;
            for my $line (split /\r?\n/, $header_block) {
                next unless length $line;
                my ($name, $value) = $line =~ /\A([^:\s]+):[ \t]*(.*)\z/;
                croak 'Table transaction inner response has a malformed header'
                    unless defined $name;
                $value =~ s/[ \t]+\z//;
                $headers{lc $name} = $value;
            }
            $part_body =~ s/\r?\n\z// if defined $part_body;

            if ($status < 200 || $status >= 300) {
                my ($code, $message) = _batch_error($json, $part_body);
                $message //= "Table transaction operation failed with HTTP $status";
                my $operation_index;
                $operation_index = 0 + $1 if $message =~ /\A([0-9]+):/;
                $operation_index //= $headers{'content-id'} - 1
                    if defined $headers{'content-id'}
                    && $headers{'content-id'} =~ /\A[1-9][0-9]*\z/;
                $operation_index //= 0;
                Azure::SDK::Storage::Tables::TransactionError->new(
                    message         => $message,
                    status          => $status,
                    code            => $code,
                    body            => $part_body,
                    operation_index => $operation_index,
                )->throw;
            }

            push @items, Azure::SDK::Storage::Tables::TransactionResultItem->new(
                status     => $status,
                content_id => $headers{'content-id'},
                etag       => $headers{etag},
            );
        }

        croak "Table transaction response returned " . scalar(@items)
            . " results; expected $expected_count"
            unless @items == $expected_count;
        return Azure::SDK::Storage::Tables::TransactionResult->new(items => \@items);
    }

    method _boundary ($prefix) {
        my $digest = sha256_hex(join ':', $$, time, ++$boundary_sequence, rand());
        return $prefix . '_' . substr($digest, 0, 32);
    }

    method decode_json ($body) {
        return $self->_decode($body);
    }

    method parse_table_list ( $body, $next_table_name = undef ) {
        my $document = $self->_decode($body);
        croak 'Table listing response must be a JSON object'
            unless ref $document eq 'HASH';
        croak 'Table listing response must contain a value array'
            unless ref($document->{value}) eq 'ARRAY';

        my @items;
        for my $entry ($document->{value}->@*) {
            croak 'Table listing table item must be a JSON object'
                unless ref $entry eq 'HASH';
            croak 'Table listing table item is missing TableName'
                unless defined $entry->{TableName}
                && !ref $entry->{TableName}
                && length $entry->{TableName};
            push @items, Azure::SDK::Storage::Tables::TableItem->new(
                name => $entry->{TableName},
            );
        }

        return Azure::SDK::Storage::Tables::TablePage->new(
            items              => \@items,
            continuation_token => $next_table_name,
        );
    }

    method parse_entity ( $body, $header_etag = undef ) {
        my $document = $self->_decode($body);
        croak 'Table entity response must be a JSON object'
            unless ref $document eq 'HASH';
        return $self->_entity_from_document($document, $header_etag);
    }

    method parse_entity_list (
        $body,
        $next_partition_key = undef,
        $next_row_key = undef,
    ) {
        my $document = $self->_decode($body);
        croak 'Table entity listing response must be a JSON object'
            unless ref $document eq 'HASH';
        croak 'Table entity listing response must contain a value array'
            unless ref($document->{value}) eq 'ARRAY';

        my @items;
        for my $entry ($document->{value}->@*) {
            croak 'Table entity listing item must be a JSON object'
                unless ref $entry eq 'HASH';
            push @items, $self->_entity_from_document($entry);
        }

        return Azure::SDK::Storage::Tables::EntityPage->new(
            items              => \@items,
            continuation_token => Azure::SDK::Storage::Tables::EntityContinuation->encode(
                $next_partition_key,
                $next_row_key,
            ),
            next_partition_key => $next_partition_key,
            next_row_key       => $next_row_key,
        );
    }

    method _entity_from_document ( $document, $header_etag = undef ) {
        for my $required (qw(PartitionKey RowKey)) {
            croak "Table entity response is missing $required"
                unless defined $document->{$required}
                && !ref $document->{$required};
        }

        my (%properties, %types);
        for my $name (keys $document->%*) {
            next if $name eq 'PartitionKey'
                || $name eq 'RowKey'
                || $name eq 'Timestamp'
                || $name =~ /\A(?:odata\.|\@odata\.)/;
            next if $name =~ /\@odata\.type\z/;
            Azure::SDK::Storage::Tables::Entity->validate_property_name($name);
            next unless defined $document->{$name};

            my $type = $document->{"$name\@odata.type"}
                // _infer_type($json, $document->{$name});
            my $value = $document->{$name};
            if ($type eq 'Edm.Binary') {
                croak "Table entity property '$name' contains invalid base64"
                    unless !ref($value)
                    && $value =~ /\A(?:[A-Za-z0-9+\/]{4})*(?:[A-Za-z0-9+\/]{2}==|[A-Za-z0-9+\/]{3}=)?\z/;
                $value = decode_base64($value);
            }
            elsif ($type eq 'Edm.Boolean') {
                croak "Table entity property '$name' must be a JSON boolean"
                    unless JSON::PP::is_bool($value);
                $value = $value ? 1 : 0;
            }

            my $property = Azure::SDK::Storage::Tables::EntityProperty->new(
                type  => $type,
                value => $value,
            );
            $properties{$name} = $property->value;
            $types{$name} = $property->type;
        }

        return Azure::SDK::Storage::Tables::Entity->new(
            partition_key => $document->{PartitionKey},
            row_key       => $document->{RowKey},
            timestamp     => $document->{Timestamp},
            etag          => $document->{'odata.etag'}
                // $document->{'@odata.etag'}
                // $header_etag,
            properties    => \%properties,
            property_types => \%types,
        );
    }

    method _decode ($body) {
        croak 'Table response body is empty'
            unless defined $body && length $body;
        croak 'Table response body exceeds ' . $max_bytes . ' bytes'
            if bytes::length($body) > $max_bytes;

        my $document = eval { $json->decode($body) };
        croak 'Table response body is not valid JSON'
            if $@;
        return $document;
    }

    sub _infer_type ( $coder, $value ) {
        return 'Edm.Boolean' if JSON::PP::is_bool($value);
        return 'Edm.String' if ref $value;
        my $encoded = $coder->encode([$value]);
        return 'Edm.String' if $encoded =~ /\A\["/;
        return $encoded =~ /[.eE]/ ? 'Edm.Double' : 'Edm.Int32';
    }

    sub _multipart_boundary ($content_type, $label) {
        croak "$label is missing"
            unless defined $content_type && !ref($content_type);
        my ($quoted, $bare) = $content_type =~
            /(?:\A|;)[ \t]*boundary[ \t]*=[ \t]*(?:"([^"]+)"|([^;\s]+))/i;
        my $boundary = defined $quoted ? $quoted : $bare;
        croak "$label has no valid boundary"
            unless defined $boundary
            && length($boundary) <= 70
            && $boundary =~ /\A[A-Za-z0-9'()+_,.\/:=?-]+\z/;
        return $boundary;
    }

    sub _batch_error ($coder, $body) {
        return unless defined $body && length $body;
        my $document = eval { $coder->decode($body) };
        return unless ref $document eq 'HASH';
        my $error = $document->{'odata.error'} // $document->{error} // $document;
        return unless ref $error eq 'HASH';
        my $message = $error->{message};
        $message = $message->{value} if ref $message eq 'HASH';
        return (
            defined $error->{code} && !ref $error->{code} ? $error->{code} : undef,
            defined $message && !ref $message ? $message : undef,
        );
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::Serializer - bounded Table Storage JSON handling

=head1 DESCRIPTION

Serializes table creation payloads and parses JSON table listings into typed
items and pages. Response bodies are limited to 8 MiB by default and invalid
JSON or malformed listing shapes are rejected.

=cut