package Text::ANSI::Sed;
our $VERSION = "0.01";

use v5.24;
use warnings;

use Exporter 'import';
our @EXPORT_OK = qw(ansi_replace);

use Text::ANSI::Fold 2.40 qw(:regex);

my $seq_re = qr/${csi_re}|${ctrl_string_re}/;
my $sgr_re = qr/\A\e\[[\d;:]*m\z/;

##
## Call CODE with $&, $1, $2 ... aliased to the values in CAP.
##
sub _call_aliased {
    my($code, $cap, $n) = @_;
    return $code->() if $n > $#$cap;
    no strict 'refs';
    my $name = $n == 0 ? '&' : $n;
    if (defined $cap->[$n]) {
	local *{"main::$name"} = \ $cap->[$n];
	_call_aliased($code, $cap, $n + 1);
    } else {
	_call_aliased($code, $cap, $n + 1);
    }
}

##
## SGR state after STATE is followed by the sequences in SEQS: the SGR
## sequences since the last reset.
##
sub _sgr_state {
    my($state, $seqs) = @_;
    for my $seq ($seqs =~ /(${seq_re})/g) {
	$seq =~ $sgr_re or next;
	if    ($seq =~ /\A\e\[0*m\z/) { $state = '' }
	elsif ($seq =~ /\A\e\[0*;/)    { $state = $seq }
	else                         { $state .= $seq }
    }
    $state;
}

sub ansi_replace {
    my($text, $re, $replacement, %opt) = @_;

    # $pre[$p]: sequences just before character $p of $plain
    # ($pre[length $plain] holds the trailing ones)
    my @pre = ('');
    my $plain = '';
    my @part = split /(${seq_re})/, $text;
    while (@part) {
	my $str = shift @part;
	for my $c (split //, $str) {
	    $plain .= $c;
	    push @pre, '';
	}
	$pre[-1] .= shift @part if @part;
    }

    # SGR state after the sequences just before character $p.  It is
    # computed on demand, continuing from the last position asked,
    # since the matches come from left to right; not to keep the state
    # of every position of a long line.
    my($memo_p, $memo_state) = (-1, '');
    my $state_at = sub {
	my $p = shift;
	return '' if $p < 0;
	($memo_p, $memo_state) = (-1, '') if $p < $memo_p;
	$memo_state = _sgr_state($memo_state, join '', @pre[$memo_p + 1 .. $p]);
	$memo_p = $p;
	$memo_state;
    };

    # the text of characters $a .. $b - 1 with the sequences in it, in
    # the colors at $a, and back to the colors $base at the end
    my $colored = sub {
	my($a, $b, $base) = @_;
	return '' if $a >= $b;
	my $s = substr $plain, $a, 1;
	$s .= $pre[$_] . substr($plain, $_, 1) for $a + 1 .. $b - 1;
	my($first, $last) = map $state_at->($_), $a, $b - 1;
	$s = "\e[m" . $first . $s if $first ne $base;
	$s = $s . "\e[m" . $base if $last ne $base;
	$s;
    };

    my @match;
    my $code = ref $replacement eq 'CODE';
    if ($code and $opt{colored} and $text =~ /\e/) {
	my $plain_code = $replacement;
	$replacement = sub {
	    my $base = $state_at->($-[0]);
	    my @cap = map {
		defined $-[$_] ? $colored->($-[$_], $+[$_], $base) : undef
	    } 0 .. $#-;
	    _call_aliased($plain_code, \@cap, 0);
	};
    }
    if ($opt{global}) {
	while ($plain =~ /$re/g) {
	    push @match, [ $-[0], $+[0], $code ? $replacement->() : $replacement ];
	}
    } elsif ($plain =~ /$re/) {
	push @match, [ $-[0], $+[0], $code ? $replacement->() : $replacement ];
    }
    ${$opt{count}} = @match if $opt{count};
    return $text unless @match;

    my $len = length $plain;
    my $out = '';
    my $p = 0;
    for my $m (@match) {
	my($s, $e, $r) = @$m;
	$out .= $pre[$_] . substr($plain, $_, 1) for $p .. $s - 1;
	if ($s == $e) {
	    # insertion: before the sequences at $s, except at the end
	    if ($s < $len and $r =~ /\e/) {
		# the insertion may change the colors: give them again
		$r .= "\e[m" . $state_at->($s - 1);
	    }
	    $out .= $s < $len ? $r . $pre[$s] : $pre[$s] . $r;
	    $pre[$s] = '';
	    $p = $s;
	} else {
	    my @inner = @pre[$s + 1 .. $e - 1];
	    if ($r =~ /\e/) {
		# the replacement may change the colors: reset, and give
		# the colors at the end of the range again
		my $state = $state_at->($e - 1);
		@inner = ("\e[m", $state, map { /$sgr_re/ ? () : $_ } map { /${seq_re}/g } @inner);
	    }
	    $out .= join '', $pre[$s], $r, @inner;
	    $p = $e;
	}
    }
    $out .= $pre[$_] . substr($plain, $_, 1) for $p .. $len - 1;
    $out . $pre[$len];
}

1;
__END__

=encoding utf-8

=head1 NAME

Text::ANSI::Sed - ANSI sequence aware text substitution

=head1 SYNOPSIS

    use Text::ANSI::Sed qw(ansi_replace);

    $out = ansi_replace($text, qr/foo/, 'bar');
    $out = ansi_replace($text, qr/(\w+)/, sub { "[$1]" }, global => 1);
    $out = ansi_replace($text, qr/x/, 'y', count => \my $n);

=head1 VERSION

Version 0.01

=head1 DESCRIPTION

This module provides a substitution function for text containing ANSI
terminal sequences.  It is the engine of the L<ansised> command.

=head1 FUNCTIONS

=over 4

=item B<ansi_replace>(I<text>, I<regex>, I<replacement>, I<options>)

Match I<regex> against I<text> with the ANSI sequences removed, and
replace the matched part with I<replacement>.  Returns the resulting
text, in any context.

I<replacement> is either a string, used as is, or a code reference.
The code reference is called right after each match, so C<$1>, C<$&>,
C<@->, C<%+> and so on can be used in it, and its return value is used
as the replacement.

If the replacement contains sequences, a reset and the colors at the
end of the matched range are put after it, instead of the color
sequences inside the range.

Sequences outside the matched range are kept as they are.  Sequences
inside the range are put right after the replacement, so that the
color state after the range does not change.  A sequence at the start
of the range is put before the replacement.  A zero-length match
inserts the replacement before the sequences at that position, except
at the end of the text, where it is inserted after them.

The sequences are recognized by C<$csi_re> and C<$ctrl_string_re> of
L<Text::ANSI::Fold>.

Options:

=over 4

=item B<global> => I<bool>

Replace all matches, like the C<g> modifier.

=item B<colored> => I<bool>

While a code reference I<replacement> is called, C<$&> and C<$1>,
C<$2> ... hold the matched text with the sequences in it, in its own
colors and back to the color at the start of the match at the end.
Named captures are not colored.  The variables are replaced while the
code runs, so a regex match in the code does not change them.  Do not
use this option if the code converts case, since that changes the
sequences too.

=item B<count> => I<scalar reference>

Set the number of replacements to the referenced scalar.

=back

=back

=head1 SEE ALSO

L<ansised>, L<Text::ANSI::Fold>

=head1 AUTHOR

Kazumasa Utashiro

=head1 LICENSE

Copyright 2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut
