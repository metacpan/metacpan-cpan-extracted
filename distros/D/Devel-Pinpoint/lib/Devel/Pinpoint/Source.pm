package Devel::Pinpoint::Source;
use v5.38;
use warnings FATAL => 'all';
use Exporter 'import';

our @EXPORT_OK = qw(lines_of text_of operands_of drawing_of printable);

# A range is { line, column, end_line, end_column }, as B::SourceMap has them: the columns are in bytes, from 0

my %lines;

sub lines_of ($file) {
    return $lines{$file} //= do {
        open my $in, '<:raw', $file or return [];
        local $/ = "\n";
        [ <$in> ];
    };
}

sub text_of ($file, $range) {
    my @lines = lines_of($file)->@[ $range->{line} - 1 .. $range->{end_line} - 1 ] or return '';
    substr($lines[-1], $range->{end_column}) = '';
    return substr join('', @lines), $range->{column};
}

# The ranges of the left and the right operand of an operator
sub operands_of ($operator) {
    my $whole = $operator->{expression} or return;
    my ($line, $column) = $operator->@{ qw(line column) };
    return map { _trimmed($operator->{file}, $_) } (
        { $whole->%*, end_line => $line, end_column => $column },
        { $whole->%*, line => $line, column => $column + length $operator->{text} },
    );
}

# Without the space and the comments around it
sub _trimmed ($file, $range) {
    my $text = text_of($file, $range);
    my ($before, $inside)       = $text =~ /\A((?:\s|#[^\n]*\n)*+)(.*?)(?:\s|(?<=\s)#[^\n]*\n)*\z/s;
    my ($line, $column)         = _moved($range->@{ qw(line column) }, $before);
    my ($end_line, $end_column) = _moved($line, $column, $inside);
    return { line => $line, column => $column, end_line => $end_line, end_column => $end_column };
}

# The place after the text that starts at this one
sub _moved ($line, $column, $text) {
    my $breaks = $text =~ tr/\n//;
    return $breaks ? ($line + $breaks, length $text =~ s/.*\n//sr) : ($line, $column + length $text);
}

# The lines of the source, with ^^^^ below each range, and its note
sub drawing_of ($file, @marks) {
    my $lines   = lines_of($file);
    my $width   = length $marks[-1]{line};
    my $drawing = '';
    my $last    = 0;
    for my $mark (@marks) {
        my $line   = $lines->[ $mark->{line} - 1 ] =~ s/\s+\z//r;
        my $is_all = $mark->{end_line} == $mark->{line};
        my $marked = substr $line, $mark->{column}, $is_all ? $mark->{end_column} - $mark->{column} : length $line;
        $drawing .= sprintf "  %*d | %s\n", $width, $mark->{line}, $line if $mark->{line} != $last;
        $drawing .= sprintf "  %*s | %s%s%s %s\n", $width, '', _space_like(substr $line, 0, $mark->{column}),
                '^' x length(_space_like($marked)), $is_all ? '' : '...', $mark->{note};
        $last = $mark->{line};
    }
    return $drawing;
}

# A note with the text of a value, on one line, and in bytes as the source is
sub printable ($note) {
    utf8::encode($note) if utf8::is_utf8($note);
    return $note =~ s/\n/\\n/gr =~ s/([[:cntrl:]])/sprintf '\\x%02x', ord $1/gaer;
}

# As wide as the text in a terminal
sub _space_like ($text) {
    utf8::decode($text);
    $text =~ s/\p{Nonspacing_Mark}//g;
    $text =~ s/[\p{East_Asian_Width=Wide}\p{East_Asian_Width=Fullwidth}]/  /g;
    return $text =~ s/[^\t]/ /gr;
}

1;
