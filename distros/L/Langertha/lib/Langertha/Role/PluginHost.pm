package Langertha::Role::PluginHost;
# ABSTRACT: Role for objects that host plugins (Raider, Engine)
our $VERSION = '0.506';
use Moose::Role;
use Future::AsyncAwait;
use Langertha ();
use Log::Any qw( $log );
use Module::Runtime qw( is_module_name use_module );
use Scalar::Util qw( blessed );


has plugins => (
  is      => 'ro',
  isa     => 'ArrayRef',
  lazy    => 1,
  builder => '_build_plugins',
);


sub _build_plugins {
  my ( $self ) = @_;
  return $self->can('_sugar_plugins') ? $self->_sugar_plugins : [];
}

has plugin_instances => (
  is       => 'ro',
  isa      => 'ArrayRef',
  lazy     => 1,
  builder  => '_build_plugin_instances',
  # constructor key kept as the original private name (compat)
  init_arg => '_plugin_instances',
);


sub _plugin_instances { $_[0]->plugin_instances }

has plugin_args => (
  is      => 'ro',
  isa     => 'HashRef',
  lazy    => 1,
  builder => '_build_plugin_args',
);


has _legacy_plugin_args => (
  is        => 'ro',
  isa       => 'HashRef',
  init_arg  => '_plugin_args',
  predicate => '_has_legacy_plugin_args',
);

sub _build_plugin_args {
  my ( $self ) = @_;
  return $self->_has_legacy_plugin_args ? $self->_legacy_plugin_args : {};
}

sub _plugin_args { $_[0]->plugin_args }

sub _parse_plugin_specs {
  my ( $self ) = @_;
  my @raw = @{$self->plugins};
  my @specs;
  while (@raw) {
    my $item = shift @raw;
    if (ref $item && blessed($item) && $item->isa('Langertha::Plugin')) {
      push @specs, $item;
    } elsif (!ref $item && @raw && ref $raw[0] eq 'HASH') {
      push @specs, [ $item, shift @raw ];
    } elsif (!ref $item) {
      push @specs, $item;
    }
  }
  return @specs;
}

sub _build_plugin_instances {
  my ( $self ) = @_;
  $log->debugf("[%s] Loading %d plugin(s)", ref $self, scalar @{$self->plugins});
  my @instances;
  for my $spec ($self->_parse_plugin_specs) {
    if (ref $spec eq 'ARRAY') {
      my ($name, $args) = @$spec;
      my $class = $self->_resolve_plugin_name($name);
      push @instances, $class->new(%{$self->plugin_args}, %$args, host => $self);
    } elsif (ref $spec && $spec->isa('Langertha::Plugin')) {
      push @instances, $spec;
    } else {
      my $class = $self->_resolve_plugin_name($spec);
      push @instances, $class->new(%{$self->plugin_args}, host => $self);
    }
  }
  # Build event registry and validate dependencies
  my %provided;
  for my $plugin (@instances) {
    for my $event (@{$plugin->provides_events}) {
      $provided{$event} = ref $plugin;
    }
  }
  $self->{_event_providers} = \%provided;
  for my $plugin (@instances) {
    for my $event (@{$plugin->requires_events}) {
      next if $provided{$event};
      die "Plugin '" . ref($plugin) . "' requires event '$event' "
        . "but no loaded plugin provides it (via provides_events)";
    }
  }
  return \@instances;
}

sub _resolve_plugin_name {
  my ( $self, $name ) = @_;
  # +FullClass::Name — load directly, skip prefix search
  if ($name =~ s/^\+//) {
    use_module($name);
    return $name;
  }
  if ($name =~ /::/) {
    $self->_load_plugin_candidate($name);
    return $name if $name->isa('Langertha::Plugin');
  }
  for my $prefix ('Langertha::Plugin', 'LangerthaX::Plugin') {
    my $full = "${prefix}::${name}";
    return $full if $self->_load_plugin_candidate($full);
  }
  # Check if already loaded (e.g. inline/test classes)
  if ($name->can('new') && $name->isa('Langertha::Plugin')) {
    return $name;
  }
  die "Plugin '$name' not found (tried Langertha::Plugin::$name, LangerthaX::Plugin::$name)";
}

# True when $class loaded, false when no module of that name exists (or the
# name cannot be a module name) so the caller tries its next candidate. A
# module that exists but fails to load dies with its own error (k436), the
# split Langertha->resolve_engine_class makes for engines. The error is
# rethrown with die, unchanged: it already carries the plugin file's location,
# and croak would append the Moose accessor that built plugin_instances.
sub _load_plugin_candidate {
  my ( $self, $class ) = @_;
  return 0 unless is_module_name($class);
  return 1 if eval { use_module($class); 1 };
  my $err = $@;
  die $err unless Langertha::_is_missing_module_error($err, $class);
  return 0;
}

# --- Plugin event system ---

async sub fire_event_f {
  my ( $self, $event_name, @args ) = @_;
  $log->tracef("[%s] Firing event: %s", ref $self, $event_name);
  my $method = "on_${event_name}";
  my @results;
  for my $plugin (@{$self->plugin_instances}) {
    if ($plugin->can($method)) {
      push @results, await $plugin->$method(@args);
    }
  }
  return @results;
}



# --- Plugin hook dispatch ---

async sub plugin_pipeline_tool_call_f {
  my ( $self, $name, $input, @call ) = @_;
  for my $plugin (@{$self->plugin_instances}) {
    my @result = await $plugin->plugin_before_tool_call($name, $input, @call);
    return () unless @result;
    ( $name, $input ) = @result;
  }
  return ( $name, $input );
}


