package PETSGI::Target::C128Santa;
use strict;
use warnings;

# Native text mode on both the VIC-II and VDC. The caller sets W to 40/80.
sub palette { 'WINDOW 0,0,W-1,24:COLOR 0,1:SCNCLR:PRINT CHR$(5);:IF W=40 THEN COLOR 4,6' }

sub banner {
    my ($title,$color)=@_; $color //= 28;
    die 'bad title' if $title =~ /[^A-Z0-9 .,!?'*+():\/=\-]/ || length($title)>30;
    my $t='* '.$title.' *';
    $t=sprintf('%-38s',(' ' x int((38-length($t))/2)).$t);
    return 'PRINT CHR$('.$color.');CHR$(18);"'.$t.'";CHR$(146);CHR$(5)';
}

# Eight rows, nine columns; native reverse-video spaces form the branches,
# with gold star and red baubles. Fits even a 10-column window.
sub tree {
    return (
        'PRINT CHR$(158);"    *"',
        'PRINT CHR$(30);"   ";CHR$(18);"   ";CHR$(146)',
        'PRINT "  ";CHR$(18);"  ";CHR$(28);" ";CHR$(30);"  ";CHR$(146)',
        'PRINT " ";CHR$(18);"       ";CHR$(146)',
        'PRINT CHR$(30);CHR$(18);"    ";CHR$(158);" ";CHR$(30);"    ";CHR$(146)',
        'PRINT CHR$(149);"   ";CHR$(18);"   ";CHR$(146)',
        'PRINT CHR$(28);" ";CHR$(18);"   ";CHR$(146);CHR$(158);"+";CHR$(30);CHR$(18);"   ";CHR$(146)',
        'PRINT CHR$(5);'
    );
}
1;
