package App::perlc;

use strict;
use warnings;

our $VERSION = '0.061';

use Carp qw(confess);
use Config qw(%Config);
use Cwd ();
use Fcntl qw(
    O_CREAT
    O_EXCL
    O_WRONLY
);

use App::perlc::CLI;
use App::perlc::Git;
use App::perlc::LibEntry;
use App::perlc::LibPath;
use App::perlc::OO;
use App::perlc::Path qw(path);
use App::perlc::Perlcrc qw(
    dir_contains_perlcrc
);
use App::perlc::Plugin;
use App::perlc::PluginBuild;
use App::perlc::RelativeFile;
use App::perlc::Runtime;
use App::perlc::UsageError;
use App::perlc::Util qw(
    all
    any
    natural_sort_cmp
    perl_literal
    perl_pkg_to_file
);

has argv => ();

# As given on the command line
has cli_initial => ( writable => 1 );

# Command line plus .perlcrc defaults
has cli_final => ( writable => 1 );

# Lib dir's .perlcrc, loaded on first use
has perlcrc => (
    default => sub {
        my $self = shift;

        # As given, as messages name its file.  Badly formed: throws a
        # usage error
        my $perlcrc = App::perlc::Perlcrc->new( dir => $self->given_lib_path )->load;

        return $perlcrc;
    },
);

# Plugin singletons, in hook call order
has plugins => ( default => sub { [] } );

has instance_for_plugin => ( default => sub { {} } );

has tempdir_path => ( default => sub { App::perlc::Path->tempfile()->parent } );

has script_path => (
    writable => 1,
    default  => sub { path($0) },
);

# The one App::perlc of a run, which Perlcrc reads the command line from
{
    my $instance;

    sub initialize {
        my ( $class, %args ) = @_;

        my $argv = delete $args{argv} or confess 'argv is required';

        confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;
        confess 'App::perlc is already initialized'          if $instance;

        $instance = $class->new( argv => $argv );

        return $instance;
    }

    sub instance {
        return $instance || confess 'App::perlc is not initialized';
    }

    # So initialize can be called again
    sub clear_instance {
        undef $instance;

        return;
    }
}

# Kept on LibPath, so the checked process reads them without App::perlc or
# App::perlc::Path.  Set from the dir as given or found, undef to unset; read as its
# real path, resolved here so the checked process never has to
sub lib_path {
    my ( $self, @given_lib_path ) = @_;

    if (@given_lib_path) {
        my ($given_lib_path) = @given_lib_path;

        my $lib_path = defined $given_lib_path ? path($given_lib_path)->realpath->stringify : undef;

        App::perlc::LibPath::set_lib_path( given_lib_path => $given_lib_path, lib_path => $lib_path );

        return;
    }

    my $lib_path = path( App::perlc::LibPath::lib_path() );

    return $lib_path;
}

# As given or found, untouched, for messages
sub given_lib_path {
    my $self = shift;

    my $given_lib_path = path( App::perlc::LibPath::given_lib_path() );

    return $given_lib_path;
}

