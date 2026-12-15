package Math::RiceMath::UnitsGlue::Parse;
use strict;
use warnings;
use Scalar::Util qw(blessed);
use Math::RiceMath::UnitsGlue::Error;
use Math::RiceMath::UnitsGlue::Unit;
use Math::RiceMath::UnitsGlue::Algebra;
use Math::RiceMath::UnitsGlue::Convert;
use Math::RiceMath::UnitsGlue::Lookup;
my $ERR       = 'Math::RiceMath::UnitsGlue::Error';
my $ALG       = 'Math::RiceMath::UnitsGlue::Algebra';
my $LKP       = 'Math::RiceMath::UnitsGlue::Lookup';
my $MAX_DEPTH = 8;
my $MAX_EXP   = 99;
my $INF       = 9**9**9;

sub _syntax {
    my ( $position, $reason ) = @_;
    return "${ERR}::Syntax"->new( position => $position, reason => $reason )->throw;
}

sub _peek {
    my ($p) = @_;
    return $p->{pos} < length $p->{text} ? substr( $p->{text}, $p->{pos}, 1 ) : q{};
}
sub _skip_ws { my ($p) = @_; $p->{pos}++ while _peek($p) eq q{ }; return; }

sub _symbol_end {
    my ($p) = @_;
    my $end = $p->{pos};
    while ( $end < length $p->{text} ) {
        my $two = substr $p->{text}, $end, 2;
        if ( $two eq "\xC2\xB5" ) { $end += 2; next; }
        last if !( substr( $two, 0, 1 ) =~ m/[A-Za-z_]/xms );
        $end++;
    }
    return $end;
}

sub _symbol {
    my ($p)   = @_;
    my $start = $p->{pos};
    my $end   = _symbol_end($p);
    my $found = eval { $LKP->can('find_unit')->( substr $p->{text}, $start, $end - $start ) };
    if ( my $e = $@ ) {
        if ( blessed($e) && $e->isa($ERR) && defined $e->{position} ) { $e->{position} += $start; }
        die $e;    ## no critic (ErrorHandling::RequireCarping) -- Rethrows the typed error object.
    }
    "${ERR}::AffineInCompound"->new( position => $start )->throw if $found->is_affine;
    $p->{pos} = $end;
    return $found;
}

sub _atom {
    my ($p) = @_;
    _skip_ws($p);
    my $c = _peek($p);
    if ( $c eq '1' ) { $p->{pos}++; return Math::RiceMath::UnitsGlue::Unit->ONE; }
    return _group($p)  if $c eq '(';
    return _symbol($p) if $c ne q{} && _symbol_end($p) > $p->{pos};
    return _syntax( $p->{pos}, q{a unit, '1' or '(' is expected} );
}

sub _group {
    my ($p) = @_;
    _syntax( $p->{pos}, 'more than 8 open parentheses' ) if $p->{depth} >= $MAX_DEPTH;
    $p->{pos}++;
    $p->{depth}++;
    my $inner = _expr($p);
    _skip_ws($p);
    _syntax( $p->{pos}, q{missing ')'} ) if _peek($p) ne ')';
    $p->{pos}++;
    $p->{depth}--;
    return $inner;
}

sub _int {
    my ($p)      = @_;
    my $first    = $p->{pos};
    my $negative = _peek($p) eq '-';
    $p->{pos}++ if $negative || _peek($p) eq '+';
    my ( $value, $digits ) = ( 0, 0 );
    while ( _peek($p) =~ m/\A[0-9]\z/xms ) {
        $value = $value * 10 + _peek($p);
        $value = $MAX_EXP + 1 if $value > $MAX_EXP + 1;
        $digits++;
        $p->{pos}++;
    }
    _syntax( $p->{pos}, 'an integer exponent is expected' ) if !$digits;
    _syntax( $first,    'the exponent is larger than 99' )  if $value > $MAX_EXP;
    return $negative ? -$value : $value;
}

sub _term {
    my ($p) = @_;
    my $base = _atom($p);
    _skip_ws($p);
    return $base if _peek($p) ne '^';
    $p->{pos}++;
    _skip_ws($p);
    return $ALG->can('power')->( $base, _int($p) );
}

sub _expr {
    my ($p) = @_;
    my $acc = _term($p);
    while (1) {
        _skip_ws($p);
        my $op = _peek($p);
        return $acc if $op ne '*' && $op ne '/';
        $p->{pos}++;
        my $rhs = _term($p);
        $acc = $ALG->can( $op eq '*' ? 'product' : 'quotient' )->( $acc, $rhs );
    }
    return $acc;
}

sub parse_unit {
    my ($text) = @_;
    utf8::encode($text) if utf8::is_utf8($text);
    ( my $trimmed = $text ) =~ s/\A[ ]+|[ ]+\z//gxms;
    my ($row) = grep { $_->unit->is_affine && $_->symbol eq $trimmed } @{ $LKP->can('units')->() };
    return $row->unit if $row;
    my $p    = { text => $text, pos => 0, depth => 0 };
    my $unit = _expr($p);
    _skip_ws($p);
    return $p->{pos} < length $text
        ? _syntax( $p->{pos}, 'unexpected byte after the expression' )
        : $unit;
}

sub convert_text {
    my ( $value, $from, $to, $type ) = @_;
    $value = unpack( 'f', pack( 'f', $value ) ) if defined $type && $type eq 'f32';
    if ( $value != $value || abs($value) == $INF ) {
        "${ERR}::InvalidInput"->new( name => 'value', reason => 'must be finite' )->throw;
    }
    my $a = parse_unit($from);
    return Math::RiceMath::UnitsGlue::Convert::convert( $value, $a, parse_unit($to), $type );
}
1;
__END__

=head1 NAME

Math::RiceMath::UnitsGlue::Parse - parse unit text and convert a value between two unit texts

=head1 SYNOPSIS

    my $force = Math::RiceMath::UnitsGlue::Parse::parse_unit('kg*m/s^2');

=head1 DESCRIPTION

A port of the Rust module C<parse>. C<parse_unit(text)> reads products,
quotients, powers (exponent at most 99) and at most 8 open parentheses.
Positions are byte offsets. It throws C<Syntax>, C<UnknownUnit>,
C<PrefixNotAllowed>, C<AffineInCompound> or C<NoValue>.
C<convert_text(value, from, to, type)> throws C<InvalidInput> for NaN or
infinity, then converts in the type C<f64> (default) or C<f32>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
