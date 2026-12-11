package Alien::LiteRT;

use strict;
use warnings;
use base qw(Alien::Base);

our $VERSION = '0.014';

sub Inline {
  my ($class, $lang) = @_;
  return unless defined $lang && $lang =~ /^(?:C|CPP|C\+\+|Pdlpp)$/i;
  return {
    AUTO_INCLUDE => '#include <tensorflow/lite/interpreter.h>',
    INC          => $class->cflags,
    LIBS         => $class->libs,
  };
}

1;

__END__

=head1 NAME

Alien::LiteRT - Find or build LiteRT (TensorFlow Lite) and optional Coral Edge TPU libraries for Perl

=head1 SYNOPSIS

    use Alien::LiteRT;
    my $cflags = Alien::LiteRT->cflags;
    my $libs   = Alien::LiteRT->libs;

=head1 DESCRIPTION

C<Alien::LiteRT> discovers a system installation and exposes compiler/linker
flags via L<Alien::Base> and C<Inline> (C<AUTO_INCLUDE>).

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
