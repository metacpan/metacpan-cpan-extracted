use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::AppConfiguration::ConfigurationLabel;
use Azure::SDK::AppConfiguration::ConfigurationLabelPage;
use Azure::SDK::AppConfiguration::ConfigurationSnapshot;
use Azure::SDK::AppConfiguration::ConfigurationSnapshotPage;
use Azure::SDK::AppConfiguration::ConfigurationSetting;
use Azure::SDK::AppConfiguration::ConfigurationSettingPage;
use Azure::SDK::AppConfiguration::SnapshotFilter;

class Azure::SDK::AppConfiguration::Serializer {
    use Carp qw(croak);
    use bytes ();
    use JSON::PP ();
    use Scalar::Util qw(blessed);

    use constant DEFAULT_MAX_BYTES => 8 * 1024 * 1024;
    use constant MAX_KEY_VALUE_BYTES => 10 * 1024;
    use constant MAX_PAGE_ITEMS => 10_000;

    field $max_bytes :param :reader = DEFAULT_MAX_BYTES;
    field $json = undef;

    ADJUST {
        croak 'App Configuration serializer max_bytes must be a positive integer'
            unless defined $max_bytes && !ref $max_bytes
            && $max_bytes =~ /\A[0-9]+\z/ && $max_bytes > 0;
        $json = JSON::PP->new->canonical->utf8->max_depth(32);
    }

