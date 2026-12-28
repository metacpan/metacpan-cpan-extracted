package Local::RandomWalk::Autoloaded;

# An object with every method, for random walks

use strict;
use warnings;

our $AUTOLOAD;

sub new {
    my ($class) = @_;

    return bless {}, $class;
}

sub AUTOLOAD {    ## no critic (ProhibitAutoloading) what it is for
    my ($self) = @_;

    my ($name) = $AUTOLOAD =~ /([^:]*)\z/;

    return $name eq 'itself' ? $self : "autoloaded $name";
}

# Not by AUTOLOAD
sub DESTROY {
    return;
}

1;
