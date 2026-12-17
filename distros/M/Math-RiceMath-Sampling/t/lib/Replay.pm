package Replay;

use 5.020;
use strict;
use warnings;
use autodie qw(open close);

our $VERSION = 'v0.1.2';

# Input tags: b = integer bits, n = numeric integer, f = float, r = random words;
# uppercase tags are length-prefixed lists (O: an output buffer of that length).
# Output tag b keeps the raw integer bits; f and n are encoded as binary64 bits.
# Each entry: the stream name => the input layout and the output layout.
my %FUNCTIONS = (
    standard_normal          => [ 'rng:r',                             'result:f' ],
    normal                   => [ 'mean:f standard_deviation:f rng:r', 'result:f' ],
    normal_tail              => [ 'a:f rng:r',                         'result:f' ],
    exponential              => [ 'rate:f rng:r',                      'result:f' ],
    weibull                  => [ 'shape:f scale:f rng:r',             'result:f' ],
    gumbel                   => [ 'location:f scale:f rng:r',          'result:f' ],
    logistic                 => [ 'location:f scale:f rng:r',          'result:f' ],
    cauchy                   => [ 'location:f scale:f rng:r',          'result:f' ],
    pareto                   => [ 'shape:f scale:f rng:r',             'result:f' ],
    gamma                    => [ 'shape:f scale:f rng:r',             'result:f' ],
    beta                     => [ 'a:f b:f rng:r',                     'result:f' ],
    chi_squared              => [ 'degrees_of_freedom:f rng:r',        'result:f' ],
    student_t                => [ 'degrees_of_freedom:f rng:r',        'result:f' ],
    uniform_fine             => [ 'rng:r',                             'result:f' ],
    uniform_open             => [ 'bits:b',                            'result:f' ],
    bernoulli                => [ 'p:f rng:r',                         'result:n' ],
    geometric                => [ 'p:f rng:r',                         'result:b' ],
    bernoulli_ratio          => [ 'numerator:b denominator:b rng:r',   'result:n' ],
    uniform_below            => [ 'n:b rng:r',                         'result:b' ],
    shuffle                  => [ 'items:B rng:r',                     'items:b' ],
    choose_sorted            => [ 'n:b out:O rng:r',                   'out:b' ],
    reservoir_offer          => [ 'items:B seen:b item:b rng:r',       'items:b seen:b' ],
    weighted_reservoir_offer =>
        [ 'items:B keys:F len:n item:b weight:f rng:r', 'items:b keys:f len:n' ],
    alias_build  => [ q{},                                 'result:b threshold:b alias:n work:n' ],
    alias_sample => [ 'threshold:B alias:N total:b rng:r', 'result:n' ],
    stratified   => [ 'out:O rng:r',                       'out:f' ],
    latin_hypercube          => [ 'n:n out:O rng:r', 'out:f' ],
    alias_weights_from_float => [ q{},               'result:n scaled:b' ],
    alias_build_float        => [ q{},             'result:b scaled:b threshold:b alias:n work:n' ],
    poisson                  => [ 'mean:f rng:r',  'result:b' ],
    binomial                 => [ 'n:b p:f rng:r', 'result:b' ],
    hypergeometric           => [ 'population:b successes:b draws:b rng:r', 'result:b' ],
    multinomial              => [ 'n:b weights:F out:O rng:r',              'out:b' ],
    dirichlet                => [ 'alpha:F rng:r',                          'out:f' ],
    fisher_f                 => [ 'd1:f d2:f rng:r',                        'result:f' ],
    normal_truncated         => [ 'lower:f upper:f rng:r',                  'result:f' ],
    normal_between           => [ 'mean:f std_dev:f lower:f upper:f rng:r', 'result:f' ],
    cholesky_lower           => [ 'covariance:F n:n',                       'lower:f' ],
    multivariate_normal      => [ 'mean:F lower:F out:O rng:r',             'out:f' ],
    unit_sphere              => [ 'out:O rng:r',                            'out:f' ],
    unit_ball                => [ 'out:O rng:r',                            'out:f' ],
    latin_hypercube_centered => [ 'n:n out:O rng:r',                        'out:f' ],
    jittered_grid            => [ 'k:n d:n rng:r',                          'out:f' ],
    reservoir_skip_start     => [ 'k:b rng:r',                              'result:f' ],
    reservoir_skip_next      => [ 'k:b w:f rng:r',                          'w:f result:b' ],
);

