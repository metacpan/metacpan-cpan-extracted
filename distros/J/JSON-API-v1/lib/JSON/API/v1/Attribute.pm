package JSON::API::v1::Attribute;
our $VERSION = '0.004';
# ABSTRACT: A JSON API Attribute object according to jsonapi v1 specification

use v5.26;
use Object::Pad;

class JSON::API::v1::Attribute :does(JSON::API::v1::Roles::TO_JSON);
use Carp qw(croak);
use List::Util qw(any);
use Data::Dumper;

field %attribute;

method TO_JSON {

    my %rv;
    foreach ($self->get_attribute_names) {
        $rv{$_} = $self->get_attribute($_);
    }
    return \%rv;
}

method has_attribute {
    my ($name) = @_;
    return exists $attribute{$name} ? 1 : 0;
}

method get_attribute {
    my $name = shift;
    $self->_assert_attribute_name($name);
    croak "No attribute found by key '$name'" if !$self->has_attribute($name);
    return $attribute{$name};
}

method set_attribute {
    my ($name, $value) = @_;
    $self->_assert_attribute_name($name);
    $attribute{$name} = $value;
}

method add_attribute {
    $self->set_attribute(@_);
}

method clear_attribute {
    my $name = shift;
    delete $attribute{$name};
}

method get_attribute_names {
    return keys %attribute;
}

my @forbidden = qw(id type links relationships);

sub _assert_attribute_name {
    my ($self, $key) = @_;
    if (any { $_ eq ($key // '') } @forbidden) {
        croak("Unable to use reserved keyword '$key'!");
    }
}

ADJUSTPARAMS {
    my @args = @_;
    foreach my $arg (@args) {
        foreach my $k (keys %{$arg}) {
            $self->add_attribute($k, $arg->{$k});
        }
    }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

JSON::API::v1::Attribute - A JSON API Attribute object according to jsonapi v1 specification

=head1 VERSION

version 0.004

=head1 SYNOPSIS

=head1 DESCRIPTION

This module attempts to make an object behave like a JSON API object as defined
by L<jsonapi.org>. This object adheres to the v1 specification

=head1 ATTRIBUTES

=head1 METHODS

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2020 by Wesley Schwengle.

This is free software, licensed under:

  The (three-clause) BSD License

=cut