sub build_script {
    my $self = shift;

    $self->purge_old_generated_perlc_scripts;

    # A mistake in the options or .perlcrc, a usage error: says why, and where
    # the usage is
    if ( !eval { $self->process_configuration; 1 } ) {
        my $usage_error = App::perlc::UsageError->caught($@) or die $@;

        ( my $script = $0 ) =~ s{.*/}{};

        my $help_command = App::perlc::CLI->is_config_argv( $self->argv ) ? "$script config --help" : "$script --help";

        print STDERR "$usage_error\n\nRun $help_command for usage.\n";
        exit 2;
    }

    # First line of STDOUT, before any plugin's output, for Test::perlc (#234) to read
    if ( $self->cli_final->lib_print ) {
        print $self->lib_path, "\n";
    }

    # Stale namespaces: .perlcrc ignored once installed and found from @INC
    if ( my $difference = $self->perlcrc->namespace_difference ) {
        my $lib_path = $self->given_lib_path;

        warn "The .perlcrc in $lib_path is out of date, as $difference.\n"
            . "Run perlc config add --lib $lib_path to update it.\n\n";
    }

    # Before the header, so state build hooks set reaches the runtime
    my @relative_files = $self->packages_to_compile_check;

    # Only those the checked process calls, as stored, so it runs without App::perlc
    my @runtime_plugins = grep { $_->runtime_hooks } @{ $self->plugins };

    # File each loaded from, maybe through perl -I, whose directories the checked
    # process's @INC lacks
    my %plugin_files;

    for my $plugin (@runtime_plugins) {
        my $file = perl_pkg_to_file( ref $plugin );

        $plugin_files{$file} = path( $INC{$file} )->absolute->stringify;
    }

    # Hooks they list, as their classes load only once Runtime has set some up
    my %is_listed_hook = map  { $_ => 1 } map { $_->runtime_hooks } @runtime_plugins;
    my @runtime_hooks  = grep { $is_listed_hook{$_} } App::perlc::Runtime::RUNTIME_HOOKS();

    # Not App::perlc::Path->cwd, which confesses if it was deleted
    my $original_cwd = Cwd::getcwd()
        or die "unable to find the cwd: $!\n";

    my $fh = $self->open_script;

    $fh->print(<<"END_OF_CONFIG");
#!/usr/bin/env perl

# This File is autogenerated by $0.

my %config;
my %runtime_args;
BEGIN {
    %config = (
        original_cwd  => @{[ perl_literal($original_cwd) ]},
        perlc_lib_dir => @{[ perl_literal( $self->perlc_lib_dir ) ]},
        plugin_files  => @{[ perl_literal( \%plugin_files ) ]},
    );

    # For App::perlc::Runtime->new
    %runtime_args = (
        script_file   => @{[ perl_literal( $self->script_path->absolute->stringify ) ]},
        lib_dir       => @{[ perl_literal( $self->lib_path->stringify ) ]},
        given_lib_dir => @{[ perl_literal( $self->given_lib_path->stringify ) ]},
        package_count => @{[ scalar @relative_files ]},
        hooks         => @{[ perl_literal( \@runtime_hooks ) ]},
        plugins       => @{[ perl_literal( \@runtime_plugins ) ]},
    );
}

END_OF_CONFIG

    # Quoted, so the same in every script: anything that varies goes in a hash above
    $fh->print(<<'END_OF_HEADER');
# perlc usually runs this script without a path, to keep perl -c's messages short
BEGIN {
    my $is_run_without_path = $0 !~ m{[/\\]};

    # Return to the directory perlc was started in, so relative @INC entries work
    if ($is_run_without_path) {
        chdir $config{original_cwd}
            or die "Can't change back to the directory perlc started in: $!\n";

        $0 = $runtime_args{script_file};    # So FindBin still finds it
    }
}

# Not at the top: before the chdir, a relative @INC entry could load these from
# the temp directory
use strict;
use warnings;

my $perlc;
BEGIN {
    # Load plugins from the files perlc loaded them from, and other App::perlc::
    # modules from perlc's directory.  Everything else in @INC's own order, as
    # perl -c does
    my $inc_sub_for_perlc_and_plugins = sub {
        my ( undef, $file ) = @_;

        my $module_file
            = $config{plugin_files}{$file} ? $config{plugin_files}{$file}
            : $file =~ m{\AApp/perlc/}     ? "$config{perlc_lib_dir}/$file"
            :                                undef;

        return if !defined $module_file;

        open my $fh, '<', $module_file
            or return;

        $INC{$file} = $module_file;

        return $fh;
    };

    unshift @INC, $inc_sub_for_perlc_and_plugins;

    require App::perlc::Runtime;
    $perlc = App::perlc::Runtime->new(%runtime_args);

    # Before the hooks and the modules being checked see @INC.  Not local @INC, which
    # would also drop the lib dir and any dirs plugins added
    @INC = grep { $_ ne $inc_sub_for_perlc_and_plugins } @INC;

    $perlc->on_runtime_setup();
}

END_OF_HEADER

    my %is_seen_namespace;

    for my $relative_file (@relative_files) {
        for my $namespace ( $relative_file->namespaces ) {
            next if $is_seen_namespace{ $namespace->pkg }++;

            # Spaces align namespace with packages after it in generated script
            $fh->print(qq{BEGIN { \$perlc->on_runtime_namespace_start(       @{[ perl_literal( $namespace->pkg ) ]}); }\n});
        }

        my $pkg = $relative_file->pkg;

        $fh->print(
            join ' ',
            qq{BEGIN { \$perlc->on_runtime_preprocess_use(); }},
            qq{use $pkg ();},
            qq{BEGIN { \$perlc->on_runtime_postprocess_use(); }\n},
        );
    }

    $fh->print(qq{BEGIN { \$perlc->on_runtime_finish(); }\n});

    # Also fails if a print above did, as on a full disk: a script cut short could pass
    close $fh
        or die "Could not write @{[ $self->script_path ]}: $!\n";

    return $self->script_path;
}

