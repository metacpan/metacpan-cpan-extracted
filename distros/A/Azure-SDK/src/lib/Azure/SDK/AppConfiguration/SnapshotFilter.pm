use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::AppConfiguration::SnapshotFilter {
    use Carp qw(croak);

    field $key   :param :reader;
    field $label :param :reader = undef;

    ADJUST {
        _validate_filter('key', $key, 1);
        _validate_filter('label', $label, 0) if defined $label;
    }

    sub _validate_filter ($name, $value, $required) {
        croak "App Configuration snapshot filter $name is required"
            if $required && (!defined $value || ref $value || !length $value);
        croak "App Configuration snapshot filter $name must be a non-empty scalar"
            if !defined $value || ref $value || !length $value;
        croak "App Configuration snapshot filter $name contains control characters"
            if $value =~ /[\x00-\x1f\x7f]/;
        croak "App Configuration snapshot filter $name exceeds 1024 characters"
            if length $value > 1024;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::AppConfiguration::SnapshotFilter - snapshot key and label filter

=head1 DESCRIPTION

Defines the key filter and optional label filter used to select settings for a
snapshot. Filter syntax, including wildcards and comma-separated alternatives,
is interpreted by App Configuration.

=head1 CONSTRUCTOR

=head2 new

    my $filter = Azure::SDK::AppConfiguration::SnapshotFilter->new(
            key   => 'app/*',
            label => 'production',
    );

C<key> is required and C<label> is optional. Each supplied filter must be a
non-empty scalar without control characters and may not exceed 1024
characters.

=head1 ACCESSORS

=head2 key

Returns the key filter.

=head2 label

Returns the label filter or C<undef>.

=head1 SEE ALSO

L<Azure::SDK::AppConfiguration>,
L<Azure::SDK::AppConfiguration::ConfigurationSnapshot>

=cut