use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Error;

class Azure::SDK::Storage::Tables::TransactionError :isa(Azure::SDK::Core::Error) {
    use Carp qw(croak);

    field $operation_index :param :reader;

    ADJUST {
        croak 'Table transaction error operation_index must be a non-negative integer'
            unless defined $operation_index
            && !ref($operation_index)
            && $operation_index =~ /\A[0-9]+\z/;
        $operation_index = 0 + $operation_index;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::TransactionError - failed inner Table batch operation

=head1 DESCRIPTION

Extends L<Azure::SDK::Core::Error> with the zero-based C<operation_index> that
failed and caused the atomic transaction to roll back.

=cut