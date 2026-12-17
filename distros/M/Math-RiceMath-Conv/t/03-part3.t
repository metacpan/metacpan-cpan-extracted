#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;
use autodie;
use Test2::V0;

my $results = $ENV{RICEMATH_CONV_RESULTS};
skip_all 'RICEMATH_CONV_RESULTS is not set' if !defined $results || !-f $results;
skip_all 'FFI::Platypus is not installed'   if !eval { require FFI::Platypus; 1 };
require Math::RiceMath::Conv;

my @FUNC = (
    [ method_cost           => qw(method nx nk complex) ],
    [ choose_method         => qw(nx nk complex finite) ],
    [ oaconvolve            => qw(x k mode out scratch) ],
    [ oacorrelate           => qw(x k mode out scratch) ],
    [ convolve_auto         => qw(x k mode out scratch) ],
    [ correlate_auto        => qw(x k mode out scratch) ],
    [ convolve_batch        => qw(x lens k mode out scratch) ],
    [ correlate_batch       => qw(x lens k mode out scratch) ],
    [ convolve_axis         => qw(x shape axis k mode out scratch lane) ],
    [ correlate_axis        => qw(x shape axis k mode out scratch lane) ],
    [ overlap_save          => qw(x k block out scratch history) ],
    [ direct_fir            => qw(x k out history) ],
    [ wiener_deconvolve     => qw(y k snr out scratch) ],
    [ wiener_deconvolve_nsr => qw(y k nsr out scratch) ],
    [ tikhonov_gcv          => qw(y k lambda scratch) ],
    [ richardson_lucy       => qw(y k iterations out scratch) ],
);

# Expected bits come from one run of the Rust core by the gate fixture_results
# example, not from the C library or Perl binding. f32 is compared through pack 'f'.
my %rows;
## no critic (InputOutput::RequireBriefOpen) -- Stream the generated Rust replay once.
open my $fh, '<', $results;
while ( my $line = <$fh> ) {
    chomp $line;
    my ( $tag, $type, $name, $case, $args, $out, $status ) = split /\t/x, $line;
    next if $tag ne 'R' || $status != 0;
    push @{ $rows{"$type $name"} }, [ $args, $out ];
}
close $fh;

sub doubles {
    my ($text) = @_;
    return $text eq q{-} ? () : map { unpack 'd>', pack 'H16', $_ } split /,/x, $text;
}

sub bits {
    my ( $suffix, @values ) = @_;
    return [ map { unpack 'H*', pack( $suffix ? 'f' : 'd>', $_ ) } @values ];
}

sub inputs {
    my ( $name, $text, $size ) = @_;
    my @v   = doubles($text);
    my %arg = ( out => [ (0) x $size ], scratch => [ (0) x 4096 ], lane => [ (0) x 4096 ] );
    return { method => $v[0], nx => $v[1], nk => $v[2], complex => $v[3] }
        if $name eq 'method_cost';
    return { nx => $v[0], nk => $v[1], complex => $v[2], finite => $v[3] }
        if $name eq 'choose_method';
    if ( $name =~ /_nsr\z/x ) {
        my $nx = int shift @v;
        my $nk = int shift @v;
        $arg{y}   = [ splice @v, 0, $nx ];
        $arg{k}   = [ splice @v, 0, $nk ];
        $arg{nsr} = [@v];
        return \%arg;
    }
    $arg{shape} = [ splice @v, 0, 2 ] if $name =~ /_axis\z/x;
    $arg{axis}  = int shift @v        if $name =~ /_axis\z/x;
    my %parameter = (
        overlap_save      => 'block',
        wiener_deconvolve => 'snr',
        tikhonov_gcv      => 'lambda',
        richardson_lucy   => 'iterations'
    );
    if ( my $p = $parameter{$name} ) { $arg{$p} = shift @v; }
    elsif ( $name ne 'direct_fir' ) { $arg{mode} = int shift @v; }
    my $nx    = int shift @v;
    my $nlens = $name =~ /_batch\z/x ? int shift @v : 0;
    $arg{ $name =~ /\A(?:wiener|tikhonov|richardson)/x ? 'y' : 'x' } = [ splice @v, 0, $nx ];
    $arg{lens}    = [ splice @v, 0, $nlens ] if $nlens;
    $arg{k}       = [@v];
    $arg{history} = [ (7) x ( @v - 1 ) ];
    return \%arg;
}

