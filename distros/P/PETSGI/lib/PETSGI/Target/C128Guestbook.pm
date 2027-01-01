package PETSGI::Target::C128Guestbook;
use strict;
use warnings;
use PETSGI::Target::C128Santa ();

# Share the Christmas palette and tree art with Santa. Everything here is
# text in the current display's BASIC 7 editor, including the envelope.
sub _banner { PETSGI::Target::C128Santa::banner(@_) }
sub _tree {
    my ($p,$start)=@_;
    $p->line($start++,$_) for PETSGI::Target::C128Santa::tree();
    $p->line($start,'RETURN');
}
sub _envelope {
    my ($p,$start)=@_;
    $p->lines(sprintf <<'BASIC',$start,$start+1,$start+2,$start+3,$start+4,$start+5);
%d PRINT CHR$(5);CHR$(18);"             ";CHR$(146)
%d PRINT CHR$(18);"  ";CHR$(31);"  ";CHR$(5);"     ";CHR$(31);"  ";CHR$(5);"  ";CHR$(146)
%d PRINT CHR$(18);"    ";CHR$(31);"  ";CHR$(5);" ";CHR$(31);"  ";CHR$(5);"    ";CHR$(146)
%d PRINT CHR$(18);"     ";CHR$(28);"   ";CHR$(5);"     ";CHR$(146)
%d PRINT CHR$(18);"             ";CHR$(146)
%d RETURN
BASIC
}