sub exec_replaces_process {
    my $self = shift;

    # Windows exec starts the command as a new process and exits 0 at once,
    # before the command finishes
    my $replaces_process = $Config{osname} ne 'MSWin32';

    return $replaces_process;
}

sub is_safe_to_chdir_to_script_dir {
    my $self = shift;

    # Not with PERL5OPT set: its modules could load from the temp directory, through
    # a relative @INC entry, before the generated script changes back
    my $is_safe_to_chdir_to_script_dir = !defined $ENV{PERL5OPT} || !length $ENV{PERL5OPT};

    return $is_safe_to_chdir_to_script_dir;
}

sub purge_old_generated_perlc_scripts {
    my $self = shift;

    # Generated scripts over 6 hours old; undef age means another perlc removed it.
    # Not writable: another user's, for their perlc to delete
    my @old_scripts = grep {
        my $age_in_days = -M;
        defined $age_in_days && .25 < $age_in_days && -w;
    } $self->tempdir_path->children(qr{\Aperlc_.*\.pl\z});

    # ENOENT: another perlc removed it
    for my $old_script (@old_scripts) {
        unlink $old_script
            or $!{ENOENT}
            or warn "Leaving the old generated script $old_script, as it could not be deleted: $!.\n\n";
    }

    return;
}

sub process_configuration {
    my $self = shift;

    # First pass, as custom options not yet known: enough for the lib dir and --help
    my $cli_initial = App::perlc::CLI->new_from_argv( argv => $self->argv );
    $self->cli_initial($cli_initial);

    my $perlcrc = eval {
        $self->find_lib_dir;
        $self->perlcrc;
    };

    # No lib dir, or an invalid .perlcrc: --help prints anyway, even beside an
    # invalid option, without custom options, saying why
    if ( !$perlcrc ) {
        my $usage_error = App::perlc::UsageError->caught($@) or die $@;

        if ( $cli_initial->help ) {
            $cli_initial->print_help( perlcrc_error => $usage_error );
        } else {
            die $usage_error;
        }
    }

    # First, so --help prints even beside an invalid option
    if ( $cli_initial->help ) {
        $cli_initial->print_help( perlcrc => $perlcrc );
    }

    # Before the second pass, which would report a mistyped option's value instead
    $perlcrc->validate_config_words;

    # Second pass, with the custom options: any other argument a usage error
    my $second_pass_cli_initial = App::perlc::CLI->new_from_argv( argv => $self->argv, perlcrc => $perlcrc );
    $self->cli_initial($second_pass_cli_initial);

    $perlcrc->validate_config_command;
    $perlcrc->process_config_list_and_delete;

    $self->merge_cli_final;
    $self->validate_script_id;

    # Lib dir in @INC, so custom plugins load
    lib->import( $self->lib_path->stringify );

    $self->process_plugins;

    # Last, so other options validated before being saved
    $perlcrc->process_config_add;

    # After perlc config add, which marks an empty lib dir as right with a .perlcrc
    $self->validate_lib_dir_has_packages;

    return;
}

