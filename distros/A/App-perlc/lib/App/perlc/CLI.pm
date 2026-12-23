package App::perlc::CLI;

use strict;
use warnings;

use Carp qw(confess);
use Getopt::Long ();
use List::Util qw(max);
use Moose;
use Moose::Util::MetaRole ();
use Pod::Usage qw(pod2usage);
use Text::Wrap qw(wrap);

use App::perlc::Meta::Attribute::Trait::ConfigOnly;
use App::perlc::Meta::Attribute::Trait::Global;
use App::perlc::Meta::Attribute::Trait::ImplementedByPlugin;
use App::perlc::Meta::Attribute::Trait::Option;
use App::perlc::Meta::Attribute::Trait::Savable;
use App::perlc::Meta::Class::Trait::CLI;
use App::perlc::UsageError;
use App::perlc::Util qw(
    any
    shell_quote
    whole_word_regex
);

# Class queries, such as savable_options, on the metaclass
Moose::Util::MetaRole::apply_metaroles(
    for             => __PACKAGE__,
    class_metaroles => { class => ['App::perlc::Meta::Class::Trait::CLI'] },
);

# True for .perlcrc defaults: only savable options; command line overrides them
has 'is_savable' => (
    is  => 'ro',
    isa => 'Bool',
);

# perlc config's action: add, delete or list, as given, validated by
# App::perlc::Perlcrc.  Undef when running the compile check
has 'config_action' => (
    is  => 'ro',
    isa => 'Maybe[Str]',
);

# Custom option perlc config acts on, the word after its action; undef for the
# lib dir's defaults
has 'custom_option' => (
    is  => 'ro',
    isa => 'Maybe[Str]',
);

# Custom options given, in the order given, as Getopt::Long read them: each
# { name => 'db', value => 'reporting' }, value 1 for one taking none.  Only
# from the strict parse of new_from_argv
has 'given_custom_options' => (
    is      => 'ro',
    isa     => 'ArrayRef[HashRef]',
    default => sub { [] },
);

has 'description' => (
    is            => 'ro',
    isa           => 'Str',
    traits        => [qw(Option ConfigOnly)],
    value_name    => '<text>',
    documentation => 'The description of the custom option.',
);

has 'env_override_json' => (
    is            => 'ro',
    isa           => 'ArrayRef[Str]',
    traits        => [qw(Option ImplementedByPlugin Savable)],
    plugin_module => 'App::perlc::Plugin::EnvOverrideJson',
    cmd_flag      => 'env-override-json',
    value_name    => '<json>',
    documentation => 'Set %ENV keys from a JSON hash.',
);

has 'fake_missing_cpan' => (
    is            => 'ro',
    isa           => 'ArrayRef[Str]',
    traits        => [qw(Option ImplementedByPlugin Savable)],
    plugin_module => 'App::perlc::Plugin::FakeMissingCpan',
    cmd_flag      => 'fake-missing-cpan',
    value_name    => '<package>',
    documentation => 'Fake a missing package; warn on use.',
);

# Option with plugin_setting: named as option with same plugin_module, plus
# suffix for setting, so sorts beside it in --help and says what it configures.
# Only changes display, so not savable
has 'fake_missing_cpan_quiet' => (
    is             => 'ro',
    isa            => 'Bool',
    traits         => [qw(Option ImplementedByPlugin)],
    plugin_module  => 'App::perlc::Plugin::FakeMissingCpan',
    plugin_setting => 'quiet',
    cmd_flag       => 'fake-missing-cpan-quiet',
    documentation  => "Don't warn when a faked package is used.",
);

has 'ignore' => (
    is            => 'ro',
    isa           => 'ArrayRef[Str]',
    traits        => [qw(Option ImplementedByPlugin Savable)],
    plugin_module => 'App::perlc::Plugin::Ignore',
    cmd_aliases   => [qw(i)],
    value_name    => '<name>',
    documentation => 'Skip a file, dir, package, or namespace.',
);

has 'isolated_namespace' => (
    is            => 'ro',
    isa           => 'ArrayRef[Str]',
    traits        => [qw(Option ImplementedByPlugin Savable)],
    plugin_module => 'App::perlc::Plugin::IsolatedNamespace',
    cmd_flag      => 'isolated-namespace',
    value_name    => '<name>',
    documentation => 'Check a namespace last; fail if loaded.',
);

has 'isolated_namespace_require' => (
    is             => 'ro',
    isa            => 'Bool',
    traits         => [qw(Option ImplementedByPlugin Savable)],
    plugin_module  => 'App::perlc::Plugin::IsolatedNamespace',
    plugin_setting => 'require_override',
    cmd_flag       => 'isolated-namespace-require',
    documentation  => 'Also fail when code outside requires it.',
);

has 'lib_dir' => (
    is            => 'ro',
    isa           => 'Str',
    traits        => [qw(Option Global)],
    cmd_flag      => 'lib',
    value_name    => '<directory>',
    documentation => 'Found from the cwd if not given.',
);

has 'lib_print' => (
    is            => 'ro',
    isa           => 'Bool',
    traits        => [qw(Option Savable)],
    cmd_flag      => 'lib-print',
    documentation => 'Print the lib directory, then check it.',
);

has 'plugin' => (
    is            => 'ro',
    isa           => 'ArrayRef[Str]',
    traits        => [qw(Option Savable)],
    value_name    => '<module[=config]>',
    documentation => 'Add a plugin.',
);

has 'script_id' => (
    is            => 'ro',
    isa           => 'Str',
    traits        => [qw(Option Savable)],
    cmd_flag      => 'script-id',
    value_name    => '<id>',
    documentation => 'Name the generated script perlc_<id>.pl.',
);

has 'script_only' => (
    is            => 'ro',
    isa           => 'Bool',
    traits        => ['Option'],
    cmd_flag      => 'script-only',
    documentation => 'Only write the script; print its path.',
);

has 'setup_do' => (
    is            => 'ro',
    isa           => 'ArrayRef[Str]',
    traits        => [qw(Option ImplementedByPlugin Savable)],
    plugin_module => 'App::perlc::Plugin::SetupDo',
    cmd_flag      => 'setup-do',
    value_name    => '<file>',
    documentation => 'Run a Perl file with do before checking.',
);

has 'setup_eval_cmd' => (
    is            => 'ro',
    isa           => 'ArrayRef[Str]',
    traits        => [qw(Option ImplementedByPlugin Savable)],
    plugin_module => 'App::perlc::Plugin::SetupEval',
    cmd_flag      => 'setup-eval-cmd',
    value_name    => '<command>',
    documentation => "Eval a command's output before checking.",
);

has 'verbose' => (
    is            => 'ro',
    isa           => 'Bool',
    traits        => [qw(Option ImplementedByPlugin)],
    plugin_module => 'App::perlc::Plugin::Verbose',
    cmd_aliases   => [qw(v)],
    documentation => 'Print each package as it is checked.',
);

has 'warn_with_stack_trace' => (
    is            => 'ro',
    isa           => 'Bool',
    traits        => [qw(Option ImplementedByPlugin)],
    plugin_module => 'App::perlc::Plugin::WarnWithStackTrace',
    cmd_flag      => 'warn-with-stack-trace',
    documentation => 'Add a stack trace to perl warnings.',
);

has 'man' => (
    is            => 'ro',
    isa           => 'Bool',
    traits        => ['Option'],
    documentation => 'Print the full documentation.',
);

has 'help' => (
    is                 => 'ro',
    isa                => 'Bool',
    traits             => [qw(Option Global)],
    cmd_aliases        => [qw(?)],
    hidden_cmd_aliases => [qw(h usage)],
    documentation      => 'Print this summary of the options.',
);

