#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );

# scripts/macos/codesign-fix.pl (k378): after it, the Mach-O image of a pp
# binary reaches to the end of the file and carries no signature any more, so
# codesign can sign it. Checked on a minimal Mach-O header with an appended
# "archive"; that codesign then accepts a real binary is checked by the release
# workflow on macOS.

my $script = 'scripts/macos/codesign-fix.pl';
plan skip_all => "no $script" unless -f $script;
plan skip_all => 'perl cannot pack 64-bit integers (Q), the Mach-O fixture needs them'
  unless eval { my $q = pack 'Q<', 0; 1 };

sub segment {
  my ( $name, $fileoff, $filesize ) = @_;
  return pack 'V2 Z16 Q<4 V4', 0x19, 72, $name, 0, $filesize, $fileoff, $filesize, 0, 0, 0, 0;
}

my @cmds = (
  segment( '__TEXT',     0,    4096 ),
  segment( '__LINKEDIT', 4096, 200 ),
  pack( 'V6', 0x2,  24, 4096, 0, 4104, 40 ),    # LC_SYMTAB
  pack( 'V4', 0x1d, 16, 4200, 96 ),             # LC_CODE_SIGNATURE
);
my $commands = join '', @cmds;
my $image    = pack( 'V8', 0xfeedfacf, 0x0100000c, 0, 2, scalar @cmds, length $commands, 0, 0 )
  . $commands;
$image .= "\0" x ( 4200 - length $image );
$image .= 'S' x 96;                             # the linker's signature
$image .= 'PAR archive' x 1000 . "\nPAR.pm\n";

my $file = tempdir( CLEANUP => 1 ) . '/bin';
open my $fh, '>:raw', $file or die $!;
print {$fh} $image;
close $fh or die $!;

is system( $^X, $script, $file ), 0, 'exit 0';

open $fh, '<:raw', $file or die $!;
my $out = do { local $/; <$fh> };
close $fh;
is length $out, length $image, 'file length unchanged';

my ( $ncmds, $sizeofcmds ) = unpack 'x16 V2', $out;
is $ncmds,      3,                     'signature command removed';
is $sizeofcmds, length($commands) - 16, 'command size follows';

my $linkedit = substr $out, 32 + 72, 72;
my ( $vmsize, $fileoff, $filesize ) = unpack 'x32 Q<3', $linkedit;
is $fileoff + $filesize, length $out, '__LINKEDIT ends at the end of the file';
is $vmsize % 0x4000, 0, 'vmsize is page aligned';
cmp_ok $vmsize, '>=', $filesize, 'and covers the file size';

my ( $stroff, $strsize ) = unpack 'x16 V2', substr( $out, 32 + 144, 24 );
is $stroff + $strsize, length $out, 'string table ends there too';
is substr( $out, 4200, 96 ), "\0" x 96, 'old signature zeroed';
is substr( $out, -8 ), "\nPAR.pm\n", 'archive untouched';

{
  open my $bad, '>:raw', "$file.elf" or die $!;
  print {$bad} "\x7fELF" . "\0" x 100;
  close $bad;
  local $SIG{__WARN__} = sub { };
  open my $olderr, '>&', \*STDERR or die $!;
  close STDERR;
  my $rc = system( $^X, $script, "$file.elf" );
  open STDERR, '>&', $olderr or die $!;
  isnt $rc, 0, 'not a Mach-O file: refused';
}

done_testing;
