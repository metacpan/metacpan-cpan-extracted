#!/usr/bin/env perl
# Note release: one ADSR played with keys held for different times
# Shows release_at() and packed_table()
#
# Usage:
#   perl eg/121-note-release.pl            # plot the envelopes
#   perl eg/121-note-release.pl notes.wav  # also render the notes
use strict;
use warnings;
use Math::SegmentedEnvelope qw(adsr);

my $sr   = 44100;
my $note = adsr(0.15, 0.25, 0.6, 0.5, attack_curve => 2);

# [key held for this many seconds, frequency]
my @keys = ([0.08, 261.63], [0.25, 329.63], [0.6, 392.00], [1.5, 523.25]);

for my $key (@keys) {
    my ($held, $freq) = @$key;
    my $played = $note->release_at($held);
    printf "held %.2fs, sounds for %.2fs, released at level %.2f\n",
        $held, $played->duration, $played->at($held);
    plot($played, $held);
}

if (defined(my $file = shift)) {
    my $pcm = join '', map { render(@$_) } @keys;
    open my $out, '>:raw', $file or die "$file: $!\n";
    print $out 'RIFF', pack('V', 36 + length $pcm), 'WAVE',
        'fmt ', pack('VvvVVvv', 16, 1, 1, $sr, $sr * 2, 2, 16),
        'data', pack('V', length $pcm), $pcm;
    close $out or die "$file: $!\n";
    printf "wrote %s (%.2fs)\n", $file, length($pcm) / 2 / $sr;
}

sub render {
    my ($held, $freq) = @_;
    my $played = $note->release_at($held);
    my $frames = int($played->duration * $sr);
    my @amps   = unpack 'f*', $played->packed_table('f32', $frames);
    my $step   = 2 * 3.14159265358979 * $freq / $sr;
    return pack 'v*', map { int(sin($_ * $step) * $amps[$_] * 0.5 * 32767) & 0xFFFF } 0 .. $#amps;
}

sub plot {
    my ($envelope, $held) = @_;
    my ($rows, $per_second) = (6, 30);
    my $end    = $envelope->duration;
    my @levels = $envelope->table(int($end * $per_second + 0.5));
    for my $row (reverse 1 .. $rows) {
        print '  ', join('', map { $_ * $rows >= $row - 0.5 ? '#' : ' ' } @levels), "\n";
    }
    print '  ', '-' x int($held * $per_second), "^ key up\n\n";
}
