package Local::Order;

# An object to walk from, with a method for each kind of result that makes the
# next step one to hand over

use strict;
use warnings;

sub new {
    my ($class) = @_;

    return bless { count => 0 }, $class;
}

# Declared, with no body
sub declared;

sub itself {
    my ($self) = @_;

    return $self;
}

sub class_name {
    my ($self) = @_;

    return ref $self;
}

sub zero {
    return 0;
}

sub handle {
    return *STDOUT;
}

# Counts its calls
sub count {
    my ($self) = @_;

    $self->{count}++;

    return $self;
}

sub times_counted {
    my ($self) = @_;

    return $self->{count};
}

1;
