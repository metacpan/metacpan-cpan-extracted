package Alien::TensorRT::EdgeLLM;

use strict;
use warnings;
use base qw(Alien::Base);

our $VERSION = '0.011';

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

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
