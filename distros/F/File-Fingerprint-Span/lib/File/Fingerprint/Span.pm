package File::Fingerprint::Span;

#
#    Copyright (C) 2026 Colin Faber
#
#    This program is free software: you can redistribute it and/or modify
#    it under the terms of Perl itself.
#
#        Original author: Colin Faber <cfaber@fpsn.net>
# Original creation date: 12/25/2026
#                Version: $Id: Span.pm,v 1.00 2026/12/25 00:00:00 cfaber Exp $
#

# Version number - cvs automagically updated.
our $VERSION = '1.01';

use strict;

use Math::Random::MT;
use Digest::CRC qw[ crc32 crc64 ];

require 5.008;

# One sequential read of the head. Long enough to cover the tag and header
# bytes that used to hide from File::Fingerprint::Huge.
use constant HEAD => 256 * 1024;

# One seek at the end. Long enough for a short trailer or ID3v1 tag.
use constant TAIL => 4096;

# Read the whole file when both ends would cover it.
use constant FULL_LIMIT => HEAD + TAIL;

use constant WINDOW  => 8;
use constant WINDOWS => 8;

=head1 NAME

File::Fingerprint::Span

=head1 DESCRIPTION

File::Fingerprint::Span builds a stable identity for one file. A short file
is hashed in full. A large file is hashed from its size, both ends, and a
few small windows in the middle, so the read stays small.

This is the successor to L<File::Fingerprint::Huge>. That module reads 100
fixed 8-byte spots and collides for short files, for same-size files that
differ only in a gap, and for every file whose sampled bytes are the same
value. A Span fingerprint is not comparable to a Huge fingerprint.

Identical files match. Two files of different lengths match only if the
digest of those bytes collides. On a large file, a change outside the head,
the tail, and the middle windows does not change the fingerprint.

=head1 SYNOPSIS

 #!/usr/bin/perl
 use File::Fingerprint::Span;

 my $fp = File::Fingerprint::Span->new("/largefile");
 my $md5 = $fp->fp_md5hex;

 print $md5 . "\n";

 exit;

=head1 ALGORITHM

The fingerprint is a digest of one buffer. The buffer always starts with
the file size, then the bytes that were read.

The size is stored as two little-endian 32-bit words, low word then high
word. A sampled file would otherwise hash the same bytes for every length
of identical fill, so two zero-filled files of different sizes would share
one fingerprint. The size word stops that.

A missing path, a short read, or a failed seek returns undef from every
fingerprint method. An empty file is a real file: its buffer is the size
word and nothing else.

When the file is at or under C<FULL_LIMIT> (the head plus the tail, 266240
bytes), or at or under the configured head plus tail, the whole file is
read once from the start. One sequential read is cheaper than seeking, and
both ends would cover the file anyway. Every byte is in the digest, so any
change changes the fingerprint.

Above that limit the read is:

=over

=item 1.

The first C<head> bytes. The default is 262144 (256 KiB). Tag and container
headers live here, and one sequential read picks them up.

=item 2.

C<windows> distinct windows of C<window> bytes from the middle. The defaults
are 8 windows of 8 bytes. The middle starts at C<head> and stops C<tail>
bytes before the end. Indexes are chosen with a partial Fisher-Yates shuffle
over a Mersenne Twister seeded with both 32-bit halves of the file size, so
a size 4 GiB larger does not reuse the low half's pattern. The indexes are
sorted and the windows are read in file order. When the middle has fewer
windows than requested, every window is read and the generator is not used.

=item 3.

The tail, from the first byte after the last full window through EOF. That
is the last C<tail> bytes (default 4096) plus any partial window that did
not fill C<window> bytes. Those leftover bytes sit just in front of the
tail, and reading them with the tail leaves no gap there.

=back

The three digest methods hash that same buffer. C<fp_md5hex> is the one to
store. C<fp_crc32> and C<fp_crc64> are the same bytes under a shorter digest.

