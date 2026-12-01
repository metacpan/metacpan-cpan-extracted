use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Queues::QueueItem {
    use Carp qw(croak);

    field $name     :param :reader;
    field $metadata :param :reader = undef;

    ADJUST {
        croak 'Azure::SDK::Storage::Queues::QueueItem requires a name'
            unless defined $name && length $name;

        $metadata //= {};
        croak 'Azure::SDK::Storage::Queues::QueueItem metadata must be a hash reference'
            unless ref $metadata eq 'HASH';
        $metadata = { %{$metadata} };
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Queues::QueueItem - one queue returned by a service listing

=head1 DESCRIPTION

Stores a queue C<name> and its optional C<metadata> hash reference. Metadata
keys parsed from Queue Storage are normalized to lowercase because they travel
through case-insensitive HTTP headers.

=cut