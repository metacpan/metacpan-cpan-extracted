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
        $b->line(500,'GET K$:IF K$="" THEN 500');
        $b->line(501,'IF K$=CHR$(27) THEN 650');
        $b->line(502,'IF K$=CHR$(145) AND M>1 THEN R=M:M=M-1:GOSUB 700:R=M:GOSUB 700:GOTO 500');
        $b->line(503,"IF (K\$=CHR\$(17) OR K\$=CHR\$(13)) AND M<$count THEN R=M:M=M+1:GOSUB 700:R=M:GOSUB 700:GOTO 500");
        $b->line(504,"IF K\$=CHR\$(13) AND M=$count THEN 600");
        $b->line(506,'IF K$=CHR$(19) THEN F$(M)="":R=M:GOSUB 700:GOTO 500');
        $b->line(507,'IF K$=CHR$(20) AND LEN(F$(M))>0 THEN F$(M)=LEFT$(F$(M),LEN(F$(M))-1):R=M:GOSUB 700:GOTO 500');
        $b->line(508,'IF LEN(F$(M))>=MX(M) THEN 500');
        $b->line(509,q{IF (K$>="A" AND K$<="Z") OR (K$>="0" AND K$<="9") OR K$=" " OR K$="." OR K$="'" OR K$="-" THEN F$(M)=F$(M)+K$:R=M:GOSUB 700});
        $b->line(510,'GOTO 500');
        $b->line(600,$at->(45,6).':'.$color->(0,7).':PRINT '.$literal->($s->{label}.'  Y YES / N EDIT').';');
        $b->line(601,'GET K$:IF K$="" THEN 601');
        $b->line(602,'IF K$="N" OR K$=CHR$(27) THEN '.$at->(45,6).':'.$color->(1,0).':PRINT SPC(65);:GOTO 500');
        $b->line(603,'IF K$<>"Y" THEN 601');
        for my $i (1..$count) {
            next unless $fields[$i-1]{required};
            $b->line(604+$i,qq{IF LEN(F\$($i))=0 THEN }.$at->(45,6).':'.$color->(7,0).':PRINT "FIELD REQUIRED - PLEASE ENTER A NAME";:GOTO 500');
        }
        $b->line(610,'P$='.$quote->($hidden));
        $b->line(611,"FOR J=1 TO $count:P\$=P\$+\"&\"+FZ\$(J)+\"=\"");
        $b->line(612,'IF LEN(F$(J))=0 THEN 615');
        $b->line(613,'FOR I=1 TO LEN(F$(J)):C$=MID$(F$(J),I,1):IF C$=" " THEN C$="+"');
        $b->line(614,'P$=P$+C$:NEXT I');
        $b->line(615,'NEXT J:D$='.$quote->($s->{action}).':GOTO 900');
        $b->line(650,$at->(45,6).':'.$color->(0,7).':PRINT "DISCARD UNSAVED CHANGES?  Y YES / N EDIT";');
        $b->line(651,'GET K$:IF K$="" THEN 651');
        $b->line(652,'IF K$="N" OR K$=CHR$(27) THEN '.$at->(45,6).':'.$color->(1,0).':PRINT SPC(65);:GOTO 500');
        $b->line(653,qq{IF K\$="Y" THEN D\$="$cancel":P\$="":GOTO 900});
        $b->line(654,'GOTO 651');
        $b->line(700,$at->('15+7*R',15).':'.$color->(1,11).':IF R=M THEN '.$color->(0,7));
        $b->line(701,'PRINT LEFT$(F$(R)+"                          ",26);:'.$color->(1,0).':RETURN');
    } else {
        $emit->($at->(44,15).':'.$color->(0,7).':PRINT '.$literal->($s->{label}.'  Y / N').';');
        $emit->('GOTO 500');
        $b->line(500,'GET K$:IF K$="" THEN 500');
        $b->line(501,qq{IF K\$="N" OR K\$="B" OR K\$=CHR\$(27) OR K\$=CHR\$(157) THEN D\$="$cancel":P\$="":GOTO 900});
        $b->line(502,'IF K$<>"Y" THEN 500');
        $b->line(503,'P$='.$quote->($hidden).':D$='.$quote->($s->{action}).':GOTO 900');
    }
}
# ABI is shared by form-capable X16 loaders; retry rebuilds the mailbox
# from BASIC strings even though the loader clears it after each request.
sub transfer {
    my ($b,$message)=@_;
    $message //= "CONTACTING NORTH POLE...";
    $b->line(900,$at->(52,3).':'.$color->(7,0).':PRINT '.$literal->(sprintf("%-71s",$message)).';');
    $b->line(901,'IF LEN(P$)>254 THEN PRINT "FORM TOO LONG":GOTO 500');
    $b->line(902,'POKE 7904,0:IF LEN(P$)>0 THEN FOR I=1 TO LEN(P$):POKE 7903+I,ASC(MID$(P$,I,1)):NEXT I');
    $b->line(903,'POKE 7904+LEN(P$),0:FOR I=1 TO LEN(D$):POKE 7679+I,ASC(MID$(D$,I,1)):NEXT I');
    $b->line(904,'POKE 7680+LEN(D$),0:SYS 8192');
    $b->line(905,'IF PEEK(7679)>0 THEN 910');
    $b->line(906,$at->(52,3).':'.$color->(2,0).':PRINT "NETWORK ERROR: R RETRY / B BACK (INPUT RETAINED)                ";');
    $b->line(907,'GET K$:IF K$="R" THEN 900');
    $b->line(908,'IF K$="B" OR K$=CHR$(157) THEN '.$at->(52,3).':PRINT SPC(71);:GOTO 500');
    $b->line(909,'GOTO 907');
    $b->line(910,'GET K$:IF K$<>"" THEN 910');
    $b->line(911,'LOAD "PETSGI-TMP.PRG",8');
}
1;
