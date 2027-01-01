package PETSGI::Target::IECForms;
use strict;
use warnings;
use PETSGI::BASIC::Program;
use PETSGI::App::Guestbook ();
use PETSGI::Target::C128Santa ();
use PETSGI::Target::C128Guestbook ();

sub render {
    my ($class,$d,%opt)=@_;
    my $id=$opt{target};
    die 'unsupported native form target' unless $id eq 'c64' || $id eq 'c128';
    my $url=$opt{url};
    die 'invalid canonical CGI URL' unless defined($url) &&
        $url =~ m{\Ahttps?://[a-z0-9.:-]+/[a-z0-9_./-]+\z} && length($url)<100;
    my $tag=$opt{tag};
    die 'invalid page tag' unless defined $tag && $tag =~ /\A[a-f0-9]{12}\z/;
    if ($id eq 'c128' && ($d->{kind} eq 'ledger' || $d->{kind} eq 'list')) {
        require PETSGI::Target::C128Forms;
        return PETSGI::Target::C128Forms->render_list($d,%opt);
    }
    my $p=PETSGI::BASIC::Program->new(start=>$id eq 'c64'?0x0801:0x1c01,
        ($id eq 'c128'?(dialect=>'basic7'):()));
    my $n=20;
    my $emit=sub {$p->line($n++,$_[0])};
    my $screen=sub {
        my $s=uc($_[0]//'');$s =~ s/[^A-Z0-9 .,!?'*+():\/=\-]/?/g;
        while (length($s)>38) {
            my $cut=rindex(substr($s,0,39),' ');$cut=38 if $cut<1;
            $p->print_line($n++,substr($s,0,$cut,''));$s =~ s/\A +//;
        }
        $p->print_line($n++,$s);
    };
    my $go=sub {
        my ($selector)=@_;
        die 'bad selector' unless $selector =~ /\A[a-z0-9_]{1,31}\z/;
        return 'D$="'.uc($selector).'":GOTO 900';
    };
    my $kind=$d->{kind};
    my $guest=$id eq 'c128' && ($kind eq 'detail' ||
        ($kind eq 'form' && $d->{form}{submit}{action} eq 'sign') ||
        ($kind eq 'error' && $d->{title} eq 'GUESTBOOK MESSAGE'));
    my $festive=($kind =~ /\A(?:ledger|letter|check|workshop)\z/ ||
        ($kind eq 'form' && $d->{form}{submit}{action} eq 'save') ||
        ($kind eq 'error' && $d->{title} eq 'NORTH POLE MESSAGE'));
    $p->line(1,$id eq 'c64'?'POKE 45,000:POKE 46,000:CLR':'CLR:SLOW');
    # IEC LOAD sets the KERNAL device number. Capture it on each new page.
    $p->lines(<<'ENDBASIC');
    2 U=PEEK(186):IF U<8 OR U>15 THEN U=8
    3 W=40
ENDBASIC
    $p->line(4,'IF PEEK(215)=128 THEN W=80') if $id eq 'c128';
    if ($guest) {
        PETSGI::Target::C128Guestbook::stationery($p,$d,$emit);
    } elsif ($festive && $id eq 'c128') {
        $p->line(5,PETSGI::Target::C128Santa::palette());
        $emit->('IF W=80 THEN GOSUB 1100');
        $emit->('WINDOW INT((W-40)/2),0,INT((W+40)/2)-1,24,1');
        $emit->(PETSGI::Target::C128Santa::banner($d->{title}));
        $emit->('PRINT CHR$(158);"NORTH POLE / POWERED BY PERL PETSGI";CHR$(5)');
        $screen->($d->{subtitle});
        $screen->('');
        $p->line(1100,'WINDOW 4,7,17,19,1');
        my $tn=1101;
        $p->line($tn++,$_) for PETSGI::Target::C128Santa::tree();
        $p->line($tn++,'WINDOW 66,7,78,19,1');
        $p->line($tn++,$_) for PETSGI::Target::C128Santa::tree();
        $p->line($tn,'RETURN');
    } elsif ($festive) {
        $p->line(5,'POKE 53280,2:POKE 53281,0:PRINT CHR$(147);CHR$(5);');
        $emit->(PETSGI::Target::C128Santa::banner($d->{title}));
        $emit->('PRINT CHR$(158);"NORTH POLE / POWERED BY PERL PETSGI";CHR$(5)');
        $screen->($kind eq 'ledger'?'':$d->{subtitle});
    } else {
        $p->line(5,$id eq 'c128'?'WINDOW 0,0,W-1,24:SCNCLR:PRINT CHR$(18);':'PRINT CHR$(147);CHR$(18);');
        $screen->($d->{title});
        $emit->('PRINT CHR$(146);');
        $screen->('POWERED BY PERL PETSGI');
        $screen->('');
    }
    if ($id eq 'c128') {
        $p->line(7,'TRAP 10000');
        $p->lines(<<'ENDBASIC');
        10000 WINDOW 0,0,W-1,24:SCNCLR
        10010 PRINT "PETSGI ERROR ";ER;" AT ";EL:PRINT ERR$(ER)
        10020 IF SF=1 THEN PRINT "SAVE OUTCOME UNKNOWN. RECEIPT:":PRINT RC$
        10030 PRINT "DO NOT REPEAT AN UNCERTAIN SAVE."
        10040 PRINT "RELOAD ORIGINAL CGI OR RECEIPT.":END
ENDBASIC
    }
    my %keys;
    if ($kind eq 'ledger' || $kind eq 'list') {
        my @rows=@{$d->{records}};
        my $count=@rows;
        $screen->($kind eq 'ledger'?sprintf('PAGE %d/%d  %d CHILDREN',@$d{qw(page pages)},($d->{message}=~/^(\d+)/?$1:0)):
            sprintf('PAGE %d/%d  %d GREETINGS',@$d{qw(page pages total)}));
        $screen->('UP/DOWN SELECT  RETURN OPEN');
        $screen->($kind eq 'ledger'?'A ADD  W WORKSHOP  N/P PAGE  R/Q':'A SIGN  N/P PAGE  R RELOAD  Q QUIT');
        if ($count) {
            my $sel=$d->{selected}||1;
            $emit->("M=$sel:DIM L\$($count),F\$($count),T\$($count)");
            for my $i (1..$count) {
                my $r=$rows[$i-1];my ($short,$wide,$to);
                if ($kind eq 'ledger') {
                    my $checks='['.('X' x $r->{checks}).('-' x (2-$r->{checks})).']';
                    $short=sprintf('%-22s %s',$r->{name},$checks);
                    $wide=sprintf('%-22s %-22s %-22s %s',$r->{name},$r->{toy1}||'(OPEN)',$r->{toy2}||'(OPEN)',$checks);
                    $to=join('_','child',$r->{id},$d->{page});
                } else {
                    $short=sprintf('%-18s %.17s',substr($r->{alias},0,18),$r->{message1});
                    $wide=sprintf('%-24s %-24s %s',$r->{alias},$r->{message1},uc(PETSGI::App::Guestbook::origin_label($r)));
                    $to=join('_','entry',$r->{id},$d->{page});
                }
                for ($short,$wide) { s/[^A-Z0-9 .,!?'*+():\/=\[\]\-]/?/g;$_=substr($_,0,76) }
                $emit->(qq{L\$($i)="$short":T\$($i)="}.uc($to).'"');
                $emit->(qq{F\$($i)="$wide"}) if $id eq 'c128';
            }
            $emit->('GOTO 400');
            # C64 KERNAL PLOT sets the cursor on an absolute screen row.
            # Draw the list once, then only repaint old/new selection rows.
            $p->line(400,"FOR J=1 TO $count:GOSUB 460:NEXT");
            $p->line(410,'GOSUB 470') if $festive;
            $p->line(440,'GOTO 500');
            $p->line(460,'POKE 781,5+J:POKE 782,0:POKE 783,0:SYS 65520');
            $p->line(461,'PRINT CHR$(146);CHR$(5);:IF J=M THEN PRINT CHR$(18);CHR$(158);');
            $p->line(462,'PRINT L$(J);CHR$(146);CHR$(5);:RETURN');
            if ($festive) {
                my $ln=470;my $row=6;
                for my $art (PETSGI::Target::C128Santa::tree()) {
                    $p->line($ln++,'POKE 781,'.$row++.':POKE 782,30:POKE 783,0:SYS 65520:'.$art.($art=~/;$/?'':';'));
                }
                $p->line($ln,'RETURN');
            }
            $p->lines(sprintf <<'ENDBASIC',$count);
            502 IF K$=CHR$(145) AND M>1 THEN J=M:M=M-1:GOSUB 460:J=M:GOSUB 460:GOTO 500
            503 IF K$=CHR$(17) AND M<%d THEN J=M:M=M+1:GOSUB 460:J=M:GOSUB 460:GOTO 500
            504 IF K$=CHR$(13) THEN D$=T$(M):GOTO 900
ENDBASIC
        } else {$screen->('NO ENTRIES YET. PRESS A.');$emit->('GOTO 500')}
        %keys=%{$d->{actions}};
    } elsif ($kind eq 'form' || $kind eq 'check') {
        my $form=$d->{form};my $h=$form->{submit}{hidden};
        if ($guest) {
            $emit->('PRINT CHR$(30);CHR$(18);"  C128 / MEATLOAF    PUBLIC GUESTBOOK ";CHR$(146);CHR$(5)');
        } else {
            $screen->('PUBLIC DEMO - NO PRIVATE INFORMATION.');
        }
        $screen->($d->{message});
        if ($kind eq 'check') {
            my $r=$d->{record};
            if ($festive) {
                $emit->('PRINT CHR$(158);');$screen->('DEAR SANTA,');
                $emit->('PRINT CHR$(5);');$screen->($r->{name});
                $screen->('TOY 1: '.($r->{toy1}||'(OPEN)'));
                $screen->('TOY 2: '.($r->{toy2}||'(OPEN)'));
                $emit->('PRINT CHR$(30);');$screen->("CHECKS: $r->{checks} OF 2");$emit->('PRINT CHR$(5);');
            } else {$screen->($r->{name});$screen->($r->{toy1});$screen->($r->{toy2})}
        } else {
            $screen->('RETURN ACCEPTS. DEL ERASES.');
            $screen->('HOME CLEARS. LEFT CANCELS.');
        }
        my @fields=@{$form->{fields}};
        my @vars=qw(A$ B$ C$);
        for my $i (0..$#fields) {
            my $f=$fields[$i];
            $emit->('PRINT CHR$(158);') if $festive || $guest;
            $screen->($f->{label}.($guest && !$f->{required}?' (OPTIONAL)':'').':');
            $emit->('PRINT CHR$(5);') if $festive || $guest;
            $emit->('I$="'.$f->{value}.'":MX='.$f->{maxlength}.':PRINT I$;:GOSUB 600');
            $emit->("IF LEN(I\$)=0 THEN GOTO ".($n-1)) if $f->{required};
            $emit->("$vars[$i]=I\$");
        }
        my $action=$form->{submit}{action};
        my @hidden=$action eq 'sign'?qw(p nonce):qw(id rev p nonce);
        my $prefix=join(',',uc($action),map {uc($h->{$_})} @hidden);
        my $payload='"'.$prefix.'"';
        $payload.='+","+'.$_ for @vars[0..$#fields];
        $emit->("P\$=$payload");
        $screen->('');
        $screen->($form->{submit}{label});
        $screen->('Y CONFIRM  N CANCEL');
        $emit->('GOTO 500');
        $keys{N}=$form->{cancel}{page};
        $p->line(501,'IF K$="Y" THEN GOTO 799');
        $p->line(502,'IF K$=CHR$(157) THEN '.$go->($form->{cancel}{page}));
        if (@fields) {
            $p->line(600,$id eq 'c128'?'GETKEY K$':'GET K$:IF K$="" THEN 600');
            $p->line(610,'X=ASC(K$):IF X=157 THEN '.$go->($form->{cancel}{page}));
            $p->lines(<<'ENDBASIC');
            620 IF X=13 THEN PRINT:RETURN
            625 IF X=19 AND LEN(I$)=0 THEN 600
            630 IF X=19 THEN FOR J=1 TO LEN(I$):PRINT CHR$(20);:NEXT:I$="":GOTO 600
            640 IF X=20 AND LEN(I$)>0 THEN I$=LEFT$(I$,LEN(I$)-1):PRINT CHR$(20);:GOTO 600
            650 IF X>=193 AND X<=218 THEN X=X-128:K$=CHR$(X)
            660 IF LEN(I$)>=MX THEN 600
            670 IF X=32 OR X=39 OR X=45 OR X=46 THEN 700
            680 IF X>=48 AND X<=57 THEN 700
            690 IF X<65 OR X>90 THEN 600
            700 I$=I$+K$:PRINT K$;:GOTO 600
ENDBASIC
        }
        _post_form($p,$id,uc(substr($h->{nonce},0,12)));
    } else {
        if ($kind eq 'letter' || $kind eq 'detail') {
            my $r=$d->{record};
            if ($kind eq 'letter') {
                if ($festive) {
                    $emit->('PRINT CHR$(158);CHR$(18);"       SPECIAL DELIVERY       ";CHR$(146);CHR$(5)');
                    $screen->('');$screen->('DEAR SANTA,');$screen->('MY NAME IS '.$r->{name}.'.');
                    $screen->('THIS CHRISTMAS I WOULD LIKE...');
                    $emit->('PRINT CHR$(30);');$screen->('TOY 1: '.($r->{toy1}||'(OPEN)'));
                    $screen->('TOY 2: '.($r->{toy2}||'(OPEN)'));$emit->('PRINT CHR$(5);');
                    $screen->('LOVE, '.$r->{name});
                    $emit->('PRINT CHR$(158);');$screen->("CHECKS: $r->{checks} OF 2");
                    $emit->('PRINT "CHECK 1 ['.($r->{checks}>=1?'X':' ').']   CHECK 2 ['.($r->{checks}>=2?'X':' ').']"');
                    $emit->('PRINT CHR$(5);');
                } else {
                    $screen->($r->{name});$screen->('TOY 1: '.($r->{toy1}||'(OPEN)'));
                    $screen->('TOY 2: '.($r->{toy2}||'(OPEN)'));$screen->("CHECKS: $r->{checks} OF 2");
                }
            } elsif ($guest) {
                PETSGI::Target::C128Guestbook::postcard($r,$emit,$screen);
            } else {
                $screen->('FROM: '.$r->{alias});$screen->($r->{message1});$screen->($r->{message2});
                $screen->(uc(PETSGI::App::Guestbook::origin_label($r)));$screen->($r->{created}.' UTC');
            }
        } elsif ($kind eq 'workshop') {
            my $s=$d->{stats};
            my $pct=$s->{total}?int(100*$s->{ready}/$s->{total}):0;
            if ($festive) {
                for my $v (['GOOD CHILDREN',$s->{total}],['TOYS ASSIGNED',$s->{toys}],
                    ['TOYS STILL UNASSIGNED',2*$s->{total}-$s->{toys}],
                    ['CHECKED ONCE',$s->{once_count}],['CHECKED TWICE',$s->{ready}],
                    ['NOT CHECKED',$s->{unchecked}]) {
                    $screen->(sprintf('%-28s %4d',@$v));
                }
                $screen->('');$emit->('PRINT CHR$(158);');
                $screen->('CHRISTMAS READINESS: '.$pct.' PERCENT');
                my $filled=int($pct*30/100);
                $emit->('PRINT CHR$(18);CHR$(30);"'.(' 'x$filled).'";CHR$(28);"'.(' 'x(30-$filled)).'";CHR$(146);CHR$(5)');
                $screen->(($s->{total}-$s->{ready}).' LETTERS STILL NEED CHECKING.');
                $screen->('MERRY CHRISTMAS!');
            } else {
                for my $k (qw(total toys ready once_count unchecked)) {$screen->(uc($k).': '.$s->{$k})}
                $screen->('READINESS '.$pct.' PERCENT');$screen->('['.('*'x int($pct/5)).('-'x(20-int($pct/5))).']');
            }
            $keys{B}='list_1';
        }
        $screen->($d->{message}) if $d->{message};
        for my $choice (@{$d->{choices}||[]}) {$screen->($choice->[0].' '.$choice->[1]);$keys{$choice->[0]}=$choice->[2]}
        $keys{B}=$d->{back} if $d->{back};
        if ($keys{B}) {$screen->('B / RETURN BACK');$p->line(502,'IF K$=CHR$(13) OR K$=CHR$(157) THEN '.$go->($keys{B}))}
        $emit->('GOTO 500');
    }
    # Preserve the canonical origin rather than the Host header.
    $p->line(6,'ZU$="'.uc($url).'/":TG$="'.uc($tag).'"');
    $p->line(500,$id eq 'c128'?'GETKEY K$':'GET K$:IF K$="" THEN 500');
    $p->line(509,($id eq 'c128' && ($festive || $guest))?'IF K$="Q" THEN WINDOW 0,0,W-1,24:SCNCLR:END':'IF K$="Q" THEN END');
    my $k=510;
    for my $key (sort keys %keys) {$p->line($k++,'IF K$="'.$key.'" THEN '.$go->($keys{$key}))}
    $p->line(599,'GOTO 500');
    $p->lines(<<'ENDBASIC');
    900 D$="P_"+D$+"_"+TG$
    910 Z$=ZU$+D$+".PRG"
    920 PRINT CHR$(147);"CONTACTING PETSGI..."
    930 LOAD Z$,U
    940 END
ENDBASIC
    if ($id eq 'c128' && ($festive || $guest)) {
        for my $line (@{$p->lines}) {
            $line->[1]='WINDOW 0,0,W-1,24:SCNCLR:PRINT "CONTACTING PETSGI..."' if $line->[0]==920;
        }
    }
    if ($id eq 'c64') {
        my $end=$p->start+length($p->prg)-2;
        my ($first)=grep {$_->[0]==1} @{$p->lines};
        $first->[1]=sprintf('POKE 45,%03d:POKE 46,%03d:CLR',$end&255,$end>>8);
    }
    my $bytes=$p->prg;die 'native form too large' if length($bytes)>8192;
    return $bytes;
}

# A channel-1 raw PRINT# is ambiguous. In Meatloaf's HTTP stream, a leading
# S or C may start a command, and closing a full-mode stream does not send
# the queued request. Use the same explicit exchange on C64 and C128.
# The first GET# dispatches the POST. Keep its ST before any more I/O.
sub _post_form {
    my ($p,$id,$prefix)=@_;
    die 'invalid receipt prefix' unless $prefix =~ /\A[A-F0-9]{12}\z/;
    $p->lines(sprintf <<'BASIC',$prefix,$prefix);
    799 SF=1:RC$="R_%s.PRG"
    800 PRINT "SENDING. PLEASE WAIT..."
    810 Z$=ZU$+"WRITE.SEQ"
    811 OPEN 2,U,2,Z$:IF ST<>0 THEN 850
    812 PRINT#2,"M POST":IF ST<>0 THEN 850
    813 PRINT#2,"H CONTENT-TYPE: APPLICATION/OCTET-STREAM":IF ST<>0 THEN 850
    814 PRINT#2,"B ";P$:IF ST<>0 THEN 850
    815 PRINT#2,"S":IF ST<>0 THEN 850
    816 PRINT#2,"STATUS":ZS$=""
    820 GET#2,ZA$:ZT=ST:IF (ZT AND 191)<>0 THEN 850
    821 IF ZA$=CHR$(13) THEN 825
    822 IF ZA$<"0" OR ZA$>"9" OR LEN(ZS$)>=3 THEN 850
    823 ZS$=ZS$+ZA$:IF (ZT AND 64)=0 THEN 820
    825 IF LEN(ZS$)<>3 THEN 850
    826 CLOSE 2:IF ZS$<>"200" THEN 859
    830 D$="R_%s":GOTO 910
    850 CLOSE 2:ZS$="UNKNOWN"
    860 PRINT CHR$(147);"HTTP STATUS: ";ZS$
    861 IF LEFT$(ZS$,1)="4" THEN 880
    862 PRINT "SAVE OUTCOME UNKNOWN."
    863 PRINT "CHECKING RECEIPT ONLY.":PRINT RC$
    864 PRINT "RETURN CHECKS. Q QUITS."
    865 GET K$:IF K$="Q" THEN END
    866 IF K$<>CHR$(13) THEN 865
    867 GOTO 830
    880 PRINT "SAVE REJECTED. REOPEN THE FORM."
    881 IF ZS$="409" THEN PRINT "CHECK FOR CHANGES OR INVALID FIELDS."
    882 PRINT "RETURN TO LIST. Q QUITS."
    883 GET K$:IF K$="Q" THEN END
    884 IF K$<>CHR$(13) THEN 883
    885 SF=0:D$="LIST_1":GOTO 900
BASIC
    # Reset the editable window before diagnostic output, including Q.
    $p->line(859,$id eq 'c128'?'WINDOW 0,0,W-1,24':'REM FULL SCREEN');
}
1;
