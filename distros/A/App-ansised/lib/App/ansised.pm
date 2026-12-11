package App::ansised;
our $VERSION = "0.01";

use v5.24;
use warnings;

use Encode;
use Pod::Usage;
use Text::ANSI::Sed qw(ansi_replace);
use App::ansised::ERE qw(ere_pattern ere_replacement);

use Getopt::EX::Hashed 1.05; {

    Getopt::EX::Hashed->configure(DEFAULT => [ is => 'rw' ]);

    has expression => ' e =s@ ' , default => [];
    has regexp_extended => ' E     ' ;
    has quiet      => ' n     ' ;
    has help       => ' h     ' ;
    has version    => ' v     ' ;

    has '+help' => sub {
	pod2usage
	    -verbose  => 99,
	    -sections => [ qw(SYNOPSIS VERSION) ];
    };

    has '+version' => sub {
	print "Version: $VERSION\n";
	exit;
    };

    has ARGV => default => [];
    has '<>' => sub {
	if ($_[0] =~ /^-{1,2}+(.+)/) {
	    warn "Unknown option: $1\n";
	    pod2usage();
	}
	push @{$_->ARGV}, $_[0];
    };

} no Getopt::EX::Hashed;

sub run {
    my $app = shift;
    local @ARGV = map { utf8::is_utf8($_) ? $_ : decode('utf8', $_) } @_;

    use Getopt::EX::Long qw(:DEFAULT ExConfigure Configure);
    ExConfigure BASECLASS => [ __PACKAGE__, 'Getopt::EX' ];
    Configure qw(bundling pass_through);
    $app->getopt || pod2usage();
    my @args = @{$app->ARGV};

    my @source = @{$app->expression};
    @source or @args or pod2usage();
    @source or push @source, shift @args;
    my @script = eval { map { parse_script($_, extended => $app->regexp_extended) } @source };
    if ($@) {
	print STDERR $@;
	return 2;
    }

    my $status = 0;
    binmode STDOUT, ':raw';
    @args or @args = ('-');
    for my $file (@args) {
	my $fh;
	if ($file eq '-') {
	    $fh = \*STDIN;
	    binmode $fh, ':raw';
	} elsif (not open $fh, '<:raw', $file) {
	    warn "ansised: $file: $!\n";
	    $status = 2;
	    next;
	}
	while (my $line = <$fh>) {
	    my $nl = $line =~ s/(\n)\z// ? $1 : '';
	    my $text = eval { decode('UTF-8', $line, Encode::FB_CROAK) };
	    if (not defined $text) {
		warn "ansised: invalid UTF-8 at line $., passed through\n";
		print $line, $nl unless $app->quiet;
		next;
	    }
	    for my $s (@script) {
		$text = ansi_replace($text, $s->{re}, $s->{replacement},
				     global => $s->{global}, colored => $s->{colored},
				     count => \my $n);
		print encode('UTF-8', $text), $nl if $s->{print} and $n;
	    }
	    print encode('UTF-8', $text), $nl unless $app->quiet;
	}
    }
    return $status;
}

# case conversion would change the sequences in colored captures
my $case_re = qr/\\[ULulFQ]/;

sub parse_script {
    my($script, %opt) = @_;
    my $fail = sub { die "ansised: $_[0]: $script\n" };

    $script =~ /\As(?<d>[^\w\s\\])/ or $fail->("unsupported command");
    my $delim = $+{d};
    my $d = quotemeta $delim;
    # in sed -E notation, the delimiter is not special in a bracket
    # expression, as in sed
    my $bracket = $opt{extended}
	? qr/ \[ \^? \]? (?: \[([:=.]) .*? \g{-1}\] | [^\]] )* \] /x
	: qr/(?!)/;
    $script =~ m{
	\A s $d
	(?<pat>  (?: \\. | $bracket | [^\\$d] )* ) $d
	(?<repl> (?: \\. | [^\\$d] )* ) $d
	(?<flag> .* ) \z
    }xs or $fail->("unterminated s command");
    my($pat, $repl, $flag) = @+{qw(pat repl flag)};

    if ($opt{extended}) {
	$flag =~ /\A[giIp]*\z/ or $fail->("unknown flag");
	my %f = map { $_ => 1 } split //, $flag;
	$pat =~ s/\\(.)/$1 eq $delim ? $1 : "\\$1"/gse;
	my($re, $n) = eval { ere_pattern($pat) };
	defined $re or $fail->(_first_line($@));
	$re = eval { ($f{i} || $f{I}) ? qr/(?i)$re/ : qr/$re/ }
	    // $fail->(_first_line($@));
	my $src = eval { ere_replacement($repl, $n) } // $fail->(_first_line($@));
	my $replacement = _compile_code("sub { $src }") // $fail->(_first_line($@));
	return {
	    re          => $re,
	    replacement => $replacement,
	    global      => !!$f{g},
	    print       => !!$f{p},
	    colored     => $repl !~ $case_re,
	};
    }

    $flag =~ /\A[gimsxep]*\z/ or $fail->("unknown flag");
    my %f = map { $_ => 1 } split //, $flag;
    my $mod = join '', grep { $f{$_} } qw(i m s x);

    my $re = eval { length $mod ? qr/(?$mod)$pat/ : qr/$pat/ }
	// $fail->(_first_line($@));

    my $replacement = do {
	if ($f{e}) {
	    $repl =~ s/\\($d)/$1/g;
	    _compile_code("sub { $repl }");
	} else {
	    $repl =~ /\0/ and $fail->("NUL in replacement");
	    _compile_code("sub { qq\0$repl\0 }");
	}
    } // $fail->(_first_line($@));

    return {
	re          => $re,
	replacement => $replacement,
	global      => !!$f{g},
	print       => !!$f{p},
	colored     => !$f{e} && $repl !~ $case_re,
    };
}

# Compile user code with no lexical variables of this file in scope.
sub _compile_code { eval "package main; no strict; no warnings; $_[0]" }

sub _first_line {
    my $msg = shift;
    $msg =~ s/\n.*//s;
    $msg =~ s/ at \S+ line \d+.*//;
    $msg;
}

1;
__END__

=encoding utf-8

=head1 NAME

App::ansised - ANSI sequence aware stream editor

=head1 VERSION

Version 0.01

=head1 DESCRIPTION

Documentation is included in the script file L<ansised>.

=head1 AUTHOR

Kazumasa Utashiro

=head1 LICENSE

Copyright 2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut
