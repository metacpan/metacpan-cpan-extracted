package App::perlc::CLI;

use strict;
use warnings;

use Carp qw(confess);
use Getopt::Long ();
use List::Util qw(max);
use Pod::Usage qw(pod2usage);
use Text::Wrap qw(wrap);

use App::perlc::OO;
use App::perlc::UsageError;
use App::perlc::Util qw(
    any
    shell_quote
    whole_word_regex
);

# True for .perlcrc defaults: only savable options; command line overrides them
has is_savable => ();

# True from the first pass of new_from_argv: only first_pass options can be read
has is_first_pass => ();

# perlc config's action: add, delete or list, as given, validated by
# App::perlc::Perlcrc.  Undef when running the compile check
has config_action => ();

# Custom option perlc config acts on, the word after its action; undef for the
# lib dir's defaults
has custom_option => ();

# Custom options given, in the order given, as Getopt::Long read them: each
# { name => 'db', value => 'reporting' }, value 1 for one taking none.  Dies
# when read from the first pass of new_from_argv, which doesn't know them
has given_custom_options => (
    default => sub {
        my $self = shift;

        confess 'given_custom_options is not known until the second pass' if $self->is_first_pass;

        return [];
    },
);

has description => (
    is_option     => 1,
    type          => 'string',
    config_only   => 1,
    first_pass    => 1,                                         # To check a new custom option, which needs one
    value_name    => '<text>',
    documentation => 'The description of the custom option.',
);

has env_override_json => (
    is_option     => 1,
    type          => 'list',
    savable       => 1,
    plugin_module => 'App::perlc::Plugin::EnvOverrideJson',
    cmd_flag      => 'env-override-json',
    value_name    => '<json>',
    documentation => 'Set %ENV keys from a JSON hash.',
);

has fake_missing_cpan => (
    is_option     => 1,
    type          => 'list',
    savable       => 1,
    plugin_module => 'App::perlc::Plugin::FakeMissingCpan',
    cmd_flag      => 'fake-missing-cpan',
    value_name    => '<package>',
    documentation => 'Fake a missing package; warn on use.',
);

# Option with plugin_setting: named as option with same plugin_module, plus
# suffix for setting, so sorts beside it in --help and says what it configures.
# Only changes display, so not savable
has fake_missing_cpan_quiet => (
    is_option      => 1,
    type           => 'flag',
    plugin_module  => 'App::perlc::Plugin::FakeMissingCpan',
    plugin_setting => 'quiet',
    cmd_flag       => 'fake-missing-cpan-quiet',
    documentation  => "Don't warn when a faked package is used.",
);

has ignore => (
    is_option     => 1,
    type          => 'list',
    savable       => 1,
    plugin_module => 'App::perlc::Plugin::Ignore',
    cmd_aliases   => [qw(i)],
    value_name    => '<name>',
    documentation => 'Skip a file, dir, package, or namespace.',
);

has isolated_namespace => (
    is_option     => 1,
    type          => 'list',
    savable       => 1,
    plugin_module => 'App::perlc::Plugin::IsolatedNamespace',
    cmd_flag      => 'isolated-namespace',
    value_name    => '<name>',
    documentation => 'Check a namespace last; fail if loaded.',
);

has isolated_namespace_require => (
    is_option      => 1,
    type           => 'flag',
    savable        => 1,
    plugin_module  => 'App::perlc::Plugin::IsolatedNamespace',
    plugin_setting => 'require_override',
    cmd_flag       => 'isolated-namespace-require',
    documentation  => 'Also fail when code outside requires it.',
);

has lib_dir => (
    is_option     => 1,
    type          => 'string',
    global        => 1,
    first_pass    => 1,                                    # To find the lib dir, and so the .perlcrc
    cmd_flag      => 'lib',
    value_name    => '<directory>',
    documentation => 'Found from the cwd if not given.',
);

has lib_print => (
    is_option     => 1,
    type          => 'flag',
    savable       => 1,
    cmd_flag      => 'lib-print',
    documentation => 'Print the lib directory, then check it.',
);

has plugin => (
    is_option     => 1,
    type          => 'list',
    savable       => 1,
    value_name    => '<module[=config]>',
    documentation => 'Add a plugin.',
);

has script_id => (
    is_option     => 1,
    type          => 'string',
    savable       => 1,
    cmd_flag      => 'script-id',
    value_name    => '<id>',
    documentation => 'Name the generated script perlc_<id>.pl.',
);

has script_only => (
    is_option     => 1,
    type          => 'flag',
    cmd_flag      => 'script-only',
    documentation => 'Only write the script; print its path.',
);

has setup_do => (
    is_option     => 1,
    type          => 'list',
    savable       => 1,
    plugin_module => 'App::perlc::Plugin::SetupDo',
    cmd_flag      => 'setup-do',
    value_name    => '<file>',
    documentation => 'Run a Perl file with do before checking.',
);

has setup_eval_cmd => (
    is_option     => 1,
    type          => 'list',
    savable       => 1,
    plugin_module => 'App::perlc::Plugin::SetupEval',
    cmd_flag      => 'setup-eval-cmd',
    value_name    => '<command>',
    documentation => "Eval a command's output before checking.",
);

has verbose => (
    is_option     => 1,
    type          => 'flag',
    plugin_module => 'App::perlc::Plugin::Verbose',
    cmd_aliases   => [qw(v)],
    documentation => 'Print each package as it is checked.',
);

has warn_with_stack_trace => (
    is_option     => 1,
    type          => 'flag',
    plugin_module => 'App::perlc::Plugin::WarnWithStackTrace',
    cmd_flag      => 'warn-with-stack-trace',
    documentation => 'Add a stack trace to perl warnings.',
);

has man => (
    is_option     => 1,
    type          => 'flag',
    documentation => 'Print the full documentation.',
);

has help => (
    is_option          => 1,
    type               => 'flag',
    global             => 1,
    first_pass         => 1,                                      # To print, even beside another option's mistake
    cmd_aliases        => [qw(?)],
    hidden_cmd_aliases => [qw(h usage)],
    documentation      => 'Print this summary of the options.',
);

# Parse of command line argv.  First, perlc config's words, before the options.
#
# First pass, without perlcrc, lenient: only first_pass options, enough to find
# the lib dir and print --help, the rest passed over, mistakes and all.  Second
# pass, with the lib dir's perlcrc, strict: every option, its custom options too,
# unless perlc config, and anything else a usage error.  Same spec both times, so
# both read argv alike: --description --help gives a description.
sub new_from_argv {
    my ( $class, %args ) = @_;

    my $argv    = delete $args{argv} or confess 'argv is required';
    my $perlcrc = delete $args{perlcrc};

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my $is_first_pass = !$perlcrc;

    my @argv = @$argv;

    my @getopt_errors = $class->_parse_argv(
        argv                        => \@argv,                      # Edited in place: leaves what isn't parsed
        perlcrc                     => $perlcrc,
        return_config_words         => \my %config_words,
        return_parsed               => \my %parsed,
        return_given_custom_options => \my @given_custom_options,
    );

    pod2usage( -verbose => 2, -exitval => 0 ) if $parsed{man};

    if ($is_first_pass) {

        # pass_through leaves an option missing its value in @argv: --lib=, or --lib last
        for my $cli_field ( grep { $_->is_first_pass && !$_->is_flag } $class->meta->getopt_options ) {
            my %is_missing_value = map { ( "--$_" => 1, "--$_=" => 1 ) } $cli_field->cmd_flags;

            if ( any { $is_missing_value{$_} } @argv ) {
                App::perlc::UsageError->throw("Option @{[ $cli_field->option_name ]} requires an argument");
            }
        }

    } else {
        if (@getopt_errors) {
            App::perlc::UsageError->throw( join "\n", @getopt_errors );
        }

        if ( any { $_ eq 'config' } @argv ) {
            App::perlc::UsageError->throw('The config subcommand comes first: perlc config ...');
        }

        if (@argv) {
            App::perlc::UsageError->throw( join "\n", map {"Unknown argument: $_"} @argv );
        }
    }

    for my $cli_field ( $class->meta->getopt_options ) {
        my $option_name = $cli_field->option_name;

        next if !exists $parsed{$option_name};

        if ( $is_first_pass && !$cli_field->is_first_pass ) {
            delete $parsed{$option_name};
            next;
        }

        # Holds one value.  Getopt::Long lets the last of several win; we don't, or
        # --script-id a --script-id b uses b without a word
        if ( $cli_field->is_string ) {
            my @values = @{ $parsed{$option_name} };

            if ( @values > 1 ) {
                App::perlc::UsageError->throw("--$option_name given more than once");
            }

            $parsed{$option_name} = $values[0];
        }
    }

    my %builtin_options = do {
        my %field_name_for_option_name = map { $_->option_name => $_->name } $class->meta->getopt_options;

        map { $field_name_for_option_name{$_} => $parsed{$_} } keys %parsed;
    };

    my %pass_fields = $is_first_pass ? ( is_first_pass => 1 ) : ( given_custom_options => \@given_custom_options );

    my $cli = $class->new( %config_words, %builtin_options, %pass_fields );

    return $cli;
}

