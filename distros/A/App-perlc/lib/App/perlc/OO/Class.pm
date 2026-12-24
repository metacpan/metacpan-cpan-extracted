package App::perlc::OO::Class;

use strict;
use warnings;

use Carp qw(confess);

use App::perlc::OO::Field;

# One class built on App::perlc::OO::Object, as its meta returns: its name and
# its fields

sub new {
    my ( $class, %args ) = @_;

    my $name = delete $args{name} or confess 'name is required';

    confess "Unrecognized parameters: @{[ sort keys %args ]}" if keys %args;

    my $self = bless {
        name   => $name,
        fields => [],
    }, $class;

    return $self;
}

sub name {
    my $self = shift;

    return $self->{name};
}

# Add a field, as App::perlc::OO::Field->new takes it, and its accessor
sub add_field {
    my ( $self, %spec ) = @_;

    my $field = App::perlc::OO::Field->new(%spec);
    my $name  = $field->name;

    # Else a field silently replaces new, or a method written by hand
    if ( $self->name->can($name) ) {
        confess "@{[ $self->name ]} already has a method $name";
    }

    push @{ $self->{fields} }, $field;

    my $accessor = sub {
        my ( $object, @new_value ) = @_;

        if (@new_value) {
            confess "$name is read-only" if !$field->is_writable;

            $field->set_value( $object, @new_value );
        }

        return $field->get_value($object);
    };

    {
        no strict 'refs';    ## no critic (ProhibitNoStrict) to install the accessor by name

        *{ $self->name . "::$name" } = $accessor;
    }

    return;
}

# In the order declared
sub fields {
    my $self = shift;

    return @{ $self->{fields} };
}

# Undef if no field of that name
sub field_by_name {
    my ( $self, $name ) = @_;

    my ($field) = grep { $_->name eq $name } $self->fields;

    return $field;
}

# ------------------------------------------------------------------------------
# Command line options: only for App::perlc::CLI, whose fields are marked
# is_option

# Fields of the options Getopt::Long parses, sorted by name
sub getopt_options {
    my $self = shift;

    my @getopt_options = sort { $a->name cmp $b->name } grep { $_->is_option } $self->fields;

    return @getopt_options;
}

# Fields of the options savable in .perlcrc, sorted by name
sub savable_options {
    my $self = shift;

    my @savable_options = grep { $_->is_savable } $self->getopt_options;

    return @savable_options;
}

# Fields of the options implemented by plugins, sorted by name
sub options_implemented_by_plugins {
    my $self = shift;

    my @options_implemented_by_plugins = grep { $_->is_implemented_by_plugin } $self->getopt_options;

    return @options_implemented_by_plugins;
}

# Every name Getopt::Long recognizes for the options, with aliases and flags'
# negations
sub getopt_names {
    my $self = shift;

    my @names;

    for my $option ( $self->getopt_options ) {
        my @cmd_flags = $option->cmd_flags;

        push @names, @cmd_flags;

        if ( $option->is_flag ) {
            push @names, map { ( "no$_", "no-$_" ) } @cmd_flags;
        }
    }

    return @names;
}

# First name Getopt::Long recognizes for a built-in option that $name is, or
# abbreviates, in any case; undef when none
sub getopt_name_matching {
    my ( $self, $name ) = @_;

    my ($getopt_name) = grep { 0 == index lc $_, lc $name } $self->getopt_names;

    return $getopt_name;
}

1;

__END__