Nothing here reads the path, the name, or the inode. Two copies of the same
bytes produce the same fingerprint. A change that falls only in a middle
window that was not selected does not.

Options on C<new> replace the defaults. They are positive integers. The
defaults are the values above.

=head1 METHODS

=head2 new(file, \%opt)

Create an object for B<file>. The file is not opened until a fingerprint
is requested. The second argument is optional.

Options, all positive integers:

=over

=item full_limit

Hash the whole file at this size or below. Default 266240, the head plus the tail.

=item head

Bytes always read from the start of a larger file. Default 262144.

=item tail

Bytes always read from the end of a larger file. Default 4096. A partial
window left in front of the tail is read with it.

=item window

Bytes in one middle sample. Default 8.

=item windows

How many middle samples to read. Default 8. Fewer are read when the
middle has fewer windows, and the file is then covered in full.

=back

Dies when an option is missing or not a positive integer.

=cut

sub new {
	my ($class, $file, $opt) = @_;
	$opt = {} if ref($opt) ne 'HASH';

	my $self = bless {
		file       => $file,
		full_limit => _opt($opt, 'full_limit', FULL_LIMIT),
		head       => _opt($opt, 'head', HEAD),
		tail       => _opt($opt, 'tail', TAIL),
		window     => _opt($opt, 'window', WINDOW),
		windows    => _opt($opt, 'windows', WINDOWS),
	}, $class;

	for my $key (qw(full_limit head tail window windows)){
		my $val = $self->{$key};
		die "File::Fingerprint::Span $key must be a positive integer\n"
			if !defined $val || $val !~ /^[1-9][0-9]*$/;
	}

	return $self;
}

=head2 fp_file(filename)

Fingerprint B<filename> on the next call. Returns 1.

=cut

sub fp_file {
	my ($self, $file) = @_;
	$self->{file} = $file;
	return 1;
}

=head2 fp_plan()

Return the reads the next fingerprint will make, or undef when the path
cannot be stat'd.

The hash has C<mode>, C<size>, and C<reads>. C<mode> is C<full> or
C<sample>. C<reads> is a list of C<[offset, length]> pairs in file order.
The pairs do not overlap. In C<sample> mode the first pair is the head,
the last pair is the tail, and the pairs between them are the middle
windows.

=cut

sub fp_plan {
	my ($self) = @_;
	my $size = _size($self->{file});
	return if !defined $size;

	my $head = $self->{head};
	my $tail = $self->{tail};
	if($size <= $self->{full_limit} || $size <= $head + $tail){
		return {
			mode  => 'full',
			size  => $size,
			reads => $size ? [[0, $size]] : [],
		};
	}

	my $window = $self->{window};
	my $middle = $size - $head - $tail;
	my $nwin = int($middle / $window);
	my @ix = _pick_indexes($size, $nwin, $self->{windows});
	my $tail_at = $head + $nwin * $window;

	return {
		mode => 'sample',
		size => $size,
		reads => [
			[0, $head],
			(map { [$head + $_ * $window, $window] } @ix),
			[$tail_at, $size - $tail_at],
		],
	};
}

=head2 fp_sample()

Return the bytes that are hashed: the 8-byte size word, then each planned
read. Undef when the file cannot be read in full at those offsets.

=cut

sub fp_sample {
	my ($self) = @_;
	my $plan = $self->fp_plan;
	return if !$plan;

	open my $fh, '<:raw', $self->{file} or return;
	my $body = '';
	for my $read (@{ $plan->{reads} }){
		my $part = _read_exact($fh, $read->[0], $read->[1]);
		if(!defined $part){
			close $fh;
			return;
		}
		$body .= $part;
	}
	close $fh;

	return _size_word($plan->{size}) . $body;
}

=head2 fp_md5hex()

MD5 hex digest of L</fp_sample()>, or undef. This is the fingerprint to store.
It is 32 hexadecimal characters.

=cut

