package Every;
use v5.38;

# Each operator that can be changed

sub numbers ($x, $y) { return join ',', $x == $y || 0, $x != $y || 0, $x < $y || 0, $x <= $y || 0, $x > $y || 0, $x >= $y || 0 }
sub strings ($x, $y) { return join ',', $x eq $y || 0, $x ne $y || 0, $x lt $y || 0, $x le $y || 0, $x gt $y || 0, $x ge $y || 0 }
sub arithmetic ($x, $y) { return $x + $y * 2 - $x / 4 + $x % 3 + $x ** 2 }
sub assignments ($x, $y) { my $n = $x; $n += $y; $n *= 3; $n -= 1; $n /= 2; $n **= 2; $n %= 7; return $n }
sub logic ($x, $y, $z) { return $x && $y && $z ? 'all' : $x || $y || $z ? 'some' : 'none' }
sub mixed ($x, $y, $z) { return ($x || $y && $z) . '/' . ($x && $y || $z) . '/' . ($x // $y // $z) }
sub powers ($x, $y) { return join ',', -$x ** 2, 2 ** $x ** $y, 90 / $x ** 2, 1 + $x ** 2 - 1, $x ** 2 . '' }
sub chains ($x, $y, $z) {
    my @seen = (($x || $y) || $z, $x && ($y && $z), $x // $y || $z, $x // $y && $z, $x || !$y || $z || 0, ($x && $y) && $z || 0);
    $x and $y and push @seen, 'and';
    $x or $y or push @seen, 'or';
    $x
        && # one
        $y # two
        && $z and push @seen, 'lines';
    push @seen, 'signs' if $x+-1;
    "$x$y" or push @seen, "no $x$y";
    return join ',', @seen;
}
sub words ($x, $y) { my @seen; $x and push @seen, 'x'; $y or push @seen, 'not y'; return "@seen" }
sub defaults ($x, $y) { my ($p, $q, $r) = ($x, $x, $x); $p ||= $y; $q &&= $y; $r //= $y; return join ',', map { $_ // 'undef' } $p, $q, $r }

sub branches ($x) {
    if ($x < 0) { return 'negative' }
    elsif ($x == 0) { return 'zero' }
    elsif ($x > 100 && $x < 200) { return 'big' }
    unless ($x == 7) { return 'other' }
    return 'seven' if $x;
    return 'never';
}

sub loops ($n) {
    my ($sum, $i) = (0, 0);
    while ($i < $n) { $sum += $i; $i++ }
    until ($i == 0) { $sum += 1; $i-- }
    for (my $j = 0; $j < $n; $j++) { $sum += 2 }
    return $sum;
}

sub prints ($x, $y) {
    my $text = '';
    open my $out, '>', \$text or die $!;
    print $out $x ** 2, ' ';
    print {$out} $x && $y && 1, ' ';
    print STDERR $x ** 2, "\n";
    push my @seen, reverse $x && $y && 2, 3;
    push @seen, not $x && $y && 4;
    close $out;
    return "$text@seen";
}

sub reads ($text) {
    local $_ = 'nothing';
    open my $in, '<', \$text or die $!;
    while (<$in>) { last }
    while (my $line = <$in>) { return "$_$line" }
    return $_;
}

sub names ($text) {
    local $_ = $text;
    my @seen = map { length > 3 ? 'long' : 'short' } $text, 'word';
    return join ',', @seen, length >= 4 || 0, defined && length > 2 || 0;
}

sub negated ($x, $y) { my $n = 0; $n = 1 if !$x && $y; $n += 2 if !$x || !$y; $n += 4 unless $x && $y; return $n }
sub whole ($x, $y) { use integer; return join ',', $x + $y, $x * $y, $x / $y, $x % $y, $x < $y ? 1 : 0, $x == $y ? 1 : 0 }
sub ends_with_a_condition ($x, $y) { $x && $y }
sub closures ($x) { return map { my $n = $_; sub ($m) { $n * $m + $x } } 1, 2 }

1;
