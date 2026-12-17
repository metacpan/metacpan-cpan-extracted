package Math::RiceMath::Cgt::Octal;

use strict;
use warnings;

use Exporter qw(import);

use Math::RiceMath::Cgt::Error;

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(octal_grundy octal_period hex_grundy);

my $LIMIT = 8192;    # the mex bit set holds the values 0 .. 8191

sub _bad_code {
    my ($reason) = @_;
    return Math::RiceMath::Cgt::Error::InvalidInput->throw( name => 'code', reason => $reason );
}

# Returns the move digits of an octal code, or throws before any output changes.
sub _parse_octal {
    my ($code) = @_;
    my $text;
    if ( defined $code && $code =~ m{\A 0 [.] (.*) \z}xms ) {
        $text = $1;
    }
    else {
        _bad_code('expected prefix 0.');
    }
    $text =~ m{\A [0-7]{0,31} [1-7] \z}xms
        or _bad_code('expected 1 to 32 octal digits ending nonzero');
    return [ split m{}xms, $text ];
}

sub _parse_hex {
    my ($code) = @_;
    my ( $head, $text );
    if ( defined $code && $code =~ m{\A ([^.]*) [.] (.*) \z}xms ) {
        ( $head, $text ) = ( $1, $2 );
    }
    else {
        _bad_code('expected hexadecimal code d0.digits');
    }
    my %initial = ( 0 => 0, 4 => 4, 8 => 8, c => 12 );
    exists $initial{$head} or _bad_code('expected initial digit 0, 4, 8 or c');
    my $ok = $text =~ m{\A [0-9a-f]{1,32} \z}xms
        && ( $text !~ m{0 \z}xms || ( $text eq '0' && $head ne '0' ) );
    $ok or _bad_code('expected 1 to 32 hexadecimal digits ending nonzero');
    return ( $initial{$head}, [ map {hex} split m{}xms, $text ] );
}

sub _no_value {
    return Math::RiceMath::Cgt::Error::NoValue->throw(
        reason => 'the Grundy value is at least 8192' );
}

# Marks the moves that leave two or three nonempty heaps, each smaller than the source.
sub _mark_splits {
    my ( $out, $n, $digit, $seen ) = @_;
    if ( $digit & 4 ) {
        $seen->{ $out->[$_] ^ $out->[ $n - $_ ] } = 1 for 1 .. int( $n / 2 );
    }
    if ( $digit & 8 ) {
        for my $a ( 1 .. int( $n / 3 ) ) {
            $seen->{ $out->[$a] ^ $out->[$_] ^ $out->[ $n - $a - $_ ] } = 1
                for $a .. int( ( $n - $a ) / 2 );
        }
    }
    return;
}

# The mex recursion, using only the smaller heaps that are already computed.
sub _fill {
    my ( $initial, $digits, $out ) = @_;
    for my $n ( 0 .. $#{$out} ) {
        my %seen;
        _mark_splits( $out, $n, $initial, \%seen );
        for my $index ( 0 .. ( $n < @{$digits} ? $n : scalar @{$digits} ) - 1 ) {
            my ( $digit, $rest ) = ( $digits->[$index], $n - ( $index + 1 ) );
            $seen{0}               = 1 if ( $digit & 1 ) && $rest == 0;
            $seen{ $out->[$rest] } = 1 if ( $digit & 2 ) && $rest >= 1;
            _mark_splits( $out, $rest, $digit, \%seen );
        }
        my $mex = 0;
        $mex++ while $seen{$mex};
        $mex < $LIMIT or _no_value();
        $out->[$n] = $mex;
    }
    return;
}

sub _out {
    my ($out) = @_;
    ref $out eq 'ARRAY'
        or Math::RiceMath::Cgt::Error::InvalidInput->throw(
        name   => 'out',
        reason => 'not an array reference'
        );
    return $out;
}

sub octal_grundy {
    my ( $code, $out ) = @_;
    my $digits = _parse_octal($code);
    _fill( 0, $digits, _out($out) );
    return;
}

sub hex_grundy {
    my ( $code,    $out )    = @_;
    my ( $initial, $digits ) = _parse_hex($code);
    _fill( $initial, $digits, _out($out) );
    return;
}

# The first index from which out[n + period] equals out[n] to the end.
sub _start {
    my ( $out, $period ) = @_;
    for my $i ( reverse 0 .. $#{$out} - $period ) {
        return $i + 1 if $out->[$i] != $out->[ $i + $period ];
    }
    return 0;
}

sub octal_period {
    my ( $code, $out ) = @_;
    my $digits = _parse_octal($code);
    _fill( 0, $digits, _out($out) );
    for my $period ( 1 .. $#{$out} ) {
        my $start = _start( $out, $period );
        return [ $start, $period ] if 2 * $start + $period + @{$digits} <= @{$out};
    }
    return;
}

1;

__END__

=head1 NAME

Math::RiceMath::Cgt::Octal - Grundy values and periods of octal and hexadecimal games

=head1 SYNOPSIS

    use Math::RiceMath::Cgt::Octal qw(octal_grundy);
    my @out = (0) x 4;
    octal_grundy( '0.3', \@out );    # 0, 1, 0, 1

=head1 DESCRIPTION

Port of the Rust module C<octal>. The code is text. The output is an array
reference; its length is the number of heap sizes and its elements are
replaced in place. A bad code throws C<Math::RiceMath::Cgt::Error::InvalidInput>
named C<code>, before the output changes. A Grundy value of 8192 or more throws
C<Math::RiceMath::Cgt::Error::NoValue>.

=head1 FUNCTIONS

=head2 octal_grundy( $code, $out )

Fills C<$out> with the Grundy values of an octal game, such as C<0.77>.

=head2 octal_period( $code, $out )

Fills C<$out> as C<octal_grundy>, then returns the certified C<[ start, period ]>
or the empty list when the buffer holds no certificate.

=head2 hex_grundy( $code, $out )

Fills C<$out> for a hexadecimal game, such as C<4.77>.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

Licensed under MIT OR Apache-2.0, at your option.

=cut