# Sets lib_path from --lib or as found; dies with the usage error when none
sub find_lib_dir {
    my $self = shift;

    if ( defined( my $lib_dir = $self->cli_initial->lib_dir ) ) {
        _validate_lib_option($lib_dir);

        $self->lib_path( path($lib_dir) );

        return 1;
    }

    my ( $cwd_git_root, @cwd_lib_dirs ) = $self->search_cwd;
    my @inc_lib_dirs = $self->get_inc_lib_dirs( cwd_lib_dirs => \@cwd_lib_dirs );

    my $error_finding_lib_dir;

    # One branch per way lib dir is found, in order of preference
    if ( @cwd_lib_dirs > 1 ) {    ## no critic (ProhibitCascadingIfElse)
        my $cwd_lib_dir_list = join '', map {"    $_\n"} @cwd_lib_dirs;

        # All have a .perlcrc, or none
        if ( dir_contains_perlcrc( $cwd_lib_dirs[0] ) ) {
            $error_finding_lib_dir
                = "Found several lib directories with a .perlcrc from the cwd:\n" . $cwd_lib_dir_list . 'Choose one with --lib';
        } else {
            $error_finding_lib_dir
                = "No lib directory holds most of the modules in the git repository at $cwd_git_root:\n"
                . $cwd_lib_dir_list
                . 'Choose one with --lib, and save it with perlc config add';
        }

    } elsif ( @cwd_lib_dirs == 1 ) {
        my $lib_path = $cwd_lib_dirs[0];

        # Found from git's modules, not yet saved in .perlcrc
        my $is_unsaved = $cwd_git_root && !dir_contains_perlcrc($lib_path) && !$self->cli_initial->is_config_action('add');

        # Copies in @INC sharing a namespace: may load in place of modules missing here
        my $is_in_inc = any { -d && path($_)->realpath eq $lib_path->realpath } grep { !ref } @INC;
        my @copies
            = $is_in_inc
            ? ()
            : App::perlc::LibEntry->new( lib_dir => $lib_path )->lib_dirs_sharing_namespaces( among => \@inc_lib_dirs );

        # One notice for both; paths lined up so where clones differ stands out
        my $found_from = $is_unsaved ? "the modules in the git repository at $cwd_git_root" : 'the cwd';
        my $to_save    = $is_unsaved ? "To save it, run:\n    perlc config add\n"           : '';

        if (@copies) {
            my $inc_copies = join "\n           ", @copies;

            warn "Using the lib directory found from $found_from, not the copy in \@INC:\n"
                . "    cwd:   $lib_path\n"
                . "    \@INC:  $inc_copies\n"
                . "A module missing from the cwd's copy may load from the one in \@INC.\n"
                . "$to_save\n";
        } elsif ($is_unsaved) {
            # Relative, as the repository's path follows; the root itself in full
            my $lib_dir_in_repo
                = $lib_path eq $cwd_git_root
                ? $lib_path
                : $lib_path->relative($cwd_git_root);

            warn "Using the lib directory $lib_dir_in_repo, found from $found_from.\n$to_save\n";
        }

        $self->lib_path($lib_path);
        return 1;

    } elsif ($cwd_git_root) {
        # @INC not searched: cwd is in a git repo, other than any there
        $error_finding_lib_dir
            = "Found no lib directory from the modules in the git repository at $cwd_git_root.\n"
            . 'Choose the lib directory with --lib';

    } elsif ( @inc_lib_dirs > 1 ) {
        my $inc_lib_dir_list = join '', map {"    $_\n"} @inc_lib_dirs;

        $error_finding_lib_dir
            = "Found several lib directories with a .perlcrc in \@INC, as none was found from the cwd:\n"
            . $inc_lib_dir_list
            . 'Choose one with --lib';

    } elsif ( @inc_lib_dirs == 1 ) {
        warn "Using the lib directory $inc_lib_dirs[0] from \@INC, as none was found from the cwd.\n\n";
        $self->lib_path( $inc_lib_dirs[0] );
        return 1;
    }

    $error_finding_lib_dir ||= "Found no lib directory from the cwd or in \@INC.\nChoose one with --lib";

    App::perlc::UsageError->throw($error_finding_lib_dir);
}

