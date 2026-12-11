package Alien::MLPack;

use strict;
use warnings;
use base qw(Alien::Base);

our $VERSION = '0.014';

sub Inline {
  my ($class, $lang) = @_;
  return unless defined $lang && $lang =~ /^(?:C|CPP|C\+\+|Pdlpp)$/i;
  return {
    AUTO_INCLUDE => '#include <mlpack.hpp>',
    INC          => $class->cflags,
    LIBS         => $class->libs,
  };
}

1;

__END__

=head1 NAME

Alien::MLPack - Find or build mlpack and Armadillo C++ libraries for Perl

=head1 SYNOPSIS

    use Alien::MLPack;

    my $cflags = Alien::MLPack->cflags;
    my $libs   = Alien::MLPack->libs;

    # With ExtUtils::MakeMaker:
    use ExtUtils::MakeMaker;
    WriteMakefile(
        NAME => 'My::Binding',
        INC  => Alien::MLPack->cflags,
        LIBS => [ Alien::MLPack->libs ],
    );

    # With Inline::C / Inline::CPP:
    use Inline with => 'Alien::MLPack';

=head1 DESCRIPTION

C<Alien::MLPack> discovers a system installation of C<mlpack> (via
C<pkg-config>, standard system paths, or Homebrew on macOS) and exposes
its compiler and linker flags through the standard L<Alien::Base>
interface.

=head1 INLINE SUPPORT

This module implements C<Inline> returning C<AUTO_INCLUDE>
(C<< #include <mlpack.hpp> >>), C<INC>, and C<LIBS> for use with
L<Inline::C>, L<Inline::CPP>, and L<Inline::Pdlpp>.

=head1 TUTORIAL

    perl -MAlien::MLPack -e 'print "cflags: ", Alien::MLPack->cflags, "\nlibs:   ", Alien::MLPack->libs, "\n"'

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
