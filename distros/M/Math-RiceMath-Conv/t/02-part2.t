#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;
use autodie;
use Test2::V0;

# The expected bits are the rows of the fixture replay that the gate makes from the Rust
# core (the file named by RICEMATH_CONV_RESULTS). No value is typed in this test.
my $results = $ENV{RICEMATH_CONV_RESULTS};
skip_all 'RICEMATH_CONV_RESULTS is not set' if !defined $results || !-f $results;
skip_all 'FFI::Platypus is not installed'   if !eval { require FFI::Platypus; 1 };

require Math::RiceMath::Conv;
require Math::RiceMath::Conv::FFI;

my @FUNC = (
    [ mode     => output_len            => qw(nx nk mode) ],
    [ mode     => fft_len               => qw(nx nk) ],
    [ mode     => fft_scratch_len       => qw(nx nk) ],
    [ mode     => oa_block_len          => qw(nx nk) ],
    [ mode     => oa_scratch_len        => qw(nx nk) ],
    [ mode     => stream_scratch_len    => qw(nk block) ],
    [ mode     => wiener_scratch_len    => qw(ny) ],
    [ circular => circular_convolve     => qw(x k out) ],
    [ circular => circular_correlate    => qw(x k out) ],
    [ circular => circular_convolve_2d  => qw(x rows k k_rows out) ],
    [ circular => circular_correlate_2d => qw(x rows k k_rows out) ],
    [ direct   => convolve              => qw(x k mode out) ],
    [ direct   => correlate             => qw(x k mode out) ],
    [ fftconv  => fftconvolve           => qw(x k mode out scratch) ],
    [ fftconv  => fftcorrelate          => qw(x k mode out scratch) ],
);
my @CLASS = qw(Ok InvalidInput NoValue NullPointer Panic UnknownError);

sub doubles {
    my ($text) = @_;
    return $text eq q{-} ? () : map { unpack 'd>', pack 'H16', $_ } split /,/x, $text;
}
my %rows;
## no critic (InputOutput::RequireBriefOpen) -- Stream generated rows without retaining the entire input.
open my $fh, '<', $results;
while ( my $line = <$fh> ) {
    chomp $line;
    my ( $tag, $type, $name, $case, $args, $out, $status, $field ) = split /\t/x, $line;
    next if $tag ne 'R';
    push @{ $rows{"$type $name"} },
        {
        args   => [ doubles($args) ],
        out    => [ doubles($out) ],
        status => $status,
        field  => $field
        };
}
close $fh;

sub row_args {
    my ( $f,    $suffix, $row, $size ) = @_;
    my ( undef, $name,   @names ) = @{$f};
    my ( %arg,  @v );
    @v = @{ $row->{args} };
    if ( $names[-1] =~ /\A(?:out|scratch)\z/x ) {
        $arg{rows}   = int shift @v if $name =~ /_2d\z/x;
        $arg{k_rows} = int shift @v if $name =~ /_2d\z/x;
        $arg{mode}   = int shift @v if grep { $_ eq 'mode' } @names;
        $arg{x}      = [ splice @v, 0, int shift @v ];
        $arg{k}      = [@v];
        $arg{out}    = [ (0) x $size ];
        my $n = Math::RiceMath::Conv->can( 'fft_scratch_len' . $suffix );
        $arg{scratch} = [ (0) x $n->( scalar @{ $arg{x} }, scalar @{ $arg{k} } ) ];
    }
    else {
        @arg{@names} = map {int} @v;
    }
    return [ @arg{@names} ];
}

