package Math::RiceMath::FiniteMath::Matrix;
use strict;
use warnings;
use Math::BigInt                      ();
use Math::RiceMath::FiniteMath::Input qw(check_dim check_len check_values check_count value);
use Exporter 'import';
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(add multiply power);

sub matrix_length {
    my ( $name, $rows, $cols, $extra ) = @_;
    my $size = Math::BigInt->new($rows)->bmul($cols)->badd( $extra || 0 );
    Math::RiceMath::FiniteMath::Error::InvalidInput->throw(
        name   => $name,
        reason => 'dimension product exceeds usize'
    ) if $size > Math::BigInt->new(2)->bpow(64)->bdec;
    return 0 + $size->bstr;
}

sub add {
    my ( $rows, $cols, $a, $b, $out ) = @_;
    check_dim( 'rows', $rows );
    check_dim( 'cols', $cols );
    my $len = matrix_length( 'rows', $rows, $cols );
    check_len( @{$_} ) for [ 'a', $a, $len ], [ 'b', $b, $len ], [ 'out', $out, $len ];
    check_values( 'a', $a, $len );
    check_values( 'b', $b, $len );
    $out->[$_] = value( $a->[$_] + $b->[$_] ) for 0 .. $len - 1;
    return;
}

sub matrix_product {    ## no critic (Subroutines::ProhibitManyArgs) -- matches the Rust matrix signature
    my ( $m, $k, $p, $a, $b, $out ) = @_;
    for my $i ( 0 .. $m - 1 ) {
        for my $j ( 0 .. $p - 1 ) {
            my $sum = 0.0;
            for my $h ( 0 .. $k - 1 ) { $sum = $sum + $a->[ $i * $k + $h ] * $b->[ $h * $p + $j ] }
            $out->[ $i * $p + $j ] = value($sum);
        }
    }
    return;
}

sub multiply {    ## no critic (Subroutines::ProhibitManyArgs) -- matches the Rust matrix signature
    my ( $m, $k, $p, $a, $b, $out ) = @_;
    check_dim( @{$_} ) for [ 'm', $m ], [ 'k', $k ], [ 'p', $p ];
    my ( $al, $bl, $ol ) = (
        matrix_length( 'm', $m, $k ),
        matrix_length( 'k', $k, $p ),
        matrix_length( 'm', $m, $p )
    );
    check_len( @{$_} ) for [ 'a', $a, $al ], [ 'b', $b, $bl ], [ 'out', $out, $ol ];
    check_values( 'a', $a, $al );
    check_values( 'b', $b, $bl );
    return matrix_product( $m, $k, $p, $a, $b, $out );
}

sub power {
    my ( $n, $a, $e, $out, $work ) = @_;
    check_dim( 'n', $n );
    my $len = matrix_length( 'n', $n, $n );
    my $wl  = matrix_length( 'n', 2,  $len );
    check_len( @{$_} ) for [ 'a', $a, $len ], [ 'out', $out, $len ], [ 'work', $work, $wl ];
    check_values( 'a', $a, $len );
    check_count( 'e', $e, 0, 4_294_967_295 );
    @{$out} = (0) x $len;
    $out->[ $_ * $n + $_ ] = 1 for 0 .. $n - 1;
    my @base   = @{$a};
    my @buffer = (0) x $len;

    while ($e) {
        if ( $e & 1 ) { matrix_product( $n, $n, $n, $out, \@base, \@buffer ); @{$out} = @buffer }
        $e >>= 1;
        if ($e) { matrix_product( $n, $n, $n, \@base, \@base, \@buffer ); @base = @buffer }
    }
    @{$work} = ( @base, @buffer );
    return;
}
1;
__END__

=head1 NAME

Math::RiceMath::FiniteMath::Matrix - row-major matrix arithmetic

=head1 SYNOPSIS

    use Math::RiceMath::FiniteMath::Matrix ();

=head1 DESCRIPTION

Matrix addition, multiplication and integer powers. See L<Math::RiceMath::FiniteMath/FUNCTIONS> for call forms, input limits, results and examples. See L<Math::RiceMath::FiniteMath/ERRORS> for error classes, fields and methods.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
