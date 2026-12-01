use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::AppConfiguration::ConfigurationSetting;

class Azure::SDK::AppConfiguration::Uri {
    use Carp qw(croak);
    use URI ();

    use constant API_VERSION => '1.0';
    use constant SNAPSHOT_API_VERSION => '2023-10-01';

    field $endpoint :param :reader = undef;

    ADJUST {
        croak 'Azure::SDK::AppConfiguration::Uri requires an endpoint'
            unless defined $endpoint && !ref $endpoint && length $endpoint;
        my $uri = URI->new($endpoint);
        croak 'App Configuration URI endpoint must be absolute'
            unless defined $uri->scheme && defined $uri->authority;
        croak 'App Configuration URI endpoint must not include a path, query, or fragment'
            unless ($uri->path // '') =~ m{\A/?\z}
            && !defined $uri->query
            && !defined $uri->fragment;
        $endpoint = $uri->scheme . '://' . $uri->authority;
    }

    method for_setting ($key, $label = undef) {
        Azure::SDK::AppConfiguration::ConfigurationSetting->validate_key($key);
        Azure::SDK::AppConfiguration::ConfigurationSetting->validate_label($label)
            if defined $label;
        my @query;
        push @query, 'label=' . _encode_component($label) if defined $label;
        push @query, 'api-version=' . API_VERSION;
        return $endpoint . '/kv/' . _encode_component($key) . '?' . join('&', @query);
    }

    method for_settings ($key_filter = undef, $label_filter = undef) {
        my @query;
        push @query, 'key=' . _encode_filter('key_filter', $key_filter)
            if defined $key_filter;
        push @query, 'label=' . _encode_label_filter($label_filter)
            if defined $label_filter;
        push @query, 'api-version=' . API_VERSION;
        return $endpoint . '/kv?' . join('&', @query);
    }

    method for_labels ($name_filter = undef) {
        my @query;
        push @query, 'name=' . _encode_filter('name_filter', $name_filter)
            if defined $name_filter;
        push @query, 'api-version=' . API_VERSION;
        return $endpoint . '/labels?' . join('&', @query);
    }

    method for_snapshot ($name) {
        _validate_snapshot_name($name);
        return $endpoint . '/snapshots/' . _encode_component($name)
            . '?api-version=' . SNAPSHOT_API_VERSION;
    }

    method for_snapshots ($name_filter = undef, $status_filter = undef) {
        my @query;
        push @query, 'name=' . _encode_filter('name_filter', $name_filter)
            if defined $name_filter;
        if (defined $status_filter) {
            my @statuses = ref $status_filter eq 'ARRAY'
                ? @{$status_filter}
                : ($status_filter);
            croak 'App Configuration snapshot status filter must contain one to five values'
                unless @statuses >= 1 && @statuses <= 5;
            for my $status (@statuses) {
                croak 'App Configuration snapshot status filter is invalid'
                    unless defined $status && !ref $status
                    && $status =~ /\A(?:provisioning|ready|archived|failed)\z/;
            }
            push @query, 'status=' . join(',', @statuses);
        }
        push @query, 'api-version=' . SNAPSHOT_API_VERSION;
        return $endpoint . '/snapshots?' . join('&', @query);
    }

    method for_snapshot_settings ($name) {
        _validate_snapshot_name($name);
        return $endpoint . '/kv?snapshot=' . _encode_component($name)
            . '&api-version=' . SNAPSHOT_API_VERSION;
    }

    method for_snapshot_operation ($location, $name) {
        _validate_snapshot_name($name);
        croak 'App Configuration snapshot operation location is required'
            unless defined $location && !ref $location && length $location;
        croak 'App Configuration snapshot operation location contains unsafe characters'
            if $location =~ /[\x00-\x20\x7f]/;
        my $candidate = URI->new_abs($location, $endpoint . '/');
        my $base = URI->new($endpoint);
        croak 'App Configuration snapshot operation location changed origin'
            unless lc($candidate->scheme // '') eq lc($base->scheme // '')
            && lc($candidate->authority // '') eq lc($base->authority // '');
        croak 'App Configuration snapshot operation location must target /operations'
            unless ($candidate->path // '') eq '/operations';
        croak 'App Configuration snapshot operation location must not include a fragment'
            if defined $candidate->fragment;
        my @query = $candidate->query_form;
        my %values;
        while (@query) {
            my ($key, $value) = splice @query, 0, 2;
            push @{$values{$key}}, $value;
        }
        croak 'App Configuration snapshot operation location has an invalid snapshot name'
            unless @{$values{snapshot} // []} == 1
            && $values{snapshot}[0] eq $name;
        croak 'App Configuration snapshot operation location has an invalid api-version'
            unless @{$values{'api-version'} // []} == 1
            && $values{'api-version'}[0] eq SNAPSHOT_API_VERSION;
        return $candidate->as_string;
    }

    method for_next_link (
        $next_link,
        $expected_path = '/kv',
        $api_version = API_VERSION,
    ) {
        croak 'App Configuration continuation link is required'
            unless defined $next_link && !ref $next_link && length $next_link;
        croak 'App Configuration continuation expected path is invalid'
            unless $expected_path eq '/kv'
            || $expected_path eq '/labels'
            || $expected_path eq '/snapshots';
        croak 'App Configuration continuation link exceeds 8192 bytes'
            if length($next_link) > 8192;
        croak 'App Configuration continuation link contains unsafe characters'
            if $next_link =~ /[\x00-\x20\x7f]/;

        my $uri = URI->new($next_link);
        croak 'App Configuration continuation link must be relative'
            if defined $uri->scheme || defined $uri->authority;
        croak "App Configuration continuation link must target $expected_path"
            unless ($uri->path // '') eq $expected_path;
        croak 'App Configuration continuation link must not include a fragment'
            if defined $uri->fragment;

        my @query = $uri->query_form;
        my @versions;
        my @continuations;
        while (@query) {
            my ($name, $value) = splice @query, 0, 2;
            push @versions, $value if $name eq 'api-version';
            push @continuations, $value if $name eq 'after';
        }
        croak 'App Configuration continuation link has an invalid api-version'
            unless @versions == 1 && $versions[0] eq $api_version;
        croak 'App Configuration continuation link has an invalid after token'
            unless @continuations == 1 && defined $continuations[0]
            && length $continuations[0];

        return $endpoint . $uri->path_query;
    }

    sub _encode_filter ($name, $value) {
        croak "App Configuration $name must be a scalar"
            if ref $value;
        croak "App Configuration $name must not be empty"
            unless length $value;
        croak "App Configuration $name contains control characters"
            if $value =~ /[\x00-\x1f\x7f]/;

        my $bytes = $value;
        utf8::encode($bytes);
        $bytes =~ s/([^A-Za-z0-9\-._~*,])/sprintf('%%%02X', ord $1)/ge;
        return $bytes;
    }

    sub _encode_label_filter ($value) {
        return '%00' if !ref $value && $value eq "\0";
        return _encode_filter('label_filter', $value);
    }

    sub _encode_component ($value) {
        my $bytes = $value;
        utf8::encode($bytes);
        $bytes =~ s/([^A-Za-z0-9\-._~])/sprintf('%%%02X', ord $1)/ge;
        return $bytes;
    }

    sub _validate_snapshot_name ($name) {
        croak 'App Configuration snapshot name must be a non-empty scalar'
            unless defined $name && !ref $name && length $name;
        croak "App Configuration snapshot name must not be '.' or '..'"
            if $name eq '.' || $name eq '..';
        croak 'App Configuration snapshot name contains control characters'
            if $name =~ /[\x00-\x1f\x7f]/;
        croak 'App Configuration snapshot name exceeds 256 characters'
            if length $name > 256;
        return $name;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::AppConfiguration::Uri - safe App Configuration REST URI builder

=head1 DESCRIPTION

Encodes direct key and label values, preserves filter operators, pins API
versions, and confines service-provided continuation links to the expected
service path on the configured origin.

=head1 CONSTRUCTOR

=head2 new

Requires an absolute C<endpoint> without a path, query, or fragment.

=head1 METHODS

=head2 endpoint

Returns the normalized endpoint.

=head2 for_setting

Builds the URL for one key and optional label.

=head2 for_settings

Builds a key-value list URL from optional key and label filters. A label filter
equal to the NUL sentinel C<"\0"> is encoded as C<%00> to select settings
without labels.

=head2 for_labels

Builds a label-list URL from an optional name filter.

=head2 for_snapshot

Builds a URL for one named snapshot using the snapshot API version.

=head2 for_snapshots

Builds a snapshot-list URL from optional name and status filters.

=head2 for_snapshot_settings

Builds the URL for settings captured by a named snapshot.

=head2 for_snapshot_operation

Validates a service operation location against the configured origin,
C</operations> path, snapshot name, and API version, then returns its absolute
URL.

=head2 for_next_link

Validates an opaque relative continuation link against the configured origin,
expected path, and API version, then returns its absolute URL.

=head1 SEE ALSO

L<Azure::SDK::AppConfiguration>

=cut