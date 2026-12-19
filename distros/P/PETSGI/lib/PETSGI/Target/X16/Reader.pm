package PETSGI::Target::X16::Reader;

use strict;
use warnings;
use PETSGI::BASIC::Program;
use PETSGI::Target::X16::Theme ();

# The R49 BASIC extension tokens and the unbanked reader staging area.
my ($screen, $locate, $bload) = ("\xce\x86", "\xce\x92", "\xce\x95");
my $asset_address = 0x6000;

sub literal {
    return join('+', map { $_ eq '"' ? 'CHR$(34)' : qq{"$_"} } split /(")/, $_[0], -1) || '""';
}

sub asset {
    my ($page) = @_;
    return if $page->{deck_slide}; # 40-column slide is small, inline text
    my @lines = @{$page->{lines}};
    my @choices = @{$page->{choices} // []};
    my @literals = map { literal($_) } (@lines, map { ($_->{label}, $_->{to}) } @choices);
    return if @choices <= 14 && length(join '', @literals) <= 1500
        && !grep { length($_) > 140 } @literals;
    return join '', map { pack('A78 A31', $_->{label}, $_->{to}) } @choices if @choices;
    return join '', map { pack('A78', $_) } @lines;
}

sub render {
    my ($page, $name, $uses_asset) = @_;
    my @lines = @{$page->{lines}};
    my @choices = @{$page->{choices} // []};
    my $is_menu = exists $page->{choices};
    my $deck_slide = $page->{deck_slide};
    my $deck_toc = $page->{deck_toc};
    my $height = $deck_slide ? 30 : 60;
    my $mode = $deck_slide ? 3 : 0; # R49: 40x30 or 80x60
    my $color = \&PETSGI::Target::X16::Theme::color;
    my $count = @choices;
    my $selected = $page->{selected} // 1;
    $selected = 1 if $selected < 1 || $selected > $count;
    my $basic = PETSGI::BASIC::Program->new(start => 0x0801);
    my $emit = sub { $basic->line(@_) };
    my $pos = sub { "$locate $_[0],1" };
    my $select = sub {
        my ($token) = @_;
        return 'END' unless defined $token;
        return 'D$=' . literal($token) . ':GOTO 3000';
    };

    if ($uses_asset) {
        die "invalid reader asset page name\n" if length($name) > 29;
        $emit->(1, 'D$=' . literal("a_$name") . ':GOSUB 3100');
        $emit->(2, 'IF PEEK(7675)<>1 THEN 3500');
        $emit->(3, "$bload \"PETSGI-DATA.BIN\",8,0,$asset_address");
    }
    $emit->(5, "M=$selected");
    if (!$uses_asset && $count) {
        $emit->(6, "DIM L\$($count),T\$($count)");
        for my $i (1 .. $count) {
            my $choice = $choices[$i-1];
            $emit->(100+$i, "L\$($i)=" . literal($choice->{label}) . ":T\$($i)=" . literal($choice->{to}));
        }
        $emit->(7, 'GOTO 101');
        $emit->(101+$count, 'GOTO 1000');
    } else {
        $emit->(7, 'GOTO 1000');
    }
    $emit->(30, 'GET K$');
    $emit->(35, 'IF K$>="a" AND K$<="z" THEN K$=CHR$(ASC(K$)-32)');
    if ($count) {
        $emit->(40, 'IF K$=CHR$(145) AND M>1 THEN R=M:M=M-1:GOSUB 1500:R=M:GOSUB 1500:GOTO 30');
        $emit->(42, 'IF K$=CHR$(145) AND M=1 THEN ' . $select->($page->{previous})) if $page->{previous};
        $emit->(45, "IF K\$=CHR\$(17) AND M<$count THEN R=M:M=M+1:GOSUB 1500:R=M:GOSUB 1500:GOTO 30");
        $emit->(47, "IF K\$=CHR\$(17) AND M=$count THEN " . $select->($page->{next})) if $page->{next};
        $emit->(49, 'IF K$=CHR$(13) THEN ' . ($uses_asset
            ? 'A=24654+109*(M-1):J=31:GOSUB 1600:D$=S$:GOTO 51'
            : 'D$=T$(M):GOTO 3000'));
        if ($uses_asset) {
            $emit->(50, 'GOTO 60');
            $emit->(51, 'IF RIGHT$(D$,1)=" " THEN D$=LEFT$(D$,LEN(D$)-1):GOTO 51');
            $emit->(52, 'GOTO 3000');
        }
    }
    my @controls = @{$page->{controls} // []};
    if ($is_menu) {
        push @controls, $page->{return} ? {back => 1, to => $page->{return}, label => 'Back'}
            : {key => 'Q', label => 'Quit'};
    }
    my $key_line = 60;
    my $footer = $is_menu ? 'Up/Down Select   Enter Open' : '';
    for my $item (@controls) {
        my $condition = $item->{back} ? 'K$="B" OR K$=CHR$(157)' : 'K$=' . literal($item->{key});
        $emit->($key_line++, 'IF ' . $condition . ' THEN ' . $select->($item->{to}));
        $footer .= '   ' if length $footer;
        $footer .= $item->{back} ? 'Left/B Back' : "$item->{key} $item->{label}";
    }
    $emit->(60, 'REM CHECK SHORTCUTS') if !@controls;
    $emit->(90, 'GOTO 30');

    if ($deck_slide || $deck_toc) {
        $emit->(1000, "$screen $mode:PRINT CHR\$(15);:" . $color->(1,0) . ':PRINT CHR$(147);');
    } else {
        $emit->(1000, "$screen 0:PRINT CHR\$(15);CHR\$(147);");
    }
    if (!$is_menu && $uses_asset) {
        $emit->(1002, 'FOR R=1 TO ' . @lines . ':A=24576+78*(R-1):J=78:GOSUB 1600:PRINT S$:NEXT R');
    } else {
        my $line = 1002;
        if ($deck_slide) {
            my $head = shift @lines;
            $emit->($line++, $color->(1,6) . ':PRINT ' . literal($head . (' ' x (39-length($head)))) . ';');
            $emit->($line++, $color->(1,0) . ':PRINT');
        }
        if ($deck_slide && keys %{$page->{line_runs} // {}}) {
            # Keep each colored PRINT in a short BASIC line: the spans are
            # data, never executable source. Draw in a separate line range.
            $emit->($line++, 'GOTO 1100');
            my ($n, $row) = (1100, 1);
            my %palette = (text => 1, keyword => 3, string => 13,
                number => 7, variable => 14, name => 3, comment => 15);
            for my $text (@lines) {
                my $runs = $page->{line_runs}{$row++};
                if ($runs) {
                    for my $run (@$runs) {
                        my ($role, $span) = @$run;
                        $emit->($n++, $color->($palette{$role} // 1,0) . ':PRINT ' . literal($span) . ';');
                    }
                    $emit->($n++, $color->(1,0) . ':PRINT');
                } else {
                    $emit->($n++, 'PRINT ' . literal($text));
                }
            }
            die "deck highlight exceeds BASIC line budget\n" if $n >= 1500;
            $emit->($n, 'GOTO 1070');
        } else {
            $emit->($line++, 'PRINT ' . literal($_)) for @lines;
        }
    }
    $emit->(1060, "FOR R=1 TO $count:GOSUB 1500:NEXT R") if $count;
    if ($deck_slide) {
        $footer = join '  ', grep {length} (
            (grep {($_->{key}//'') eq 'P'} @controls) ? 'P Prev' : '',
            (grep {($_->{key}//'') eq 'N'} @controls) ? 'N Next' : '',
            'T TOC', 'Q Quit');
    }
    $emit->(1070, $pos->($height-1) . ':PRINT ' . literal($footer) . ';');
    $emit->(1080, 'GOTO 30');

    if ($count) {
        $emit->(1500, $pos->('R+2') . ':P$=" ":V=146:IF R=M THEN P$=">":V=18');
        $emit->(1510, $uses_asset ? 'A=24576+109*(R-1):J=78:GOSUB 1600' : 'S$=L$(R)');
        if ($deck_toc) {
            $emit->(1512, $color->(1,0) . ':IF R=M THEN ' . $color->(0,7));
            $emit->(1520, 'PRINT P$;S$;LEFT$(' . literal(' ' x 78) . ',78-LEN(S$));:' . $color->(1,0) . ':RETURN');
        } else {
            $emit->(1520, 'PRINT CHR$(V);P$;S$;LEFT$(' . literal(' ' x 78)
                . ',78-LEN(S$));CHR$(146);:RETURN');
        }
    }
    if ($uses_asset) {
        $emit->(1600, 'S$="":FOR I=0 TO J-1:S$=S$+CHR$(PEEK(A+I)):NEXT I:RETURN');
        $emit->(3500, "$screen 0:PRINT \"PAGE DATA UNAVAILABLE. R RETRY / LEFT BACK\"");
        $emit->(3510, 'GET K$:IF K$="R" OR K$="r" THEN 1');
        # Return to the originating view using its normal page token.
        my ($back) = reverse grep { $_->{back} } @controls;
        $emit->(3520, 'IF K$="B" OR K$="b" OR K$=CHR$(157) THEN ' . $select->($back ? $back->{to} : undef));
        $emit->(3530, 'GOTO 3510');
    }
    $emit->(3000, $pos->($height-3) . ':PRINT "Loading...";:GOSUB 3100');
    $emit->(3010, 'IF PEEK(7679)>0 THEN 3060');
    $emit->(3020, $pos->($height) . ':PRINT "Load failed. R retry / Left back";');
    $emit->(3030, 'GET K$:IF K$="R" OR K$="r" THEN 3000');
    $emit->(3040, 'IF K$="B" OR K$="b" OR K$=CHR$(157) THEN 1000');
    $emit->(3050, 'GOTO 3030');
    $emit->(3060, 'GET K$:IF K$<>"" THEN 3060');
    $emit->(3070, 'LOAD "PETSGI-TMP.PRG",8');
    $emit->(3100, 'FOR I=1 TO LEN(D$):POKE 7679+I,ASC(MID$(D$,I,1)):NEXT I');
    $emit->(3110, 'POKE 7680+LEN(D$),0:SYS 8192:RETURN');
    my $bytes = $basic->prg;
    die "reader PRG exceeds 4 KiB\n" if length($bytes) > 4096;
    return $bytes;
}

1;
