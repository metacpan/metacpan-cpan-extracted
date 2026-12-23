package App::perlc::Meta::Class::Trait::CLI;

use strict;
use warnings;

use Moose::Role;

# Metaclass role for App::perlc::CLI: queries about its options as a class, not
# one command line, beside Moose's own get_all_attributes.  App::perlc::CLI
# applies it with Moose::Util::MetaRole; called as App::perlc::CLI->meta->savable_options.

# Fields of the options implemented by plugins, sorted by name
sub options_implemented_by_plugins {
    my $meta = shift;

    my @options_implemented_by_plugins = sort { $a->name cmp $b->name }
        grep { $_->does('ImplementedByPlugin') } $meta->get_all_attributes;

    return @options_implemented_by_plugins;
}

# Fields of the options Getopt::Long parses, sorted by name
sub getopt_options {
    my $meta = shift;

    my @getopt_options = sort { $a->name cmp $b->name }
        grep { $_->does('Option') } $meta->get_all_attributes;

    return @getopt_options;
}

# Fields of the options savable in .perlcrc, sorted by name
sub savable_options {
    my $meta = shift;

    my @savable_options = sort { $a->name cmp $b->name }
        grep { $_->does('Savable') } $meta->get_all_attributes;

    return @savable_options;
}

# Every name Getopt::Long recognizes for the options, with aliases and Bool negations
sub getopt_names {
    my $meta = shift;

    my @names;

    for my $cli_field ( $meta->getopt_options ) {
        my @flags = $cli_field->cmd_flags;

        push @names, @flags;

        if ( $cli_field->type_constraint->is_a_type_of('Bool') ) {
            push @names, map { ( "no$_", "no-$_" ) } @flags;
        }
    }

    return @names;
}

# First name Getopt::Long recognizes for a built-in option that $name is, or
# abbreviates, in any case; undef when none
sub getopt_name_matching {
    my ( $meta, $name ) = @_;

    my ($getopt_name) = grep { 0 == index lc $_, lc $name } $meta->getopt_names;

    return $getopt_name;
}

1;

__END__