sub _plugin_pipeline_tool_call { shift->plugin_pipeline_tool_call_f(@_) }

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Langertha::Role::PluginHost - Role for objects that host plugins (Raider, Engine)

=head1 VERSION

version 0.506

=head1 DESCRIPTION

Shared role consumed by L<Langertha::Raider>, L<Langertha::Chat>,
L<Langertha::Embedder>, L<Langertha::ImageGen>, and engine classes to
provide a plugin system with lifecycle management and a custom event bus.

Plugins are instantiated lazily on first use. Each plugin receives the host
as its C<host> attribute. Short names are resolved to
C<Langertha::Plugin::$name> or C<LangerthaX::Plugin::$name>. Prefixing a
name with C<+> bypasses resolution and loads the class directly.

A plugin that exists but fails to load (syntax error, a dependency of its own
that is missing, an error at load time) makes the host die with Perl's own
load error; it is never reported as "not found". See L</plugins> for the
resolution order.

=head2 plugins

    plugins => ['Langfuse']
    plugins => [Langfuse => { trace_name => 'my-trace', auto_flush => 1 }]
    plugins => [$plugin_instance]

ArrayRef of plugin specifications. Each entry may be:

=over 4

=item * A short name string (resolved to C<Langertha::Plugin::$name> or
C<LangerthaX::Plugin::$name>)

=item * A short name followed by a HashRef of constructor args

=item * A fully qualified class name (with or without C<+> prefix)

=item * An already-instantiated L<Langertha::Plugin> object

=back

A name is resolved by trying candidates in this order: the name as given
(only when it contains C<::>), then C<Langertha::Plugin::$name>, then
C<LangerthaX::Plugin::$name>, then a package of that name that is already
loaded and is a L<Langertha::Plugin> (for classes defined inline without a
C<.pm> file). A candidate whose file does not exist moves on to the next
candidate. The first candidate whose file exists wins or dies: when it fails
to load (syntax error, a missing dependency of its own, an error at load
time) the host dies with Perl's own load error, unchanged, and the later
candidates are not tried. A name that matches nothing dies with
C<Plugin 'NAME' not found (tried ...)>.

Resolving the same broken plugin a second time in one process reports only
Perl's C<Attempt to reload ... aborted>; the original cause is in the first
error.

=head2 plugin_instances

    for my $plugin (@{ $host->plugin_instances }) {
      await $plugin->plugin_before_llm_call($conversation, $iteration);
    }

Read-only ArrayRef of the instantiated L<Langertha::Plugin> objects, in the
order given in L</plugins>. Built lazily on first access: short names are
resolved (see L</plugins>; a plugin that exists but fails to load dies with
its own load error), constructed with L</plugin_args> plus any per-plugin args
and C<< host => $self >>, and C<requires_events> is checked against the loaded
plugins' C<provides_events> (dies when a required event has no provider).
A host that runs its own hook chain (for example L<Langertha::Raider>)
iterates this list and calls the hook on each plugin itself.

C<_plugin_instances> remains an alias of this reader.

=head2 plugin_args

    plugins     => ['MyPlugin'],
    plugin_args => { verbose => 1 },

HashRef of constructor arguments passed to every plugin the host builds from
a name. Per-plugin args (C<< Name => { ... } >> in L</plugins>) win over these;
C<host> always wins. Already-instantiated plugin objects are not touched.

The older constructor key C<_plugin_args> is still accepted and used when
C<plugin_args> is not given; the C<_plugin_args> reader is an alias of this one.

=head2 fire_event_f

    my @results = await $host->fire_event_f('history_saved', $data);

Fires a custom event to all loaded plugins that implement
C<on_$event_name>. Returns a list of all plugin return values.
Plugins declare the events they provide via
L<Langertha::Plugin/provides_events> and the events they require via
L<Langertha::Plugin/requires_events>.

=head1 SEE ALSO

=over

=item * L<Langertha::Plugin> - Base class for all plugins

=item * L<Langertha::Plugin::Langfuse> - Observability plugin

=item * L<Langertha::Chat> - Chat wrapper that consumes this role

=item * L<Langertha::Embedder> - Embedder wrapper that consumes this role

=item * L<Langertha::ImageGen> - Image generation wrapper that consumes this role

=item * L<Langertha::Raider> - Autonomous agent that consumes this role

=back

=head2 plugin_pipeline_tool_call_f

    my $call = { id => $tool_call->id };
    my @next = await $host->plugin_pipeline_tool_call_f($name, $input, $call);
    return skipped_result() unless @next;
    my ( $tool_name, $tool_input ) = @next;

Runs C<plugin_before_tool_call> through every plugin in L</plugin_instances>,
in order, as a pipeline: each plugin receives the C<($name, $input)> the
previous one returned. Returns a Future resolving to the final
C<($name, $input)> pair, or to the empty list as soon as any plugin returns
the empty list, meaning the tool call is skipped (later plugins are not
asked). With no plugins it returns the arguments unchanged. A plugin's
failure fails the returned Future.

The optional third argument is the call HashRef described under
L<Langertha::Plugin/HOOK METHODS>; every plugin gets that same HashRef as
its third argument, whatever the previous plugin returned. A host that
passes it passes the same HashRef to C<plugin_after_tool_call>. Without it,
plugins are called with two arguments.

C<_plugin_pipeline_tool_call> remains an alias of this method.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/langertha/issues>.

=head2 IRC

Join C<#langertha> on C<irc.perl.org> or message Getty directly.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