# Parse of command line argv.  First, perlc config's words, before the options.
#
# Without perlcrc, lenient: built-in options only, the rest passed over, enough
# to find the lib dir and print --help, even beside invalid options.  With the
# lib dir's perlcrc, strict: its custom options too, unless perlc config, and
# anything else a usage error.  Same spec both times, so both read argv alike:
# --description --help gives a description.
sub new_from_argv {
    my ( $class, %args ) = @_;

    my $argv    = delete $args{argv} or confess 'argv is required';
    my $perlcrc = delete $args{perlcrc};

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my @argv = @$argv;

    my %config_words = $class->_take_config_words( \@argv );

    my %parsed;
    my @given_custom_options;
    my @getopt_errors;

    my $is_parsed = do {
        # Str options as lists: keeps every value, so one given twice is caught below
        my @getopt_specs = map { $_->getopt_spec( str_as_array => 1 ) } $class->meta->getopt_options;

        if ( $perlcrc && !%config_words ) {
            my $add_given_custom_option_sub = sub {
                my ( $name, $value ) = @_;

                # Name passed as an object that stringifies to it
                push @given_custom_options, { name => "$name", value => $value };
            };

            push @getopt_specs, map { $_->getopt_spec => $add_given_custom_option_sub } $perlcrc->custom_options->sorted;
        }

        # Global configuration: default clears the last parse's pass_through
        my @getopt_config = qw(default bundling no_ignore_case);
        push @getopt_config, 'pass_through' if !$perlcrc;

        # Getopt::Long reports errors only by warning
        local $SIG{__WARN__} = sub { push @getopt_errors, @_ };

        Getopt::Long::Configure(@getopt_config);
        Getopt::Long::GetOptionsFromArray( \@argv, \%parsed, @getopt_specs );
    };

    pod2usage( -verbose => 2, -exitval => 0 ) if $parsed{man};

    if ($perlcrc) {
        if ( !$is_parsed ) {
            chomp( my $getopt_error = join '', @getopt_errors );
            App::perlc::UsageError->throw($getopt_error);
        }

        if ( any { $_ eq 'config' } @argv ) {
            App::perlc::UsageError->throw('The config subcommand comes first: perlc config ...');
        }

        if (@argv) {
            App::perlc::UsageError->throw( join "\n", map {"Unknown argument: $_"} @argv );
        }
    }

    # A Str option holds one value.  Getopt::Long lets the last of several win; we
    # don't, or --lib a --lib b checks b without a word.
    # First pass, lenient: the last wins.  Second pass, strict: a usage error
    for my $cli_field ( grep { $_->type_constraint->is_a_type_of('Str') } $class->meta->getopt_options ) {
        my $option_name = $cli_field->option_name;
        my $values      = $parsed{$option_name};

        next if !$values;

        if ( $perlcrc && @$values > 1 ) {
            App::perlc::UsageError->throw("--$option_name given more than once");
        }

        $parsed{$option_name} = $values->[-1];
    }

    my %builtin_options = do {
        my %field_name_for_option_name = map { $_->option_name => $_->name } $class->meta->getopt_options;

        map { $field_name_for_option_name{$_} => $parsed{$_} } keys %parsed;
    };

    my $cli = $class->new( %config_words, %builtin_options, given_custom_options => \@given_custom_options );

    return $cli;
}

# perlc config's words, taken off the front of @$argv: config_action (list when
# none), then custom_option.  After an action, a word with dashes is that name
# too, less the dashes, unless a built-in option, which no custom option's name
# can be.  Else as given; App::perlc::Perlcrc validates, after --help.  Empty when
# not perlc config
sub _take_config_words {
    my ( $class, $argv ) = @_;

    my %config_words;

    if ( @$argv && $argv->[0] eq 'config' ) {
        shift @$argv;

        $config_words{config_action} = 'list';

        if ( @$argv && $argv->[0] !~ /\A-/ ) {
            $config_words{config_action} = shift @$argv;

            if ( @$argv && $argv->[0] !~ /\A-/ ) {
                $config_words{custom_option} = shift @$argv;

            } elsif ( @$argv && $argv->[0] =~ /\A--([^=]+)/ && !defined $class->meta->getopt_name_matching($1) ) {
                $config_words{custom_option} = substr shift @$argv, length '--';
            }
        }
    }

    return %config_words;
}

sub BUILD {
    my $self = shift;

    $self->validate_only_savable if $self->is_savable;

    return;
}

# Fields of the options given
sub specified_options {
    my $self = shift;

    return grep { $_->is_specified($self) } $self->meta->getopt_options;
}

# Fields of the savable options given
sub specified_savable_options {
    my $self = shift;

    return grep { $_->is_specified($self) } $self->meta->savable_options;
}

# perlc config's actions
sub CONFIG_ACTIONS {
    return qw(add delete list);
}

# True for perlc config $action, which must be one of CONFIG_ACTIONS
sub is_config_action {
    my ( $self, $action ) = @_;

    if ( !any { $action eq $_ } CONFIG_ACTIONS() ) {
        confess "Unknown config action: $action";
    }

    return defined $self->config_action && $self->config_action eq $action;
}

# Custom option perlc config acts on, or undef for the lib dir's defaults: the
# name before any =
sub custom_option_name {
    my $self = shift;

    my $name_and_value_token = $self->custom_option;
    return if !defined $name_and_value_token;
    my ($custom_option_name) = split /=/, $name_and_value_token, 2;

    return $custom_option_name;
}

# Value token after the = in the custom option perlc config acts on, or undef
sub custom_option_value_token {
    my $self = shift;

    my $name_and_value_token = $self->custom_option or return;
    my ( undef, $custom_option_value_token ) = split /=/, $name_and_value_token, 2;

    return $custom_option_value_token;
}

