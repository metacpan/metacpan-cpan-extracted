#!/usr/bin/env perl
use strict;
use warnings;
my ($target,$filename)=@ARGV;
die "usage: $0 pet40|x16|c64 generated-basic.prg\n" unless $target && $filename;
my %start=(pet40=>0x0401,x16=>0x0801,c64=>0x0801);
die "unknown target\n" unless exists $start{$target};
open my $fh,'<:raw',$filename or die "$filename: $!\n";
local $/; my $bytes=<$fh>; close $fh;
die "short PRG\n" if length($bytes)<4;
my $base=unpack('v',$bytes);
die "incorrect load address\n" if $base!=$start{$target};
my ($pos,$previous,$lines)=(2,-1,0);
while (1) {
    die "truncated link\n" if $pos+2>length $bytes;
    my $next=unpack('v',substr($bytes,$pos,2));
    last unless $next;
    die "truncated record\n" if $pos+5>length $bytes;
    my $number=unpack('v',substr($bytes,$pos+2,2));
    die "line order\n" if $number<=$previous;
    my $end=index($bytes,"\0",$pos+4);
    die "invalid line terminator or link\n" if $end<0 || $next!=$base+$end-1;
    $pos=$end+1; $previous=$number; $lines++;
}
die "unexpected trailing bytes\n" unless $pos+2==length($bytes);
printf "%s: %d bytes, %d linked BASIC lines, load address \$%04X\n",$target,length($bytes),$lines,$base;
