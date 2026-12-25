package GRUB::Config::Translation v0.0.3;

use v5.38;

sub _skip_substitution ($raw, $start) {
    my ($depth, $quote) = (1, '');
    my $i = $start + 2;
    while ($i < length $raw) {
        my $c = substr($raw, $i, 1);
        if ($quote eq "'") {
            $quote = '' if $c eq "'";
        } elsif ($c eq '\\') {
            ++$i;
        } elsif (substr($raw, $i, 2) eq '$(') {
            $i = _skip_substitution($raw, $i);
        } elsif ($quote eq '"') {
            $quote = '' if $c eq '"';
        } elsif ($c eq "'" || $c eq '"') {
            $quote = $c;
        } elsif ($c eq '#' && ($i == 0 || substr($raw, $i - 1, 1) =~ /[\s;|&(]/)) {
            ++$i while $i < length($raw) && substr($raw, $i, 1) ne "\n";
            next;
        } elsif ($c eq '(') {
            ++$depth;
        } elsif ($c eq ')' && !--$depth) {
            return $i;
        }
        ++$i;
    }
    return length $raw;
}

sub messages_in_word ($raw) {
    my @found;
    my $quote = '';
    for (my $i = 0; $i < length $raw; ++$i) {
        my $c = substr($raw, $i, 1);
        if ($quote eq "'") {
            $quote = '' if $c eq "'";
            next;
        }
        if ($c eq '\\') { ++$i; next }
        if ($c eq "'" && !$quote) { $quote = "'"; next }
        if ($c eq '"') { $quote = $quote eq '"' ? '' : '"'; next }
        next if $c ne '$';
        if (substr($raw, $i, 2) eq '${') {
            my $end = index($raw, '}', $i + 2);
            $i = $end < 0 ? length($raw) : $end;
            next;
        }
        if (substr($raw, $i, 2) eq '$(') {
            $i = _skip_substitution($raw, $i);
            next;
        }
        next if $quote || substr($raw, $i, 2) ne '$"';
        my $start = $i;
        $i += 2;
        my $message = '';
        while ($i < length $raw) {
            my $ch = substr($raw, $i, 1);
            last if $ch eq '"';
            if ($ch eq '\\' && $i + 1 < length $raw) {
                my $next = substr($raw, $i + 1, 1);
                if ($next eq '"') { $message .= '"'; $i += 2; next }
                if ($next eq "\n") { $i += 2; next }
                if ($next eq '\\') { $message .= '\\\\'; $i += 2; next }
            }
            $message .= $ch;
            ++$i;
        }
        my $unterminated = $i >= length $raw;
        push @found, { start => $start, length => $i - $start + !$unterminated,
            message => $message, unterminated => $unterminated };
    }
    return @found;
}

sub interpolate ($text, $variable) {
    my ($output, $escaped) = ('', 0);
    for (my $i = 0; $i < length $text; ++$i) {
        my $c = substr($text, $i, 1);
        if ($c eq '\\') {
            $escaped = !$escaped;
            $output .= '\\' if !$escaped;
            next;
        }
        if ($c eq '$') {
            if ($escaped) { $output .= '$'; $escaped = 0; next }
            my $tail = substr($text, $i + 1);
            my ($name, $length);
            if ($tail =~ /^\{([^}]*)\}/s) { ($name, $length) = ($1, length($1) + 2) }
            elsif ($tail =~ /^\{/) { last }
            elsif ($tail =~ /^([0-9]+|[A-Za-z_][A-Za-z_0-9]*|[?#])/) {
                ($name, $length) = ($1, length($1));
            } else { $output .= '$'; next }
            $output .= $variable->($name) // '';
            $i += $length;
            next;
        }
        $output .= '\\' if $escaped;
        $escaped = 0;
        $output .= $c;
    }
    return $output;
}

1;

__END__

=head1 NAME

GRUB::Config::Translation - internal GRUB translation word helpers

=head1 VERSION

version 0.0.3

=head1 DESCRIPTION

Internal helpers shared by the compiler and runtime. See C<OPCODES.md> and
C<RUNTIME.md> for the public contracts.

=cut