sub function_names { my @names = sort keys %FUNCTIONS; return @names }

# Bit helpers: a 16 digit hex word, a binary64 value and a binary32 value.
sub word_of     { return unpack 'Q>', pack 'H16', $_[0] }    ## no critic (Subroutines::RequireArgUnpacking) -- decode full-width words without hex portability warnings
sub number      { return unpack 'd<', pack 'Q<',  $_[0] }    ## no critic (Subroutines::RequireArgUnpacking) -- single-value decoding helper
sub bits_of     { return unpack 'Q<', pack 'd<',  $_[0] }    ## no critic (Subroutines::RequireArgUnpacking) -- single-value encoding helper
sub single_bits { return unpack 'L<', pack 'f<',  $_[0] }    ## no critic (Subroutines::RequireArgUnpacking) -- single-value encoding helper

sub _list {
    my ($text) = @_;
    return $text eq q{-} ? () : map { word_of($_) } split /,/msx, $text;
}

# One R line: R <type> <function> <case> <arguments> <results> <status> <field>.
sub decode_line {
    my ($line) = @_;
    my ( $tag, $precision, $name, $case, $args, $results, $status, $field ) = split q{ }, $line;
    die "not an R line: $line\n"          if ( $tag // q{} ) ne 'R' || !defined $field;
    die "unknown precision: $precision\n" if $precision !~ /\Af(?:32|64)\z/msx;
    return {
        precision => $precision,
        name      => $name,
        case      => $case,
        arguments => [ _list($args) ],
        results   => [ _list($results) ],
        status    => $status + 0,
        field     => $field eq q{-} ? q{} : $field,
    };
}

# Reads the reference stream of the Rust core; the variable must name it. Returns the rows and END.
sub load_rows {
    my $path = $ENV{RICEMATH_SAMPLING_RESULTS};
    die "RICEMATH_SAMPLING_RESULTS must name the native fixture_results.tsv\n"
        if !defined $path || $path eq q{};
    open my $source, '<', $path;
    my @lines = <$source>;
    close $source;
    chomp @lines;
    die "empty fixture stream\n" if !@lines;
    my ($count) = $lines[-1] =~ /\AEND\s+(\d+)\z/msx;
    die "missing END count\n" if !defined $count;
    pop @lines;
    return [ map { decode_line($_) } @lines ], $count;
}

# Fresh Perl arguments and buffers for one row.
sub parameters {
    my ($row) = @_;
    my @raw = @{ $row->{arguments} };
    my ( $cursor, %p ) = (0);
    for my $token ( split q{ }, $FUNCTIONS{ $row->{name} }[0] ) {
        my ( $key, $kind ) = split /:/msx, $token;
        if ( $kind eq 'r' ) { $p{$key} = [ @raw[ $cursor .. $#raw ] ]; next }
        if ( $kind =~ /\A[BFNO]\z/msx ) {
            my $count = int number( $raw[ $cursor++ ] );
            my @items = $kind eq 'O' ? (0) x $count : @raw[ $cursor .. $cursor + $count - 1 ];
            $cursor += $count if $kind ne 'O';
            $p{$key} = [
                  $kind eq 'F' ? ( map { number($_) } @items )
                : $kind eq 'N' ? ( map { int number($_) } @items )
                :                @items
            ];
            next;
        }
        my $value = $raw[ $cursor++ ];
        $value   = $kind eq 'n' ? int number($value) : $kind eq 'f' ? number($value) : $value;
        $p{$key} = $key =~ /\A(?:seen|len|w)\z/msx ? \$value : $value;
    }
    _buffers( $row, \%p, $cursor );
    return \%p;
}

# Work buffers whose sizes follow from other arguments.
sub _buffers {
    my ( $row, $p, $cursor ) = @_;
    my ( $name, @raw ) = ( $row->{name}, @{ $row->{arguments} } );
    if ( $name =~ /\Aalias_/msx && $name ne 'alias_sample' ) {
        $p->{weights} = [ $name eq 'alias_build' ? @raw : map { number($_) } @raw ];
        for my $key (qw(scaled threshold alias work)) {
            $p->{$key} = [ (0) x @raw ] if $FUNCTIONS{$name}[1] =~ /\b$key:/msx;
        }
    }
    if ( $name eq 'cholesky_lower' ) {
        my $size = $cursor < @raw ? int number( $raw[$cursor] ) : $p->{n}**2;
        $p->{lower} = [ (0) x $size ];
    }
    $p->{out}  = [ (0) x @{ $p->{alpha} } ]                  if $name eq 'dirichlet';
    $p->{out}  = [ (0) x int( $p->{k}**$p->{d} * $p->{d} ) ] if $name eq 'jittered_grid';
    $p->{perm} = [ (0) x $p->{n} ]                           if $name =~ /\Alatin_hypercube/msx;
    return;
}

# All observable outputs in the stream's slot convention.
sub result_bits {
    my ( $row, $p, $result ) = @_;
    my @bits;
    for my $token ( split q{ }, $FUNCTIONS{ $row->{name} }[1] ) {
        my ( $key, $kind ) = split /:/msx, $token;
        my $value = $key eq 'result' ? $result : $p->{$key};
        for my $item (
            ref $value eq 'ARRAY' ? @{$value} : ref $value eq 'SCALAR' ? ${$value} : $value )
        {
            push @bits, $kind eq 'b' ? $item : bits_of($item);
        }
    }
    return @bits;
}

# The status of the stream already holds the C argument position.
sub expected_status { return $_[0]->{status} }    ## no critic (Subroutines::RequireArgUnpacking) -- one-field accessor

# Replays one row; returns undef when status, bits and detail field agree, else a diagnostic.
sub compare {
    my ($row) = @_;
    require Math::RiceMath::Sampling;
    my $name = $row->{name} . ( $row->{precision} eq 'f32' ? '_f32' : q{} );
    my $sub  = Math::RiceMath::Sampling->can($name) or return "$name: no public sub";
    my $p    = parameters($row);
    my @args = map { $p->{$_} } split q{ }, $Math::RiceMath::Sampling::ARGUMENTS{ $row->{name} };
    my @result;
    my @actual;

    if ( eval { @result = $sub->(@args); 1 } ) {
        @actual = ( 0, join( q{,}, result_bits( $row, $p, \@result ) ), q{} );
    }
    elsif ( ref $@ && $@->isa('Math::RiceMath::Sampling::Error') ) {
        @actual = ( $@->status, q{}, $@->field // q{} );
    }
    else { return "$row->{precision} $row->{name} $row->{case}: unexpected die: $@" }
    my @wanted = ( expected_status($row), join( q{,}, @{ $row->{results} } ), $row->{field} );
    return if join( q{ }, @actual ) eq join q{ }, @wanted;
    return "$row->{precision} $row->{name} $row->{case}: got (@actual); expected (@wanted)";
}

1;

__END__

=head1 NAME

Replay - replay of the fixture stream of the Rust core through Math::RiceMath::Sampling

=head1 DESCRIPTION

Test helper. C<load_rows> reads the file named by C<RICEMATH_SAMPLING_RESULTS>;
C<compare> calls the public sub of one row and returns a diagnostic or undef.

=cut
