package PETSGI::Target::C128Cache;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use PETSGI::BASIC::Program;
use PETSGI::Target::C128Engine;
use PETSGI::App::Guestbook ();
use PETSGI::Target::C128Santa ();

# The only bytes after BASIC's end marker are the reviewed engine and
# bounded, inert rows. No POKE loop installs code and no REU bytes execute.
sub _clean {
    my $x=uc($_[0]//'');
    $x=~s/[^A-Z0-9 .,!?'*+():\/=\[\]\-]/?/g;
    return substr($x,0,38);
}
sub _record {
    my ($s,$r)=@_;
    die 'invalid id' unless ($r->{id}//'') =~ /\A[1-9][0-9]{0,8}\z/;
    my @v=$s?($r->{name},'TOY 1: '.($r->{toy1}||'(OPEN)'),'TOY 2: '.($r->{toy2}||'(OPEN)'),
          "CHECKS: $r->{checks} OF 2",''):
          ($r->{alias},$r->{message1},$r->{message2},PETSGI::App::Guestbook::origin_label($r),($r->{created}//'').' UTC');
    my $bytes=pack('A30A38A38A38A38A9x',(map {_clean($_)} @v),sprintf('%09d',$r->{id}));
    substr($bytes,-1,1)=' ';
    # Uppercase printable data leaves the high bit for space runs.
    $bytes =~ s/( {2,127})/chr(128+length($1))/ge;
    return $bytes;
}
sub render {
    my ($class,$d,%o)=@_;
    my $s=$o{app} eq 'santa';
    my $list=$d->{kind} eq 'ledger' || $d->{kind} eq 'list';
    die 'bad cache view' unless $list || $d->{kind} eq 'letter' || $d->{kind} eq 'detail';
    my ($tag,$gen,$in,$to)=($o{tag},$o{generation},$o{incoming}//'',$o{selector}//'');
    die 'bad cache key' unless $tag =~ /\A[a-f0-9]{12}\z/ && $gen =~ /\A[a-f0-9]{16}\z/
       && $in =~ /\A(?:[a-f0-9]{12})?\z/ && $to =~ /\A[a-z0-9_]{0,31}\z/;
    die 'bad origin' unless $o{url}=~m{\Ahttps?://[a-z0-9.:-]+/[a-z0-9_./-]+\z} && length($o{url})<100;
    my $origin=substr(sha256_hex($o{url}."\0".$o{app}),0,16);
    my @rows=$list?@{$d->{records}}:();
    my $n=@rows;
    my $pp=$s?12:8;
    my ($fp,$pg,$mi)=$list?(@{$d}{qw(page pages)}, $d->{selected}||1):(1,1,1);
    die 'bad pagination' if grep { !defined($_) || !/\A[1-9][0-9]{0,2}\z/ } ($fp,$pg,$mi);
    die 'oversize snapshot' if $fp>$pg || $n>2*$pp || ($n>$pp && $fp==$pg);
    $mi=1 if $mi>$n;
    my $p=PETSGI::BASIC::Program->new(dialect=>'basic7');
    $p->lines(sprintf <<'BASIC',$fp,$pg,$pp,$n,$mi-1,uc($o{url}),uc($tag));
1 CLR:SLOW:TRAP 9900:IF PEEK({used}) THEN 9910
2 U=PEEK(186):IF U<8 OR U>15 THEN U=8
3 FP=%d:PG=%d:PP=%d:CT=%d:M=%d
4 W=40:IF PEEK(215)=128 THEN W=80
5 ZU$="%s/":TG$="%s"
6 WINDOW 0,0,W-1,24:SCNCLR
8 POKE {used},1:BANK 0:SYS {unpack}:BANK 15:IF PEEK({ok})=0 THEN 9910
9 POKE {width},W:CE=0:IF (PEEK(54534) AND 192)<>0 THEN 30
BASIC
    if (length $in) {
        $p->line(10,'SYS {resume}');
    } else {
        $p->lines(<<'BASIC');
10 PRINT "OPTIONAL 1764 CACHE"
11 PRINT "BANK 0: $C000-$FFFF (16 KIB)"
12 PRINT "EXISTING DATA THERE IS OVERWRITTEN."
13 PRINT "USE ONLY A DISPOSABLE REU REGION."
14 PRINT "Y ENABLE, ANY OTHER KEY CONTINUES"
15 GETKEY K$:IF K$="Y" THEN SYS {claim}
BASIC
    }
    $p->line(30,'CE=PEEK({enabled}):LP=FP:IF CT>PP THEN LP=FP+1');
    if ($list) {
        $p->lines(<<'BASIC');
31 TT=TI:FOR NP=LP TO FP STEP -1:GOSUB 500
32 IF CE=1 AND CN>0 THEN SYS {storepage}:IF PEEK({ok})=0 THEN CE=0:POKE {enabled},0
33 NEXT:TS=TI-TT:CP=FP:IF M>=PP THEN M=M-PP:CP=LP:NP=CP:GOSUB 500
34 GOTO 100
BASIC
    } else {
        $p->line(31,'GOTO 1100');
    }
    $p->lines(<<'BASIC');
100 SCNCLR:IF CN=0 THEN FOR J=1 TO 13:PRINT:NEXT:PRINT "NO ENTRIES. PRESS A."
109 POKE {oldsel},255
112 POKE {sel},M:SYS {draw}:IF PEEK({ok})=0 THEN 9910
120 GETKEY K$:TB=TI
121 IF K$="Q" THEN WINDOW 0,0,W-1,24:SCNCLR:END
122 IF K$="N" THEN NP=CP+1:GOTO 300
123 IF K$="P" THEN NP=CP-1:GOTO 300
124 PC$=MID$(STR$(CP),2)
125 IF K$="R" THEN D$="LIST_"+PC$:RF=1:GOTO 900
126 IF K$="V" THEN 380
127 IF K$="F" AND CN>0 THEN 350
128 IF K$=CHR$(145) AND M>0 THEN POKE {oldsel},M:M=M-1:GOTO 112
129 IF K$=CHR$(17) AND M+1<CN THEN POKE {oldsel},M:M=M+1:GOTO 112
130 IF K$=CHR$(145) AND CP>FP THEN NP=CP-1:GOSUB 500:CP=NP:M=CN-1:GOTO 100
131 IF K$=CHR$(17) AND CP<LP THEN NP=CP+1:GOTO 300
BASIC
    $p->line(132,'IF K$="A" THEN D$="'.($s?'ADD_':'SIGN_').'"+PC$:GOTO 905');
    $p->line(133,'IF K$="W" THEN D$="WORKSHOP":GOTO 905') if $s;
    $p->lines(<<'BASIC');
134 IF CN=0 THEN 120
135 I$="":FOR J=0 TO 8:I$=I$+CHR$(PEEK({idout}+J)):NEXT
136 I$=MID$(STR$(VAL(I$)),2)+"_"+PC$
BASIC
    $p->line(137,'IF K$=CHR$(13) THEN D$="'.($s?'CHILD_':'ENTRY_').'"+I$:GOTO 900');
    if ($s) {
        $p->lines(<<'BASIC');
138 IF K$="E" THEN D$="EDIT_"+I$:GOTO 905
139 IF K$="C" THEN D$="CHECK_"+I$:GOTO 905
BASIC
    }
    $p->lines(<<'BASIC');
140 GOTO 120
300 IF NP<1 OR NP>PG THEN 120
310 IF NP>=FP AND NP<=LP THEN CP=NP:M=0:GOSUB 500:GOTO 109
320 IF CE THEN SYS {step},ASC(K$):IF PEEK({ok}) THEN 610
321 D$="LIST_"+MID$(STR$(NP),2):GOTO 900
350 SCNCLR:PRINT "FIND NAME OR NICKNAME IN CACHE"
351 INPUT "FIND";Q$:IF Q$="" THEN 100
352 IF LEN(Q$)>30 THEN 359
353 FOR J=1 TO LEN(Q$):X=ASC(MID$(Q$,J,1)):IF X>=193 AND X<=218 THEN X=X-128
354 POKE {query}-1+J,X:NEXT:POKE {query}+LEN(Q$),0
355 FOR NP=FP TO LP:IF FP<>LP THEN GOSUB 500
356 SYS {findname}:IF PEEK({ok}) THEN CP=NP:M=PEEK({sel}):NP=LP+1:NEXT:GOTO 100
357 NEXT:IF FP<>LP THEN NP=CP:GOSUB 500
359 PRINT "NO MATCH":GETKEY K$:GOTO 100
380 SCNCLR:PRINT "REU CACHE STATISTICS"
381 PRINT "LEASE: 16 KIB / 6 PAGE SLOTS"
382 PRINT "ENABLED";CE;" HITS";PEEK({hits})+256*PEEK({hits}+1);" MISSES";PEEK({misses})+256*PEEK({misses}+1)
383 PRINT "REPLACEMENTS";PEEK({repls})+256*PEEK({repls}+1)
384 IF TH<0 THEN TH=TH+5184000
385 PRINT "LAST HIT TICKS";TH
386 PRINT "LOOKUP TICKS";PEEK({timing});:IF CT THEN PRINT " STORE";TS;
387 PRINT:PRINT "FREE";FRE(0);FRE(1)
388 IF CE THEN SYS {inspect}:PRINT "VALID SLOT HEADERS";PEEK({occupied});"OF 6"
389 PRINT "ANY KEY":GETKEY K$:GOTO 100
500 CN=CT-(NP-FP)*PP:IF CN>PP THEN CN=PP
501 POKE {flag},NP-FP:POKE {count},CN:GOSUB 550
502 BANK 0:SYS {localpage}:BANK 15:RETURN
550 X=INT(NP/256):POKE {req},NP-256*X:POKE {req}+1,X:RETURN
610 CP=NP:FP=NP:LP=NP:CN=PEEK({count}):M=PEEK({sel}):TH=TI-TB:GOTO 120
900 IF CE=0 THEN 905
901 POKE {flag},RF:SYS {prep}:FOR J=1 TO LEN(D$):POKE {transfer}+59+J,ASC(MID$(D$,J,1)):NEXT
902 X=INT(CP/256):POKE {backpg},CP-256*X:POKE {backpg}+1,X
903 SYS {handoff}:IF PEEK({ok}) THEN D$="C_"+D$+"_"+TG$:GOTO 910
905 D$="P_"+D$+"_"+TG$
910 Z$=ZU$+D$+".PRG"
920 SCNCLR:PRINT "CONTACTING PETSGI..."
930 LOAD Z$,U
940 END
BASIC
    if ($list) {
        for my $line (@{$p->lines}) {
            $line->[1]=PETSGI::Target::C128Santa::palette() if $line->[0]==6;
        }
        # Only full redraws; cursor moves and cache hits retain their fast
        # assembly path untouched. Artwork lives outside assembly's spans.
        $p->line(105,'GOSUB 1000');
        if ($s) {
            $p->lines(<<'BASIC');
1000 IF W=40 THEN WINDOW 30,5,39,13,1:ELSE WINDOW 65,11,78,20,1
1001 PRINT CHR$(158);"    *":PRINT CHR$(30);"   ";CHR$(18);"   ";CHR$(146)
1002 PRINT "  ";CHR$(18);"     ";CHR$(146):PRINT " ";CHR$(18);"       ";CHR$(146)
1003 PRINT CHR$(149);"    +";CHR$(5):WINDOW 0,0,W-1,24:RETURN
BASIC
        } else {
            $p->lines(<<'BASIC');
1000 IF W=40 THEN WINDOW 26,6,39,13,1:ELSE WINDOW 53,12,69,19,1
1001 PRINT CHR$(158);"  *  *  *":PRINT CHR$(5);CHR$(18);"           ";CHR$(146)
1002 PRINT CHR$(18);"  ";CHR$(31);"  ";CHR$(5);"   ";CHR$(31);"  ";CHR$(5);"  ";CHR$(146)
1003 PRINT CHR$(18);"    ";CHR$(28);"   ";CHR$(5);"    ";CHR$(146)
1004 PRINT CHR$(18);"           ";CHR$(146):WINDOW 0,0,W-1,24:RETURN
BASIC
        }
    }
    if (!$list) {
        my $r=$d->{record};
        my ($back)=$s?map {$_->[2]} grep {$_->[0] eq 'B'} @{$d->{choices}}:$d->{back};
        die 'bad back' unless $back =~ /\Alist_(?:focus_)?[1-9][0-9]{0,8}\z/;
        my $ln=1100;
        $p->line($ln++,'SCNCLR');
        for my $v ($d->{title},$s?($r->{name},'TOY 1: '.($r->{toy1}||'(OPEN)'),'TOY 2: '.($r->{toy2}||'(OPEN)'),"CHECKS: $r->{checks} OF 2"):
          ($r->{alias},$r->{message1},$r->{message2},PETSGI::App::Guestbook::origin_label($r),$r->{created}),'B / RETURN BACK  Q QUIT') {
            $p->print_line($ln++,_clean($v));
        }
        my $k=1160;
        for my $ch (@{$d->{choices}||[]}) {
            next if $ch->[0] eq 'B';
            die 'bad detail selector' unless $ch->[2]=~/\A[a-z0-9_]{1,31}\z/;
            $p->print_line($ln++,_clean($ch->[0].' '.$ch->[1]));
            $p->line($k++,'IF K$="'.$ch->[0].'" THEN D$="'.uc($ch->[2]).'":GOTO 905');
        }
        $p->lines(<<'BASIC');
1150 GETKEY K$:TB=TI
1151 IF K$="Q" THEN END
1152 IF K$="B" OR K$=CHR$(13) OR K$=CHR$(157) THEN 1180
1170 GOTO 1150
1180 IF CE THEN SCNCLR:SYS {step},66:IF PEEK({ok}) THEN NP=PEEK({req})+256*PEEK({req}+1):PG=PEEK({total})+256*PEEK({total}+1):GOTO 610
BASIC
        $p->line(1182,'D$="'.uc($back).'":GOTO 905');
    }
    $p->lines(<<'BASIC');
9900 BANK 15:SLOW:PRINT "PETSGI ERROR";ER;" AT";EL
9910 PRINT "RELOAD THE ORDINARY CGI.":END
BASIC
    my %a=%PETSGI::Target::C128Engine::addr;
    for my $line (@{$p->lines}) {
        $line->[1]=~s/\{(\w+)\}/$a{$1}\/\/die("unknown symbol $1")/ge;
    }
    my $bytes=$p->prg;
    my $pad=$a{start}-($p->start+length($bytes)-2);
    die "BASIC overlaps cache engine by ".(-$pad) if $pad<0;
    my $engine=PETSGI::Target::C128Engine::bytes();
    for my $f ([count=>chr($n)],[capacity=>chr($pp)],[total=>pack('v',$list?$pg:0)],
        [origin=>uc($origin)],[gen=>uc($gen)],[session=>uc($tag)],[tag=>uc($tag)],
        [incoming=>uc($in)],[target=>uc($to)]) {
        substr($engine,$a{$f->[0]}-$a{start},length($f->[1]))=$f->[1];
    }
    $bytes.="\0"x$pad;
    $bytes.=$engine;
    if ($n) {
        $bytes.="\0"x($a{stage}-$a{engine_end});
        $bytes.=_record($s,$_) for @rows;
    }
    die 'cache program too large' if length($bytes)>16384 || $p->start+length($bytes)-2>0x5000;
    return $bytes;
}
1;
