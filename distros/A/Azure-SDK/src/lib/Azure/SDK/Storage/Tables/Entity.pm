use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Storage::Tables::EntityProperty;

class Azure::SDK::Storage::Tables::Entity {
    use Carp qw(croak);
    use Scalar::Util qw(blessed);

    field $partition_key :param :reader;
    field $row_key       :param :reader;
    field $timestamp     :param :reader = undef;
    field $etag          :param :reader = undef;
    field $properties    :param :reader = {};
    field $property_types :param = {};

    ADJUST {
        _validate_key('partition_key', $partition_key);
        _validate_key('row_key', $row_key);
        croak 'Table entity properties must be a hash reference'
            unless ref $properties eq 'HASH';
        croak 'Table entity property_types must be a hash reference'
            unless ref $property_types eq 'HASH';
        croak 'Table entity exceeds 252 custom properties'
            if scalar(keys $properties->%*) > 252;
        croak 'Table entity ETag must not contain control characters'
            if defined $etag && (ref($etag) || !length($etag) || $etag =~ /[\x00-\x1f\x7f]/);

        my (%values, %types);
        for my $name (keys $properties->%*) {
            _validate_property_name($name);
            my $value = $properties->{$name};
            if (blessed($value)
                && $value->isa('Azure::SDK::Storage::Tables::EntityProperty')) {
                croak "Table entity property '$name' specifies its type twice"
                    if exists $property_types->{$name};
                $values{$name} = $value->value;
                $types{$name} = $value->type;
            }
            else {
                $values{$name} = $value;
                $types{$name} = $property_types->{$name} // 'Edm.String'
                    if defined $value;
            }
        }
        for my $name (keys $property_types->%*) {
            croak "Table entity property type '$name' has no property value"
                unless exists $properties->{$name};
        }

        for my $name (keys %types) {
            my $validated = Azure::SDK::Storage::Tables::EntityProperty->new(
                type  => $types{$name},
                value => $values{$name},
            );
            $values{$name} = $validated->value;
            $types{$name} = $validated->type;
        }

        $properties = \%values;
        $property_types = \%types;
    }

    method property_type ($name) {
        return $property_types->{$name};
    }

    method property_types () {
        return { $property_types->%* };
    }

    method with_etag ($new_etag) {
        return __CLASS__->new(
            partition_key => $partition_key,
            row_key       => $row_key,
            timestamp     => $timestamp,
            etag          => $new_etag,
            properties    => { $properties->%* },
            property_types => { $property_types->%* },
        );
    }

    sub validate_property_name ( $class, $name ) {
        return _validate_property_name($name);
    }

    sub _validate_key ( $label, $value ) {
        croak "Table entity $label is required"
            unless defined $value && !ref $value;
        croak "Table entity $label must not exceed 1024 characters"
            if length($value) > 1024;
        croak "Table entity $label contains a character not permitted by Table Storage"
            if $value =~ m{[/\\#?\x00-\x1f\x7f-\x9f]};
    }

    sub _validate_property_name ($name) {
        croak 'Table entity property name must be an identifier of at most 255 characters'
            unless defined $name
            && !ref $name
            && length($name) <= 255
            && $name =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;
        croak "Table entity property name '$name' is reserved"
            if $name eq 'PartitionKey' || $name eq 'RowKey' || $name eq 'Timestamp';
        return $name;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::Entity - typed Table Storage entity

=head1 DESCRIPTION

Stores partition and row keys, server timestamp, opaque ETag, custom property
values, and their EDM types. Bare custom scalars default to C<Edm.String>;
L<Azure::SDK::Storage::Tables::EntityProperty> supplies explicit types.

=cut