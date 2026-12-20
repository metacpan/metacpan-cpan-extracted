package JSON::API::v1::Links;
our $VERSION = '0.004';
use v5.26;
use Object::Pad;

# ABSTRACT: A JSON API Links object

class JSON::API::v1::Links :does(JSON::API::v1::Roles::TO_JSON)
    :does( JSON::API::v1::Roles::MetaObject);

use Carp qw(croak);
use Scalar::Util qw(blessed);

field $uri :param = undef;
field $related :param = undef;
field %members;
field %object;
field $href;

my @MEMBERS = qw(first last prev next about type describedby);
my @OBJECT  = qw(rel describedby title type hreflang);

sub _link {
    my $link = shift;
    return $link if !blessed($link) || $link->DOES('JSON::API::v1::Roles::TO_JSON');
    return "$link";
}

method TO_JSON {
    if (defined $href) {
        return {
            href => _link($href),
            (map { exists $object{$_} ? ($_ => _link($object{$_})) : () } @OBJECT),
            $self->has_meta_object ? (meta => $self->meta_object) : (),
        };
    }
    if (!$self->has_uri && !$self->has_related && !%members) {
        croak(
                  "Unable to represent a link data object, both related"
                . "and uri are missing",
        );
    }
    if ($self->has_meta_object) {
        return {
            meta => $self->meta_object,
            href => _link($uri),
            $self->show_related,
        };
    }
    return {
        $self->has_uri ? (self => _link($uri)) : (),
        $self->show_related,
        map { ($_ => _link($members{$_})) } sort keys %members,
    };
}

method has_uri {
    return 1 if $uri;
    return 0;
}

method has_related {
    return 1 if $related;
    return 0;
}

method show_related {
    return unless $self->has_related;
    return (related => _link($related));
}

ADJUSTPARAMS {
    my $args = shift;
    if (exists $args->{href}) {
        $href = delete $args->{href};
        foreach (@OBJECT) {
            $object{$_} = delete $args->{$_} if exists $args->{$_};
        }
    }
    foreach (@MEMBERS) {
        $members{$_} = delete $args->{$_} if exists $args->{$_};
    }
    if (exists $args->{self}) {
        $uri = delete $args->{self};
    }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

JSON::API::v1::Links - A JSON API Links object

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

=head1 METHODS

=head1 SEE ALSO

=over

=item * L<https://jsonapi.org/format/#document-links>

=back

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2020 by Wesley Schwengle.

This is free software, licensed under:

  The (three-clause) BSD License

=cut
