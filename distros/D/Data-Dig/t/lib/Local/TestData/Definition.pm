package Local::TestData::Definition;

# The definition of an object or piece of plain data, from Local::TestData's
# define_object or define_data, standing in for it until build makes it

use strict;
use warnings;

sub new {
    my ( $class, %fields ) = @_;

    my $new_definition = bless {%fields}, $class;

    return $new_definition;
}

# Its order among its Local::TestData's definitions; a definition can use
# only those before it
sub index {    ## no critic (ProhibitBuiltinHomonyms) the definition's place in order
    my ($self) = @_;

    return $self->{index};
}

sub name {
    my ($self) = @_;

    return $self->{name};
}

# The class name of a defined object; undef for defined plain data
sub class_name {
    my ($self) = @_;

    return $self->{class_name};
}

# An object's arguments for new: a hash reference of named arguments, or an
# array reference of positional ones
sub new_args {
    my ($self) = @_;

    return $self->{new_args};
}

# Defined plain data
sub value {
    my ($self) = @_;

    return $self->{value};
}

sub is_shared {
    my ($self) = @_;

    return $self->{is_shared};
}

1;
