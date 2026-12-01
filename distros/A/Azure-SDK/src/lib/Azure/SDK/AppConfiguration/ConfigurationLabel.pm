use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::AppConfiguration::ConfigurationLabel {
    use Carp qw(croak);

    field $name :param :reader;

    ADJUST {
        croak 'App Configuration label name must be a non-empty scalar without control characters'
            unless defined $name && !ref $name && length $name
            && $name !~ /[\x00-\x1f\x7f]/;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::AppConfiguration::ConfigurationLabel - App Configuration label

=head1 DESCRIPTION

Represents one label returned by the App Configuration label-list operation.

=head1 CONSTRUCTOR

=head2 new

    my $label = Azure::SDK::AppConfiguration::ConfigurationLabel->new(
            name => 'production',
    );

C<name> is required and must be a non-empty scalar without control characters.

=head1 ACCESSORS

=head2 name

Returns the label name.

=head1 SEE ALSO

L<Azure::SDK::AppConfiguration>,
L<Azure::SDK::AppConfiguration::ConfigurationLabelPage>

=cut