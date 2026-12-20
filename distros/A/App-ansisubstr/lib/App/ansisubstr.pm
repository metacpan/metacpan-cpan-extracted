package App::ansisubstr;
our $VERSION = "0.02";

use v5.24;
use warnings;

use Encode;
use Term::ANSIColor::Concise qw(ansi_color);
use Pod::Usage;

use Getopt::EX::Hashed 1.05; {

    Getopt::EX::Hashed->configure(DEFAULT => [ is => 'rw' ]);

    has pad       => ' p     ' ;
    has splitwide => '   =s  ' ;
    has help      => ' h     ' ;
    has version   => ' v     ' ;
    has color     => ' c =s  ' , action => sub { $_->pending = $_[1] };

    # arguments in order, each with the color given just before it
    has pending => ;
    has ARGS => default => [];
    has '<>' => sub {
	push @{$_->ARGS}, [ "$_[0]", $_->pending ];
	$_->pending = undef;
    };

    has '+help' => sub {
	pod2usage
	    -exitval  => 0,
	    -verbose  => 99,
	    -sections => [ qw(SYNOPSIS VERSION) ];
    };

    has '+version' => sub {
	print "Version: $VERSION\n";
	exit;
    };

} no Getopt::EX::Hashed;

my $integer = qr/\A-?\d+\z/;

sub run {
    my $app = shift;
    local @ARGV = map { utf8::is_utf8($_) ? $_ : decode('utf8', $_) } @_;

    # bundled flags followed by a digit, as -p4, would be taken as -p -4
    for (@ARGV) {
	last if $_ eq '--';
	if (/\A-[phv]+\d/) {
	    warn "ansisubstr: $_: put a space between the option and the number\n";
	    return usage();
	}
    }

    use Getopt::EX::Long qw(:DEFAULT ExConfigure Configure);
    ExConfigure BASECLASS => [ __PACKAGE__, 'Getopt::EX' ];
    Configure qw(bundling permute),
	'prefix_pattern=--|-(?!\d)', 'long_prefix_pattern=--';
    $app->getopt or return usage();
    # arguments after "--"
    for (@ARGV) {
	push @{$app->ARGS}, [ $_, $app->pending ];
	$app->pending = undef;
    }
    defined $app->pending and return usage();

    my @args = @{$app->ARGS};
    @args or return usage();
    @args <= 3 or @args % 3 == 0 or return usage();
    my @ops;
    while (my @set = splice @args, 0, 3) {
	my($offset, $length, $replacement) = @set;
	defined $offset and $offset->[0] =~ $integer or return usage();
	not defined $length or $length->[0] =~ $integer or $length->[0] eq ''
	    or return usage();
	defined $_->[1] and return usage() for grep defined, $offset, $length;
	if (defined $replacement and defined(my $color = $replacement->[1])) {
	    $replacement->[0] = eval { ansi_color($color, $replacement->[0]) } // do {
		warn "ansisubstr: $@";
		return 2;
	    };
	}
	push @ops, [ map { defined($_) ? $_->[0] : undef } $offset, $length, $replacement ];
	# an empty LENGTH is to the end, as LENGTH omitted
	$ops[-1][1] = undef if defined $ops[-1][1] and $ops[-1][1] eq '';
    }
    my $replace = defined $ops[0][2];

    my %opt = (pad => $app->pad, splitwide => 1);
    if (defined(my $char = $app->splitwide)) {
	# an empty value or "never" does not split wide characters
	if ($char eq '' or lc $char eq 'never') {
	    $opt{splitwide} = 0;
	    $char = '';
	}
	my @half = eval { halves($char) };
	if ($@) {
	    warn "ansisubstr: $@";
	    return 2;
	}
	@opt{qw(lefthalf righthalf)} = @half if @half;
    }

    binmode STDIN,  ':raw';
    binmode STDOUT, ':raw';
    while (my $line = <STDIN>) {
	my $nl = $line =~ s/(\r?\n)\z// ? $1 : '';
	my $text = eval { decode('UTF-8', $line, Encode::FB_CROAK) };
	if (not defined $text) {
	    warn "ansisubstr: invalid UTF-8 at line $., passed through\n";
	    print $line, $nl;
	    next;
	}
	my $result = $replace
	    ? ansi_substr_multi($text, \@ops, %opt)
	    : ansi_substr_line($text, @{$ops[0]}[0, 1], undef, %opt) // '';
	print encode('UTF-8', $result), $nl;
    }
    return 0;
}