sub _validate_lib_option {
    my $lib_dir = shift;

    my $lib_path = path($lib_dir);

    if ( !$lib_path->exists ) {
        App::perlc::UsageError->throw("The --lib $lib_path does not exist");
    }

    if ( !$lib_path->is_dir ) {
        App::perlc::UsageError->throw("The --lib $lib_path is not a directory");
    }

    return;
}

# Walk up from $dir (default cwd): lib dirs are subdirs with .perlcrc, sorted; else at
# a .git, never passed, the git root if it has a .perlcrc, or lib dirs from its modules:
# those with a .perlcrc, at any depth, else the one holding most modules, else all.
# Returns git root if lib dirs are from its modules, else undef; then lib dirs.
# Never another user's, as a .perlcrc can run commands: goes by the owner of $dir, not
# the user running perlc, who may be checking what root or a deploy user owns (#634).
# Dies with a usage error when it finds only those, rather than search further (#639).
sub search_cwd {
    my ( $self, $dir ) = @_;

    $dir = path( $dir || App::perlc::Path->cwd )->absolute;

    my $owner = $dir->owner;

    # Can't tell whose the cwd is, as below a dir this user can't enter
    return if $owner == -1;

    my $home_dir = App::perlc::Path->home_dir;

    my $cwd_git_root;
    my @found_lib_dirs;    # Whoever owns them

    while (1) {
        # Unreadable dir, as / under Termux, holds no lib dir: walk on (#475)
        my @children = eval { $dir->children };

        if ( @found_lib_dirs = sort grep { dir_contains_perlcrc($_) } @children ) {
            last;
        }

        my $is_git_root = App::perlc::Git->is_root($dir);

        # Never above the home dir: on Windows, where every owner is the same, all
        # that keeps the walk from other users' dirs
        my $is_home_dir = $home_dir && $dir->is_same_as($home_dir);

        if ( $is_git_root || $is_home_dir || $dir->parent->owner != $owner ) {
            # Its parent isn't searched, so it may itself be the lib dir
            if ( dir_contains_perlcrc($dir) ) {
                @found_lib_dirs = $dir;

            } elsif ($is_git_root) {
                $cwd_git_root = $dir;

                my $git            = App::perlc::Git->new( root => $dir );
                my @lib_dirs       = $git->lib_dirs_of_tracked_modules;
                my @saved_lib_dirs = grep { dir_contains_perlcrc($_) } @lib_dirs;
                my $main_lib_dir   = $git->lib_dir_of_most_tracked_modules;

                @found_lib_dirs
                    = @saved_lib_dirs ? @saved_lib_dirs
                    : $main_lib_dir   ? $main_lib_dir
                    :                   @lib_dirs;
            }

            last;
        }

        if ( $dir->is_rootdir ) {
            last;
        }

        $dir = $dir->parent;
    }

    my @cwd_lib_dirs = grep { App::perlc::Perlcrc->new( dir => $_ )->owner == $owner } @found_lib_dirs;

    if ( @found_lib_dirs && !@cwd_lib_dirs ) {
        my $found_lib_dir_list = join '', map {"    $_\n"} @found_lib_dirs;

        App::perlc::UsageError->throw( "Not using a lib directory when it or its .perlcrc has a different owner than the cwd:\n"
                . $found_lib_dir_list
                . 'Choose the lib directory with --lib' );
    }

    return ( $cwd_git_root, @cwd_lib_dirs );
}

# @INC dirs with a well-formed .perlcrc saving the namespaces there; others ignored
# with warning, as one in site_perl by mistake.  Each once; cwd_lib_dirs left out.
sub get_inc_lib_dirs {
    my ( $self, %args ) = @_;

    my $cwd_lib_dirs = delete $args{cwd_lib_dirs} || [];

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    # Seen: cwd lib dirs, then each dir, as @INC may hold one twice
    my %is_seen = map { $_->realpath => 1 } @$cwd_lib_dirs;

    my @inc_lib_dirs;

    for my $inc_path ( map { path($_) } grep { !ref } @INC ) {
        next if $inc_path eq '.';                    # search_cwd already searched it
        next if !$inc_path->is_dir;                  # @INC may list missing dirs
        next if $is_seen{ $inc_path->realpath }++;

        my $perlcrc = App::perlc::Perlcrc->new( dir => $inc_path );

        next if !$perlcrc->path->exists;

        # Load error names the file, as warning does: "it" instead
        if ( !eval { $perlcrc->load; 1 } ) {
            my $usage_error = App::perlc::UsageError->caught($@) or die $@;
            my $load_error  = "$usage_error";

            my $perlcrc_path = $perlcrc->path;
            $load_error =~ s/\A\Q$perlcrc_path\E /it /;

            warn "Ignoring $perlcrc_path in \@INC, as $load_error.\n";
            next;
        }

        # Usually installed by mistake with the modules, beside others
        if ( my $difference = $perlcrc->namespace_difference ) {
            warn "Ignoring @{[ $perlcrc->path ]} in \@INC, as $difference.\n"
                . "If it was installed by mistake with other modules, delete it.\n"
                . "If perlc should check $inc_path, run perlc config add --lib $inc_path to update it.\n\n";
            next;
        }

        push @inc_lib_dirs, $inc_path;
    }

    return @inc_lib_dirs;
}

# Defaults first, then each custom option as given, then the rest of the
# command line: command line replaces a default scalar, appends to default arrays
sub merge_cli_final {
    my $self = shift;

    my $cli_final = App::perlc::CLI->new;
    $cli_final->merge_cli( $self->perlcrc->default_cli );

    for my $given_custom_option ( @{ $self->cli_initial->given_custom_options } ) {
        my $custom_option = $self->perlcrc->custom_options->get( $given_custom_option->{name} );
        $cli_final->merge_cli( $custom_option->default_cli_for_value( $given_custom_option->{value} ) );
    }

    $cli_final->merge_cli( $self->cli_initial );
    $self->cli_final($cli_final);

    return;
}

sub process_plugins {
    my $self = shift;

    for my $cli_field ( $self->cli_final->meta->options_implemented_by_plugins ) {
        next if !$cli_field->is_specified( $self->cli_final );

        my $module = $cli_field->plugin_module;
        my $value  = $cli_field->get_value( $self->cli_final );

        if ( $cli_field->is_plugin_setting ) {
            my $plugin_method = $cli_field->plugin_setting;
            $self->process_plugin($module)->$plugin_method($value);

        } elsif ( $cli_field->is_list ) {
            for my $config_string (@$value) {
                # Checked once the value is filled in, when run
                next if $self->perlcrc->does_string_hold_value_token_being_added($config_string);

                $self->process_plugin( $module, $config_string );
            }

        } elsif ( $cli_field->is_flag ) {
            # --no-verbose given: no plugin
            $self->process_plugin($module) if $value;

        } else {
            confess "No way to process --@{[ $cli_field->option_name ]}, a string option implemented by a plugin";
        }
    }

    for my $module_and_config_string ( @{ $self->cli_final->plugin || [] } ) {
        my ( $module, $config_string ) = split /=/, $module_and_config_string, 2;

        # Module still loaded, its config string checked once filled in
        if ( defined $config_string && $self->perlcrc->does_string_hold_value_token_being_added($config_string) ) {
            undef $config_string;
        }

        $self->process_plugin( $module, $config_string );
    }

    return;
}

