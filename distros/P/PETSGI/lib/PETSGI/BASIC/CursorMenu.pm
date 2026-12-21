package PETSGI::BASIC::CursorMenu;

use strict;
use warnings;
use PETSGI::BASIC::Program;

sub quote_text {
    my ($text) = @_;
    return join ';', map { $_ eq '"' ? 'CHR$(34)' : qq{"$_"} } split /(")/, uc($text), -1;
}

sub render {
    my ($page, %target) = @_;
    my $menu = $page->{cursor_menu} or die "expected a cursor menu\n";
    my @items = @{$menu->{items}};
    die "cursor page exceeds target rows\n"
        if @{$page->{lines}} + (@items || 1) + 1 >= $target{rows};
    my $program = PETSGI::BASIC::Program->new(start => $target{start});
    my $line = 1000;
    my $draw = sub { $program->line($line++, $_[0]) };
    $program->line(10, "M=$menu->{selected}");
    $program->line(20, 'GOSUB 1000');
    $draw->('PRINT CHR$(147);');
    for my $i (0 .. $#{$page->{lines}}) {
        my $text = $page->{lines}[$i];
        die "cursor page line exceeds target width\n" if length($text) >= $target{columns};
        my $line = quote_text($text) || '""';
        $line = 'CHR$(18);' . $line . ';CHR$(146)'
            if $target{reverse_heading} && ($page->{line_roles}{$i} // '') eq 'heading';
        $draw->('PRINT ' . $line);
    }
    my $index = 0;
    my @actions;
    my $count = scalar @items;
    $program->lines(sprintf <<'ENDBASIC',
    30 GET K$
    40 IF K$=CHR$(145) AND M>1 THEN M=M-1:GOTO 20
    50 IF K$=CHR$(17) AND M<%s THEN M=M+1:GOTO 20
ENDBASIC
        $count); # 50
    for my $item (@items) {
        my $row = ++$index;
        my $action = 2000 + $row * 10;
        my $label = quote_text($item->{label});
        $draw->($target{reverse_selected}
            ? qq{IF M=$row THEN PRINT CHR\$(18);">";$label;CHR\$(146)}
            : qq{IF M=$row THEN PRINT ">";$label});
        $draw->(qq{IF M<>$row THEN PRINT " ";$label});
        if (defined $item->{key} || $item->{back}) {
            my $condition = $item->{back} ? 'K$="B" OR K$=CHR$(157)' : qq{K\$="$item->{key}"};
            $program->line(60 + $row, "IF $condition THEN $action");
        }
        push @actions, $action;
        unless (defined $item->{to}) {
            $program->line($action, 'END');
            next;
        }
        my @code = $target{action}->($item->{to});
        die "invalid cursor menu action length\n" unless @code && @code <= 10;
        $program->line($action++, $_) for @code;
    }
    if (@actions) {
        $program->line(80, 'IF K$=CHR$(13) THEN ON M GOTO ' . join ',', @actions);
    } else {
        $draw->('PRINT "NO CHOICES"');
        $program->line(80, 'IF K$=CHR$(13) OR K$="Q" THEN END');
    }
    $draw->('RETURN');
    $program->line(90, 'GOTO 30');
    $program->line(@$_) for @{$target{shared} // []};
    $target{prepare}->($program) if $target{prepare};
    return $program->prg;
}

1;