##
## Apply replacements [ OFFSET, LENGTH, REPLACEMENT ], all counted in
## the columns of the original TEXT, from the one starting at the
## rightmost column, so that a replacement does not move the columns
## of the rest.  Replacements starting at the same column are applied
## in the given order.  A replacement outside of the text is ignored.
##
sub ansi_substr_multi {
    my($text, $ops, %opt) = @_;
    my $width = ansi_width($text);
    my @todo;
    for (@$ops) {
	my($offset, $length, $replacement) = @$_;
	if ($opt{pad} and $offset > $width) {
	    push @todo, [ $offset, $length, $replacement ];
	} elsif (my($start, $len) = range($width, $offset, $length)) {
	    push @todo, [ $start, $len, $replacement ];
	}
    }
    # sort is stable for the same start
    use sort 'stable';
    for (sort { $b->[0] <=> $a->[0] } @todo) {
	$text = ansi_substr_line($text, @$_, %opt) // $text;
    }
    $text;
}

##
## Characters for the left and right half of a split wide character:
## one or two characters, or unicode names separated by a comma, as
## the --splitwide option of ansifold.  Return nothing for an empty
## value.
##
sub halves {
    my $value = shift;
    return if $value eq '';
    my @half = $value =~ /\A\X{1,2}\z/ ? $value =~ /\X/g : split /,/, $value, 2;
    use charnames ':loose';
    for (@half) {
	/\A\X\z/ and next;
	$_ = charnames::string_vianame($_) || die "$_: invalid name\n";
    }
    ($half[0], $half[1] // $half[0]);
}

sub usage {
    pod2usage(-verbose => 0, -exitval => 'NOEXIT');
    return 2;
}

##
## Translate OFFSET and LENGTH of substr into a range within a text of
## WIDTH columns by the rules of Perl's substr.  Return (start, length),
## or nothing if the range is outside of the text.
##
sub range {
    my($width, $offset, $length) = @_;
    my $start = $offset < 0 ? $width + $offset : $offset;
    my $end = !defined $length ? $width
	    : $length < 0      ? $width + $length
	    :                    $start + $length;
    return if $start > $width;
    if ($start < 0) {
	return if $end < 0;
	$start = 0;
    }
    $end = $width if $end > $width;
    $end = $start if $end < $start;
    ($start, $end - $start);
}

use charnames ":full";
use Text::ANSI::Fold qw(:regex);
use Text::VisualWidth::PP qw(vwidth);

# folding the whole text only to measure it is slow for a long line
sub ansi_width { vwidth($_[0] =~ s/${csi_re}|${ctrl_string_re}//gr) }

##
## Apply substr to TEXT by screen columns.  Return the part in the
## range, or the whole text with the range replaced if REPLACEMENT is
## given.  Return undef if the range is outside of the text.
##
sub ansi_substr_line {
    my($text, $offset, $length, $replacement, %opt) = @_;
    my $width = ansi_width($text);
    if ($opt{pad} and $offset > $width) {
	# reset an open color, if any, not to color the padding
	$text .= "\e[m" if $text =~ /\e/;
	$text .= ' ' x ($offset - $width);
	$width = $offset;
    }
    my($start, $len) = range($width, $offset, $length) or return undef;
    my $fold = Text::ANSI::Fold->new(
	splitwide => $opt{splitwide} // 1,
	lefthalf  => $opt{lefthalf}  // "\N{LEFT HALF BLACK CIRCLE}",
	righthalf => $opt{righthalf} // "\N{RIGHT HALF BLACK CIRCLE}",
    );
    # take the rest as it is left in the object, with the colors given
    # again, instead of folding it to the end
    my @part = map $_ // '',
	($fold->text($text)->chops(width => [ $start, $len ]))[0, 1], $fold->text;
    defined $replacement or return $part[1];
    # a replacement takes the color at the start of the range, and an
    # insertion the color of the character before it
    # an empty replacement needs no color
    if ($replacement ne '') {
	my $color = $len > 0 ? sgr_state($part[1], 'first') : sgr_state($part[0], 'last');
	$replacement = $color . $replacement . "\e[m" if $color ne '';
    }
    join '', $part[0], $replacement, $part[2];
}

##
## SGR sequences in effect at the first or last visible character of
## STRING, since the last reset.
##
my $csi_re = qr/\e\[[\x30-\x3f]*[\x20-\x2f]*[\x40-\x7e]/;
my $osc_re = qr/\e\][^\a\e]*(?:\a|\e\\)/;

sub sgr_state {
    my($string, $which) = @_;
    my($state, $found) = ('', '');
    while ($string =~ /\G(?:($csi_re)|$osc_re|(\X))/g) {
	if (defined(my $seq = $1)) {
	    $seq =~ /m\z/ or next;
	    if    ($seq =~ /\A\e\[0*m\z/)  { $state = '' }
	    elsif ($seq =~ /\A\e\[0*;/)     { $state = $seq }
	    else                          { $state .= $seq }
	} elsif (defined $2) {
	    $found = $state;
	    last if $which eq 'first';
	}
    }
    $found;
}

1;

__END__

=encoding utf-8

=head1 NAME

App::ansisubstr - substr command handling ANSI terminal sequences

=head1 VERSION

Version 0.02

=head1 DESCRIPTION

Documentation is included in the script file L<ansisubstr>.

=head1 AUTHOR

Kazumasa Utashiro

=head1 LICENSE

Copyright 2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut
