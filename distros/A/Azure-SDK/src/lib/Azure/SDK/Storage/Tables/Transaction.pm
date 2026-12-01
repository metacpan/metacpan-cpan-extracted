use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Storage::Tables::TransactionOperation;

class Azure::SDK::Storage::Tables::Transaction {
    use Carp qw(croak);
    use Scalar::Util qw(blessed);

    field $operations = [];
    field $partition_key = undef;
    field $seen = {};

    method insert ($entity) {
        return $self->_add('insert', $entity);
    }

    method replace ($entity, %options) {
        return $self->_add('replace', $entity, %options);
    }

    method merge ($entity, %options) {
        return $self->_add('merge', $entity, %options);
    }

    method delete ($entity, %options) {
        return $self->_add('delete', $entity, %options);
    }

    method insert_or_replace ($entity) {
        return $self->_add('insert_or_replace', $entity);
    }

    method insert_or_merge ($entity) {
        return $self->_add('insert_or_merge', $entity);
    }

    method operations () {
        return [$operations->@*];
    }

    method count () {
        return scalar $operations->@*;
    }

    method partition_key () {
        return $partition_key;
    }

    method _add ($action, $entity, %options) {
        croak 'Unknown Table transaction option(s): ' . join(', ', sort keys %options)
            if grep { $_ ne 'if_match' } keys %options;
        croak "Table transaction $action does not accept if_match"
            if exists $options{if_match}
            && $action =~ /\A(?:insert|insert_or_replace|insert_or_merge)\z/;
        croak 'Table transaction supports at most 100 operations'
            if $self->count >= 100;
        croak 'Table transaction operation requires an Entity'
            unless blessed($entity)
            && $entity->isa('Azure::SDK::Storage::Tables::Entity');

        if (defined $partition_key) {
            croak 'Table transaction operations must use the same partition'
                unless $entity->partition_key eq $partition_key;
        }
        else {
            $partition_key = $entity->partition_key;
        }

        my $identity = $entity->partition_key . "\0" . $entity->row_key;
        croak 'A Table transaction entity may appear only once'
            if $seen->{$identity};

        my $if_match;
        if ($action =~ /\A(?:replace|merge|delete)\z/) {
            $if_match = $options{if_match} // $entity->etag;
            croak "Table transaction $action if_match is required; use \"*\" for an unconditional mutation"
                unless defined $if_match && !ref($if_match) && length($if_match);
        }

        push $operations->@*, Azure::SDK::Storage::Tables::TransactionOperation->new(
            action   => $action,
            entity   => $entity,
            if_match => $if_match,
        );
        $seen->{$identity} = 1;
        return $self;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::Transaction - atomic same-partition Table mutations

=head1 DESCRIPTION

Builds one entity group transaction containing up to 100 unique entities from
one partition. Mutating operations require an ETag or explicit C<if_match>;
C<*> requests unconditional replacement, merge, or deletion.

=cut