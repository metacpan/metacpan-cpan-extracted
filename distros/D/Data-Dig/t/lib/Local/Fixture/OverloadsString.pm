package Local::Fixture::OverloadsString;

# A class whose objects overload string conversion, "", to give their text

use strict;
use warnings;

use overload
    q{""}    => 'text',
    fallback => 1;

sub new {
    my ( $class, $text ) = @_;

    my $new_overloading_object = bless { _text => $text }, $class;

    return $new_overloading_object;
}

sub text {
    my ($self) = @_;

    return $self->{_text};
}

1;