    method serialize_setting ($setting) {
        _require_setting($setting);
        my $payload = { value => $setting->value };
        $payload->{content_type} = $setting->content_type
            if defined $setting->content_type;
        my $tags = $setting->tags;
        $payload->{tags} = $tags if keys %{$tags};

        my $body = $json->encode($payload);
        my $combined_bytes = bytes::length($setting->key)
            + bytes::length($setting->label // '')
            + bytes::length($body);
        croak 'App Configuration key-value and attributes exceed 10 KiB'
            if $combined_bytes > MAX_KEY_VALUE_BYTES;
        return $body;
    }

    method parse_setting ($body, $header_etag = undef) {
        my $data = $self->_decode_object($body);
        return _setting_from_hash($data, $header_etag);
    }

    method parse_setting_page ($body) {
        my $data = $self->_decode_object($body);
        croak 'App Configuration list response items must be an array reference'
            unless ref $data->{items} eq 'ARRAY';
        croak 'App Configuration list response exceeds 10000 items'
            if @{$data->{items}} > MAX_PAGE_ITEMS;

        my @items;
        for my $item (@{$data->{items}}) {
            croak 'App Configuration list item must be an object'
                unless ref $item eq 'HASH';
            push @items, _setting_from_hash($item);
        }

        my $next_link = $data->{'@nextLink'};
        croak 'App Configuration next link must be a scalar without control characters'
            if defined $next_link
            && (ref($next_link) || !length($next_link)
                || $next_link =~ /[\x00-\x1f\x7f]/);
        return Azure::SDK::AppConfiguration::ConfigurationSettingPage->new(
            items              => \@items,
            continuation_token => $next_link,
        );
    }

    method parse_label_page ($body) {
        my $data = $self->_decode_object($body);
        croak 'App Configuration label response items must be an array reference'
            unless ref $data->{items} eq 'ARRAY';
        croak 'App Configuration label response exceeds 10000 items'
            if @{$data->{items}} > MAX_PAGE_ITEMS;

        my @items;
        for my $item (@{$data->{items}}) {
            croak 'App Configuration label item must contain only a scalar name'
                unless ref $item eq 'HASH'
                && defined $item->{name}
                && !ref $item->{name};
            push @items, Azure::SDK::AppConfiguration::ConfigurationLabel->new(
                name => $item->{name},
            );
        }

        my $next_link = $data->{'@nextLink'};
        croak 'App Configuration next link must be a scalar without control characters'
            if defined $next_link
            && (ref($next_link) || !length($next_link)
                || $next_link =~ /[\x00-\x1f\x7f]/);
        return Azure::SDK::AppConfiguration::ConfigurationLabelPage->new(
            items              => \@items,
            continuation_token => $next_link,
        );
    }

    method serialize_snapshot (%options) {
        my $filters = _snapshot_filters($options{filters});
        my $composition = $options{composition_type} // 'key';
        croak 'App Configuration snapshot composition_type is invalid'
            unless $composition eq 'key' || $composition eq 'key_label';
        if ($composition eq 'key') {
            for my $filter (@{$filters}) {
                croak 'App Configuration key-composed snapshot label cannot use multi-match filters'
                    if defined $filter->label
                    && $filter->label =~ /(?<!\\)[*,]/;
            }
        }
        my $retention = $options{retention_period};
        croak 'App Configuration snapshot retention_period must be between 3600 and 7776000 seconds'
            if defined $retention
            && (ref($retention) || $retention !~ /\A[0-9]+\z/
                || $retention < 3600 || $retention > 7_776_000);
        my $tags = $options{tags} // {};
        croak 'App Configuration snapshot tags must be a hash reference'
            unless ref $tags eq 'HASH';
        my %tags;
        for my $name (keys %{$tags}) {
            my $value = $tags->{$name};
            croak 'App Configuration snapshot tag must use scalar name and value'
                if !length($name) || $name =~ /[\x00-\x1f\x7f]/
                || !defined($value) || ref($value)
                || $value =~ /[\x00-\x1f\x7f]/;
            $tags{$name} = "$value";
        }
        my $payload = {
            filters => [map {
                +{
                    key => $_->key,
                    (defined $_->label ? (label => $_->label) : ()),
                }
            } @{$filters}],
            composition_type => $composition,
        };
        $payload->{retention_period} = 0 + $retention if defined $retention;
        $payload->{tags} = \%tags if keys %tags;
        my $body = $json->encode($payload);
        croak 'App Configuration snapshot request exceeds 64 KiB'
            if bytes::length($body) > 64 * 1024;
        return $body;
    }

    method parse_snapshot ($body, $header_etag = undef) {
        return _snapshot_from_hash($self->_decode_object($body), $header_etag);
    }

    method parse_snapshot_page ($body) {
        my $data = $self->_decode_object($body);
        croak 'App Configuration snapshot response items must be an array reference'
            unless ref $data->{items} eq 'ARRAY';
        croak 'App Configuration snapshot response exceeds 10000 items'
            if @{$data->{items}} > MAX_PAGE_ITEMS;
        my @items = map {
            croak 'App Configuration snapshot list item must be an object'
                unless ref $_ eq 'HASH';
            _snapshot_from_hash($_)
        } @{$data->{items}};
        my $next_link = $data->{'@nextLink'};
        croak 'App Configuration next link must be a scalar without control characters'
            if defined $next_link
            && (ref($next_link) || !length($next_link)
                || $next_link =~ /[\x00-\x1f\x7f]/);
        return Azure::SDK::AppConfiguration::ConfigurationSnapshotPage->new(
            items              => \@items,
            continuation_token => $next_link,
        );
    }

    method parse_snapshot_operation ($body) {
        my $data = $self->_decode_object($body);
        croak 'App Configuration snapshot operation status is invalid'
            unless defined $data->{status} && !ref $data->{status}
            && $data->{status} =~ /\A(?:NotStarted|Running|Succeeded|Failed|Canceled)\z/i;
        croak 'App Configuration snapshot operation error must be an object or null'
            if defined $data->{error} && ref $data->{error} ne 'HASH';
        return $data;
    }

    method _decode_object ($body) {
        croak 'App Configuration response body is empty'
            unless defined $body && length $body;
        croak 'App Configuration response body exceeds configured max_bytes'
            if bytes::length($body) > $max_bytes;
        my $data = eval { $json->decode($body) };
        croak 'App Configuration response body is not valid JSON'
            if $@;
        croak 'App Configuration response body must be a JSON object'
            unless ref $data eq 'HASH';
        return $data;
    }

    sub _setting_from_hash ($data, $header_etag = undef) {
        croak 'App Configuration response key must be a scalar'
            unless defined $data->{key} && !ref $data->{key};
        croak 'App Configuration response value must be a scalar or null'
            if exists $data->{value} && defined $data->{value} && ref $data->{value};
        croak 'App Configuration response content_type must be a scalar or null'
            if defined $data->{content_type} && ref $data->{content_type};
        croak 'App Configuration response label must be a scalar or null'
            if defined $data->{label} && ref $data->{label};
        croak 'App Configuration response last_modified must be a scalar or null'
            if defined $data->{last_modified} && ref $data->{last_modified};
        croak 'App Configuration response tags must be an object or null'
            if defined $data->{tags} && ref $data->{tags} ne 'HASH';

        my $etag = _normalize_etag($data->{etag}, $header_etag);
        return Azure::SDK::AppConfiguration::ConfigurationSetting->new(
            key           => $data->{key},
            label         => $data->{label},
            value         => $data->{value},
            content_type  => $data->{content_type},
            etag          => $etag,
            last_modified => $data->{last_modified},
            tags          => $data->{tags} // {},
            locked        => $data->{locked} // 0,
        );
    }

    sub _normalize_etag ($body_etag, $header_etag) {
        croak 'App Configuration response body ETag is missing or invalid'
            unless defined $body_etag && !ref $body_etag && length $body_etag
            && $body_etag !~ /[\x00-\x1f\x7f]/;
        if (defined $header_etag) {
            croak 'App Configuration response header ETag is invalid'
                if ref($header_etag) || !length($header_etag)
                || $header_etag =~ /[\x00-\x1f\x7f]/;
            my $unquoted = $header_etag;
            $unquoted =~ s/\AW\///;
            $unquoted =~ s/\A"|"\z//g;
            croak 'App Configuration response body and header ETags disagree'
                unless $unquoted eq $body_etag;
            return $header_etag;
        }
        return $body_etag =~ /\A(?:W\/)?"/ ? $body_etag : '"' . $body_etag . '"';
    }

    sub _snapshot_filters ($filters) {
        croak 'App Configuration snapshot filters must be an array reference'
            unless ref $filters eq 'ARRAY';
        croak 'App Configuration snapshot must contain one to three filters'
            unless @{$filters} >= 1 && @{$filters} <= 3;
        my @validated;
        for my $filter (@{$filters}) {
            if (blessed($filter)
                && $filter->isa('Azure::SDK::AppConfiguration::SnapshotFilter')) {
                push @validated, $filter;
                next;
            }
            croak 'App Configuration snapshot filter must be a SnapshotFilter or hash reference'
                unless ref $filter eq 'HASH';
            my @unknown = grep { $_ ne 'key' && $_ ne 'label' } keys %{$filter};
            croak 'Unknown App Configuration snapshot filter field(s): ' . join(', ', sort @unknown)
                if @unknown;
            push @validated, Azure::SDK::AppConfiguration::SnapshotFilter->new(
                key   => $filter->{key},
                label => $filter->{label},
            );
        }
        return \@validated;
    }

    sub _snapshot_from_hash ($data, $header_etag = undef) {
        croak 'App Configuration snapshot filters must be an array reference'
            unless ref $data->{filters} eq 'ARRAY';
        my $filters = _snapshot_filters($data->{filters});
        my $etag = _normalize_etag($data->{etag}, $header_etag);
        return Azure::SDK::AppConfiguration::ConfigurationSnapshot->new(
            name             => $data->{name},
            status           => $data->{status},
            filters          => $filters,
            composition_type => $data->{composition_type} // 'key',
            created          => $data->{created},
            expires          => $data->{expires},
            retention_period => $data->{retention_period},
            size             => $data->{size},
            items_count      => $data->{items_count},
            tags             => $data->{tags} // {},
            etag             => $etag,
        );
    }

    sub _require_setting ($setting) {
        croak 'App Configuration serializer requires a ConfigurationSetting'
            unless blessed($setting)
            && $setting->isa('Azure::SDK::AppConfiguration::ConfigurationSetting');
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::AppConfiguration::Serializer - bounded key-value JSON serializer

=head1 DESCRIPTION

Serializes writes within the service's combined 10 KiB limit and parses bounded
key-value or list responses into typed models with reusable quoted ETags.

=head1 CONSTRUCTOR

=head2 new

Accepts optional positive integer C<max_bytes>, the maximum response body size
decoded by this serializer. It defaults to 8 MiB.

=head1 METHODS

=head2 serialize_setting

Serializes an L<Azure::SDK::AppConfiguration::ConfigurationSetting> for a write
request and enforces the service's combined 10 KiB key-value limit.

=head2 parse_setting

Parses one setting response. An optional response-header ETag is checked
against the body ETag and retained with its quoting.

=head2 parse_setting_page

Parses a bounded key-value list into an
L<Azure::SDK::AppConfiguration::ConfigurationSettingPage>.

=head2 parse_label_page

Parses a bounded label list into an
L<Azure::SDK::AppConfiguration::ConfigurationLabelPage>.

=head2 serialize_snapshot

Validates snapshot C<filters>, C<composition_type>, C<retention_period>, and
C<tags>, then returns the JSON request body.

=head2 parse_snapshot

Parses one snapshot response. An optional response-header ETag is checked
against the body ETag.

=head2 parse_snapshot_page

Parses a bounded snapshot list into an
L<Azure::SDK::AppConfiguration::ConfigurationSnapshotPage>.

=head2 parse_snapshot_operation

Parses a snapshot long-running-operation response and validates its status.

=head1 SEE ALSO

L<Azure::SDK::AppConfiguration>

=cut