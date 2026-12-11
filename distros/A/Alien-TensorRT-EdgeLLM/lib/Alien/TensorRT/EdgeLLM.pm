package Alien::TensorRT::EdgeLLM;

use strict;
use warnings;
use base qw(Alien::Base);

our $VERSION = '0.014';

sub Inline {
  my ($class, $lang) = @_;
  return unless defined $lang && $lang =~ /^(?:C|CPP|C\+\+|Pdlpp)$/i;
  return {
    AUTO_INCLUDE => '#include <runtime/llmInferenceRuntime.h>',
    INC          => $class->cflags,
    LIBS         => $class->libs,
  };
}

1;

__END__

=head1 NAME

Alien::TensorRT::EdgeLLM - Find NVIDIA TensorRT-Edge-LLM libraries for Perl

=head1 SYNOPSIS

    use Alien::TensorRT::EdgeLLM;
    my $cflags = Alien::TensorRT::EdgeLLM->cflags;
    my $libs   = Alien::TensorRT::EdgeLLM->libs;

=head1 DESCRIPTION

C<Alien::TensorRT::EdgeLLM> discovers a system installation and exposes compiler/linker
flags via L<Alien::Base> and C<Inline> (C<AUTO_INCLUDE>).

=head1 ENVIRONMENT

The following environment variables are checked (in order) as additional install
prefixes (looking under C<include/> and C<lib/>) when probing for a system
TensorRT-Edge-LLM installation:

=over 4

=item C<EDGELLM_PREFIX>

Explicit installation prefix for TensorRT-Edge-LLM headers and libraries.

=item C<PERL_LOCAL_LIB_ROOT>

Standard L<local::lib> root; also falls back to C<$HOME/perl5> when present.

=back

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
