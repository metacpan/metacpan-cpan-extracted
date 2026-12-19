package PETSGI::Target::X16::CursorMenu;

use strict;
use warnings;
use PETSGI::BASIC::Program;
use PETSGI::BASIC::CursorMenu ();
use PETSGI::Target::X16::Theme ();

sub render {
    my ($page) = @_;
    my $menu = $page->{cursor_menu};
    my @items = @{$menu->{items}};
    my $count = @items;
    my $last_title = $count - ($count && $items[-1]{back} ? 1 : 0);
    my $heading = @{$page->{lines}};
    my $festive = ($page->{theme} // '') eq 'christmas';
    die "cursor page exceeds target rows\n" if $festive ?
        $heading + ($count<=8?3:2)*($count||1) + 7 >= 55 : $heading + ($count || 1) + 2 >= 25;
    my $at = \&PETSGI::Target::X16::Theme::at;
    my $color = \&PETSGI::Target::X16::Theme::color;
    my $basic = PETSGI::BASIC::Program->new(start => 0x0801);
    my $line = sub { $basic->line(@_) };
    my $quote = \&PETSGI::BASIC::CursorMenu::quote_text;

    $line->(10, "M=$menu->{selected}:H=$heading:DIM L\$($count)");
    my @actions;
    for my $i (1 .. $count) {
        my $item = $items[$i - 1];
        my $dest = 2000 + $i * 10;
        my $label = join '+', map { $_ eq '"' ? 'CHR$(34)' : qq{"$_"} }
            split /(")/, uc($item->{label}), -1;
        $line->(100 + $i, "L\$($i)=$label");
        push @actions, $dest;
        if ($item->{back}) {
            $line->(60 + $i, qq{IF K\$="B" OR K\$=CHR\$(157) THEN $dest});
        } elsif (defined $item->{key}) {
            $line->(60 + $i, qq{IF K\$="$item->{key}" THEN $dest});
        }
        $line->($dest, defined $item->{to} ? qq{D\$="$item->{to}":GOTO 3000} : 'END');
    }
    $line->(20, 'GOTO 1000');
    $line->(30, 'GET K$');
    $line->(35, 'IF K$>="a" AND K$<="z" THEN K$=CHR$(ASC(K$)-32)') if $page->{preserve_case};
    $line->(40, 'IF K$=CHR$(145) AND M>1 THEN R=M:M=M-1:GOSUB 1500:R=M:GOSUB 1500:GOTO 30');
    $line->(50, "IF K\$=CHR\$(17) AND M<$count THEN R=M:M=M+1:GOSUB 1500:R=M:GOSUB 1500:GOTO 30");
    for my $edge ( [55, 145, $menu->{previous}], [45, 17, $menu->{next}] ) {
        my ($number, $key, $destination) = @$edge;
        my $boundary = $number == 45 ? ' AND M=' . $last_title : '';
        $line->($number, qq{IF K\$=CHR\$($key)$boundary THEN D\$="$destination":GOTO 3000}) if defined $destination;
    }
    $line->(80, $count ? 'IF K$=CHR$(13) THEN ON M GOTO ' . join(',', @actions)
                      : 'IF K$=CHR$(13) OR K$="Q" THEN END');
    $line->(90, 'GOTO 30');

    # Fill the labels once, before the first draw.
    $line->(1000, 'IF F=0 THEN F=1:GOTO 101');
    my $number = 1001;
    $line->(100 + $count + 1, 'GOTO 1001');
    if ($festive) {
        $number = PETSGI::Target::X16::Theme::frame($line,$number);
        my $row = 5;
        for my $i (0..$#{$page->{lines}}) {
            my $text = $page->{lines}[$i];
            die "festive line exceeds target width\n" if length($text)>70;
            my $role = $page->{line_roles}{$i} // ($i==0?'heading':'text');
            my ($fg,$bg) = $role eq 'heading' ? (7,0) :
                           $role eq 'status' ? (13,0) :
                           $role eq 'rule' ? (5,0) : (1,0);
            $line->($number++, $at->($row++,4).':'.$color->($fg,$bg).':PRINT '.$quote->($text).';');
        }
        # Right-hand character art stays separate from the 37-character
        # program labels. Vary the row spacing for shorter menus.
        $line->($number++, $at->(15,65).':'.$color->(7,0).':PRINT "*";');
        $line->($number++, 'FOR Y=1 TO 10:'.$at->('15+Y','65-Y').':'.$color->(5,5).':PRINT LEFT$("                     ",2*Y+1);:NEXT Y');
        for my $ornament ([19,64,2],[21,68,7],[23,60,7],[24,69,2],[25,65,7]) {
            $line->($number++, $at->($ornament->[0],$ornament->[1]).':'.$color->($ornament->[2],5).':PRINT "O";');
        }
        $line->($number++, $at->(26,64).':'.$color->(9,9).':PRINT "   ";');
        $line->($number++, $at->(28,57).':'.$color->(7,0).':PRINT "MERRY CHRISTMAS!";');
        $line->($number++, $at->(30,57).':'.$color->(1,0).':PRINT "LUKE 2:10-14";');
        $line->($number++, $count ? "FOR R=1 TO $count:GOSUB 1500:NEXT R" : 'PRINT "NO CHOICES"');
        $line->($number++, $at->(57,2).':'.$color->(7,0).':PRINT "UP/DOWN  SELECT    ENTER  OPEN    LEFT/B  BACK";');
        $line->($number, 'GOTO 30');
        $line->(1500, $at->('H+7+'.($count<=8?3:2).'*R',4).':P$=" ":'.$color->(1,0).':IF R=M THEN P$=">":'.$color->(0,7));
        $line->(1510, 'PRINT P$;" ";LEFT$(L$(R)+"                                          ",42);');
        $line->(1520, $color->(1,0).':RETURN');
    } else {
        $line->($number++, $page->{preserve_case} ? 'PRINT CHR$(15);CHR$(147);' : 'PRINT CHR$(143);CHR$(147);' );
        for my $text (@{$page->{lines}}) {
            die "cursor page line exceeds target width\n" if length($text) >= 40;
            $line->($number++, 'PRINT ' . ($page->{preserve_case}
                ? join(';', map { $_ eq '"' ? 'CHR$(34)' : qq{"$_"} } split /(")/, $text, -1) || '""'
                : $quote->($text) || '""'));
        }
        $line->($number++, $count ? "FOR R=1 TO $count:GOSUB 1510:PRINT:NEXT R" : 'PRINT "NO CHOICES"');
        $line->($number, 'GOTO 30');
        $line->(1500, 'PRINT CHR$(19);:IF H+R>1 THEN FOR J=1 TO H+R-1:PRINT CHR$(17);:NEXT J');
        $line->(1510, 'P$=" ":V=146:IF R=M THEN P$=">":V=18');
        $line->(1520, 'PRINT CHR$(V);P$;LEFT$(L$(R)+"                                      ",38);CHR$(146);');
        $line->(1530, 'RETURN');
    }

    # Load only after the resident loader reports that staging succeeded.
    $line->(3000, $festive ? $at->(56,2).':'.$color->(7,0) : "PRINT CHR\$(19);:FOR J=1 TO H+$count:PRINT CHR\$(17);:NEXT J");
    $line->(3002, 'PRINT "LOADING...                            "');
    $line->(3004, 'FOR I=1 TO LEN(D$):POKE 7679+I,ASC(MID$(D$,I,1)):NEXT I');
    $line->(3010, 'POKE 7680+LEN(D$),0:SYS 8192');
    $line->(3020, 'IF PEEK(7679)>0 THEN 3060');
    $line->(3030, 'PRINT:PRINT "LOAD FAILED. R RETRY / LEFT BACK"');
    $line->(3040, 'GET K$:IF K$="R" THEN 3000');
    $line->(3050, 'IF K$="B" OR K$=CHR$(157) THEN 20');
    $line->(3055, 'GOTO 3040');
    $line->(3060, 'GET K$:IF K$<>"" THEN 3060');
    $line->(3070, 'LOAD "PETSGI-TMP.PRG",8');
    return $basic->prg;
}

1;
