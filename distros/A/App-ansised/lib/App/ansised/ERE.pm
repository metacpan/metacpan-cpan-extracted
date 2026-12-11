package App::ansised::ERE;
our $VERSION = "0.01";

use v5.24;
use warnings;

use Exporter 'import';
our @EXPORT_OK = qw(ere_pattern ere_replacement);

# not followed by anything that extends the grapheme
my $alone = '(?![\p{GCB=EX}\p{GCB=SM}\x{200D}])';

my %posix = map { $_ => 1 }
    qw(alnum alpha blank cntrl digit graph lower print punct space upper xdigit);

# /aa prevents a character from matching multiple ones by case folding
sub _literal { '(?aa:' . quotemeta($_[0]) . ')' . $alone }

sub ere_pattern {
    my $p = shift;
    length $p or die "empty pattern\n";

    my $groups = 0;
    my %closed;			# groups closed so far, which can be referred
    # each frame: [ buffer, start of the last atom in buffer, group number ]
    my @stack = ([ '', undef ]);
    my $atom = sub {
	my $f = $stack[-1];
	$f->[1] = length $f->[0];
	$f->[0] .= $_[0];
    };
    my $other = sub {
	my $f = $stack[-1];
	$f->[1] = undef;
	$f->[0] .= $_[0];
    };

    for ($p) {
	if (/\G\(/gc) {
	    /\G\?/gc and die "invalid use of (?\n";
	    $groups++;
	    push @stack, [ '', undef, $groups ];
	}
	elsif (/\G\)/gc) {
	    @stack > 1 or die "unmatched )\n";
	    my $f = pop @stack;
	    $closed{$f->[2]} = 1;
	    $atom->("($f->[0])");
	}
	elsif (/\G\|/gc)   { $other->('|') }
	elsif (/\G\^/gc)   { $other->('\A') }
	elsif (/\G\$/gc)   { $other->('\z') }
	elsif (/\G([*+?]|\{)/gc) {
	    my $q = $1;
	    if ($q eq '{') {
		/\G(\d*)(?:(,)(\d*))?\}/gc or die "invalid interval\n";
		my($min, $comma, $max) = ($1, $2, $3);
		length $min or $comma or die "invalid interval\n";
		$min = 0 if not length $min;
		if ($comma) {
		    $max = '' if not defined $max;
		    length $max and $max < $min and die "invalid interval\n";
		    $q = "{$min,$max}";
		} else {
		    $q = "{$min}";
		}
	    }
	    my $f = $stack[-1];
	    defined $f->[1] or die "nothing to repeat\n";
	    substr($f->[0], $f->[1]) = '(?:(?:' . substr($f->[0], $f->[1]) . ")$q)";
	}
	elsif (/\G\./gc)   { $atom->('\X') }
	elsif (/\G\[/gc)   { $atom->(_bracket()) }
	elsif (/\G\\([1-9])/gc) {
	    $closed{$1} or die "invalid reference \\$1\n";
	    $atom->("\\g{$1}");
	}
	elsif (/\G\\([wW])/gc) { $atom->($1 eq 'w' ? '(?=\w)\X' : '(?!\w)\X') }
	elsif (/\G\\([sS])/gc) { $atom->($1 eq 's' ? '(?=\s)\X' : '(?!\s)\X') }
	elsif (/\G\\</gc)  { $other->('\b(?=\w)') }
	elsif (/\G\\>/gc)  { $other->('\b(?<=\w)') }
	elsif (/\G\\b/gc)  { $other->('\b') }
	elsif (/\G\\B/gc)  { $other->('\B') }
	elsif (/\G\\n/gc)  { $atom->(_literal("\n")) }
	elsif (/\G\\t/gc)  { $atom->(_literal("\t")) }
	elsif (/\G\\([[:alnum:]])/gc) { die "unknown escape \\$1\n" }
	elsif (/\G\\(.)/gcs) { $atom->(_literal($1)) }
	elsif (/\G\\\z/gc) { die "trailing backslash\n" }
	elsif (/\G(\X)/gc) { $atom->(_literal($1)) }
	else { last }
	redo;
    }
    @stack == 1 or die "unmatched (\n";
    return ($stack[0][0], $groups);
}

# parse a bracket expression after "[" at pos($_)
sub _bracket {
    my $negate = /\G\^/gc;
    my(@single, @range);
    my $first = 1;
    while (1) {
	if (not $first and /\G\]/gc) {
	    last;
	}
	elsif (/\G\[:(\w+):\]/gc) {
	    $posix{$1} or die "invalid character class [:$1:]\n";
	    push @range, "[:$1:]";
	}
	elsif (/\G\[[.=]/gc) {
	    die "collating elements and equivalence classes are not supported\n";
	}
	elsif (/\G(.)-([^\]])/gcs) {
	    ord $1 <= ord $2 or die "invalid range $1-$2\n";
	    push @range, sprintf '\x{%X}-\x{%X}', ord $1, ord $2;
	}
	elsif (/\G\\n/gc) { push @single, "\n" }
	elsif (/\G\\t/gc) { push @single, "\t" }
	elsif (/\G(\X)/gc) { push @single, $1 }
	else {
	    die "unterminated [\n";
	}
	$first = 0;
    }
    my @alt = map { _literal($_) } @single;
    push @alt, '(?=[' . join('', @range) . '])\X' if @range;
    my $re = '(?:' . join('|', @alt) . ')';
    $negate ? "(?:(?!$re)\\X)" : $re;
}

# Translate sed replacement to the source of a Perl expression.
sub ere_replacement {
    my($r, $groups) = @_;
    my $out = q{"};
    for ($r) {
	if    (/\G(?:&|\\0)/gc)  { $out .= q{${\\($& // q())}} }
	elsif (/\G\\([1-9])/gc)  {
	    $1 <= $groups or die "invalid reference \\$1\n";
	    $out .= "\${\\(\$$1 // q())}";
	}
	elsif (/\G\\([ULulE])/gc) { $out .= "\\$1" }
	elsif (/\G\\n/gc)        { $out .= q{\n} }
	elsif (/\G\\t/gc)        { $out .= q{\t} }
	elsif (/\G\\([[:alnum:]])/gc) { die "unknown escape \\$1\n" }
	elsif (/\G\\(.)/gcs)     { $out .= sprintf q{\x{%X}}, ord $1 }
	elsif (/\G\\\z/gc)       { die "trailing backslash\n" }
	elsif (/\G(.)/gcs)       { $out .= sprintf q{\x{%X}}, ord $1 }
	else { last }
	redo;
    }
    $out . q{"};
}

1;
__END__

=encoding utf-8

=head1 NAME

App::ansised::ERE - translate sed -E notation to Perl

=head1 SYNOPSIS

    use App::ansised::ERE qw(ere_pattern ere_replacement);
    my($regex, $groups) = ere_pattern('^(.{2}).');

=head1 DESCRIPTION

Internal module of L<ansised>, which translates POSIX extended regular
expressions, used by the B<-E> option, to Perl regular expressions
matching by grapheme cluster.  See L<ansised> for the notation.

=head1 FUNCTIONS

=over 4

=item B<ere_pattern>(I<pattern>)

Returns the Perl regular expression as a string, and the number of
groups.  Dies with a message ending in newline on syntax errors.

=item B<ere_replacement>(I<replacement>, I<groups>)

Returns the source of a Perl expression which builds the replacement
string after a match.  I<groups> is the number of groups in the
pattern.  Dies in the same way as B<ere_pattern>.

=back

=head1 LICENSE

Copyright 2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut
