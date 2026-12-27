package App::perlc::OO::Field;

use strict;
use warnings;

use Carp qw(confess);

# One field of a class built on App::perlc::OO::Object.  Its value is kept in
# the object's hash, under the field's name.

# default: a value, or a sub given the object that returns one, called when the
# field is first read.  required: new dies without it.  writable: the accessor
# sets it too.  is_option: a command line option, with the settings below.
sub new {
    my ( $class, %args ) = @_;

    my $name        = delete $args{name} or confess 'name is required';
    my $has_default = exists $args{default};
    my $default     = delete $args{default};
    my $is_required = delete $args{required};
    my $is_writable = delete $args{writable};
    my $is_option   = delete $args{is_option};

    # Only with is_option: without it, any of them given is unrecognized below
    my %option_settings = $is_option ? map { $_ => delete $args{$_} } _OPTION_SETTINGS() : ();

    confess "Unrecognized parameters: @{[ sort keys %args ]}" if keys %args;

    # Else every object shares, and changes, the same one
    if ( ref $default && ref $default ne 'CODE' ) {
        confess "default of $name is a reference: use a sub that returns one";
    }

    my $self = bless {
        %option_settings,
        name        => $name,
        has_default => $has_default,
        default     => $default,
        is_required => $is_required,
        is_writable => $is_writable,
        is_option   => $is_option,
    }, $class;

    $self->_validate_option if $is_option;

    return $self;
}

sub name {
    my $self = shift;

    return $self->{name};
}

sub is_required {
    my $self = shift;

    return $self->{is_required};
}

sub is_writable {
    my $self = shift;

    return $self->{is_writable};
}

# Fills in the default on first read; undef if none
sub get_value {
    my ( $self, $object ) = @_;

    # Else undef, which reads as not given
    if ( $self->is_option && !$self->is_first_pass && $object->is_first_pass ) {
        confess "@{[ $self->name ]} is not known until the second pass";
    }

    if ( $self->{has_default} && !$self->has_value($object) ) {
        my $default = $self->{default};
        my $value   = ref $default ? $default->($object) : $default;

        $self->set_value( $object, $value );
    }

    return $object->{ $self->name };
}

# Read-only fields too: only the accessor refuses those
sub set_value {
    my ( $self, $object, $value ) = @_;

    $object->{ $self->name } = $value;

    return;
}

# True once set, or read with a default
sub has_value {
    my ( $self, $object ) = @_;

    return exists $object->{ $self->name };
}

# As if never set, so a default applies again
sub clear_value {
    my ( $self, $object ) = @_;

    delete $object->{ $self->name };

    return;
}

# ------------------------------------------------------------------------------
# Command line options: the rest is only for fields marked is_option, which only
# App::perlc::CLI has.  An option gets no default: it has a value only when given
#
#     type                 flag, string or list (of strings)
#     documentation        for --help
#     value_name           what its value is, for --help, such as <dir>: for all
#                          but a flag
#     cmd_flag             its name, when not the field's name
#     cmd_aliases          its other names
#     hidden_cmd_aliases   other names that work but --help doesn't list
#     savable              perlc config add can save it as a lib dir default.
#                          Only options changing the compile check's behavior:
#                          not --lib, implied by the .perlcrc's location, nor
#                          display-only ones like --verbose
#     global               every command takes it, the compile check and perlc
#                          config alike, such as --lib; never saved
#     config_only          only perlc config takes it, such as --description;
#                          never saved
#     first_pass           perlc uses it before the second pass of
#                          App::perlc::CLI's new_from_argv, so a mistake in it is
#                          an error in the first.  Any other dies if read from an
#                          object of the first pass, whose is_first_pass is true
#     plugin_module        plugin that implements it.  A flag that is true adds
#                          the plugin; each string of a list adds it with that
#                          config
#     plugin_setting       plugin's setting the value is set on instead,
#                          changing how it behaves without adding config
#
# Names are without dashes.

sub _OPTION_SETTINGS {
    return qw(
        type
        documentation
        value_name
        cmd_flag
        cmd_aliases
        hidden_cmd_aliases
        savable
        global
        config_only
        first_pass
        plugin_module
        plugin_setting
    );
}

sub _validate_option {
    my $self = shift;

    my $name = $self->name;
    my $type = $self->{type};

    my %is_type = map { $_ => 1 } qw(flag string list);

    confess "type of option $name is required"             if !defined $type;
    confess "type of option $name is not one known: $type" if !$is_type{$type};
    confess "documentation of option $name is required"    if !defined $self->documentation;
    confess "Option $name can't have a default"            if $self->{has_default};

    if ( !$self->is_flag && !defined $self->value_name ) {
        confess "Option $name takes a value, so needs a value_name";
    }

    if ( $self->is_plugin_setting && !$self->is_implemented_by_plugin ) {
        confess "Option $name has a plugin_setting, so needs a plugin_module";
    }

    return;
}

