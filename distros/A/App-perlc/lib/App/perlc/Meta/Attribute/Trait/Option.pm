package App::perlc::Meta::Attribute::Trait::Option;

use strict;
use warnings;

use Carp qw(confess);
use List::Util qw(any);
use Moose::Role;

use namespace::autoclean;

# App::perlc::CLI field that is a command line option: traits => ['Option']
Moose::Util::meta_attribute_alias('Option');

# Option's name, without dashes, when not the field's name
has 'cmd_flag' => (
    is        => 'ro',
    isa       => 'Str',
    predicate => 'has_cmd_flag',
);

# Option's other names, without dashes
has 'cmd_aliases' => (
    is      => 'ro',
    isa     => 'ArrayRef[Str]',
    default => sub { [] },
);

# Other names that work but --help doesn't list, without dashes
has 'hidden_cmd_aliases' => (
    is      => 'ro',
    isa     => 'ArrayRef[Str]',
    default => sub { [] },
);

# What the option's value is, for --help, such as <dir>: one per option that takes a value
has 'value_name' => (
    is        => 'ro',
    isa       => 'Str',
    predicate => 'has_value_name',
);

# Command line option without dashes, for messages
sub option_name {
    my $cli_field = shift;

    my $option_name = $cli_field->has_cmd_flag ? $cli_field->cmd_flag : $cli_field->name;

    return $option_name;
}

# Every flag for the option, without dashes: its name, then its aliases, hidden
# ones last
sub cmd_flags {
    my $cli_field = shift;

    my @cmd_flags = ( $cli_field->option_name, @{ $cli_field->cmd_aliases }, @{ $cli_field->hidden_cmd_aliases } );

    return @cmd_flags;
}

# The option's short flag, without the dash, such as i for -i, or undef.  For
# --help, whose layout assumes an option's only listed alias is a short flag:
# dies if not
sub short_flag {
    my $cli_field = shift;

    my @cmd_aliases = @{ $cli_field->cmd_aliases };

    if ( @cmd_aliases > 1 || any { length > 1 } @cmd_aliases ) {
        confess "Option @{[ $cli_field->name ]} has aliases other than one short flag: @cmd_aliases";
    }

    my ($short_flag) = @cmd_aliases;

    return $short_flag;
}

# True if the option takes a value: not a Bool
sub takes_value {
    my $cli_field = shift;

    my $takes_value = !$cli_field->type_constraint->is_a_type_of('Bool');

    return $takes_value;
}

# Getopt::Long spec, from the flags and the type: Bool name|alias!, Str
# name|alias=s (=s@ with str_as_array), ArrayRef[Str] name|alias=s@
sub getopt_spec {
    my ( $cli_field, %args ) = @_;

    my $str_as_array = delete $args{str_as_array};

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my $flags = join '|', $cli_field->cmd_flags;
    my $type  = $cli_field->type_constraint;

    my $getopt_spec
        = !$type                                      ? confess "No type for option @{[ $cli_field->name ]}"
        : $type->is_a_type_of('Bool')                 ? "$flags!"
        : $type->is_a_type_of('Str') && $str_as_array ? "$flags=s@"
        : $type->is_a_type_of('Str')                  ? "$flags=s"
        : $type->is_a_type_of('ArrayRef[Str]')        ? "$flags=s@"
        :   confess "No Getopt::Long spec for option @{[ $cli_field->name ]}'s type $type";

    # Every option is specced on every run, so a value_name left out shows at once
    if ( $cli_field->takes_value && !$cli_field->has_value_name ) {
        confess "Option @{[ $cli_field->name ]} takes a value, so needs a value_name";
    }

    return $getopt_spec;
}

# True if option given to $cli.  A field is set only when given; an empty list,
# as from a hand-edited ignore: [], is not given
sub is_specified {
    my ( $cli_field, $cli ) = @_;

    return 0 if !$cli_field->has_value($cli);

    my $value        = $cli_field->get_value($cli);
    my $is_specified = ref $value eq 'ARRAY' ? scalar @$value : defined $value;

    return $is_specified;
}

1;

__END__
