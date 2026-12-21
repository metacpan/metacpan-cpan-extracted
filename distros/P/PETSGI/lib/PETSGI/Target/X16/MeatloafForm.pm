package PETSGI::Target::X16::MeatloafForm;
use strict;
use warnings;
use PETSGI::Target::X16::Theme ();
use PETSGI::Target::X16 ();
# Built from client/x16/meatloaf/replace.asm. No resident network loader
# or SD scratch file: the next screen is validated in bank 1 then copied.
my $copy_hex = 'a5014864019cfa049cfb049cfe04a90185009c2d04a9a08d2e04a20220c6ffb03320cfff4820b7ff8dff04688d00a0ee2d04d003ee2e04eefa04d003eefb04adff0429bfd00eadff042940d00cadfb04c92090cda9018dfe0420ccff68850160eaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaeaa9018500a9028502a9a08503a9018504a9088505b2029204e602d002e603e604d002e605a504cdfc04d0e9a505cdfd04d0e2a5048de103a5058de203a90485012060ca4c21cc';
my $at=\&PETSGI::Target::X16::Theme::at;
my $color=\&PETSGI::Target::X16::Theme::color;
sub valid_url {
    my ($url)=@_;
    return defined($url) && $url =~ m{\Ahttps?://[a-z0-9.:\-]+/[a-z0-9._/\-]+\z} && length($url)<150;
}
sub transfer {
    my ($b,$url,$unit,$message)=@_;
    die "invalid Meatloaf unit" unless $unit =~ /\A(?:8|9|1[0-5])\z/;
    die "invalid Meatloaf application URL" unless valid_url($url);
    $message //= 'CONTACTING NORTH POLE...';
    $b->line(900,$at->(52,3).':'.$color->(7,0).':PRINT "'.$message.'";');
    $b->line(901,'IF LEN(P$)>254 THEN PRINT "FORM TOO LONG":GOTO 500');
    my @hex=unpack('C*',pack('H*',$copy_hex));
    $b->line(902,'RESTORE:FOR ZI=0 TO '.($#hex).':READ ZC:POKE 1024+ZI,ZC:NEXT ZI');
    # PETSGI descriptors hold ASCII strings, not physical PETSCII input.
    # Preserve ASCII case in submitted URI/body by explicitly converting.
    $b->lines(sprintf <<'ENDBASIC',
    903 ZU$="%s?UNIT=%s&PAGE=":FOR ZI=1 TO LEN(D$):ZC=ASC(MID$(D$,ZI,1)):IF ZC>=97 AND ZC<=122 THEN ZC=ZC-32
    904 ZU$=ZU$+CHR$(ZC):NEXT ZI
    905 OPEN 2,%s,2,ZU$:IF ST THEN 970
    906 IF P$="" THEN PRINT#2,"M GET":GOTO 920
    907 PRINT#2,"M POST":PRINT#2,"H CONTENT-TYPE: APPLICATION/X-WWW-FORM-URLENCODED"
    908 ZP$="":FOR ZI=1 TO LEN(P$):ZC=ASC(MID$(P$,ZI,1)):IF ZC>=97 AND ZC<=122 THEN ZC=ZC-32:GOTO 910
    909 IF ZC>=65 AND ZC<=90 THEN ZC=ZC+128
    910 ZP$=ZP$+CHR$(ZC):NEXT ZI
    911 PRINT#2,"B ";LEFT$(ZP$,200):IF LEN(ZP$)>200 THEN PRINT#2,"B+ ";MID$(ZP$,201)
    920 PRINT#2,"S":PRINT#2,"STATUS":ZS$=""
    921 GET#2,ZA$:ZT=ST:ZS$=ZS$+ZA$:IF (ZT AND 191) OR LEN(ZS$)>8 THEN 970
    922 IF (ZT AND 64)=0 THEN 921
    923 IF LEFT$(ZS$,3)<>"200" THEN 970
    924 PRINT#2,"R-B":SYS 1024:ZL=PEEK(1274)+256*PEEK(1275):CLOSE 2
    925 IF PEEK(1278) OR ZL<8 OR PEEK(40960)<>1 OR PEEK(40961)<>8 THEN 980
ENDBASIC
        uc($url), $unit, # 903
        $unit); # 905
    # The same linked-program checks as Target::X16::validate_prg.
    $b->lines(sprintf <<'ENDBASIC',
    930 ZO=2:ZQ=-1
    931 IF ZO+2>ZL THEN 980
    932 ZV=PEEK(40960+ZO)+256*PEEK(40961+ZO):IF ZV=0 THEN 940
    933 ZN=ZV-2047:IF ZN<ZO+6 OR ZN+2>ZL THEN 980
    934 ZR=PEEK(40962+ZO)+256*PEEK(40963+ZO):IF ZR<=ZQ OR ZR>63999 THEN 980
    935 FOR ZI=ZO+4 TO ZN-2:IF PEEK(40960+ZI)=0 THEN 980
    936 NEXT ZI:IF PEEK(40959+ZN)<>0 THEN 980
    937 ZQ=ZR:ZO=ZN:GOTO 931
    940 IF ZQ<0 OR ZO+2<>ZL THEN 980
    942 ZV=2047+ZL:POKE 1276,ZV AND 255:POKE 1277,INT(ZV/256):SYS 1152
    943 END
    970 CLOSE 2
    980 %s:%s:PRINT "HTTP OR PRG ERROR: R RETRY / B BACK";
    981 GET K$:IF K$="R" THEN 900
    982 IF K$="B" OR K$=CHR$(157) THEN GOTO 500
    983 GOTO 981
ENDBASIC
        $at->(52,3), $color->(2,0)); # 980
    my $n=990;
    while(@hex){my @chunk=splice(@hex,0,15);$b->line($n++,'DATA '.join(',',@chunk))}
}
1;