# All the parsing of @$argv, editing it in place to leave what isn't parsed.  Fills
# in each return_ reference; returns Getopt::Long's errors, a line each, if any.
# Validates nothing.  Without perlcrc, the first pass: leaves unknown options too
sub _parse_argv {
    my ( $class, %args ) = @_;

    my $argv                             = delete $args{argv} or confess 'argv is required';
    my $perlcrc                          = delete $args{perlcrc};
    my $return_config_words_href         = delete $args{return_config_words} or confess 'return_config_words is required';
    my $return_parsed_href               = delete $args{return_parsed}       or confess 'return_parsed is required';
    my $return_given_custom_options_aref = delete $args{return_given_custom_options}
        or confess 'return_given_custom_options is required';

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my $is_first_pass = !$perlcrc;

    # Before the options
    %$return_config_words_href = my %config_words = $class->_take_config_words($argv);

    # String options as lists: keeps every value, so new_from_argv catches one given twice
    my @getopt_specs = map { $_->getopt_spec( string_as_list => 1 ) } $class->meta->getopt_options;

    if ( !$is_first_pass && !%config_words ) {
        my $add_given_custom_option_sub = sub {
            my ( $name, $value ) = @_;

            # Name passed as an object that stringifies to it
            push @$return_given_custom_options_aref, { name => "$name", value => $value };
        };

        push @getopt_specs, map { $_->getopt_spec => $add_given_custom_option_sub } $perlcrc->custom_options->sorted;
    }

    # Global configuration: default clears the last parse's pass_through
    my @getopt_config = qw(default bundling no_ignore_case);
    push @getopt_config, 'pass_through' if $is_first_pass;

    my @getopt_errors;

    my $is_parsed = do {
        # Getopt::Long reports errors only by warning
        local $SIG{__WARN__} = sub { push @getopt_errors, @_ };

        Getopt::Long::Configure(@getopt_config);
        Getopt::Long::GetOptionsFromArray( $argv, $return_parsed_href, @getopt_specs );
    };

    if ($is_parsed) {
        @getopt_errors = ();    # Any were only warnings
    }

    chomp @getopt_errors;

    return @getopt_errors;
}

# True if @$argv is for perlc config, even when the options in it are invalid
sub is_config_argv {
    my ( $class, $argv ) = @_;

    my $is_config_argv = @$argv && $argv->[0] eq 'config';

    return $is_config_argv;
}

# perlc config's words, taken off the front of @$argv: config_action (list when
# none), then custom_option.  After an action, a word with dashes is that name
# too, less the dashes, unless a built-in option, which no custom option's name
# can be.  Else as given; App::perlc::Perlcrc validates, after --help.  Empty when
# not perlc config
sub _take_config_words {
    my ( $class, $argv ) = @_;

    my %config_words;

    if ( $class->is_config_argv($argv) ) {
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

# Dies when given an option a value its type can't have, or when is_savable and
# given one that can't be saved
sub new {
    my ( $class, %args ) = @_;

    for my $cli_field ( grep { exists $args{ $_->name } } $class->meta->getopt_options ) {
        if ( my $error = $cli_field->value_error( $args{ $cli_field->name } ) ) {
            App::perlc::UsageError->throw("The --@{[ $cli_field->option_name ]} $error");
        }
    }

    my $self = $class->SUPER::new(%args);

    $self->validate_only_savable if $self->is_savable;

    return $self;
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
# also the global and config_only ones, which perlc config takes but doesn't save
sub validate_only_savable {
    my ( $self, %args ) = @_;

    my $allow_global_and_config_only = delete $args{allow_global_and_config_only};

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my @unsavable = grep { !$_->is_savable } $self->specified_options;

    if ($allow_global_and_config_only) {
        @unsavable = grep { !$_->is_global && !$_->is_config_only } @unsavable;
    }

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

# Option $cli_field given $value, as on the command line: a flag alone, --no-
# when false; else its name, then the value shell quoted
sub _format_option {
    my ( $self, $cli_field, $value ) = @_;

    my $option_name = $cli_field->option_name;

    my $formatted_option
        = !$cli_field->is_flag ? "--$option_name @{[ shell_quote($value) ]}"
        : $value               ? "--$option_name"
        :                        "--no-$option_name";

    return $formatted_option;
}

# Savable options given, by field name, for .perlcrc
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

        if ( my $error = $cli_field->value_error( $hash->{$name} ) ) {
            App::perlc::UsageError->throw("$path has $field $name, which $error");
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

    # In the order declared
    my @options = grep { $_->is_option } $self->meta->fields;

    # Each option's flags, the short one first, with any value it takes, and its
    # doc
    my %row_for;

    for my $cli_field (@options) {
        my $short_flag = $cli_field->short_flag;
        my $flags      = ( $short_flag ? "-$short_flag, " : '    ' ) . '--' . $cli_field->option_name;

        if ( !$cli_field->is_flag ) {
            $flags .= ' ' . $cli_field->value_name;
        }

        $row_for{ $cli_field->name } = [ $flags, $cli_field->documentation ];
    }

    ( my $script = $0 ) =~ s{.*/}{};

    my ( $usage, @sections, $footer );

    if ( defined $self->config_action ) {
        my @global_and_config_only_options = grep { $_->is_global || $_->is_config_only } @options;
        my @savable_options                = grep { $_->is_savable } @options;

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
        my @run_options = grep { !$_->is_config_only } @options;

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
