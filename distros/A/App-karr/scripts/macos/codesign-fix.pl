#!/usr/bin/env perl
# Make a pp binary signable on macOS.
#
# Usage: perl scripts/macos/codesign-fix.pl <pp-binary>
#        then: codesign --force --sign - <pp-binary>
#
# pp appends its archive behind the Mach-O image, so the image no longer ends
# where the file ends, and codesign rejects it ("main executable failed strict
# validation"). This drops the signature the linker put on the loader and
# stretches the last segment (__LINKEDIT) and the string table in it to the end
# of the file, so the new signature covers the archive and follows it. PAR finds
# its archive with the signature behind it. The method is that of
# contrib/pp_osx_codesign_fix in PAR::Packer, in Perl so it needs no compiler
# step and can be tested anywhere.
use strict;
use warnings;

use constant {
  MH_MAGIC_64       => 0xfeedfacf,
  LC_SYMTAB         => 0x2,
  LC_SEGMENT_64     => 0x19,
  LC_CODE_SIGNATURE => 0x1d,
  HEADER_SIZE       => 32,
};

my $file = shift or die "usage: $0 <pp-binary>\n";
open my $fh, '+<:raw', $file or die "cannot open $file: $!\n";
my $size = -s $fh;

sub get {
  my ( $at, $len ) = @_;
  seek $fh, $at, 0 or die "seek: $!\n";
  my $buf;
  my $got = read $fh, $buf, $len;
  die "$file is truncated\n" unless defined $got && $got == $len;
  return $buf;
}

sub put {
  my ( $at, $bytes ) = @_;
  seek $fh, $at, 0 or die "seek: $!\n";
  print {$fh} $bytes or die "write: $!\n";
}

my ( $magic, undef, undef, undef, $ncmds, $sizeofcmds ) = unpack 'V6', get( 0, 24 );
die "$file is not a 64 bit little-endian Mach-O file (a universal binary is not handled)\n"
  unless $magic == MH_MAGIC_64;

my $commands = get( HEADER_SIZE, $sizeofcmds );
my ( @cmds, $at );
$at = 0;
for ( 1 .. $ncmds ) {
  my ( $cmd, $len ) = unpack 'VV', substr( $commands, $at, 8 );
  die "bad load command in $file\n" unless $len >= 8 && $at + $len <= $sizeofcmds;
  push @cmds, [ $cmd, substr( $commands, $at, $len ) ];
  $at += $len;
}

my @keep;
for my $c (@cmds) {
  if ( $c->[0] == LC_CODE_SIGNATURE ) {
    my ( $off, $len ) = unpack 'x8 VV', $c->[1];
    put( $off, "\0" x $len ) if $off + $len <= $size;
    next;
  }
  push @keep, $c;
}

my %fixed;
for my $c (@keep) {
  if ( $c->[0] == LC_SEGMENT_64 && unpack( 'x8 Z16', $c->[1] ) eq '__LINKEDIT' ) {
    my $fileoff = unpack 'x40 Q<', $c->[1];
    my $length  = $size - $fileoff;
    substr( $c->[1], 48, 8 ) = pack 'Q<', $length;                                # filesize
    substr( $c->[1], 32, 8 ) = pack 'Q<', ( ( $length + 0x3fff ) & ~0x3fff );    # vmsize
    $fixed{linkedit} = 1;
  }
  elsif ( $c->[0] == LC_SYMTAB ) {
    my $stroff = unpack 'x16 V', $c->[1];
    substr( $c->[1], 20, 4 ) = pack 'V', $size - $stroff;                        # strsize
    $fixed{symtab} = 1;
  }
}
die "$file has no __LINKEDIT segment and symbol table\n"
  unless $fixed{linkedit} && $fixed{symtab};

my $new = join '', map { $_->[1] } @keep;
put( 16, pack 'VV', scalar @keep, length $new );
put( HEADER_SIZE, $new . "\0" x ( $sizeofcmds - length $new ) );
close $fh or die "cannot write $file: $!\n";
print "codesign-fix: $file now ends inside __LINKEDIT\n";
