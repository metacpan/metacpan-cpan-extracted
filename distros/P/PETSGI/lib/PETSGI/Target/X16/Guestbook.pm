package PETSGI::Target::X16::Guestbook;
use strict;
use warnings;
use PETSGI::BASIC::Program;
use PETSGI::App::Guestbook ();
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
    my $put=sub {my($y,$x,$fg,$bg,$text)=@_;$emit->($at->($y,$x).':'.$color->($fg,$bg).':PRINT '.$literal->($text).';')};
    my $band=sub {my($y,$fg,$bg,$text)=@_;$emit->($at->($y,2).':'.$color->($fg,$bg).':PRINT '.$center->($text,76).';')};
    $emit->(PETSGI::Target::X16::Theme::SCREEN().' 0:'.$color->(1,0).':PRINT CHR$(143);CHR$(146);CHR$(147);');
    $band->(1,7,2,'*  *  *      P E T S G I  /  C H R I S T M A S      *  *  *');
    $band->(2,1,5,'G U E S T B O O K   /   S I N C E   2 0 2 6');
    # Native text-cell postcard, snow and holly borders.
    $emit->('FOR Z=5 TO 74 STEP 69:'.$at->(4,'Z').':'.$color->(7,0).':PRINT "*";:FOR Y=1 TO 4:'.$at->('4+Y','Z-Y').':'.$color->(5,5).':PRINT LEFT$("         ",2*Y+1);:NEXT Y:'.$at->(9,'Z').':'.$color->(9,9).':PRINT " ";:NEXT Z');
    $put->(5,19,7,0,'*        *          *          *        *');
    $band->(7,7,2,$p->{title});
    $band->(10,1,0,$p->{subtitle});
    $band->(12,5,0,'=' x 76);
    $band->(48,7,2,$p->{message}//'');
    $band->(50,1,0,$p->{controls});
    $band->(56,7,0,'*  *  *     PEACE ON EARTH   /   MERRY CHRISTMAS!     *  *  *');
    $band->(58,1,5,'PETSGI   /   PERL CGI   /   SQLITE   /   PUBLIC DEMO');
    if ($p->{kind} eq 'list') {
        my @rows=@{$p->{rows}};my $count=@rows;
        $put->(14,4,7,5,sprintf('  %-10s  %-24s  %-24s','DATE UTC','NICKNAME','GREETING'));
        if ($count) {
            $emit->("M=1:DIM L\$($count),U\$($count)");
            for my $i (1..$count) {
                my $r=$rows[$i-1];$emit->(qq{L\$($i)="$r->{label}":U\$($i)="$r->{to}"});
            }
            $emit->("FOR R=1 TO $count:GOSUB 700:NEXT R");
        } else {$put->(20,9,7,0,'NO GREETINGS YET. PRESS A TO SIGN THE BOOK!')}
        $put->(42,6,7,0,'A: SIGN THE BOOK     N/P: PAGE     R: REFRESH     Q: QUIT');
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
                $at->('13+3*R',4), $color->(1,5), $color->(0,7), # 700
                $color->(1,0)); # 701
        }
        my $k=510;
        for my $key(sort keys %{$p->{actions}}){$b->line($k++,qq{IF K\$="$key" THEN D\$="$p->{actions}{$key}":P\$="":GOTO 900})}
        $b->line(525,'GOTO 500');
    } elsif ($p->{kind} eq 'form') {
        $put->(16,15,1,0,'LETTERS, DIGITS, SPACE, PERIOD, APOSTROPHE, DASH.');
        PETSGI::Target::X16::Form::emit($p->{form},$b,$emit);
    } else {
        if ($p->{kind} eq 'detail') {
            my $r=$p->{record};
            $put->(19,18,7,2,'          CHRISTMAS POSTCARD          ');
            $put->(22,18,1,0,'FROM: '.$r->{alias});
            $put->(25,18,7,0,'UTC: '.substr($r->{created},0,19));
            $put->(27,18,7,0,uc(PETSGI::App::Guestbook::origin_label($r))) if exists $r->{platform} || exists $r->{interface};
            $put->(30,18,1,5,sprintf('  %-34s  ',$r->{message1}));
            $put->(32,18,1,5,sprintf('  %-34s  ',$r->{message2}));
            $put->(37,18,7,0,'*  THANK YOU FOR SIGNING OUR BOOK!  *');
        }
        $emit->('GOTO 500');
        $b->lines(sprintf <<'ENDBASIC',
        500 GET K$:IF K$="" THEN 500
        501 IF K$="B" OR K$=CHR$(157) OR K$=CHR$(13) THEN D$="%s":P$="":GOTO 900
        502 GOTO 500
ENDBASIC
            $p->{back}); # 501
    }
    if ($opt{meatloaf}) {
        require PETSGI::Target::X16::MeatloafForm;
        PETSGI::Target::X16::MeatloafForm::transfer($b,$opt{url},$opt{unit} // 10,'CONTACTING THE GUESTBOOK...');
    } else { PETSGI::Target::X16::Form::transfer($b,'CONTACTING THE GUESTBOOK...'); }
    my $bytes=$b->prg; PETSGI::Target::X16::validate_prg($bytes,'basic',$opt{meatloaf}?5:4); return $bytes;
}
1;
