package App::perlc::Plugin;

use strict;
use warnings;

use App::perlc::Runtime;
use App::perlc::Util qw(lazy_confess);

# ------------------------------------------------------------------------------
# Class methods

# Singleton of each plugin class
{
    my %instance_for_class;

    sub instance {
        my $class = shift;

        my $instance = $instance_for_class{$class} ||= $class->new;

        return $instance;
    }

    # Make $plugin the instance, as the generated script does with those the
    # build stored
    sub set_instance {
        my ( $class, $plugin ) = @_;

        $instance_for_class{$class} = $plugin;

        return;
    }

    # Next instance call builds a fresh one
    sub clear_instance {
        my $class = shift;

        delete $instance_for_class{$class};

        return;
    }
}

# Plugins' view of the build, outside any plugin's hash, so never written
# into the generated script.  Set by App::perlc only while build hooks run.
{
    my $plugin_build;

    sub build {
        return $plugin_build || lazy_confess('build is only for build hooks, while perlc builds the generated script');
    }

    sub set_build {
        my ( $class, $given_plugin_build ) = @_;

        $plugin_build = $given_plugin_build;

        return;
    }
}

# Plugins' view of the generated script's run, outside any plugin's hash, so
# never written into the script.  Set by App::perlc::Runtime there, so unset
# at build.
{
    my $plugin_runtime;

    sub runtime {
        return $plugin_runtime || lazy_confess('runtime is only for runtime hooks, in the generated script');
    }

    sub set_runtime {
        my ( $class, $given_plugin_runtime ) = @_;

        $plugin_runtime = $given_plugin_runtime;

        return;
    }
}

# A bad configuration: perlc prints it, pointing to --help.  Qualified, as an
# imported throw_usage_error would replace this method.
sub throw_usage_error {
    shift;    # $self is unneeded.

    goto &App::perlc::Util::throw_usage_error;
}

# ------------------------------------------------------------------------------
# Constructor

sub new {
    my $class = shift;

    my $plugin = bless { config => [] }, $class;

    return $plugin;
}

# ------------------------------------------------------------------------------
# Instance methods

sub config {
    my $self = shift;

    return $self->{config};
}

sub build_add_config {
    my ( $self, $value ) = @_;

    push @{ $self->{config} }, $value;

    return;
}

# Default for on_build_sort implementers
sub build_sort_priority {
    return 0;
}

# Runtime hooks this plugin uses: by default, those its class implements.
# Override when one depends on the configuration.
sub runtime_hooks {
    my $self = shift;

    my @runtime_hooks = grep { $self->can($_) } App::perlc::Runtime::RUNTIME_HOOKS();

    return @runtime_hooks;
}

1;

__END__

=head1 NAME

App::perlc::Plugin - Base class for perlc plugins

=head1 SYNOPSIS

    package My::Plugin::SetEnv;

    use strict;
    use warnings;

    use parent 'App::perlc::Plugin';

    # Each config NAME=value, set in %ENV before any package is used
    sub build_add_config {
        my ( $self, $assignment ) = @_;

        if ( $assignment !~ /\A\w+=/ ) {
            $self->throw_usage_error("My::Plugin::SetEnv: '$assignment' is not NAME=value");
        }

        return $self->SUPER::build_add_config($assignment);
    }

    sub on_runtime_setup {
        my $self = shift;

        for my $assignment ( @{ $self->config } ) {
            my ( $name, $value ) = split /=/, $assignment, 2;

            $ENV{$name} = $value;
        }

        return;
    }

    1;

Then, with My/Plugin/SetEnv.pm in the lib directory or in @INC:

    perlc --plugin My::Plugin::SetEnv=TZ=UTC --plugin My::Plugin::SetEnv=LANG=C

=head1 DESCRIPTION

A perlc plugin is a subclass of App::perlc::Plugin, added with --plugin, that takes part in the compile check by implementing any of the L</HOOKS>.  Many of perlc's own options, such as --ignore and --isolated-namespace, are plugins too.

=head1 CONFIGURATION

A plugin is given as C<--plugin Module=configuration>.  Everything after the first "=" is one string, passed to build_add_config, described under L</METHODS>.  With no "=", build_add_config is not called.  perlc makes one instance of each plugin class, so giving --plugin again for the same module calls build_add_config again, and the configuration accumulates in the order given.

One string for each --plugin is all the configuration a plugin gets.  A plugin needing structure parses the string itself, as --env-override-json does with JSON, or takes one value per --plugin, as --ignore does.  A plugin can't add options of its own, but a user can save a custom option that gives it a configuration, with a value filled in for a TOKEN.  See L<perlc/SAVED CONFIGURATION>.

=head1 HOOKS

Each hook is a method a plugin may implement.  Plugins are called in the order they were added: perlc's own plugins by option name, then each --plugin in the order given.  on_build_sort is the exception; see below.

The hooks are given L<App::perlc::RelativeFile> objects, each for a package or a namespace in the lib directory.  perlc builds them; plugins only read them.

=head2 Build hooks