# DATA and input handling are shared with the ordinary native ledger.
# Each guest page has eight rows. The 40-column preview is stacked below
# the mailbox. The VDC has room for the whole postcard beside the mailbox.
sub list {
    my ($p,$d)=@_;
    my $total=0+($d->{total}//scalar @{$d->{records}});
    $p->line(100,'DX=0:'.PETSGI::Target::C128Santa::palette());
    $p->lines(sprintf <<'BASIC',$total,$total);
95 CP=FP+INT((M-1)/PP):DX=1
96 WINDOW 0,1,39,1,1:PRINT CHR$(158);" PAGE";CP;"/";PG;"  %d GREETINGS";CHR$(5);
97 WINDOW 0,3,39,11,1:GOTO 108
101 CP=FP:IF CT>0 THEN CP=FP+INT((M-1)/PP)
102 IF W=80 THEN GOSUB 1100
103 WINDOW 0,0,39,11,1
104 GOSUB 1200
105 PRINT CHR$(158);" PAGE";CP;"/";PG;"  %d GREETINGS"
106 PRINT CHR$(30);CHR$(18);"  VISITOR - NEWEST FIRST    SENT      ";CHR$(146);CHR$(5)
107 IF CT=0 THEN PRINT:PRINT "  NO GREETINGS YET. PRESS A TO SIGN.":GOTO 130
108 FS=(CP-FP)*PP+1:EN=FS+PP-1:IF EN>CT THEN EN=CT
109 FOR J=FS TO EN
110 GOSUB 1230
111 NEXT
129 IF DX=1 THEN 131
130 IF W=40 THEN WINDOW 30,12,39,20,1:GOSUB 1300
131 IF W=40 THEN WINDOW 0,12,29,19,1:ELSE WINDOW 40,2,79,11,1
132 IF W=80 THEN GOSUB 1210:PRINT
133 IF CT=0 THEN PRINT CHR$(158);"  MERRY CHRISTMAS!":GOTO 146
134 PRINT CHR$(158);CHR$(18);" ";LEFT$(NM$(M),24);" ";CHR$(146)
135 PRINT CHR$(5);" ";LEFT$(D1$(M),24)
136 PRINT " ";LEFT$(D2$(M),24)
137 PRINT CHR$(30);" VIA ";LEFT$(D3$(M),24)
138 PRINT CHR$(159);" ";LEFT$(D4$(M),23);CHR$(5)
139 IF DX=1 THEN DX=0:GOTO 153
146 WINDOW 0,20,W-1,24,1
147 PRINT CHR$(158);" UP/DOWN PICK    RETURN READ    A SIGN"
148 PRINT CHR$(5);" N/P PAGE   F FIND   R REFRESH   Q QUIT"
149 PRINT CHR$(30);"       POWERED BY PERL PETSGI";CHR$(5);
150 IF W=80 THEN WINDOW 40,20,79,24,1:PRINT CHR$(159);" FIND SEARCHES THE CACHED PAGES":PRINT " CACHE";FP;"-";LP:PRINT CHR$(5);" NO PERSONAL DETAILS, PLEASE";
151 GOTO 153
BASIC
    # Only the changed rows and preview need repainting on cursor movement.
    # Cached page changes redraw the list and page counter, not the stationery.
    $p->lines(<<'BASIC');
180 IF M<FS OR M>EN THEN 95
181 J=M+1:IF K$=CHR$(17) THEN J=M-1
182 GOSUB 1260:J=M:GOSUB 1260:DX=1:GOTO 131
1100 WINDOW 40,0,79,1,1:GOSUB 1220
1101 WINDOW 1,12,13,20,1:GOSUB 1300
1102 WINDOW 69,12,79,20,1:GOSUB 1300
1103 WINDOW 16,13,33,19,1:GOSUB 1310
1104 WINDOW 34,13,67,19,1
1105 PRINT CHR$(159);" *      *       *        *"
1106 PRINT CHR$(158);"    MERRY CHRISTMAS!"
1107 PRINT CHR$(5);"  GREETINGS FROM THE"
1108 PRINT "      8-BIT WORLD"
1109 PRINT CHR$(159);"    *       *      *     *";CHR$(5)
1110 RETURN
1230 IF J=M THEN PRINT CHR$(158);CHR$(18);"> ";:ELSE PRINT CHR$(5);"  ";
1231 PRINT LEFT$(NM$(J)+"                        ",24);"  ";LEFT$(D4$(J),10);CHR$(146);CHR$(5)
1232 RETURN
1260 WINDOW 0,3+J-FS,39,4+J-FS:GOTO 1230
BASIC
    $p->line(1200,_banner('CHRISTMAS GUESTBOOK',28).':RETURN');
    $p->line(1210,_banner('SELECTED GREETING',30).':RETURN');
    $p->line(1220,_banner('NORTH POLE POST OFFICE',30).':RETURN');
    _tree($p,1300);
    _envelope($p,1310);
}

# Form payloads, traps and the entire receipt path remain in IECForms.
# The 40-column paper occupies the middle of the VDC. Artwork and controls
# use independent windows so that field editing cannot overwrite them.
sub stationery {
    my ($p,$d,$emit)=@_;
    $p->line(5,PETSGI::Target::C128Santa::palette());
    $emit->('IF W=80 THEN GOSUB 1100');
    $emit->('WINDOW INT((W-40)/2),0,INT((W+40)/2)-1,24,1');
    $emit->(_banner($d->{title},28));
    $emit->('PRINT CHR$(158);"       NORTH POLE POST OFFICE"');
    $emit->('PRINT CHR$(30);"       POWERED BY PERL PETSGI";CHR$(5)');
    $emit->('PRINT');
    $p->lines(<<'BASIC');
1100 WINDOW 5,7,18,17,1:GOSUB 1300
1101 WINDOW 62,8,78,17,1:GOSUB 1310
1102 RETURN
BASIC
    _tree($p,1300);
    _envelope($p,1310);
}

sub postcard {
    my ($r,$emit,$screen)=@_;
    $emit->(_banner('SPECIAL DELIVERY',30));
    $emit->('PRINT CHR$(158);');
    $screen->(' FROM: '.$r->{alias});
    $emit->('PRINT:PRINT CHR$(5);');
    $screen->('  '.$r->{message1});
    $screen->('  '.$r->{message2});
    $emit->('PRINT:PRINT CHR$(159);');
    $screen->(' VIA: '.PETSGI::App::Guestbook::origin_label($r));
    $screen->(' SENT: '.$r->{created}.' UTC');
    $emit->('PRINT:PRINT CHR$(158);"       * MERRY CHRISTMAS! *";CHR$(5):PRINT');
}
1;
