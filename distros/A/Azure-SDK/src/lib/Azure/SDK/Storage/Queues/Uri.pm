use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Queues::Uri {
    use Carp qw(croak);
    use URI ();

    field $endpoint      :param :reader = undef;
    field $endpoint_path :reader = undef;

    ADJUST {
        croak 'Azure::SDK::Storage::Queues::Uri requires an endpoint'
            unless defined $endpoint && length $endpoint;

        ( $endpoint, $endpoint_path ) = _normalize_endpoint($endpoint);
    }

    sub from_connection_string ( $class, $connection ) {
        return $class->new( endpoint => $connection->queue_endpoint );
    }

    sub normalize_endpoint ( $class, $value ) {
        return _normalize_endpoint($value);
    }

    method for_service ( $query = {} ) {
        return $self->_build( [], $query );
    }

    method for_queue ( $queue, $query = {} ) {
        return $self->_build( [ _validate_queue_name($queue) ], $query );
    }

    method for_messages ( $queue, $query = {} ) {
        return $self->_build( [ _validate_queue_name($queue), 'messages' ], $query );
    }

    method for_message ( $queue, $message_id, $query = {} ) {
        return $self->_build(
            [ _validate_queue_name($queue), 'messages', _validate_message_id($message_id) ],
            $query,
        );
    }

    method _build ( $segments, $query ) {
        my %normalized = _validate_query($query);
        my $suffix = @{$segments}
            ? '/' . join( '/', map { _encode_segment($_) } @{$segments} )
            : '';

        my %canonical_query;
        for my $name (keys %normalized) {
            my $value = $normalized{$name};
            utf8::encode($value);
            $canonical_query{$name} = $value;
        }

        my $url = $endpoint . $suffix;
        if (%normalized) {
            $url .= '?' . join '&',
                map { _encode_segment($_) . '=' . _encode_segment($normalized{$_}) }
                sort keys %normalized;
        }

        return {
            url             => $url,
            canonical_path  => $endpoint_path . $suffix,
            canonical_query => \%canonical_query,
        };
    }

    sub _encode_segment ($value) {
        my $bytes = $value;
        utf8::encode($bytes);
        $bytes =~ s/([^A-Za-z0-9\-\._~])/sprintf( '%%%02X', ord $1 )/ge;
        return $bytes;
    }

    sub _normalize_endpoint ($value) {
        croak 'Queue endpoint is required'
            unless defined $value && length $value;

        my $uri = URI->new($value);
        croak 'Queue endpoint must be an absolute http or https URI'
            unless defined $uri->scheme && $uri->scheme =~ /\Ahttps?\z/;
        croak 'Queue endpoint must include a host'
            unless defined $uri->host && length $uri->host;
        croak 'Queue endpoint must not include userinfo'
            if defined $uri->userinfo;
        croak 'Queue endpoint must not include a query string'
            if defined $uri->query;
        croak 'Queue endpoint must not include a fragment'
            if defined $uri->fragment;

        my $path = $uri->path // '';
        $path =~ s{/+\z}{};
        croak 'Queue endpoint path must not contain relative segments'
            if $path =~ m{(?:\A|/)\.\.?(?:/|\z)};

        my $authority = $uri->scheme . '://' . $uri->authority;
        return ( $authority . $path, $path );
    }

    sub _validate_queue_name ($name) {
        croak 'Queue name is required'
            unless defined $name && !ref $name && length $name;
        croak 'Queue name must be 3-63 characters of lowercase letters, '
            . 'digits, and single hyphens, starting and ending alphanumerically'
            unless $name =~ /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/
            && length($name) >= 3
            && length($name) <= 63;
        return $name;
    }

    sub _validate_message_id ($message_id) {
        croak 'Message id is required'
            unless defined $message_id && !ref $message_id && length $message_id;
        croak 'Message id must not contain control characters'
            if $message_id =~ /[\x00-\x1f\x7f]/;
        return $message_id;
    }

    sub _validate_query ($query) {
        return () unless defined $query;
        croak 'Query parameters must be a hash reference'
            unless ref $query eq 'HASH';

        my %normalized;
        for my $name (keys %{$query}) {
            croak 'Query parameter names must be alphanumeric, "-", "_", or "."'
                unless defined $name && $name =~ /\A[A-Za-z0-9_.\-]+\z/;

            my $key = lc $name;
            croak "Query parameter '$name' is repeated"
                if exists $normalized{$key};

            my $value = $query->{$name};
            next unless defined $value;
            croak "Query parameter '$name' must be a scalar"
                if ref $value;
            croak "Query parameter '$name' must not contain control characters"
                if $value =~ /[\x00-\x1f\x7f]/;

            $normalized{$key} = "$value";
        }

        return %normalized;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Queues::Uri - safely build Azure Queue Storage request URIs

=head1 DESCRIPTION

Builds service, queue, message-collection, and individual-message URIs from an
already validated endpoint. Queue names are validated against Azure naming
rules. Opaque markers, message ids, and pop receipts are percent-encoded without
interpretation.

=cut