use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Tables::TableItem {
    use Carp qw(croak);

    field $name :param :reader;

    ADJUST {
        croak 'Azure::SDK::Storage::Tables::TableItem requires a name'
            unless defined $name && !ref $name && length $name;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::TableItem - one table returned by a service listing

=head1 DESCRIPTION

Stores the table C<name> returned by Table Storage.

=cut