sub bits {
    my ( $suffix, @v ) = @_;
    return [ map { unpack 'H*', pack( $suffix ? 'f' : 'd>', $_ ) } @v ];
}
for my $f (@FUNC) {
    my ( $module, $name, @names ) = @{$f};
    for my $suffix ( q{}, '_f32' ) {
        my $source = $module eq 'mode' || !$suffix ? 'f64' : 'f32';
        my @good   = grep { $_->{status} == 0 } @{ $rows{"$source $name"} // [] };
        subtest "Given two valid inputs, when $name$suffix runs, then it returns the Rust bits" =>
            sub {
            ok @good >= 2, 'the fixture replay has two valid rows';
            for my $row ( @good[ 0, 1 ] ) {
                my $in    = row_args( $f, $suffix, $row, scalar @{ $row->{out} } );
                my $count = Math::RiceMath::Conv->can( $name . $suffix )->( @{$in} );
                my @got
                    = $names[-1] =~ /\A(?:out|scratch)\z/x
                    ? @{ $in->[ $names[-1] eq 'out' ? -1 : -2 ] }
                    : ($count);
                is bits( $suffix, @got ), bits( $suffix, @{ $row->{out} } ), 'bits';
            }
            };
    }
}

sub c_field_position {
    my ( $module, $field ) = @_;
    $field = 'k' if $module ne 'mode' && $field eq 'nk';
    my %position = $module eq 'mode' ? ( nx => 0, nk => 1, ny => 0 ) : ( x => 0, k => 2 );
    return ( $field, $position{$field} );
}
subtest 'Given a short output, when convolve runs, then only present detail numbers are set' =>
    sub {
    my $error = dies { Math::RiceMath::Conv::convolve( [1], [1], 0, [] ) };
    isa_ok $error, ['Math::RiceMath::Conv::Error::InvalidInput'];
    is $error->field, 'out', 'output field';
    is [ map { $error->$_ } qw(expected found index expected_value found_value) ],
        [ (undef) x 5 ], 'absent detail numbers';
    like $error->reason, qr/\A[^\0]+\z/x, 'C reason is present and ends at the terminator';
    };
for my $module (qw(mode circular direct fftconv)) {
    subtest "Given an invalid input of $module, when it runs, then it throws the C detail" => sub {
        ## no critic (BuiltinFunctions::ProhibitComplexMappings) -- Pair each error row with its function.
        my @bad = map {
            my $f = $_;
            map { [ $f, $_ ] }
                grep { $_->{status} > 0 && ( $_->{status} & 0xFF ) < @CLASS && $_->{field} ne q{-} }
                @{ $rows{"f64 $f->[1]"} // [] };
        } grep { $_->[0] eq $module } @FUNC;
        ok @bad, 'the fixture replay has an error row';
        my ( $f, $row ) = @{ $bad[0] };
        my $in    = row_args( $f, q{}, $row, 64 );
        my $error = dies { Math::RiceMath::Conv->can( $f->[1] )->( @{$in} ) };
        my $kind  = $row->{status} & 0xFF;
        isa_ok $error, ["Math::RiceMath::Conv::Error::$CLASS[$kind]"], 'class';
        my ( $field, $position ) = c_field_position( $module, $row->{field} );
        is $error->status,   $kind + 256 * ( $position + 1 ), 'status';
        is $error->kind,     $kind,                           'kind';
        is $error->field,    $field,                          'field';
        is $error->position, $position,                       'position';
    };
}
subtest 'Given a missing library, when looked up, then LibraryNotFound names the fix' => sub {
    local $ENV{RICEMATH_CONV_LIB} = '/nonexistent/libricemath_conv_capi.so';
    my $error = dies { Math::RiceMath::Conv::FFI::library_path() };
    isa_ok $error, ['Math::RiceMath::Conv::Error::LibraryNotFound'];
    like "$error", qr{/nonexistent/libricemath_conv_capi[.]so}x,      'names the variable path';
    like "$error", qr{RICEMATH_CONV_LIB}x,                            'names the variable';
    like "$error", qr{github[.]com/ricemath/ricemath-conv/releases}x, 'names the releases URL';
};
subtest 'Given the export list, when read, then every name has POD' => sub {
    my $text  = do { local ( @ARGV, $/ ) = $INC{'Math/RiceMath/Conv.pm'}; <> };
    my @names = @Math::RiceMath::Conv::EXPORT_OK;
    is scalar @names, 62, 'sixty-two exported names';
    like $text, qr/^=item\s+.*\b\Q$_\E\(/mx, "POD for $_" for map {s/_f32\z//xr} @names;
    like $text, qr/^=head1\s+ERRORS$/mx,     'POD for ERRORS';
};

done_testing;
