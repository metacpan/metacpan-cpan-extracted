#!/usr/bin/env perl
# Fails if Japanese text (kanji, hiragana or katakana) appears where the
# repository must be English only (the maintainer's decision).
#
#   perl author/check-english.pl [FILE...]       files (default: tracked and new files)
#   perl author/check-english.pl --commits [REV]  commit messages reachable from REV (default HEAD)
use v5.40;
use Encode ();

my $JAPANESE = qr/[\p{Han}\p{Hiragana}\p{Katakana}]/;
my $found    = 0;

if (@ARGV && $ARGV[0] eq '--commits') {
    my $rev = $ARGV[1] // 'HEAD';
    open my $log, '-|', 'git', 'log', '--format=%H%x00%B%x01', $rev or die "git log: $!\n";
    binmode $log, ':encoding(UTF-8)';
    local $/ = "\x01";
    while (my $entry = <$log>) {
        chomp $entry;
        my ($sha, $message) = split /\x00/, $entry, 2;
        next unless defined $message && $message =~ $JAPANESE;
        say substr($sha =~ s/\A\s+//r, 0, 12), ": Japanese text in the commit message";
        $found = 1;
    }
    close $log or die "git log failed ($?)\n";
}
else {
    my @files = @ARGV ? @ARGV : do {
        open my $git, '-|', 'git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard' or die "git: $!\n";
        local $/ = "\0";
        map { chomp; $_ } <$git>;
    };
    for my $file (grep { -f } @files) {
        open my $fh, '<:raw', $file or next;
        while (my $line = <$fh>) {
            next unless Encode::decode('UTF-8', $line, Encode::FB_DEFAULT) =~ $JAPANESE;
            say "$file:$.: Japanese text";
            $found = 1;
            last;
        }
    }
}
exit($found ? 1 : 0);
