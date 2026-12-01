use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Tables::Uri {
    use Carp qw(croak);
    use URI ();

    field $endpoint      :param :reader = undef;
    field $endpoint_path :reader = undef;

    ADJUST {
        croak 'Azure::SDK::Storage::Tables::Uri requires an endpoint'
            unless defined $endpoint && length $endpoint;
        ( $endpoint, $endpoint_path ) = _normalize_endpoint($endpoint);
    }

    sub from_connection_string ( $class, $connection ) {
        return $class->new(endpoint => $connection->table_endpoint);
    }

    sub normalize_endpoint ( $class, $value ) {
        return _normalize_endpoint($value);
    }

    method for_tables ( $query = {} ) {
        return $self->_build('Tables', $query);
    }

    method for_batch () {
        return $self->_build('$batch', {});
    }

    method validate_table_name ($table) {
        return _validate_table_name($table);
    }

    method for_table ( $table, $query = {} ) {
        $table = _validate_table_name($table);
        return $self->_build("Tables('$table')", $query);
    }

    method for_entities ( $table, $query = {} ) {
        $table = _validate_table_name($table);
        return $self->_build("$table()", $query);
    }

    method for_insert ( $table, $query = {} ) {
        $table = _validate_table_name($table);
        return $self->_build($table, $query);
    }

    method for_entity ( $table, $partition_key, $row_key, $query = {} ) {
        $table = _validate_table_name($table);
        my $partition = _encode_key('PartitionKey', $partition_key);
        my $row = _encode_key('RowKey', $row_key);
        return $self->_build(
            "$table(PartitionKey='$partition',RowKey='$row')",
            $query,
        );
    }

    method _build ( $path, $query ) {
        my %normalized = _validate_query($query);
        my $suffix = '/' . $path;
        my $url = $endpoint . $suffix;
        if (%normalized) {
            $url .= '?' . join '&', map {
                _encode_query($_) . '=' . _encode_query($normalized{$_})
            } sort keys %normalized;
        }

        return {
            url            => $url,
            canonical_path => $endpoint_path . $suffix,
        };
    }

    sub _encode_key ( $label, $value ) {
        croak "$label is required"
            unless defined $value && !ref $value;
        croak "$label must not exceed 1024 characters"
            if length($value) > 1024;
        croak "$label contains a character not permitted by Table Storage"
            if $value =~ m{[/\\#?\x00-\x1f\x7f-\x9f]};

        my $escaped = $value;
        $escaped =~ s/'/''/g;
        my $bytes = $escaped;
        utf8::encode($bytes);
        $bytes =~ s/([^A-Za-z0-9\-._~'])/sprintf('%%%02X', ord $1)/ge;
        return $bytes;
    }

    sub _encode_query ($value) {
        my $bytes = $value;
        utf8::encode($bytes);
        $bytes =~ s/([^A-Za-z0-9\-._~])/sprintf('%%%02X', ord $1)/ge;
        return $bytes;
    }

    sub _normalize_endpoint ($value) {
        croak 'Table endpoint is required'
            unless defined $value && length $value;

        my $uri = URI->new($value);
        croak 'Table endpoint must be an absolute http or https URI'
            unless defined $uri->scheme && $uri->scheme =~ /\Ahttps?\z/;
        croak 'Table endpoint must include a host'
            unless defined $uri->host && length $uri->host;
        croak 'Table endpoint must not include userinfo'
            if defined $uri->userinfo;
        croak 'Table endpoint must not include a query string'
            if defined $uri->query;
        croak 'Table endpoint must not include a fragment'
            if defined $uri->fragment;

        my $path = $uri->path // '';
        $path =~ s{/+\z}{};
        croak 'Table endpoint path must not contain relative segments'
            if $path =~ m{(?:\A|/)\.\.?(?:/|\z)};

        my $authority = $uri->scheme . '://' . $uri->authority;
        return ( $authority . $path, $path );
    }

    sub _validate_table_name ($name) {
        croak 'Table name must be 3-63 alphanumeric characters, start with a letter, '
            . 'and must not be the reserved name Tables'
            unless defined $name
            && !ref $name
            && $name =~ /\A[A-Za-z][A-Za-z0-9]{2,62}\z/
            && lc($name) ne 'tables';
        return $name;
    }

    sub _validate_query ($query) {
        return () unless defined $query;
        croak 'Query parameters must be a hash reference'
            unless ref $query eq 'HASH';

        my (%normalized, %seen);
        for my $name (keys %{$query}) {
            croak 'Query parameter names must be alphanumeric, "-", "_", ".", or start with "$"'
                unless defined $name && $name =~ /\A\$?[A-Za-z0-9_.\-]+\z/;
            my $collision_key = lc $name;
            croak "Query parameter '$name' is repeated"
                if $seen{$collision_key}++;

            my $value = $query->{$name};
            next unless defined $value;
            croak "Query parameter '$name' must be a scalar"
                if ref $value;
            croak "Query parameter '$name' must not contain control characters"
                if $value =~ /[\x00-\x1f\x7f]/;
            $normalized{$name} = "$value";
        }
        return %normalized;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::Uri - safely build Table Storage OData URIs

=head1 DESCRIPTION

Builds table collection, table, entity collection, insert, and individual
entity URIs. Table names and entity keys are validated before OData literal
escaping and UTF-8 percent encoding.

=cut