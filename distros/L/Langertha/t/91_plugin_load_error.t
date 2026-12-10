#!/usr/bin/env perl
# ABSTRACT: A plugin that exists but fails to load reports its own error, not "not found"

use strict;
use warnings;

use Test2::Bundle::More;
use Path::Tiny;

# k436: Role::PluginHost resolved plugin names inside a bare eval that
# swallowed every load failure, so a plugin with a syntax error (or a missing
# dependency) was reported as "Plugin 'X' not found" and the real error was
# lost. A name that matches no module still reads "not found" exactly as
# before; only a module that exists but fails to load now dies with its own
# error, the same split Langertha->resolve_engine_class makes for engines.

my $dir = Path::Tiny->tempdir;
unshift @INC, $dir->stringify;

sub write_module {
  my ( $file, $code ) = @_;
  my $path = $dir->child($file);
  $path->parent->mkpath;
  $path->spew_utf8($code);
}

write_module('Langertha/Plugin/K436Good.pm', <<'PERL');
package Langertha::Plugin::K436Good;
use Moose;
extends 'Langertha::Plugin';
__PACKAGE__->meta->make_immutable;
PERL

# The closing brace of oops() is missing: a compile-time syntax error.
my $broken_body = <<'PERL';
use Moose;
extends 'Langertha::Plugin';
sub oops {
  my ( $self ) = @_;
__PACKAGE__->meta->make_immutable;
PERL

write_module('Langertha/Plugin/K436Broken.pm',
  "package Langertha::Plugin::K436Broken;\n".$broken_body);
write_module('LangerthaX/Plugin/K436XBroken.pm',
  "package LangerthaX::Plugin::K436XBroken;\n".$broken_body);
write_module('K436/Broken/Plugin.pm',
  "package K436::Broken::Plugin;\n".$broken_body);

# Same short name twice: broken under Langertha::Plugin::, fine under
# LangerthaX::Plugin::.
write_module('Langertha/Plugin/K436Shadowed.pm',
  "package Langertha::Plugin::K436Shadowed;\n".$broken_body);
write_module('LangerthaX/Plugin/K436Shadowed.pm', <<'PERL');
package LangerthaX::Plugin::K436Shadowed;
use Moose;
extends 'Langertha::Plugin';
__PACKAGE__->meta->make_immutable;
PERL

# Dies at load time after extends: the class already isa Langertha::Plugin
# when the file-level require of an optional dependency fails.
write_module('K436/HalfLoaded/Plugin.pm', <<'PERL');
package K436::HalfLoaded::Plugin;
use Moose;
extends 'Langertha::Plugin';
require K436::No::Such::Optional;
__PACKAGE__->meta->make_immutable;
PERL

write_module('Langertha/Plugin/K436MissingDep.pm', <<'PERL');
package Langertha::Plugin::K436MissingDep;
use Moose;
use K436::No::Such::Dependency;
extends 'Langertha::Plugin';
__PACKAGE__->meta->make_immutable;
PERL

{
  package K436::Host;
  use Moose;
  with 'Langertha::Role::PluginHost';
  __PACKAGE__->meta->make_immutable;
}

# Plugins defined in the test file itself have no .pm on disk; they must keep
# resolving through the "already loaded" fallback.
{
  package K436InlinePlugin;
  use Moose;
  extends 'Langertha::Plugin';
  __PACKAGE__->meta->make_immutable;
}
{
  package K436::Inline::Plugin;
  use Moose;
  extends 'Langertha::Plugin';
  __PACKAGE__->meta->make_immutable;
}

# Builds a host and its plugin instances; returns the error, or undef.
sub load_error {
  my ( @plugins ) = @_;
  my $host = K436::Host->new( plugins => [@plugins] );
  return eval { $host->plugin_instances; 1 } ? undef : $@;
}

subtest 'a plugin that loads cleanly resolves by short name' => sub {
  my $host = K436::Host->new( plugins => ['K436Good'] );
  my $instances = $host->plugin_instances;
  is(scalar @$instances, 1, 'one instance');
  isa_ok($instances->[0], 'Langertha::Plugin::K436Good');
};

subtest 'short name, broken under Langertha::Plugin::' => sub {
  my $err = load_error('K436Broken');
  ok(defined $err, 'building the plugins dies');
  like($err, qr{syntax error at \S*Langertha/Plugin/K436Broken\.pm line \d+},
    'the syntax error of the plugin file comes through');
  unlike($err, qr/not found/, 'not reported as not found');
  like($err, qr/Compilation failed in require at \S+ line \d+\.\n\z/,
    'passed on unchanged: nothing appended after the require error');

  # Perl remembers the failed require: the next attempt dies with
  # "Attempt to reload". That must stay loud too, not decay into "not found"
  # (a long-running process builds hosts again and again).
  my $again = load_error('K436Broken');
  like($again, qr{Attempt to reload Langertha/Plugin/K436Broken\.pm aborted},
    'a second host still sees the load failure');
  unlike($again, qr/not found/, 'second attempt not reported as not found');
};

subtest 'short name, missing under Langertha::Plugin::, broken under LangerthaX::Plugin::' => sub {
  my $err = load_error('K436XBroken');
  ok(defined $err, 'building the plugins dies');
  like($err, qr{syntax error at \S*LangerthaX/Plugin/K436XBroken\.pm line \d+},
    'the LangerthaX candidate is still tried, and its syntax error comes through');
  unlike($err, qr/not found/, 'not reported as not found');
};

subtest 'short name, broken under Langertha::Plugin::, fine under LangerthaX::Plugin::' => sub {
  # The first candidate that exists wins or dies: no silent fallback past a
  # broken plugin to a different class of the same name.
  my $err = load_error('K436Shadowed');
  ok(defined $err, 'building the plugins dies instead of using the LangerthaX plugin');
  like($err, qr{syntax error at \S*Langertha/Plugin/K436Shadowed\.pm line \d+},
    'the syntax error of the Langertha::Plugin:: file comes through');
};

subtest 'fully qualified name, dies at load time after extends' => sub {
  # It already isa Langertha::Plugin, so before k436 the half-loaded class
  # was silently used.
  my $err = load_error('K436::HalfLoaded::Plugin');
  ok(defined $err, 'building the plugins dies');
  like($err, qr{Can't locate K436/No/Such/Optional\.pm in \@INC},
    'the failed require of the optional dependency comes through');
};

subtest 'fully qualified name, broken' => sub {
  my $err = load_error('K436::Broken::Plugin');
  ok(defined $err, 'building the plugins dies');
  like($err, qr{syntax error at \S*K436/Broken/Plugin\.pm line \d+},
    'the syntax error of the plugin file comes through');
  unlike($err, qr/not found/, 'not reported as not found');
};

subtest 'a plugin whose own dependency is missing' => sub {
  # The "Can't locate" here names the dependency, not the plugin: the plugin
  # exists, so this is a broken plugin, not a missing one.
  my $err = load_error('K436MissingDep');
  ok(defined $err, 'building the plugins dies');
  like($err, qr{Can't locate K436/No/Such/Dependency\.pm in \@INC},
    'the missing dependency is named');
  unlike($err, qr/not found/, 'not reported as plugin not found');
};

subtest 'a plugin that does not exist still reads "not found"' => sub {
  my $err = load_error('K436NoSuch');
  like($err,
    qr/\APlugin 'K436NoSuch' not found \(tried Langertha::Plugin::K436NoSuch, LangerthaX::Plugin::K436NoSuch\)/,
    'short name: unchanged not-found message');

  $err = load_error('K436::No::Such');
  like($err,
    qr/\APlugin 'K436::No::Such' not found \(tried Langertha::Plugin::K436::No::Such, LangerthaX::Plugin::K436::No::Such\)/,
    'fully qualified name: unchanged not-found message');

  $err = load_error('K436 No-Such');
  like($err, qr/\APlugin 'K436 No-Such' not found/,
    'a name that cannot be a module name: unchanged not-found message');
};

subtest 'plugins defined without a file still resolve' => sub {
  my $host = K436::Host->new( plugins => ['K436InlinePlugin', 'K436::Inline::Plugin'] );
  my $instances = $host->plugin_instances;
  is(scalar @$instances, 2, 'two instances');
  isa_ok($instances->[0], 'K436InlinePlugin');
  isa_ok($instances->[1], 'K436::Inline::Plugin');
};

done_testing;
