package App::perlc::OO;

use strict;
use warnings;

use App::perlc::OO::Object;

# Makes the calling class a subclass of App::perlc::OO::Object, which says what
# that gives it, and gives it has, to declare a field with its accessor
sub import {
    my $class = caller;

    # See App::perlc::OO::Field for %spec
    my $has = sub {
        my ( $name, %spec ) = @_;

        $class->meta->add_field( name => $name, %spec );

        return;
    };

    {
        no strict 'refs';    ## no critic (ProhibitNoStrict) to set up the calling class by name

        push @{"${class}::ISA"}, 'App::perlc::OO::Object';
        *{"${class}::has"} = $has;
    }

    return;
}

1;

__END__
