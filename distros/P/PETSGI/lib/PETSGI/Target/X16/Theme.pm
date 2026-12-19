package PETSGI::Target::X16::Theme;
use strict;
use warnings;
use PETSGI::BASIC::CursorMenu ();

# Token bytes checked using SAVE on the R49 ROM. Keep extensions in X16
# renderers; other Commodore dialects retain their ordinary text layout.
use constant SCREEN => "\xce\x86";
use constant COLOR  => "\xce\x8d";
use constant LOCATE => "\xce\x92";
use constant PSGINIT => "\xce\xa4";
use constant PSGNOTE => "\xce\xa5";
use constant PSGVOL => "\xce\xa6";
use constant PSGWAV => "\xce\xa7";
use constant PSGFREQ => "\xce\xa8";
use constant PSGPAN => "\xce\xa9";
use constant PSGPLAY => "\xce\xaa";

sub literal { return join(';',map { $_ eq '"' ? 'CHR$(34)' : qq{"$_"} } split /(")/,$_[0],-1) || '""'; }
sub at { LOCATE . " $_[0],$_[1]" }
sub color { COLOR . " $_[0],$_[1]" }
sub padded {
    my ($s,$width) = @_;
    return literal(substr($s . (' ' x $width),0,$width));
}
sub centered {
    my ($s,$width) = @_;
    my $left = int(($width-length($s))/2);
    return padded((' ' x ($left>0?$left:0)) . $s,$width);
}
sub frame {
    my ($emit,$n) = @_;
    $emit->($n++, SCREEN.' 0:'.color(1,0).':PRINT CHR$(143);CHR$(146);CHR$(147);');
    $emit->($n++, at(1,2).':'.color(7,2).':PRINT '.centered('*  *  *    P E T S G I    *  *  *',76).';');
    $emit->($n++, at(2,2).':'.color(1,5).':PRINT '.centered('C H R I S T M A S   E D I T I O N   2 0 2 6',76).';');
    $emit->($n++, at(3,2).':'.color(7,2).':PRINT '.centered('PERL  /  COMMODORE  /  MERRY CHRISTMAS',76).';');
    $emit->($n++, at(55,2).':'.color(5,0).':PRINT '.literal('=' x 76).';');
    $emit->($n++, at(58,2).':'.color(1,5).':PRINT '.centered('PETSGI  /  NATIVE BASIC  /  NETWORK APPLICATIONS',76).';');
    return $n;
}
1;
