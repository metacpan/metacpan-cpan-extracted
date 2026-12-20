package JSON::API::v1::MetaObject;
our $VERSION = '0.004';
# ABSTRACT: A JSON API Meta object according to jsonapi v1 specification

use v5.26;
use Object::Pad;

class JSON::API::v1::MetaObject :does(JSON::API::v1::Roles::TO_JSON);
use Carp qw(croak);


field %members;

ADJUSTPARAMS {
    my $args = shift;

    foreach (keys %$args) {
        $self->add_member($_, $args->{$_});
    }
}

method has_member {
    my $k = shift;
    return exists $members{$k} ? 1 : 0;
}

method get_member {
    my $k = shift;
    return $members{$k} if $self->has_member($k);
    croak "Unable to get member '$k'";
}

method set_member {
    my ($k, $v) = @_;
    $members{$k} = $v;
}

method add_member {
    $self->set_member(@_);
}

method clear_member {
    my $k = shift;
    delete $members{$k} if $self->has_member($k);
    return;
}

method get_member_names {
    return keys %members;
}

method TO_JSON {
    return \%members;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

JSON::API::v1::MetaObject - A JSON API Meta object according to jsonapi v1 specification

=head1 VERSION

version 0.004

=head1 SYNOPSIS

=head1 DESCRIPTION

This module implements a JSON API object as defined by L<jsonapi.org>. This
object adheres to the v1 specification

=head1 ATTRIBUTES

=head1 METHODS

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2020 by Wesley Schwengle.

This is free software, licensed under:

  The (three-clause) BSD License

=cut
