package JSON::API::v1::Resource;
our $VERSION = '0.004';
use v5.26;
use Object::Pad;

# ABSTRACT: A JSON API Resource object

class JSON::API::v1::Resource :does(JSON::API::v1::Roles::TO_JSON)
    :does(JSON::API::v1::Roles::MetaObject)
    :does(JSON::API::v1::Roles::Links)
;

use Carp qw(croak);

field $id             :param = undef;
field $type           :param = undef;
field $attributes     :param = undef;
field $relationships  :param = undef;

method has_id {
    return 1 if defined $id && length $id;
    return 0;
}

method has_type {
    return 1 if defined $type && length $type;
    return 0;
}

method has_relationships {
    return 1 if $relationships && %$relationships;
    return 0;
}

method has_attributes {
    return 1 if $attributes && %$attributes;
    return 0;
}

method TO_JSON {

    if ($self->has_id && $self->has_type) {
        return {
            id   => "$id",
            type => "$type",
            $self->has_attributes ? (attributes => $attributes) : (),
            $self->has_relationships ? (relationships => $relationships) : (),
            $self->has_links ? (links => $self->links) : (),
            $self->has_meta_object ? (meta => $self->meta_object) : (),
        };
    }
    if ($self->has_id || $self->has_type) {
        croak(
            sprintf(
                "Unable to represent a valid data object, %s is missing",
                $self->has_id ? 'type' : 'id')
        );
    }
    return undef;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

JSON::API::v1::Resource - A JSON API Resource object

=head1 VERSION

version 0.004

=head1 SYNOPSIS

    use JSON::API::v1::Resource;
    my $object = JSON::API::v1::Resource->new(
        # If omitted, this becomes a "NULL" object
        id   => 1,
        type => 'example',

        # optional
        attributes => {
            'title' => 'Some example you are',
        },
    );

=head1 DESCRIPTION

This module attempts to make an object behave like a JSON API object as
defined by L<jsonapi.org>. This object adheres to the v1 specification.

=head1 ATTRIBUTES

=head2 id

=head2 type

=head2 attributes

=head2 relationships

=head1 METHODS

=head2 has_id

=head2 has_attributes

=head2 TO_JSON

=head1 SEE ALSO

=over

=item * L<https://jsonapi.org/format/#document-resource-objects>

=back

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2020 by Wesley Schwengle.

This is free software, licensed under:

  The (three-clause) BSD License

=cut
