package App::perlc::OO::Object;

use strict;
use warnings;

use Carp qw(confess);

use App::perlc::OO::Class;

# Base class for perlc's build side: fields with accessors, and a meta object
# to ask about them.  Never loaded by the checked process.
#
#     package App::perlc::Git;
#
#     use parent 'App::perlc::OO::Object';
#
#     __PACKAGE__->has( root => ( required => 1 ) );
#
# No roles, method modifiers, delegation, type checks or BUILD: to check an
# object once built, write a new that calls SUPER::new.  Fields aren't
# inherited, and are all declared as the class loads.

# Declare a field, with its accessor.  See App::perlc::OO::Field for %spec
sub has {
    my ( $class, $name, %spec ) = @_;

    $class->meta->add_field( name => $name, %spec );

    return;
}

# The one App::perlc::OO::Class of each class, from the class or an object
{
    my %meta_for_class;

    sub meta {
        my $class_or_object = shift;

        my $class = ref $class_or_object || $class_or_object;

        my $meta = $meta_for_class{$class} ||= App::perlc::OO::Class->new( name => $class );

        return $meta;
    }
}

# Fields by name
sub new {
    my ( $class, %args ) = @_;

    my $self = bless {}, $class;

    for my $field ( $class->meta->fields ) {
        my $name = $field->name;

        if ( exists $args{$name} ) {
            $field->set_value( $self, delete $args{$name} );
        } elsif ( $field->is_required ) {
            confess "$name is required";
        }
    }

    confess "Unrecognized parameters: @{[ sort keys %args ]}" if keys %args;

    return $self;
}

1;

__END__
