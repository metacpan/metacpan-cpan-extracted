use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Page;

class Azure::SDK::Storage::Queues::QueuePage :isa(Azure::SDK::Core::Page) {
    field $service_endpoint :param :reader = undef;
    field $prefix           :param :reader = undef;

    method next_marker () {
        return $self->continuation_token;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Queues::QueuePage - one page from List Queues

=head1 DESCRIPTION

Extends L<Azure::SDK::Core::Page> with the service endpoint and prefix echoed by
Queue Storage. C<next_marker> aliases the opaque continuation token.

=cut