These are called by perlc while it builds the generated script.  Filtering and sorting each have a setup hook, called once just before the step, which sees the packages as that step will.

=over 4

=item on_build_setup()

Called once, before any other build hook.  Every build_add_config has been called by then.

=item on_build_filter_setup()

Called once, just before filtering.

=item on_build_filter( $relative_file )

Called once for each package found in the lib directory.  Returns true if the package should be used.  A package is used only if every plugin returns true for it.

=item on_build_sort_setup()

Called once, just before sorting, such as to work out an order that depends on the whole list.

=item on_build_sort( $relative_file_a, $relative_file_b )

Compares two packages, returning -1, 0 or 1 like cmp.  The on_build_sort hooks are called in order of L</build_sort_priority>, highest first, and the first non-zero result decides.  perlc dies before sorting if two plugins with on_build_sort have the same priority.  When every plugin returns 0, packages are in a natural sort of the directory, then the file name, so a directory's packages come before its subdirectories'.

=item on_build_finish()

Called once, after sorting, as the last build hook.  L</build> gives the packages in their final order.

=back

=head2 Runtime hooks

These are called by the generated script, in the process that compile checks the repository, in this order:

=over 4

=item on_runtime_setup()

Called once, as the script starts, before any package is used.

=item on_runtime_namespace_start( $namespace )

Called once for each namespace with a package used, before the first package in it, or beneath it, is used.  Its packages may not all come next, as sorting can mix namespaces.

=item on_runtime_preprocess_use( $file_being_checked )

Called before each package is used.

=item on_runtime_require( $file_being_checked, $required_file )

Called whenever any code requires a ".pm" file in the lib directory, even one already loaded, before the file loads.  Die to reject it.  $file_being_checked is the package the script is using, as given to on_runtime_preprocess_use, or undef for a require outside those uses, such as in on_runtime_setup or a --setup-do file.

For this hook, perlc overrides CORE::GLOBAL::require, but only when a plugin lists the hook in L</runtime_hooks>.  perlc fails if something else, such as a debugger, already overrides it.  Before Perl 5.16, a C<require> with no argument may crash perl while it is overridden (perl #78260).

=item on_runtime_postprocess_use( $file_being_checked )

Called after each package is used.

=item on_runtime_finish()

Called once, after the last package is used.  It is not called when a package fails to compile.

=back

=head2 Plugins in the generated script

A plugin with any runtime hook is written into the generated script with Data::Dumper, as its build hooks left it, and runs there without perlc or perlc's own dependencies.  So:

=over 4

=item *

Its state must be plain data in the instance's hash: no code refs, file handles or the like.

=item *

Anything it loads is loaded before the repository's modules, and can hide a use missing from the repository's code.  So its build methods, those named build_ or on_build_, require their modules lazily, and it is a plain blessed hash, like App::perlc::Plugin, not built with Moose or Moo.

=item *

A runtime plugin's helper module can't be found with C<perl -I>, which perlc doesn't pass on to the script.  Put its directory in PERL5LIB instead.

=item *

The script is written to the shared temporary directory, so anything that shouldn't be saved there, such as a command's output, is worked out in on_runtime_setup rather than kept in its state.

=back

A plugin with only build hooks never runs in the compile check, so it can use any module.

=head1 METHODS

=over 4

=item build_add_config( $configuration )

Called with the string after "=" for each --plugin naming this class.  The default stores it, for L</config> to return.  Override it to validate the configuration, so that a bad value fails before the generated script is built, and call C<$self-E<gt>SUPER::build_add_config( $configuration )> to store it.  For a bad value, call throw_usage_error.

=item throw_usage_error( $message )

Dies with $message, which perlc prints, pointing to --help.  Call it for a bad configuration, as in the L</SYNOPSIS>.

=item config

Returns an array reference of each configuration added, in the order given.

=item build

In a build hook, returns the build.  It dies anywhere else.  The build has these methods:

=over 4

=item *

lib_path returns the lib directory's absolute path.

=item *

relative_files returns the packages as they stand when the hook is called: every package found until filtering is done, then those kept, and in on_build_finish, those in their final order.

=back

=item runtime

In a runtime hook, returns the generated script's runtime.  It dies at build time.  The runtime has these methods:

=over 4

=item *

lib_path returns the lib directory's absolute path, as added to @INC, so it begins the %INC paths of the packages loaded from it.

=item *

package_count returns the number of packages the generated script uses.

=back

=item build_sort_priority

Returns a static integer: the order in which on_build_sort hooks are called, highest first.  It is 0 by default.  --isolated-namespace uses 100, L<App::perlc::Plugin::SortMostUsed> 50, and L<App::perlc::Plugin::SortShuffle> -50.

=item runtime_hooks

Returns the names of the runtime hooks this plugin uses, by default every one its class implements.  Override it to leave out a hook a configuration doesn't need, such as on_runtime_require, as --isolated-namespace does without --isolated-namespace-require.

=back

=head1 SEE ALSO

L<App::perlc::RelativeFile>, the type the hooks are given, and L<perlc>.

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
