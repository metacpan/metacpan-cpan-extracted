package PDL::ML::Agent;

use 5.016;
use strict;
use warnings;
use PDL::ML::Agent::ToolRegistry;
use PDL::ML::Agent::Context;
use PDL::ML::Agent::Loop;
use PDL::ML::Agent::Trace;

our $VERSION = '0.002';

1;

__END__

=head1 NAME

PDL::ML::Agent - Pure-Perl agent runtime (turn loop, tools, context, tracing) for PDL::ML

=head1 SYNOPSIS

  use PDL::ML::Agent;

  my $tools = PDL::ML::Agent::ToolRegistry->new;
  $tools->register(
      name        => 'add',
      description => 'Add two numbers',
      execute     => sub { my ($args) = @_; $args->{a} + $args->{b} },
  );

  my $ctx  = PDL::ML::Agent::Context->new(system_prompt => 'You are helpful.');
  my $loop = PDL::ML::Agent::Loop->new(
      tools    => $tools,
      context  => $ctx,
      provider => sub { my ($messages, $schemas) = @_; { text => 'Done.' } },
  );
  my $res = $loop->run('Compute 2 + 2');

=head1 STATUS

This module is experimental; its API may change as the PDL::ML ecosystem evolves.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