sub process_plugin {
    my ( $self, $module, $config_string ) = @_;

    my $plugin = $self->instance_for_plugin->{$module} ||= do {
        my $file = perl_pkg_to_file($module);

        if ( !eval { require $file; 1 } ) {
            ( my $indented_error = $@ ) =~ s/\n\z//;
            $indented_error =~ s/^/    /gm;

            App::perlc::UsageError->throw("Could not load --plugin $module:\n$indented_error");
        }

        my $instance = $module->instance;

        push @{ $self->plugins }, $instance;

        $instance;
    };

    if ( defined $config_string ) {
        $plugin->build_add_config($config_string);
    }

    return $plugin;
}

# Dies with the usage error when --script-id is not one plain filename component
sub validate_script_id {
    my $self = shift;

    my $script_id = $self->cli_final->script_id;

    # Part of a filename in shared tempdir
    if ( defined $script_id && $script_id !~ /\A[\w.-]+\z/ ) {
        App::perlc::UsageError->throw("--script-id $script_id may only contain letters, numbers, underscores, dashes, and dots.");
    }

    return;
}

# Dies with the usage error when the lib dir, likely the wrong one, has no
# packages and no .perlcrc.  Counts packages --ignore or a plugin leaves out: they
# may rightly leave none to check
sub validate_lib_dir_has_packages {
    my $self = shift;

    return if $self->perlcrc->path->exists;

    if ( !App::perlc::LibEntry->new( lib_dir => $self->lib_path )->contains_package ) {
        my $lib_path = $self->given_lib_path;

        App::perlc::UsageError->throw( "The lib directory $lib_path has no packages to check.\n"
                . "If it is the right directory, run perlc config add --lib $lib_path" );
    }

    return;
}

sub determine_script_id {
    my $self = shift;

    if ( defined( my $script_id = $self->cli_final->script_id ) ) {
        return $script_id;
    }

    my $git_root = $self->lib_path->parent;

    return if !App::perlc::Git->is_root($git_root);

    # Dir tells repos apart in shared tempdir; branch, work within one
    my $dir_name = $git_root->basename;

    my $branch = App::perlc::Git->new( root => $git_root )->branch or return $dir_name;
    $branch =~ s/[^\w.-]/-/g;

    # A worktree is often already named after its branch
    if ( $branch eq 'main' || $branch eq 'master' || index( $dir_name, $branch ) >= 0 ) {
        return $dir_name;
    }

    return "${dir_name}_$branch";
}

sub open_script {
    my $self = shift;

    # Why named script couldn't be written, if so
    my $unwritten;

    if ( my $script_id = $self->determine_script_id ) {
        my $script = $self->tempdir_path->child("perlc_${script_id}.pl");

        # Always a new file, private to its owner: another run may still be reading
        # the old one, and in a shared temp dir, it may be another user's link
        my $is_name_free = unlink($script) || $!{ENOENT};

        if ( $is_name_free && sysopen my $fh, $script, O_WRONLY | O_CREAT | O_EXCL, 0600 ) {
            $self->script_path($script);
            return $fh;
        }

        # As when another user on the same box owns it
        $unwritten = "$script could not be written: $!";
    }

    my $script_name = $self->tempdir_path->tempfile(
        TEMPLATE => "perlc_XXXXXX",
        SUFFIX   => '.pl',
        UNLINK   => 0,
    );

    warn "Writing the generated script to $script_name, as $unwritten.\n\n" if $unwritten;

    $self->script_path($script_name);

    my $fh = $script_name->openw;

    return $fh;
}

sub perlc_lib_dir {
    my $self = shift;

    my @package_name_parts = split /::/, __PACKAGE__;
    my $perlc_lib_dir      = path(__FILE__)->parent( scalar @package_name_parts )->realpath->stringify;

    return $perlc_lib_dir;
}

