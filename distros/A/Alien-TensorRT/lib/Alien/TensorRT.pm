package Alien::TensorRT;

use strict;
use warnings;
use base qw(Alien::Base);

our $VERSION = '0.012';

sub Inline {
  my ($class, $lang) = @_;
  return unless defined $lang && $lang =~ /^(?:C|CPP|C\+\+|Pdlpp)$/i;
  return {
    AUTO_INCLUDE => '#include <NvInfer.h>',
    INC          => $class->cflags,
    LIBS         => $class->libs,
  };
}

1;

__END__

=head1 NAME

Alien::TensorRT - Find NVIDIA TensorRT and CUDA runtime libraries for Perl

=head1 SYNOPSIS

    use Alien::TensorRT;
    my $cflags = Alien::TensorRT->cflags;
    my $libs   = Alien::TensorRT->libs;

=head1 DESCRIPTION

C<Alien::TensorRT> discovers a system installation and exposes compiler/linker
flags via L<Alien::Base> and C<Inline> (C<AUTO_INCLUDE>).

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
