use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Tables::TransactionResultItem {
    use Carp qw(croak);

    field $status     :param :reader;
    field $content_id :param :reader = undef;
    field $etag       :param :reader = undef;

    ADJUST {
        croak 'Table transaction result status must be numeric'
            unless defined $status && !ref($status) && $status =~ /\A[0-9]+\z/;
        $status = 0 + $status;
        croak 'Table transaction result content_id must be numeric'
            if defined $content_id
            && (ref($content_id) || $content_id !~ /\A[0-9]+\z/);
        $content_id = 0 + $content_id if defined $content_id;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::TransactionResultItem - one batch operation result

=cut