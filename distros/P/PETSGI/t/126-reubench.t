use strict;
use warnings;
use Test::More;
use PETSGI::App::IECLab;
use PETSGI::Request;
use PETSGI::Target::IEC;

for my $target (qw(c128 c64 c64u vic20 x16)) {
    my $app=PETSGI::App::IECLab->new(
        target=>PETSGI::Target::IEC->new(id=>$target),kind=>'diagnostics');
    for my $name (qw(REUBENCH.PRG REUCACHE.PRG)) {
        my $r=$app->call(PETSGI::Request->new(operation=>'READ',resource=>$name));
        is $r->status,$target eq 'c128'?200:404,"$target $name target gating";
        next unless $target eq 'c128';

        my $body=$r->body;
        my $start=unpack('v',$body);
        is $start,0x1c01,"$name native C128";
        my ($offset,$num,%lines)=(2,0);
        while (my $next=unpack('v',substr($body,$offset,2))) {
            my $line=unpack('v',substr($body,$offset+2,2));
            my $end=$next-$start+2;
            die "bad BASIC links at $line" if $line<=$num ||
                $end<$offset+5 || $end>length($body) ||
                substr($body,$end-1,1) ne "\0";
            $lines{$line}=substr($body,$offset+4,$end-$offset-5);
            ($offset,$num)=($end,$line);
        }
        my $code=substr($body,2,$offset-2);
        unlike $code,qr/\xfe[\x1f\x23]/,"$name no STASH or SWAP";
        like $lines{70},qr/\xa1\xf9.*"Y".*\x80/,"$name explicit consent before transfer";
        like $lines{80},qr/54534.*192/,"$name checks the DMA bank";
        like $code,qr/\xfe\x21/,"$name reads via FETCH";
        my ($addr)=$lines{90}=~/A\xb2(\d{5})/;
        is 0+$addr,$start+$offset+16,"$name destination is outside BASIC";
        my ($a,$b)= $name eq 'REUBENCH.PRG' ? (2560,16) : (192,192);
        is substr($body,$offset),("\0"x17)."\xb1".('A'x$a).('B'x$b)."\xb2",
            "$name two separate buffers with guards";
        cmp_ok $addr+$a+$b,'<',0x4000,"$name scratch below BASIC ROM";
        if ($name eq 'REUBENCH.PRG') {
            like $lines{90},qr/50176.*32/,'slot zero at $C400, 32 passes';
            like $lines{180},qr/2304.*192.*\xfe\x21 192,/,'thirteen row-sized transfers';
            like $lines{190},qr/\xfe\x21 64,.*2496/,'remaining 64 bytes';
            like $lines{210},qr/\xfe\x21 2560,/,'same byte count in one FETCH';
        }
    }
}
done_testing;
