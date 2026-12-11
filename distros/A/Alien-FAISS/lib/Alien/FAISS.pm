package Alien::FAISS;

use strict;
use warnings;
use base qw(Alien::Base);

our $VERSION = '0.014';

sub Inline {
  my ($class, $lang) = @_;
  return unless defined $lang && $lang =~ /^(?:C|CPP|C\+\+|Pdlpp)$/i;
  return {
    AUTO_INCLUDE => '#include <faiss/IndexFlat.h>',
    INC          => $class->cflags,
    LIBS         => $class->libs,
  };
}

1;

__END__

=head1 NAME

Alien::FAISS - Find or build Meta FAISS vector search library for Perl

=head1 SYNOPSIS

    use Alien::FAISS;

    my $cflags = Alien::FAISS->cflags;
    my $libs   = Alien::FAISS->libs;

    # With ExtUtils::MakeMaker:
    use ExtUtils::MakeMaker;
    WriteMakefile(
        NAME => 'My::Binding',
        INC  => Alien::FAISS->cflags,
        LIBS => [ Alien::FAISS->libs ],
    );

    # With Inline::C / Inline::CPP:
    use Inline with => 'Alien::FAISS';

=head1 DESCRIPTION

C<Alien::FAISS> discovers a system installation of C<faiss> (via
C<pkg-config>, standard system paths, or Homebrew on macOS) and exposes
its compiler and linker flags through the standard L<Alien::Base>
interface.

=head1 INLINE SUPPORT

This module implements C<Inline> returning C<AUTO_INCLUDE>
(C<< #include <faiss/IndexFlat.h> >>), C<INC>, and C<LIBS> for use with
L<Inline::C>, L<Inline::CPP>, and L<Inline::Pdlpp>.

=head1 ENVIRONMENT

=over 4

=item C<ALIEN_FAISS_VERSION>

Override the Meta FAISS release tag downloaded during a C<share> install
(default: C<1.9.0>).

=back

=head1 TUTORIAL

    perl -MAlien::FAISS -e 'print "cflags: ", Alien::FAISS->cflags, "\nlibs:   ", Alien::FAISS->libs, "\n"'

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
