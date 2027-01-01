package PETSGI::Target::C128Forms;
use strict;
use warnings;
use PETSGI::BASIC::Program;
use PETSGI::App::Guestbook ();
use PETSGI::Target::C128Santa ();
use PETSGI::Target::C128Guestbook ();

# Native BASIC 7 list: bounded, BASIC-managed snapshot; no reserved RAM
# addresses, external RAM requirement or changes to the write protocol.
sub render_list {
    my ($class,$d,%opt)=@_;
    my $p=PETSGI::BASIC::Program->new(dialect=>'basic7');
    my $santa=$d->{kind} eq 'ledger';
    my @rows=@{$d->{records}};
    my $count=@rows;
    my $first=$d->{page};
    my $per=$santa?12:8;
    my $last=$count?$first+int(($count-1)/$per):$first;
    my $selected=$d->{selected}||1;
    $selected=1 if $selected>$count;
    my $clean=sub {
        my ($v,$max)=@_;$v=uc($v//'');$v=~s/[^A-Z0-9 .,!?'*+():\/=\[\]\-]/?/g;
        return substr($v,0,$max);
    };
    $p->lines(sprintf <<'ENDBASIC',$first,$last,$d->{pages},$per,$count,$selected,uc($opt{url}),uc($opt{tag}));
    1 CLR:SLOW:TRAP 10000
    2 U=PEEK(186):IF U<8 OR U>15 THEN U=8
    3 FP=%d:LP=%d:PG=%d:PP=%d:CT=%d:M=%d
    4 W=40:IF PEEK(215)=128 THEN W=80
    5 VR=8:IF W=80 THEN VR=12
    6 ZU$="%s/":TG$="%s"
    7 DIM NM$(CT+1),D1$(CT+1),D2$(CT+1),D3$(CT+1),D4$(CT+1),ID$(CT+1)
    8 IF CT=0 THEN 100
    9 FOR J=1 TO CT:READ NM$(J),D1$(J),D2$(J),D3$(J),D4$(J),ID$(J):NEXT
    10 GOTO 100
ENDBASIC
    my $ln=2000;
    for my $r (@rows) {
        my @values=$santa?($r->{name},'TOY 1: '.($r->{toy1}||'(OPEN)'),'TOY 2: '.($r->{toy2}||'(OPEN)'),
            "CHECKS: $r->{checks} OF 2",'', $r->{id}):
            ($r->{alias},$r->{message1},$r->{message2},PETSGI::App::Guestbook::origin_label($r),($r->{created}//'').' UTC',$r->{id});
        # DATA fields are quoted and sanitized; user text remains inert.
        $p->line($ln++,'DATA '.join(',',map {'"'.$clean->($_,38).'"'} @values));
    }
    if (!$santa) {
        PETSGI::Target::C128Guestbook::list($p,$d);
    } else {
        $p->lines(sprintf <<'ENDBASIC',$clean->($d->{title},38));
    100 WINDOW 0,0,W-1,24:SCNCLR
    101 CP=FP:IF CT>0 THEN CP=FP+INT((M-1)/PP)
    102 PRINT CHR$(18);"%s";CHR$(146)
    103 PRINT "POWERED BY PERL PETSGI"
    104 PRINT "PAGE";CP;"/";PG;" CACHE";FP;"-";LP
    105 PRINT "UP/DOWN  RETURN OPEN  F FIND"
    106 PRINT "N/P PAGE  R REFRESH  Q QUIT"
    107 IF W=80 THEN WINDOW 0,5,36,18,1:ELSE WINDOW 0,5,39,13,1
    108 IF CT=0 THEN PRINT "NO ENTRIES. PRESS A.":GOTO 130
    109 OF=(CP-FP)*PP:FS=OF+INT((M-1-OF)/VR)*VR+1:EN=FS+VR-1
    110 IF EN>OF+PP THEN EN=OF+PP
    111 IF EN>CT THEN EN=CT
    112 FOR J=FS TO EN
    113 IF J=M THEN PRINT CHR$(18);
    114 PRINT LEFT$(NM$(J),24);CHR$(146)
    115 NEXT
    130 IF W=80 THEN WINDOW 39,5,79,10,1:ELSE WINDOW 0,14,39,20,1
    131 IF CT=0 THEN 150
    132 PRINT CHR$(18);NM$(M);CHR$(146)
    133 PRINT D1$(M)
    134 PRINT D2$(M)
    135 PRINT D3$(M)
    136 PRINT D4$(M)
    150 WINDOW 0,21,W-1,24,1
ENDBASIC
        my %theme=(
            100 => 'DX=0:'.PETSGI::Target::C128Santa::palette(),
            102 => PETSGI::Target::C128Santa::banner("SANTA'S GOOD LIST"),
            103 => 'PRINT CHR$(158);"NORTH POLE / POWERED BY PERL PETSGI";CHR$(5)',
            104 => 'PRINT CHR$(30);"PAGE";CP;"/";PG;" CACHE";FP;"-";LP;CHR$(5)',
            107 => 'IF W=80 THEN WINDOW 0,5,36,18,1:ELSE WINDOW 0,5,28,13,1',
            108 => 'IF CT=0 THEN PRINT "NO ENTRIES. PRESS A.":GOTO 149',
            113 => 'GOSUB 1230',
            114 => 'PRINT',
            131 => 'IF CT=0 THEN 149',
            132 => 'PRINT CHR$(158);CHR$(18);NM$(M);CHR$(146);CHR$(5)',
            135 => 'PRINT CHR$(30);D3$(M);CHR$(5)',
            136 => 'PRINT CHR$(158);"MERRY CHRISTMAS!";CHR$(5)',
            150 => 'WINDOW 0,21,W-1,24,1:PRINT CHR$(5);',
        );
        for my $line (@{$p->lines}) {
            $line->[1]=$theme{$line->[0]} if exists $theme{$line->[0]};
        }
        # Summary beside the preview on 80 columns, below it on 40.
        my ($children,$toys,$ready)=($d->{message}//'')=~/(\d+) CHILDREN\s+(\d+) TOYS\s+(\d+) CHECKED TWICE/;
        for my $line (@{$p->lines}) {
            $line->[1].=':IF W=80 THEN GOSUB 1150' if $line->[0]==106;
        }
        $p->line(137,'IF W=40 THEN PRINT "CHILDREN: '.($children//0).'  TOYS: '.($toys//0).'"');
        $p->line(138,'IF W=40 THEN PRINT "CHECKED TWICE: '.($ready//0).'";');
        $p->line(95,'CP=FP+INT((M-1)/PP):DX=1');
        $p->line(96,'WINDOW 0,2,38,2,1:PRINT CHR$(30);"PAGE";CP;"/";PG;" CACHE";FP;"-";LP;CHR$(5);:GOTO 107');
        $p->line(148,'IF DX THEN DX=0:GOTO 153');
        $p->line(149,'GOSUB 1100');
        $p->lines(<<'BASIC');
180 IF M<FS OR M>EN THEN 95
181 J=M+1:IF K$=CHR$(17) THEN J=M-1
182 GOSUB 1260:J=M:GOSUB 1260:DX=1:GOTO 130
1230 PRINT CHR$(5);:IF J=M THEN PRINT CHR$(158);CHR$(18);
1231 PRINT LEFT$(NM$(J)+"                        ",24);:CK=VAL(MID$(D3$(J),9,1)):PRINT "[";LEFT$("XX",CK);LEFT$("--",2-CK);"]";CHR$(146);CHR$(5);
1232 RETURN
1260 RR=5+J-FS:IF W=80 THEN WINDOW 0,RR,36,RR:ELSE WINDOW 0,RR,28,RR
1261 GOTO 1230
BASIC

        $p->line(1150,'WINDOW 39,0,79,4,1');
        $p->line(1151,PETSGI::Target::C128Santa::banner('NORTH POLE TOY DEPARTMENT',30));
        $p->line(1152,'PRINT CHR$(158);"CHILDREN: '.($children//0).'  TOYS: '.($toys//0).'";CHR$(5)');
        $p->line(1153,'PRINT CHR$(30);"CHECKED TWICE: '.($ready//0).'";CHR$(5)');
        $p->line(1154,'PRINT "FICTIONAL DEMO RECORDS":RETURN');
        $p->line(1100,'IF W=40 THEN WINDOW 30,5,39,13,1:ELSE WINDOW 65,11,78,20,1');
        my $tn=1101;
        $p->line($tn++,$_) for PETSGI::Target::C128Santa::tree();
        $p->line($tn,'RETURN');
        $p->line(151,'PRINT "A ADD  E EDIT  C CHECK  W WORKSHOP"');
        $p->line(152,'PRINT "F FIND IN CACHE (NAME/NICKNAME)"');
    }
    my $move=180;
    $p->lines(sprintf <<'ENDBASIC',$move,$move);
    153 GETKEY K$
    154 IF K$="Q" THEN WINDOW 0,0,W-1,24:SCNCLR:END
    155 IF K$="R" THEN D$="LIST_"+MID$(STR$(CP),2):GOTO 900
    156 IF K$="N" THEN NP=CP+1:GOTO 300
    157 IF K$="P" THEN NP=CP-1:GOTO 300
    158 IF K$="F" AND CT>0 THEN 350
    159 IF K$=CHR$(145) AND M>1 THEN M=M-1:GOTO %d
    160 IF K$=CHR$(17) AND M<CT THEN M=M+1:GOTO %d
ENDBASIC
    $p->line(161,'PC$=MID$(STR$(CP),2)');
    $p->line(162,'IF K$="A" THEN D$="'.($santa?'ADD_':'SIGN_').'"+PC$:GOTO 900');
    $p->line(163,$santa?'IF K$="W" THEN D$="WORKSHOP":GOTO 900':'IF CT=0 THEN 153');
    $p->line(164,'IF CT=0 THEN 153') if $santa;
    $p->line(165,'IF K$=CHR$(13) THEN D$="'.($santa?'CHILD_':'ENTRY_').'"+ID$(M)+"_"+PC$:GOTO 900');
    if ($santa) {
        $p->lines(<<'ENDBASIC');
        166 IF K$="E" THEN D$="EDIT_"+ID$(M)+"_"+PC$:GOTO 900
        167 IF K$="C" THEN D$="CHECK_"+ID$(M)+"_"+PC$:GOTO 900
ENDBASIC
    }
    $p->lines(<<'ENDBASIC');
    170 GOTO 153
    300 IF NP<1 OR NP>PG THEN 153
    310 IF NP>=FP AND NP<=LP THEN M=(NP-FP)*PP+1:GOTO 95
    320 D$="LIST_"+MID$(STR$(NP),2):GOTO 900
    350 WINDOW 0,0,W-1,24:SCNCLR:PRINT "FIND NAME OR NICKNAME IN CACHE"
    351 PRINT "RETURN EMPTY TO CANCEL":INPUT "FIND";Q$
    352 IF Q$="" THEN 100
    353 QS$="":FOR J=1 TO LEN(Q$):X=ASC(MID$(Q$,J,1))
    354 IF X>=193 AND X<=218 THEN X=X-128
    355 QS$=QS$+CHR$(X):NEXT
    356 FOR J=1 TO CT
    357 IF INSTR(NM$(J),QS$)>0 THEN M=J:GOTO 360
    358 NEXT
    359 PRINT "NO MATCH IN CACHED PAGES":PRINT "ANY KEY":GETKEY K$:GOTO 100
    360 GOTO 100
    900 D$="P_"+D$+"_"+TG$
    910 Z$=ZU$+D$+".PRG"
    920 WINDOW 0,0,W-1,24:SCNCLR:PRINT "CONTACTING PETSGI..."
    930 LOAD Z$,U
    940 END
    10000 WINDOW 0,0,W-1,24:SCNCLR
    10010 PRINT "PETSGI ERROR ";ER;" AT ";EL
    10020 PRINT ERR$(ER):PRINT "RELOAD THE ORIGINAL CGI.":END
ENDBASIC
    return $p if $opt{program}; # internal generator reuse
    my $bytes=$p->prg;
    die 'native C128 list too large' if length($bytes)>8192;
    return $bytes;
}
1;
