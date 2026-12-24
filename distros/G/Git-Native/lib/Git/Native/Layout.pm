# ABSTRACT: C struct layout of the libgit2 structs Git::Native reads and writes

package Git::Native::Layout;
our $VERSION = '0.007';
use strict;
use warnings;
use Carp ();
use Config ();

# Every offset and size Git::Native touches in a libgit2 struct is derived here
# from the width of a pointer (and of size_t), so a perl on a 4-byte-pointer
# platform (i686) gets the layout its libgit2 really has. The structs are
# padding-free apart from alignment to the pointer size:
#
#   git_remote_callbacks   unsigned version; then only function pointers
#                          (sideband_progress, completion, credentials,
#                          certificate_check, transfer_progress, update_tips,
#                          pack_progress, push_transfer_progress,
#                          push_update_reference, push_negotiation, transport,
#                          remote_ready, payload, ...)
#   git_fetch_options      unsigned version; git_remote_callbacks callbacks; ...
#   git_push_options       unsigned version; unsigned pb_parallelism;
#                          git_remote_callbacks callbacks; ...
#   git_push_update        char *src_refname; char *dst_refname;
#                          git_oid src; git_oid dst;       (20 bytes each)
#   git_remote_head        int local; git_oid oid; git_oid loid; char *name; ...
#   git_strarray           char **strings; size_t count;
#   git_signature          char *name; char *email; git_time when;
#                          git_time { int64 time; int offset; char sign; }
#
# The 64-bit values are the ones this distribution always hardcoded; the
# 32-bit values follow from the same rules.

sub _align { my ( $n, $a ) = @_; return $n % $a ? $n + $a - $n % $a : $n }

# Index of each pointer field in git_remote_callbacks, counted from the first
# pointer after `version` (verified against git_remote_init_callbacks' real struct in
# t/89-struct-layout.t).
my %CALLBACK_SLOT = (
  credentials           => 2,
  certificate_check     => 3,
  update_tips           => 5,
  push_update_reference => 8,
  push_negotiation      => 9,
  payload               => 12,
);

# layout( ptr_size => 8, size_t_size => 8 ) -> hashref of every offset.
# Both arguments default to this perl's platform.
sub layout {
  my %arg = @_;
  my $p   = $arg{ptr_size}    // $Config::Config{ptrsize};
  my $st  = $arg{size_t_size} // ( $arg{ptr_size} ? $p : $Config::Config{sizesize} // $p );
  Carp::croak "ptr_size must be 4 or 8, got $p" unless $p == 4 || $p == 8;
  Carp::croak "size_t_size must be 4 or 8, got $st" unless $st == 4 || $st == 8;

  # version is a 4-byte unsigned int; the first pointer follows at the
  # next multiple of the pointer size.
  my $first = _align( 4, $p );
  my %cb = map { $_ => $first + $CALLBACK_SLOT{$_} * $p } keys %CALLBACK_SLOT;

  my $oid = 20;
  return {
    ptr_size    => $p,
    size_t_size => $st,

    callbacks_credentials           => $cb{credentials},
    callbacks_certificate_check     => $cb{certificate_check},
    callbacks_update_tips           => $cb{update_tips},
    callbacks_push_update_reference => $cb{push_update_reference},
    callbacks_push_negotiation      => $cb{push_negotiation},
    callbacks_payload               => $cb{payload},

    # callbacks is embedded after `version` (fetch) or after `version` and
    # `pb_parallelism` (push), aligned like a struct of pointers.
    fetch_options_callbacks => _align( 4,     $p ),
    push_options_callbacks  => _align( 4 + 4, $p ),

    push_update_src_refname => 0,
    push_update_dst_refname => $p,
    push_update_src_oid     => 2 * $p,
    push_update_dst_oid     => 2 * $p + $oid,

    remote_head_name => _align( 4 + 2 * $oid, $p ),

    strarray_count => _align( $p, $st ),
    strarray_size  => _align( _align( $p, $st ) + $st, $p ),

    # git_time_t is 64 bit and git_signature starts with two pointers; 2 * $p
    # is a multiple of 8 on both widths, so the time is 8-aligned either way.
    signature_time   => 2 * $p,
    signature_offset => 2 * $p + 8,
    signature_size   => 2 * $p + 8 + 4,    # through git_time.offset
  };
}

my $DEFAULT;
sub default { return $DEFAULT //= layout() }

# --- pointer / size_t / int64 access at their real width -------------------

# The pack template for an unsigned integer of $width bytes in native byte
# order. 'J' is perl's UV, so it is only right where the UV is that wide.
sub _uint_template {
  my $width = shift;
  return 'L' if $width == 4;
  return 'J' if $width == 8 && $Config::Config{ivsize} == 8;
  Carp::croak "no $width-byte integer on a perl with ivsize $Config::Config{ivsize}";
}

sub pack_ptr {
  my ($value, $width) = @_;
  return pack _uint_template( $width // default()->{ptr_size} ), $value;
}
sub unpack_ptr {
  my ($bytes, $width) = @_;
  return unpack _uint_template( $width // length $bytes ), $bytes;
}

# git_time_t is signed 64 bit. Read it as two 32-bit halves so it works where
# perl has no 64-bit integers; a real timestamp is exact either way (below
# 2**53 as a double).
sub unpack_int64 {
  my ($bytes) = @_;
  my $little = unpack( 'C', pack( 'L', 1 ) ) == 1;
  my ( $hi, $lo );
  if ($little) { ( $lo, $hi ) = unpack 'L l', $bytes }
  else         { ( $hi, $lo ) = unpack 'l L', $bytes }
  return $hi * 4294967296 + $lo;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Git::Native::Layout - C struct layout of the libgit2 structs Git::Native reads and writes

=head1 VERSION

version 0.007

=head1 DESCRIPTION

Internal. The byte offsets and sizes of the libgit2 structs that
L<Git::Native::Remote>, L<Git::Native::Signature> and
L<Git::Native::Repository> build or read through raw memory, computed from the
size of a pointer instead of written down for one platform. C<t/89-struct-layout.t>
compares them with the structs libgit2 initialises itself.

=head2 layout

  my $l = Git::Native::Layout::layout( ptr_size => 4 );

A hashref of offsets and sizes for a platform with the given pointer width
(4 or 8) and C<size_t> width. Both default to this perl's.

=head2 default

The C<layout> of this perl's platform, computed once.

=head2 pack_ptr

  my $bytes = Git::Native::Layout::pack_ptr($pointer);

A pointer (or C<size_t>) as native bytes, C<$width> wide (default: the pointer width).

=head2 unpack_ptr

The inverse of C<pack_ptr>; the width defaults to the length of C<$bytes>.

=head2 unpack_int64

Reads a signed 64-bit integer from 8 native-order bytes as two 32-bit halves.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-git-native/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