sub is_option {
    my $self = shift;

    return $self->{is_option};
}

sub is_flag {
    my $self = shift;

    return $self->{type} eq 'flag';
}

sub is_string {
    my $self = shift;

    return $self->{type} eq 'string';
}

sub is_list {
    my $self = shift;

    return $self->{type} eq 'list';
}

sub documentation {
    my $self = shift;

    return $self->{documentation};
}

sub value_name {
    my $self = shift;

    return $self->{value_name};
}

sub is_savable {
    my $self = shift;

    return $self->{savable};
}

sub is_global {
    my $self = shift;

    return $self->{global};
}

sub is_config_only {
    my $self = shift;

    return $self->{config_only};
}

sub is_first_pass {
    my $self = shift;

    return $self->{first_pass};
}

sub is_implemented_by_plugin {
    my $self = shift;

    return defined $self->plugin_module;
}

sub plugin_module {
    my $self = shift;

    return $self->{plugin_module};
}

sub is_plugin_setting {
    my $self = shift;

    return defined $self->plugin_setting;
}

sub plugin_setting {
    my $self = shift;

    return $self->{plugin_setting};
}

# The option's name on the command line, also for messages
sub option_name {
    my $self = shift;

    my $option_name = defined $self->{cmd_flag} ? $self->{cmd_flag} : $self->name;

    return $option_name;
}

# Every flag for the option: its name, then its aliases, hidden ones last
sub cmd_flags {
    my $self = shift;

    my @cmd_flags = ( $self->option_name, @{ $self->{cmd_aliases} || [] }, @{ $self->{hidden_cmd_aliases} || [] } );

    return @cmd_flags;
}

# The option's short flag, such as i for -i, or undef.  For --help, whose layout
# assumes an option's only listed alias is a short flag: dies if not
sub short_flag {
    my $self = shift;

    my @cmd_aliases = @{ $self->{cmd_aliases} || [] };

    my @long_aliases = grep { length > 1 } @cmd_aliases;

    if ( @cmd_aliases > 1 || @long_aliases ) {
        confess "Option @{[ $self->name ]} has aliases other than one short flag: @cmd_aliases";
    }

    my ($short_flag) = @cmd_aliases;

    return $short_flag;
}

# Getopt::Long spec, from the flags and the type: flag name|alias!, string
# name|alias=s (=s@ with string_as_list), list name|alias=s@
sub getopt_spec {
    my ( $self, %args ) = @_;

    my $string_as_list = delete $args{string_as_list};

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my $type_spec;

    if ( $self->is_flag ) {
        $type_spec = '!';
    } elsif ( $self->is_string ) {
        $type_spec = $string_as_list ? '=s@' : '=s';
    } elsif ( $self->is_list ) {
        $type_spec = '=s@';
    } else {
        confess "No Getopt::Long spec is known for the type of option @{[ $self->name ]}: $self->{type}";
    }

    my $getopt_spec = join( '|', $self->cmd_flags ) . $type_spec;

    return $getopt_spec;
}

# Why the option can't have $value, if so, to follow its name in a message.  A
# flag is 1, or 0, an empty string or undef for false; a list may hold nothing
sub value_error {
    my ( $self, $value ) = @_;

    if ( $self->is_flag ) {
        return 'must be 1 or 0' if defined $value && $value !~ /\A[01]?\z/x;

    } elsif ( $self->is_string ) {
        return 'must be a string' if !defined $value || ref $value;
        return 'is empty'         if $value eq '';

    } elsif ( $self->is_list ) {
        return 'must be a list of strings' if ref $value ne 'ARRAY';

        my @not_strings = grep { !defined || ref } @$value;
        return 'must be a list of strings' if @not_strings;

        my @empty_strings = grep { $_ eq '' } @$value;
        return 'has an empty value' if @empty_strings;

    } else {
        confess "No values are known for the type of option @{[ $self->name ]}: $self->{type}";
    }

    return;
}

# True if option given to $cli.  A field is set only when given; an empty list,
# as from a hand-edited ignore: [], is not given
sub is_specified {
    my ( $self, $cli ) = @_;

    my $value        = $self->get_value($cli);
    my $is_specified = ref $value eq 'ARRAY' ? scalar @$value : defined $value;

    return $is_specified;
}

1;

__END__
