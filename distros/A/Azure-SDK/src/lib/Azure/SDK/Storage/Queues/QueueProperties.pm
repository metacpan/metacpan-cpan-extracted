use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Queues::QueueProperties {
    use Carp qw(croak);

    field $approximate_message_count :param :reader;
    field $metadata                  :param :reader = undef;

    ADJUST {
        croak 'Queue properties require a non-negative approximate message count'
            unless defined $approximate_message_count
            && !ref $approximate_message_count
            && $approximate_message_count =~ /\A[0-9]+\z/;
        $approximate_message_count = 0 + $approximate_message_count;

        $metadata //= {};
        croak 'Queue properties metadata must be a hash reference'
            unless ref $metadata eq 'HASH';
        $metadata = { %{$metadata} };
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Queues::QueueProperties - Queue metadata and approximate size

=head1 DESCRIPTION

Stores the service's approximate message count and a copied metadata hash.
Metadata keys are lowercase. The count is approximate and can be higher than
the current number of messages.

=cut