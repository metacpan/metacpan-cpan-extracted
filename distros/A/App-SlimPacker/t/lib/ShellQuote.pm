package ShellQuote;
use strict;
use warnings;
use Exporter 'import';

our @EXPORT_OK = ('shq');

# Mirrors bin/slimpack's _shell_quote: backticks run through cmd.exe on
# Windows, which does not treat single quotes as quoting.
sub shq {
    my ($s) = @_;
    if ($^O eq 'MSWin32') {
        $s =~ s/"/\\"/g;
        return qq{"$s"};
    }
    $s =~ s/'/'\\''/g;
    return "'$s'";
}

1;
