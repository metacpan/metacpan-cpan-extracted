use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::AppConfiguration::SnapshotFilter;

class Azure::SDK::AppConfiguration::ConfigurationSnapshot {
    use Carp qw(croak);
    use Scalar::Util qw(blessed);

    field $name             :param :reader;
    field $status           :param :reader;
    field $filters          :param;
    field $composition_type :param :reader = 'key';
    field $created          :param :reader = undef;
    field $expires          :param :reader = undef;
    field $retention_period :param :reader = undef;
    field $size             :param :reader = undef;
    field $items_count      :param :reader = undef;
    field $tags             :param = {};
    field $etag             :param :reader;

    ADJUST {
        croak 'App Configuration snapshot name must be a non-empty scalar'
            unless defined $name && !ref $name && length $name;
        croak 'App Configuration snapshot status is invalid'
            unless defined $status && !ref $status
            && $status =~ /\A(?:provisioning|ready|archived|failed)\z/;
        croak 'App Configuration snapshot filters must be an array reference'
            unless ref $filters eq 'ARRAY';
        croak 'App Configuration snapshot must contain one to three filters'
            unless @{$filters} >= 1 && @{$filters} <= 3;
        for my $filter (@{$filters}) {
            croak 'App Configuration snapshot filter must be a SnapshotFilter'
                unless blessed($filter)
                && $filter->isa('Azure::SDK::AppConfiguration::SnapshotFilter');
        }
        $filters = [@{$filters}];

        croak 'App Configuration snapshot composition_type is invalid'
            unless $composition_type eq 'key' || $composition_type eq 'key_label';
        for my $field (
            ['created', $created],
            ['expires', $expires],
            ['etag', $etag],
        ) {
            next unless defined $field->[1];
            croak "App Configuration snapshot $field->[0] must be a scalar without control characters"
                if ref($field->[1]) || $field->[1] =~ /[\x00-\x1f\x7f]/;
        }
        for my $field (
            ['retention_period', $retention_period],
            ['size', $size],
            ['items_count', $items_count],
        ) {
            next unless defined $field->[1];
            croak "App Configuration snapshot $field->[0] must be a non-negative integer"
                unless !ref($field->[1]) && $field->[1] =~ /\A[0-9]+\z/;
        }
        croak 'App Configuration snapshot tags must be a hash reference'
            unless ref $tags eq 'HASH';
        my %copy;
        for my $tag_name (keys %{$tags}) {
            my $tag_value = $tags->{$tag_name};
            croak 'App Configuration snapshot tag must use scalar name and value'
                if !length($tag_name) || $tag_name =~ /[\x00-\x1f\x7f]/
                || !defined($tag_value) || ref($tag_value)
                || $tag_value =~ /[\x00-\x1f\x7f]/;
            $copy{$tag_name} = "$tag_value";
        }
        $tags = \%copy;
    }

    method filters () { return [@{$filters}]; }
    method tags () { return {%{$tags}}; }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::AppConfiguration::ConfigurationSnapshot - immutable snapshot model

=head1 DESCRIPTION

Represents snapshot metadata returned by App Configuration. Filter and tag
collections are copied during construction and when read.

=head1 CONSTRUCTOR

=head2 new

    my $snapshot = Azure::SDK::AppConfiguration::ConfigurationSnapshot->new(
            name    => 'release-2026-08',
            status  => 'ready',
            filters => [$filter],
            etag    => '"opaque-etag"',
    );

C<name>, C<status>, C<filters>, and C<etag> are required. C<status> is one of
C<provisioning>, C<ready>, C<archived>, or C<failed>. C<filters> contains one
to three L<Azure::SDK::AppConfiguration::SnapshotFilter> objects.
C<composition_type> defaults to C<key> and may also be C<key_label>. Optional
metadata fields are C<created>, C<expires>, C<retention_period>, C<size>,
C<items_count>, and C<tags>.

=head1 ACCESSORS

=head2 name, status, composition_type, created, expires, retention_period, size, items_count, etag

Return the corresponding snapshot metadata fields.

=head2 filters

Returns a copy of the snapshot filter array.

=head2 tags

Returns a copy of the snapshot tag hash.

=head1 SEE ALSO

L<Azure::SDK::AppConfiguration>,
L<Azure::SDK::AppConfiguration::SnapshotFilter>,
L<Azure::SDK::AppConfiguration::ConfigurationSnapshotPage>

=cut