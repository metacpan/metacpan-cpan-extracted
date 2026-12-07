#!perl
use 5.010;
use strict;
use warnings;
use Test::More;

# The decoder is the check on the encoder, and shares nothing with it. Its
# sources include vidfrm.h, frame.h, its own header and its own tables, and
# no other header of this dist.

my @decoder = sort glob('src/decode*.c');
plan skip_all => 'run from the dist\'s own directory' unless @decoder >= 5;

my %allowed = map { $_ => 1 } qw(vidfrm/vidfrm.h vidfrm/frame.h vidfrm/decode.h vidfrm/decode_tables.h);
my (%asked, @wrong);
for my $file (@decoder, 'include/vidfrm/decode.h', 'include/vidfrm/decode_tables.h') {
    open my $in, '<', $file or die "cannot read $file: $!";
    while (my $line = <$in>) {
        next unless $line =~ /^\s*#\s*include\s+"([^"]+)"/;
        $asked{$1}++;
        push @wrong, "$file includes $1" unless $allowed{$1};
    }
}
is(scalar @decoder, 5, 'the decoder is five sources');
is_deeply(\@wrong, [], 'and they, and its two headers, include nothing of the engine but vidfrm.h, frame.h and its own two') or diag(join "\n", @wrong);
ok($asked{'vidfrm/decode.h'} >= 5, 'each of them its own header');

# Nor does it call anything of the encoder's: no name the encoder's headers
# declare is used in it.
my %theirs;
for my $header (map { "include/vidfrm/$_.h" } qw(stream bytes file encode transform predict cavlc filter charge)) {
    open my $in, '<', $header or die "cannot read $header: $!";
    my $text = do { local $/; <$in> };
    $text =~ s{/\*.*?\*/}{}gs;
    $theirs{$1} = $header while $text =~ /\b(vidfrm_\w+)\s*\(/g;
}
my @used;
for my $file (@decoder) {
    open my $in, '<', $file or die;
    my $text = do { local $/; <$in> };
    $text =~ s{/\*.*?\*/}{}gs;
    push @used, map { "$file uses $_ of $theirs{$_}" } grep { $text =~ /\b\Q$_\E\s*\(/ } sort keys %theirs;
}
is_deeply(\@used, [], 'and of the ' . scalar(keys %theirs) . ' functions the encoder\'s headers declare, the decoder calls none') or diag(join "\n", @used);

done_testing;
