package Local::Fixture::Autoloaded;

# A class whose every method comes from AUTOLOAD, returning its own name

use strict;
use warnings;

our $AUTOLOAD;

sub new {
    my ($class) = @_;

    my $new_autoloaded = bless {}, $class;

    return $new_autoloaded;
}

sub AUTOLOAD {    ## no critic (ProhibitAutoloading) what the class is for
    my $method = $AUTOLOAD;
    $method =~ s/.*:://;

    return if $method eq 'DESTROY';

    return "autoloaded $method";
}

1;
