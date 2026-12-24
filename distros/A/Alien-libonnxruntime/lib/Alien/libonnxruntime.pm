package Alien::libonnxruntime;

use strict;
use warnings;
use base qw(Alien::Base);

our $VERSION = '0.016';

sub Inline {
  my ($class, $lang) = @_;
  return unless defined $lang && $lang =~ /^(?:C|CPP|C\+\+|Pdlpp)$/i;
  return {
    AUTO_INCLUDE => '#include <onnxruntime_c_api.h>',
    INC          => $class->cflags,
    LIBS         => $class->libs,
  };
}

1;

__END__

=head1 NAME

Alien::libonnxruntime - Find or build ONNX Runtime C library for Perl

=head1 SYNOPSIS

    use Alien::libonnxruntime;

    my $cflags = Alien::libonnxruntime->cflags;
    my $libs   = Alien::libonnxruntime->libs;

    # With ExtUtils::MakeMaker:
    use ExtUtils::MakeMaker;
    WriteMakefile(
        NAME => 'My::Binding',
        INC  => Alien::libonnxruntime->cflags,
        LIBS => [ Alien::libonnxruntime->libs ],
    );

    # With Inline::C / Inline::CPP:
    use Inline with => 'Alien::libonnxruntime';

=head1 DESCRIPTION

C<Alien::libonnxruntime> discovers a system installation of C<onnxruntime> via
C<pkg-config> (C<libonnxruntime.pc>, including Homebrew on macOS) and falls back
to downloading the official C<Microsoft.ML.OnnxRuntime> NuGet binary package
for the host architecture (Linux x64/arm64, macOS arm64/x64, Windows x64/arm64).
The NuGet C<index.json> share-install strategy is adapted from
L<Alien::onnxruntime> (0.2) by Yegor Korablev (C<EGOR>), licensed under
C<Perl_5> (Artistic-1.0-Perl OR GPL-1.0-or-later).

=head1 ENVIRONMENT

=over 4

=item C<ONNXRUNTIME_ROOT>

Optional prefix directory of a preinstalled ONNX Runtime distribution (for
example, an unpacked official release archive or MacPorts prefix under
F</opt/local>) containing F<include/onnxruntime_c_api.h> (or
F<include/onnxruntime/onnxruntime_c_api.h>) and F<lib/>. When set, this prefix
is used as a C<system> install instead of invoking C<pkg-config>, and
C<-Wl,-rpath,$ONNXRUNTIME_ROOT/lib> is automatically appended on macOS and
Linux (required on macOS because the official C<.dylib> uses an C<@rpath>
install name).

=item C<PKG_CONFIG_PATH>

When C<ONNXRUNTIME_ROOT> is unset, C<Alien::libonnxruntime> probes for
C<libonnxruntime.pc> via C<pkg-config>. Point C<PKG_CONFIG_PATH> at any custom
prefix (such as MacPorts F</opt/local/lib/pkgconfig> or a directory containing
a local F<libonnxruntime.pc>, including C<-Wl,-rpath,${prefix}/lib> in C<Libs>
on macOS).

=item C<ALIEN_ONNXRUNTIME_VERSION>

Optional version string (e.g. C<1.27.1>) pinning the NuGet release downloaded
during a C<share> install. When unset, the latest stable release listed in the
NuGet C<index.json> feed is selected.

=back

=head1 INLINE SUPPORT

This module implements C<Inline> returning C<AUTO_INCLUDE>
(C<< #include <onnxruntime_c_api.h> >>), C<INC>, and C<LIBS> for use with
L<Inline::C>, L<Inline::CPP>, and L<Inline::Pdlpp>.

=head1 TUTORIAL

    perl -MAlien::libonnxruntime -e 'print "cflags: ", Alien::libonnxruntime->cflags, "\nlibs:   ", Alien::libonnxruntime->libs, "\n"'

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
