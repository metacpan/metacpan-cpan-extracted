package PETSGI::Target::X16::Santa;
use strict;
use warnings;
use PETSGI::BASIC::Program;
use PETSGI::Target::X16;
use PETSGI::Target::X16::Theme ();
use PETSGI::Target::X16::Form ();
my $at=\&PETSGI::Target::X16::Theme::at;
my $color=\&PETSGI::Target::X16::Theme::color;
my $literal=\&PETSGI::Target::X16::Theme::literal;
my $center=\&PETSGI::Target::X16::Theme::centered;
sub render {
    my ($p,%opt)=@_; my $b=PETSGI::BASIC::Program->new(start=>0x0801); my $n=10;
    my $emit=sub {$b->line($n++,$_[0])};
    my $put=sub {my($y,$x,$fg,$bg,$text)=@_; $emit->($at->($y,$x).':'.$color->($fg,$bg).':PRINT '.$literal->($text).';')};
    my $banner=sub {my($y,$fg,$bg,$text)=@_;$emit->($at->($y,2).':'.$color->($fg,$bg).':PRINT '.$center->($text,76).';')};
    $emit->(PETSGI::Target::X16::Theme::SCREEN().' 0:'. $color->(1,0).':PRINT CHR$(143);CHR$(146);CHR$(147);');
    # Candy cane stripes, stars and twin trees. Keep their drawing outside
    # the editable area. All graphics are native VERA text cells.
    $emit->('FOR I=0 TO 37:'.$at->(1,'2+2*I').':'.$color->(2,2).':PRINT " ";:'.$color->(1,1).':PRINT " ";:'.$at->(57,'2+2*I').':'.$color->(2,2).':PRINT " ";:'.$color->(1,1).':PRINT " ";:NEXT I');
    $banner->(2,7,2,'*  *  *    S A N T A   /   N O R T H   P O L E    *  *  *');
    my @glyphs=([qw(11111 10000 11111 00001 11111)], [qw(01110 10001 11111 10001 10001)],
                [qw(10001 11001 10101 10011 10001)], [qw(11111 00100 00100 00100 00100)],
                [qw(01110 10001 11111 10001 10001)]);
    for my $y (0..4) {
        my $pixels=join ' ',map {$_->[$y]} @glyphs;
        $pixels=join '',map {$_ eq '1' ? '#' : ' '} split //,$pixels;
        $put->(3+$y,25,7,0,$pixels);
    }
    $put->(9,21,7,2,sprintf('%-38s',(' ' x int((38-length($p->{title}))/2)).$p->{title}));
    $put->(11,17,1,5,sprintf('%-46s',(' ' x int((46-length($p->{subtitle}))/2)).$p->{subtitle}));
    $emit->('FOR Z=7 TO 72 STEP 65:'.$at->(9,'Z').':'.$color->(7,0).':PRINT "*";:FOR Y=1 TO 4:'.$at->('9+Y','Z-Y').':'.$color->(5,5).':PRINT LEFT$("         ",2*Y+1);:NEXT Y:'.$at->(14,'Z').':'.$color->(9,9).':PRINT " ";:NEXT Z');
    $put->(11,6,2,5,'O');$put->(12,8,7,5,'O');$put->(11,71,7,5,'O');$put->(12,73,2,5,'O');
    $put->(13,25,7,0,'*   MERRY CHRISTMAS!   *');
    $emit->('FOR Z=10 TO 65 STEP 55:'.$at->(49,'Z').':'.$color->(7,0).':PRINT "* *";:'.$at->(50,'Z-1').':'.$color->(7,2).':PRINT "  +  ";:'.$at->(51,'Z-1').':'.$color->(7,5).':PRINT "  +  ";:NEXT Z');
    $banner->(54,7,2,$p->{message}//'MAKING A LIST AND CHECKING IT TWICE!');
    $banner->(56,1,0,$p->{controls}//'');
    $banner->(58,1,5,'PETSGI / PERL CGI / SQLITE    |    FICTIONAL DEMO RECORDS');
    my $kind=$p->{kind};
    if ($kind eq 'ledger') {
        my @items=@{$p->{rows}}; my $count=@items;
        $put->(16,4,7,2,sprintf("  %-20s %-20s %-20s %-6s",'CHILD','FIRST TOY','SECOND TOY','CHECKS'));
        $put->(42,6,7,0,'[--] NOT CHECKED      [X-] CHECKED ONCE      [XX] CHECKED TWICE');
        $put->(46,6,1,0,'A: ADD A CHILD         W: WORKSHOP REPORT         R: RELOAD LIST');
        $put->(48,6,1,0,'N: NEXT PAGE           P: PREVIOUS PAGE           Q: QUIT');
        if ($count) {
            $emit->("M=".($p->{selected}//1).":DIM L\$($count),U\$($count)");
            for my $i (1..$count) {
                my $r=$items[$i-1];
                $emit->(qq{L\$($i)="$r->{label}":U\$($i)="$r->{to}"});
            }
            $emit->("FOR R=1 TO $count:GOSUB 700:NEXT R");
        } else {$put->(20,8,1,0,'THE GOOD LIST IS EMPTY. PRESS A TO GET STARTED.')}
        $emit->('GOTO 500');
        $b->line(500,'GET K$:IF K$="" THEN 500');
        $b->line(501,'IF K$="Q" THEN END');
        if ($count) {
            $b->lines(sprintf <<'ENDBASIC',
            502 IF K$=CHR$(145) AND M>1 THEN R=M:M=M-1:GOSUB 700:R=M:GOSUB 700:GOTO 500
            503 IF K$=CHR$(17) AND M<%s THEN R=M:M=M+1:GOSUB 700:R=M:GOSUB 700:GOTO 500
            504 IF K$=CHR$(13) THEN D$=U$(M):P$="":GOTO 900
            700 %s:%s:P1$="  ":IF R=M THEN P1$="> ":%s
            701 PRINT P1$;LEFT$(L$(R)+"        ",70);:%s:RETURN
ENDBASIC
                $count, # 503
                $at->('15+2*R',4), $color->(1,5), $color->(0,7), # 700
                $color->(1,0)); # 701
        }
        my $k=510;
        for my $key(sort keys %{$p->{actions}}){$b->line($k++,qq{IF K\$="$key" THEN D\$="$p->{actions}{$key}":P\$="":GOTO 900})}
        $b->line(525,'GOTO 500');
    } elsif ($kind eq 'letter' || $kind eq 'check') {
        my $r=$p->{record};
        $put->(17,18,7,2,'          SPECIAL DELIVERY          ');
        $put->(20,18,1,0,'DEAR SANTA,');
        $put->(23,18,7,0,'MY NAME IS '.$r->{name}.'.');
        $put->(26,18,1,0,'THIS CHRISTMAS I WOULD LIKE...');
        $put->(29,18,1,5,'  1. '.($r->{toy1}||'(TOY NOT CHOSEN YET)'));
        $put->(32,18,1,5,'  2. '.($r->{toy2}||'(TOY NOT CHOSEN YET)'));
        $put->(35,18,7,0,'LOVE, '.$r->{name});
        $put->(38,18,($r->{checks}==2?5:7),0,'CHECK 1 ['.($r->{checks}>=1?'X':' ').']    CHECK 2 ['.($r->{checks}>=2?'X':' ').']');
        if ($kind eq 'check') { PETSGI::Target::X16::Form::emit($p->{form},$b,$emit) }
        else { _choices($b,$emit,$p->{choices},42) }
    } elsif ($kind eq 'form') {
        $put->(17,15,1,0,'LETTERS, DIGITS, SPACE, PERIOD, APOSTROPHE, DASH.');
        PETSGI::Target::X16::Form::emit($p->{form},$b,$emit);
    } elsif ($kind eq 'workshop') {
        my $t=$p->{stats}; my $total=$t->{total}; my $pct=$p->{progress}{percent};
        for my $stat ([19,'GOOD CHILDREN',$total],[23,'TOYS ASSIGNED',$t->{toys}],[27,'UNASSIGNED TOY SLOTS',2*$total-$t->{toys}],[31,'CHECKED ONCE',$t->{once_count}],[35,'CHECKED TWICE',$t->{ready}]) {
            $put->($stat->[0],18,1,5,sprintf('%-31s %4d',@$stat[1,2]));
        }
        $put->(40,18,7,0,"CHRISTMAS READINESS: $pct% CHECKED TWICE");
        my $filled=int($pct*40/100);
        $put->(42,18,5,5,' ' x $filled) if $filled;
        $put->(42,18+$filled,2,2,' ' x (40-$filled)) if $filled<40;
        $put->(46,18,7,0,($total-$t->{ready}).' LETTERS STILL NEED CHECKING.');
        $emit->('GOTO 500');
        $b->lines(<<'ENDBASIC');
        500 GET K$:IF K$="" THEN 500
        501 IF K$="B" OR K$=CHR$(157) OR K$=CHR$(13) THEN D$="list_1":P$="":GOTO 900
        502 GOTO 500
ENDBASIC
    } else {_choices($b,$emit,$p->{choices},42)}
    if ($opt{meatloaf}) {
        require PETSGI::Target::X16::MeatloafForm;
        PETSGI::Target::X16::MeatloafForm::transfer($b,$opt{url},$opt{unit} // 10);
    } else { PETSGI::Target::X16::Form::transfer($b); }
    my $bytes=$b->prg; PETSGI::Target::X16::validate_prg($bytes,'basic',$opt{meatloaf}?5:4); return $bytes;
}
sub _choices {
    my ($b,$emit,$rows,$start)=@_; my $count=@$rows;
    $emit->("M=1:DIM L\$($count),U\$($count)");
    for my $i (1..$count) {
        my ($key,$label,$to)=@{$rows->[$i-1]};
        $emit->(qq{L\$($i)="$key  $label":U\$($i)="$to"});
        $b->line(510+$i,qq{IF K\$="$key" THEN D\$=U\$($i):P\$="":GOTO 900});
        $b->line(520,qq{IF K\$=CHR\$(157) THEN D\$=U\$($i):P\$="":GOTO 900}) if $key eq 'B';
    }
    $emit->("FOR R=1 TO $count:GOSUB 700:NEXT R:GOTO 500");
    $b->lines(sprintf <<'ENDBASIC',
    500 GET K$:IF K$="" THEN 500
    501 IF K$=CHR$(145) AND M>1 THEN R=M:M=M-1:GOSUB 700:R=M:GOSUB 700:GOTO 500
    502 IF K$=CHR$(17) AND M<%s THEN R=M:M=M+1:GOSUB 700:R=M:GOSUB 700:GOTO 500
    503 IF K$=CHR$(13) THEN D$=U$(M):P$="":GOTO 900
    525 GOTO 500
    700 %s:%s:IF R=M THEN %s
    701 PRINT LEFT$(L$(R)+"                                         ",40);:%s:RETURN
ENDBASIC
        $count, # 502
        $at->("$start+2*(R-1)",18), $color->(1,0), $color->(0,7), # 700
        $color->(1,0)); # 701
}
1;