sub check_valid {
    my ( $f,    $suffix ) = @_;
    my ( $name, @names )  = @{$f};
    subtest "Given two inputs, when $name$suffix runs, then it returns Rust bits" => sub {
        my $call = Math::RiceMath::Conv->can( $name . $suffix );
        ok $call, 'function exists';
        return if !$call;
        my $source = $suffix && $name !~ /\A(?:method_cost|choose_method)\z/x ? 'f32' : 'f64';
        my %seen;
        my @good = grep { !$seen{ $_->[0] }++ } @{ $rows{"$source $name"} // [] };
        ok @good >= 2, 'two distinct valid inputs from Rust replay';
        return if @good < 2;

        my ($longer)
            = grep { scalar( doubles( $_->[0] ) ) > 20 && scalar( doubles( $_->[1] ) ) <= 128 }
            @good;
        for my $row ( $good[0], $longer // $good[1] ) {
            my @want = doubles( $row->[1] );
            my $arg  = inputs( $name, $row->[0], scalar @want );
            my $n    = $call->( @{$arg}{@names} );
            my @got  = ( grep { $_ eq 'out' } @names ) ? @{ $arg->{out} } : ($n);
            is bits( $suffix, @got ), bits( $suffix, @want ), 'exact output bits';
            is $n, $want[0], 'exact integer result'
                if $name =~ /\A(?:method_cost|choose_method)\z/x;
            is $n, scalar @want, 'written count' if grep { $_ eq 'out' } @names;
            is $arg->{history}, [ (0) x @{ $arg->{history} } ], 'one-shot history resets'
                if grep { $_ eq 'history' } @names;
        }
    };
    return;
}
for my $f (@FUNC) {
    check_valid( $f, $_ ) for q{}, '_f32';
}
my @ERROR = (
    [ method      => method_cost       => [ 9, 1, 1, 0 ]         => 'method' ],
    [ overlap_add => oaconvolve        => [ [], [1], 0, [], [] ] => 'x' ],
    [ auto        => convolve_auto     => [ [], [1], 0, [], [] ] => 'x' ],
    [ stream      => direct_fir        => [ [], [1], [], [] ]    => 'x' ],
    [ wiener      => wiener_deconvolve => [ [], [1], 1, [], [] ] => 'y' ],
);
for my $case (@ERROR) {
    my ( $module, $name, $args, $field ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        subtest "Given invalid $module input, when $name$suffix runs, then C detail is thrown" =>
            sub {
            my $call = Math::RiceMath::Conv->can( $name . $suffix );
            ok $call, 'function exists';
            return if !$call;
            my $error = dies { $call->( @{$args} ) };
            isa_ok $error, ['Math::RiceMath::Conv::Error::InvalidInput'];
            is $error->field, $field, 'C field';
            is [ $error->status, $error->kind, $error->kind_name, $error->position ],
                [ 257, 1, 'invalid_input', 0 ], 'C status and argument position';
            like $error->reason, qr/\A[^\0]+\z/x, 'C reason';
            is [ map { $error->$_ } qw(expected found index expected_value found_value) ],
                [ (undef) x 5 ], 'absent C detail numbers';
            };
    }
}
for my $suffix ( q{}, '_f32' ) {
    subtest "Given short scratch, when oaconvolve$suffix runs, then output is unchanged" => sub {
        my $out   = [ 7, 8, 9 ];
        my $call  = Math::RiceMath::Conv->can( 'oaconvolve' . $suffix );
        my $error = dies { $call->( [ 1, 2 ], [ 1, 0.5 ], 0, $out, [] ) };
        isa_ok $error, ['Math::RiceMath::Conv::Error::InvalidInput'];
        is $error->field,    'scratch',   'C scratch field';
        is $error->position, 5,           'C argument order';
        is $out,             [ 7, 8, 9 ], 'failed call preserves caller output';
    };
    subtest "Given malformed shape, when convolve_axis$suffix runs, then it rejects the shape" =>
        sub {
        my $call = Math::RiceMath::Conv->can( 'convolve_axis' . $suffix );
        like dies { $call->( [1], [1], 0, [1], 0, [0], [], [] ) },
            qr/shape\s+must\s+contain\s+two\s+dimensions/x,
            'fixed C shape requires two size_t values';
        };
}
subtest 'Given all exports, when reading POD, then each name is documented' => sub {
    my $text = do { local ( @ARGV, $/ ) = $INC{'Math/RiceMath/Conv.pm'}; <> };
    is scalar @Math::RiceMath::Conv::EXPORT_OK, 62, 'all 31 pairs';
    like $text, qr/^=item\s+.*\b\Q$_\E\(/mx, "POD for $_"
        for map {s/_f32\z//xr} @Math::RiceMath::Conv::EXPORT_OK;
};

done_testing;
