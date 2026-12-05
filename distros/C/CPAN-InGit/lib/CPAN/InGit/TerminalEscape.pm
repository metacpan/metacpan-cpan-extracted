package CPAN::InGit::TerminalEscape;
# ABSTRACT: PerlIO layer which makes control characters visible on a terminal
our $VERSION = '0.011'; # VERSION


use strict;
use warnings;

sub apply {
   my ($class, @handles)= @_;
   for my $fh (@handles) {
      binmode $fh, ':raw';
      binmode $fh, ":via($class)" if -t $fh;
   }
   return;
}

sub _escape {
   my ($bytes)= @_;
   $bytes =~ s{([\x00-\x08\x0B-\x1F\x7F]|\xC2[\x80-\x9F])}{
      length $1 == 2? sprintf('\u%04X', ord(substr $1, 1))
      : $1 eq "\x7F"? '^?' : '^'.chr(ord($1) + 64)
   }ge;
   return $bytes;
}

# PerlIO::via interface.  Nothing buffers above this layer, so WRITE receives the bytes of each
# print, and a character is only split across calls if a program prints part of one.

sub PUSHED {
   my ($class, $mode, $fh)= @_;
   return bless {}, $class;
}

sub WRITE {
   my ($self, $buf, $fh)= @_;
   print {$fh} _escape($buf) or return -1;
   return length $buf;
}

sub FLUSH { 0 }

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

CPAN::InGit::TerminalEscape - PerlIO layer which makes control characters visible on a terminal

=head1 SYNOPSIS

  CPAN::InGit::TerminalEscape->apply(\*STDOUT, \*STDERR);

=head1 DESCRIPTION

The command-line tools print names and contents that come from distributions and package
indexes, which could contain terminal control sequences that hide or rewrite what you see, or
reconfigure the terminal.  This L<PerlIO::via> layer replaces control characters in the bytes
written to a handle with visible text: C0 controls other than tab and newline in caret
notation (ESC becomes C<^[>, carriage return C<^M>), DEL as C<^?>, and the UTF-8 encoding of a
C1 control (U+0080 to U+009F) as C<\u009B> and so on.  Other bytes, including other UTF-8
characters, are written unchanged.

=head1 METHODS

=head2 apply

  CPAN::InGit::TerminalEscape->apply(@handles);

Switch each handle to binary (C<:raw>), and if it is a terminal, add this layer.  Output that
is redirected to a file or pipe is left exactly as written.

=head1 VERSION

version 0.011

=head1 AUTHOR

Michael Conrad <mike@nrdvana.net>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Michael Conrad, and IntelliTree Solutions.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