# Error on given options that can't be saved.  With allow_global_and_config_only,
# also the Global and ConfigOnly ones, which perlc config takes but doesn't save
sub validate_only_savable {
    my ( $self, %args ) = @_;

    my $allow_global_and_config_only = delete $args{allow_global_and_config_only};

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my @allowed_traits = ( 'Savable', $allow_global_and_config_only ? qw(Global ConfigOnly) : () );

    my @unsavable = grep {
        my $cli_field = $_;
        !any { $cli_field->does($_) } @allowed_traits;
    } $self->specified_options;

    if (@unsavable) {
        App::perlc::UsageError->throw( join( ', ', map { '--' . $_->option_name } @unsavable ) . ' cannot be saved' );
    }

    return;
}

# Merge options given to $other into $self, in place; returns $self.  Savable
# $self takes only savable ones.  Arrays: $other's values after $self's;
# savable $self keeps each once, as saved lists are sets.  Scalars: $other's
# replaces.
sub merge_cli {
    my ( $self, $other ) = @_;

    my @fields_to_merge
        = $self->is_savable
        ? $other->specified_savable_options
        : $other->specified_options;

    for my $cli_field (@fields_to_merge) {
        my $value = $cli_field->get_value($other);

        if ( ref $value eq 'ARRAY' ) {
            my @merged_values = @$value;

            if ( $cli_field->is_specified($self) ) {
                unshift @merged_values, @{ $cli_field->get_value($self) };
            }

            if ( $self->is_savable ) {
                my %is_seen;

                @merged_values = grep { !$is_seen{$_}++ } @merged_values;
            }

            $value = \@merged_values;
        }

        $cli_field->set_value( $self, $value );
    }

    return $self;
}

# Remove options given to $other from $self, in place; returns $self.  Savable
# $self loses only savable ones.  Only the given values removed, each already
# given to $self.
sub remove_cli {
    my ( $self, $other ) = @_;

    my @fields_to_remove
        = $self->is_savable
        ? $other->specified_savable_options
        : $other->specified_options;

    for my $cli_field (@fields_to_remove) {
        my $value = $cli_field->get_value($other);

        for my $remove ( ref $value eq 'ARRAY' ? @$value : $value ) {
            my $present = $cli_field->get_value($self);
            my @values
                = !$cli_field->is_specified($self) ? ()
                : ref $present eq 'ARRAY'          ? @$present
                :                                    $present;

            if ( !any { $_ eq $remove } @values ) {
                App::perlc::UsageError->throw( $self->_format_option( $cli_field, $remove ) . ' is not saved' );
            }

            # Only a list keeps values: a scalar's one value was removed
            if ( my @kept_values = grep { $_ ne $remove } @values ) {
                $cli_field->set_value( $self, \@kept_values );
            } else {
                $cli_field->clear_value($self);
            }
        }
    }

    return $self;
}

# True if any savable option given holds $word as a whole word
sub holds_word {
    my ( $self, $word ) = @_;

    my $word_regex = whole_word_regex($word);
    my $holds_word = any {/$word_regex/} map { ref eq 'ARRAY' ? @$_ : $_ } values %{ $self->TO_HASH };

    return $holds_word;
}

# Savable options given, as command line options, one per line
sub format_savable {
    my $self = shift;

    my $output = '';

    for my $cli_field ( $self->specified_savable_options ) {
        my $value = $cli_field->get_value($self);

        for my $one_value ( ref $value eq 'ARRAY' ? @$value : $value ) {
            $output .= $self->_format_option( $cli_field, $one_value ) . "\n";
        }
    }

    return $output;
}

# Option $cli_field given $value, as on the command line: a Bool is a flag, --no-
# when false; else the flag, then the value shell quoted
sub _format_option {
    my ( $self, $cli_field, $value ) = @_;

    my $flag = $cli_field->option_name;

    if ( $cli_field->type_constraint->is_a_type_of('Bool') ) {
        my $formatted_bool = $value ? "--$flag" : "--no-$flag";
        return $formatted_bool;
    }

    my $formatted_option = "--$flag @{[ shell_quote($value) ]}";

    return $formatted_option;
}

# Savable options given, by attribute name, for .perlcrc
sub TO_HASH {
    my $self = shift;

    return { map { $_->name => $_->get_value($self) } $self->specified_savable_options };
}

# Savable CLI object of defaults TO_HASH saved as $hash: only savable options,
# valid values.  Errors name $field of .perlcrc at $path
sub FROM_HASH {
    my ( $class, $hash, $path, $field ) = @_;

    if ( ref $hash ne 'HASH' ) {
        App::perlc::UsageError->throw("$path must have $field as a yaml hash");
    }

    my %cli_field_for_name = map { $_->name => $_ } $class->meta->savable_options;

    for my $name ( sort keys %$hash ) {
        my $cli_field = $cli_field_for_name{$name}
            or App::perlc::UsageError->throw("$path has $field $name, which cannot be saved");

        if ( !$cli_field->type_constraint->check( $hash->{$name} ) ) {
            App::perlc::UsageError->throw("$path has an invalid value for $field $name");
        }
    }

    return $class->new( %$hash, is_savable => 1 );
}

