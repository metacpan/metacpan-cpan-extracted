package PETSGI::Target::X16::Form;
use strict;
use warnings;
use PETSGI::Target::X16::Theme ();
# The field editor consumes only the neutral form descriptor. The calling
# renderer supplies frame/heading and owns rows outside the input area.
my $at=\&PETSGI::Target::X16::Theme::at;
my $color=\&PETSGI::Target::X16::Theme::color;
my $literal=\&PETSGI::Target::X16::Theme::literal;
sub emit {
    my ($f,$b,$emit)=@_;
    my @fields=@{$f->{fields}}; my $count=@fields;
    my $s=$f->{submit}; my $cancel=$f->{cancel}{page};
    my $hidden=join '&',map {"$_=$s->{hidden}{$_}"} sort keys %{$s->{hidden}};
    my $quote=sub {qq{"$_[0]"}};
    if ($count) {
        $emit->("M=1:DIM F\$($count),MX($count),FZ\$($count)");
        for my $i (1..$count) {
            my $v=$fields[$i-1]; my $y=15+7*$i;
            $emit->($at->($y-2,15).':'.$color->(7,0).':PRINT '.$literal->($v->{label}).';');
            $emit->("F\$($i)=".$quote->($v->{value}).":MX($i)=$v->{maxlength}:FZ\$($i)=".$quote->($v->{name}));
        }
        $emit->("FOR R=1 TO $count:GOSUB 700:NEXT R:GOTO 500");
        $b->lines(sprintf <<'ENDBASIC',
        500 GET K$:IF K$="" THEN 500
        501 IF K$=CHR$(27) THEN 650
        502 IF K$=CHR$(145) AND M>1 THEN R=M:M=M-1:GOSUB 700:R=M:GOSUB 700:GOTO 500
        503 IF (K$=CHR$(17) OR K$=CHR$(13)) AND M<%s THEN R=M:M=M+1:GOSUB 700:R=M:GOSUB 700:GOTO 500
        504 IF K$=CHR$(13) AND M=%s THEN 600
        506 IF K$=CHR$(19) THEN F$(M)="":R=M:GOSUB 700:GOTO 500
        507 IF K$=CHR$(20) AND LEN(F$(M))>0 THEN F$(M)=LEFT$(F$(M),LEN(F$(M))-1):R=M:GOSUB 700:GOTO 500
        508 IF LEN(F$(M))>=MX(M) THEN 500
        509 IF (K$>="A" AND K$<="Z") OR (K$>="0" AND K$<="9") OR K$=" " OR K$="." OR K$="'" OR K$="-" THEN F$(M)=F$(M)+K$:R=M:GOSUB 700
        510 GOTO 500
        600 %s:%s:PRINT %s;
        601 GET K$:IF K$="" THEN 601
        602 IF K$="N" OR K$=CHR$(27) THEN %s:%s:PRINT SPC(65);:GOTO 500
        603 IF K$<>"Y" THEN 601
ENDBASIC
            $count, # 503
            $count, # 504
            $at->(45,6), $color->(0,7), $literal->($s->{label}.'  Y YES / N EDIT'), # 600
            $at->(45,6), $color->(1,0)); # 602
        for my $i (1..$count) {
            next unless $fields[$i-1]{required};
            $b->line(604+$i,qq{IF LEN(F\$($i))=0 THEN }.$at->(45,6).':'.$color->(7,0).':PRINT "FIELD REQUIRED - PLEASE ENTER A NAME";:GOTO 500');
        }
        $b->lines(sprintf <<'ENDBASIC',
        610 P$=%s
        611 FOR J=1 TO %s:P$=P$+"&"+FZ$(J)+"="
        612 IF LEN(F$(J))=0 THEN 615
        613 FOR I=1 TO LEN(F$(J)):C$=MID$(F$(J),I,1):IF C$=" " THEN C$="+"
        614 P$=P$+C$:NEXT I
        615 NEXT J:D$=%s:GOTO 900
        650 %s:%s:PRINT "DISCARD UNSAVED CHANGES?  Y YES / N EDIT";
        651 GET K$:IF K$="" THEN 651
        652 IF K$="N" OR K$=CHR$(27) THEN %s:%s:PRINT SPC(65);:GOTO 500
        653 IF K$="Y" THEN D$="%s":P$="":GOTO 900
        654 GOTO 651
        700 %s:%s:IF R=M THEN %s
        701 PRINT LEFT$(F$(R)+"                          ",26);:%s:RETURN
ENDBASIC
            $quote->($hidden), # 610
            $count, # 611
            $quote->($s->{action}), # 615
            $at->(45,6), $color->(0,7), # 650
            $at->(45,6), $color->(1,0), # 652
            $cancel, # 653
            $at->('15+7*R',15), $color->(1,11), $color->(0,7), # 700
            $color->(1,0)); # 701
    } else {
        $emit->($at->(44,15).':'.$color->(0,7).':PRINT '.$literal->($s->{label}.'  Y / N').';');
        $emit->('GOTO 500');
        $b->lines(sprintf <<'ENDBASIC',
        500 GET K$:IF K$="" THEN 500
        501 IF K$="N" OR K$="B" OR K$=CHR$(27) OR K$=CHR$(157) THEN D$="%s":P$="":GOTO 900
        502 IF K$<>"Y" THEN 500
        503 P$=%s:D$=%s:GOTO 900
ENDBASIC
            $cancel, # 501
            $quote->($hidden), $quote->($s->{action})); # 503
    }
}
# ABI is shared by form-capable X16 loaders; retry rebuilds the mailbox
# from BASIC strings even though the loader clears it after each request.
sub transfer {
    my ($b,$message)=@_;
    $message //= "CONTACTING NORTH POLE...";
    $b->lines(sprintf <<'ENDBASIC',
    900 %s:%s:PRINT %s;
    901 IF LEN(P$)>254 THEN PRINT "FORM TOO LONG":GOTO 500
    902 POKE 7904,0:IF LEN(P$)>0 THEN FOR I=1 TO LEN(P$):POKE 7903+I,ASC(MID$(P$,I,1)):NEXT I
    903 POKE 7904+LEN(P$),0:FOR I=1 TO LEN(D$):POKE 7679+I,ASC(MID$(D$,I,1)):NEXT I
    904 POKE 7680+LEN(D$),0:SYS 8192
    905 IF PEEK(7679)>0 THEN 910
    906 %s:%s:PRINT "NETWORK ERROR: R RETRY / B BACK (INPUT RETAINED)                ";
    907 GET K$:IF K$="R" THEN 900
    908 IF K$="B" OR K$=CHR$(157) THEN %s:PRINT SPC(71);:GOTO 500
    909 GOTO 907
    910 GET K$:IF K$<>"" THEN 910
    911 LOAD "PETSGI-TMP.PRG",8
ENDBASIC
        $at->(52,3), $color->(7,0), $literal->(sprintf("%-71s",$message)), # 900
        $at->(52,3), $color->(2,0), # 906
        $at->(52,3)); # 908
}
1;
