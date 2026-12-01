use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Storage::Tables::Entity;

class Azure::SDK::Storage::Tables::TransactionOperation {
    use Carp qw(croak);
    use Scalar::Util qw(blessed);

    field $action   :param :reader;
    field $entity   :param :reader;
    field $if_match :param :reader = undef;

    ADJUST {
        croak 'Table transaction action is invalid'
            unless defined $action
            && $action =~ /\A(?:insert|replace|merge|delete|insert_or_replace|insert_or_merge)\z/;
        croak 'Table transaction operation requires an Entity'
            unless blessed($entity)
            && $entity->isa('Azure::SDK::Storage::Tables::Entity');
        croak 'Table transaction if_match must not contain control characters'
            if defined $if_match
            && (ref($if_match) || !length($if_match) || $if_match =~ /[\x00-\x1f\x7f]/);
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::TransactionOperation - one Table transaction mutation

=cut