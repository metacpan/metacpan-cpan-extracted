use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Storage::Tables::TransactionResultItem;

class Azure::SDK::Storage::Tables::TransactionResult {
    use Carp qw(croak);
    use Scalar::Util qw(blessed);

    field $items :param :reader;

    ADJUST {
        croak 'Table transaction result items must be an array reference'
            unless ref $items eq 'ARRAY';
        croak 'Table transaction result contains an invalid item'
            if grep {
                !blessed($_)
                || !$_->isa('Azure::SDK::Storage::Tables::TransactionResultItem')
            } $items->@*;
        $items = [$items->@*];
    }

    method count () {
        return scalar $items->@*;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::TransactionResult - successful Table transaction results

=cut