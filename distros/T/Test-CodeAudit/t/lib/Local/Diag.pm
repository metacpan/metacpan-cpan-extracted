package Local::Diag;

use 5.008001;
use strict;
use warnings;

BEGIN {
    our @EXPORT_OK = qw(
        files_listed_in_diag
    );
}

use Exporter 5.57 qw(import);

# Files a failing code_audit_ok lists, in order, each once: lines indented
# four spaces, as file:line, followed by ": " and the rule broken when there
# is more than one rule, a line per rule
sub files_listed_in_diag {
    my ($diag) = @_;

    my @file_per_line = map { /\A [ ]{4} (.+?) :\d+ (?: :[ ] | \z )/x ? $1 : () } split /\n/, $diag;

    my @files_listed_in_diag;

    for my $file (@file_per_line) {
        if ( !@files_listed_in_diag || $files_listed_in_diag[-1] ne $file ) {
            push @files_listed_in_diag, $file;
        }
    }

    return @files_listed_in_diag;
}

1;