# Short summary for --help, from the options' docs; full descriptions left to
# --man.  perlc config gets its own.  .perlcrc custom options follow when its
# App::perlc::Perlcrc is given; else perlcrc_error, the App::perlc::UsageError
# finding or loading it, says why they are not listed.
sub print_help {
    my ( $self, %args ) = @_;

    my $perlcrc       = delete $args{perlcrc};
    my $perlcrc_error = delete $args{perlcrc_error};

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my @documented_options = sort { $a->insertion_order <=> $b->insertion_order }
        grep { $_->has_documentation } $self->meta->getopt_options;

    # Each option's flags, the short one first, with any value it takes, and its
    # doc
    my %row_for;

    for my $cli_field (@documented_options) {
        my $short_flag = $cli_field->short_flag;
        my $flags      = ( $short_flag ? "-$short_flag, " : '    ' ) . '--' . $cli_field->option_name;

        if ( $cli_field->takes_value ) {
            $flags .= ' ' . $cli_field->value_name;
        }

        $row_for{ $cli_field->name } = [ $flags, $cli_field->documentation ];
    }

    ( my $script = $0 ) =~ s{.*/}{};

    my ( $usage, @sections, $footer );

    if ( defined $self->config_action ) {
        my @global_and_config_only_options = grep { $_->does('Global') || $_->does('ConfigOnly') } @documented_options;
        my @savable_options                = grep { $_->does('Savable') } @documented_options;

        $usage
            = "Usage: $script config add [<name>[=<TOKEN>]] [--description <text>]\n"
            . "                        [options to save]\n"
            . "       $script config delete [<name>] [options to delete]\n"
            . "       $script config list [<name>]\n\n"
            . "Saves options in the lib directory's .perlcrc: as its defaults, or given\n"
            . "a <name>, behind the custom option $script --<name>.  A new <name> needs a\n"
            . "--description.  With =<TOKEN>, the custom option takes a value, filled in\n"
            . "for TOKEN in the options saved.  Deleting a <name> without options deletes\n"
            . "all of it, and $script config alone lists everything saved.\n";

        @sections = (
            {   heading => "Options for $script config:",
                rows    => [ map { $row_for{ $_->name } } @global_and_config_only_options ],
            },
            {   heading => 'Options to save or delete:',
                rows    => [ map { $row_for{ $_->name } } @savable_options ],
            },
        );

        $footer = "Run with --man for the full documentation.\n";

    } else {
        my @run_options = grep { !$_->does('ConfigOnly') } @documented_options;

        $usage
            = "Usage: $script [options]\n"
            . "       $script config add|delete|list [<name>] [options]\n\n"
            . "Compile check a whole Perl repository with a single perl -c.\n";

        @sections = (
            {   heading => "Options for $script:",
                rows    => [ map { $row_for{ $_->name } } @run_options ],
            },
        );

        $footer = "Run $script config --help for saving options in the .perlcrc.\n";
    }

    if ( $perlcrc && ( my @custom_options = $perlcrc->custom_options->sorted ) ) {
        push @sections, {    #
            heading => "Custom options saved in @{[ $perlcrc->path ]}:",
            rows    => [ map { [ '    --' . $_->flag, $_->description ] } @custom_options ],
        };
    }

    my $flags_width = max map { length $_->[0] } map { @{ $_->{rows} } } @sections;

    my $description_indent = ' ' x ( 4 + $flags_width + 2 );

    print $usage;

    for my $section (@sections) {
        print "\n$section->{heading}\n\n";

        for my $row ( @{ $section->{rows} } ) {
            my ( $flags, $description ) = @$row;

            # Wrapped to an 80-column terminal, under one shared column
            my $wrapped_row = do {
                local $Text::Wrap::columns  = 80;
                local $Text::Wrap::huge     = 'overflow';
                local $Text::Wrap::unexpand = 0;
                wrap( sprintf( '    %-*s  ', $flags_width, $flags ), $description_indent, $description );
            };

            print "$wrapped_row\n";
        }
    }

    print "\n$footer";
    print "\nCustom options not listed: $perlcrc_error\n" if $perlcrc_error;

    exit 0;
}

1;

__END__