sub fp_md5hex {
	my ($self) = @_;
	my $sample = $self->fp_sample;
	return if !defined $sample;
	require Digest::MD5;
	return Digest::MD5::md5_hex($sample);
}

=head2 fp_crc32()

CRC32 of L</fp_sample()>, or undef. Same bytes as L</fp_md5hex()>, shorter digest.

=cut

sub fp_crc32 {
	my ($self) = @_;
	my $sample = $self->fp_sample;
	return if !defined $sample;
	return crc32($sample);
}

=head2 fp_crc64()

CRC64 of L</fp_sample()>, or undef. Same bytes as L</fp_md5hex()>, shorter digest.

=cut

sub fp_crc64 {
	my ($self) = @_;
	my $sample = $self->fp_sample;
	return if !defined $sample;
	return crc64($sample);
}

=head1 INTERNAL

These routines are not part of the public API.

=head2 _opt(opt, key, default)

Internal. Return C<opt->{key}> when that key was passed, otherwise C<default>.

=cut

sub _opt {
	my ($opt, $key, $default) = @_;
	return exists $opt->{$key} ? $opt->{$key} : $default;
}

=head2 _size_word(size)

Internal. Pack C<size> as two little-endian 32-bit words, low word then
high word. This is the prefix of every hashed buffer.

=cut

sub _size_word {
	my ($size) = @_;
	my $lo = $size % 4294967296;
	my $hi = int($size / 4294967296);
	return pack('V2', $lo, $hi);
}

=head2 _size(file)

Internal. Return the byte size of C<file>, or undef when the path cannot
be stat'd.

=cut

sub _size {
	my ($file) = @_;
	return if !defined $file;
	my @st = stat($file);
	return if !@st;
	return $st[7];
}

=head2 _read_exact(fh, offset, length)

Internal. Seek to C<offset> and read exactly C<length> bytes. Returns the
bytes, an empty string when C<length> is 0, or undef on a failed seek or a
short read.

=cut

sub _read_exact {
	my ($fh, $off, $len) = @_;
	return '' if $len == 0;
	return if !seek($fh, $off, 0);
	my $buf = '';
	while(length($buf) < $len){
		my $chunk;
		my $n = read($fh, $chunk, $len - length($buf));
		return if !defined $n || $n == 0;
		$buf .= $chunk;
	}
	return $buf;
}

=head2 _pick_indexes(size, nwin, want)

Internal. Draw C<want> distinct window indexes from C<0 .. nwin-1> and
return them in ascending order. The generator is a Mersenne Twister seeded
with both 32-bit halves of C<size>. When C<nwin> is 0, returns an empty
list. When C<want> is at least C<nwin>, returns every index and does not
touch the generator.

=cut

sub _pick_indexes {
	my ($size, $nwin, $want) = @_;
	return () if $nwin <= 0;
	$want = $nwin if $want > $nwin;
	return 0 .. $nwin - 1 if $want == $nwin;

	my $mt = Math::Random::MT->new(_size_halves($size));
	my %at;
	my @ix;
	for(my $i = 0; $i < $want; $i++){
		my $j = $i + int($mt->rand($nwin - $i));
		my $vi = exists $at{$i} ? $at{$i} : $i;
		my $vj = exists $at{$j} ? $at{$j} : $j;
		$at{$i} = $vj;
		$at{$j} = $vi;
		push @ix, $vj;
	}

	return sort { $a <=> $b } @ix;
}

=head2 _size_halves(size)

Internal. Return the low and high 32-bit halves of C<size>, in that order.
Those two numbers seed the window generator.

=cut

sub _size_halves {
	my ($size) = @_;
	return ($size % 4294967296, int($size / 4294967296));
}

=head1 AUTHOR

Colin Faber <cfaber@fpsn.net>

=head1 SEE ALSO

L<File::Fingerprint::Huge>

=head1 LICENSE

(C) Colin Faber. All rights reserved. This license may be used under the terms of Perl itself.

=cut

1;
