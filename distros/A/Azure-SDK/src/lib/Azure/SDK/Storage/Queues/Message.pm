use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Queues::Message {
    use Carp qw(croak);

    field $message_id        :param :reader;
    field $message_text      :param :reader = undef;
    field $pop_receipt       :param :reader = undef;
    field $insertion_time    :param :reader = undef;
    field $expiration_time   :param :reader = undef;
    field $time_next_visible :param :reader = undef;
    field $dequeue_count     :param :reader = undef;

    ADJUST {
        croak 'Queue message_id is required'
            unless defined $message_id && !ref $message_id && length $message_id;
        croak 'Queue pop_receipt must not be empty'
            if defined $pop_receipt && !length $pop_receipt;
        if (defined $dequeue_count) {
            croak 'Queue dequeue_count must be a non-negative integer'
                unless $dequeue_count =~ /\A[0-9]+\z/;
            $dequeue_count = 0 + $dequeue_count;
        }
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Queues::Message - Azure Queue Storage message data

=head1 DESCRIPTION

Represents message data returned by send, receive, peek, and update operations.
C<message_id> and C<pop_receipt> are opaque and must be returned unchanged.
Peeked messages do not have a pop receipt or next-visible time.

=cut