# Lib dir packages to compile check, as RelativeFiles: set up for, filtered,
# sorted, then finished with, each step after its own setup.
# build->relative_files: a copy as they stand at each, as filtering and
# sorting change @relative_files
sub packages_to_compile_check {
    my $self = shift;

    my @relative_files = map { App::perlc::RelativeFile->new( file => $_->file ) }
        App::perlc::LibEntry->new( lib_dir => $self->lib_path )->all_packages;

    App::perlc::Plugin->set_build( App::perlc::PluginBuild->new( relative_files => [@relative_files] ) );

    for my $setup_plugin ( grep { $_->can('on_build_setup') } @{ $self->plugins } ) {
        $setup_plugin->on_build_setup;
    }

    for my $filter_setup_plugin ( grep { $_->can('on_build_filter_setup') } @{ $self->plugins } ) {
        $filter_setup_plugin->on_build_filter_setup;
    }

    if ( my @filter_plugins = grep { $_->can('on_build_filter') } @{ $self->plugins } ) {
        @relative_files = grep {
            my $relative_file = $_;
            all { $_->on_build_filter($relative_file) } @filter_plugins;
        } @relative_files;
    }

    App::perlc::Plugin->set_build( App::perlc::PluginBuild->new( relative_files => [@relative_files] ) );

    for my $sort_setup_plugin ( grep { $_->can('on_build_sort_setup') } @{ $self->plugins } ) {
        $sort_setup_plugin->on_build_sort_setup;
    }

    # Always, as natural sort is the fallback
    {
        # One per build_sort_priority, as a tie would leave the order ambiguous
        my %sort_plugin_for_priority;

        for my $sort_plugin ( grep { $_->can('on_build_sort') } @{ $self->plugins } ) {
            my $priority = $sort_plugin->build_sort_priority;

            if ( my $same_priority_plugin = $sort_plugin_for_priority{$priority} ) {
                die "The plugins @{[ ref $same_priority_plugin ]} and @{[ ref $sort_plugin ]}"
                    . " both have build_sort_priority $priority, so their sort order is ambiguous.\n"
                    . "Drop one, or give one a different build_sort_priority.\n";
            }

            $sort_plugin_for_priority{$priority} = $sort_plugin;
        }

        # Highest build_sort_priority first
        my @sort_plugins = map { $sort_plugin_for_priority{$_} } sort { $b <=> $a } keys %sort_plugin_for_priority;

        # First plugin returning non-zero decides, else natural sort
        my $compare_sub = sub {
            my ( $relative_file_a, $relative_file_b ) = @_;

            for my $sort_plugin (@sort_plugins) {
                if ( my $cmp = $sort_plugin->on_build_sort( $relative_file_a, $relative_file_b ) ) {
                    return $cmp;
                }
            }

            # By dir first, so a dir's packages come before its subdirs'
            my $natural_cmp = natural_sort_cmp( $relative_file_a->dirname, $relative_file_b->dirname )
                || natural_sort_cmp( $relative_file_a->basename, $relative_file_b->basename );

            return $natural_cmp;
        };

        @relative_files = sort { $compare_sub->( $a, $b ) } @relative_files;
    }

    App::perlc::Plugin->set_build( App::perlc::PluginBuild->new( relative_files => [@relative_files] ) );

    for my $finish_plugin ( grep { $_->can('on_build_finish') } @{ $self->plugins } ) {
        $finish_plugin->on_build_finish;
    }

    App::perlc::Plugin->set_build(undef);

    return @relative_files;
}

1;

__END__

=head1 NAME

App::perlc - Compile check a whole Perl repository with a single perl -c

=head1 SYNOPSIS

    perlc --lib /path/to/repo/lib

=head1 DESCRIPTION

This is the implementation behind L<perlc>.  It generates one script that uses every module in a repository, and runs C<perl -wc> on that script.

See L<perlc> for the options, the .perlcrc configuration and the plugins.

=head1 SEE ALSO

L<perlc>, the command, and L<App::perlc::Plugin>, to write a plugin.

=head1 SUPPORT

Report bugs at L<https://github.com/tmhall/perlc/issues>.  Report security vulnerabilities as L<https://github.com/tmhall/perlc/security/policy> says.

=head1 SOURCE

L<https://github.com/tmhall/perlc>

=head1 AUTHOR

Miller Hall E<lt>tmhall@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Miller Hall E<lt>tmhall@cpan.orgE<gt>.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
