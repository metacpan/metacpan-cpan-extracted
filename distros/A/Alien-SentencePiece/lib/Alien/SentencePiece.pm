package Alien::SentencePiece;

use strict;
use warnings;
use base qw(Alien::Base);

our $VERSION = '0.011';

sub Inline {
  my ($class, $lang) = @_;
  return unless defined $lang && $lang =~ /^(?:C|CPP|C\+\+|Pdlpp)$/i;
  return {
    AUTO_INCLUDE => '#include <sentencepiece_processor.h>',
    INC          => $class->cflags,
    LIBS         => $class->libs,
  };
}

1;

__END__

=head1 NAME

Alien::SentencePiece - Find or build Google SentencePiece C++ library for Perl

=head1 SYNOPSIS

    use Alien::SentencePiece;

    my $cflags = Alien::SentencePiece->cflags;
    my $libs   = Alien::SentencePiece->libs;

    # With ExtUtils::MakeMaker:
    use ExtUtils::MakeMaker;
    WriteMakefile(
        NAME => 'My::Binding',
        INC  => Alien::SentencePiece->cflags,
        LIBS => [ Alien::SentencePiece->libs ],
    );

    # With Inline::C / Inline::CPP:
    use Inline with => 'Alien::SentencePiece';

=head1 DESCRIPTION

C<Alien::SentencePiece> discovers a system installation of C<sentencepiece> (via
C<pkg-config>, standard system paths, or Homebrew on macOS) and exposes
its compiler and linker flags through the standard L<Alien::Base>
interface.

=head1 INLINE SUPPORT

This module implements C<Inline> returning C<AUTO_INCLUDE>
(C<< #include <sentencepiece_processor.h> >>), C<INC>, and C<LIBS> for use with
L<Inline::C>, L<Inline::CPP>, and L<Inline::Pdlpp>.

=head1 TUTORIAL

    perl -MAlien::SentencePiece -e 'print "cflags: ", Alien::SentencePiece->cflags, "\nlibs:   ", Alien::SentencePiece->libs, "\n"'

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
