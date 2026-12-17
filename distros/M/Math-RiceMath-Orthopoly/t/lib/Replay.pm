package Replay;

use strict;
use warnings;
use Carp                           qw(croak);
use Exporter                       qw(import);
use Scalar::Util                   qw(blessed);
use Math::RiceMath::Orthopoly      ();
use Math::RiceMath::Orthopoly::FFI ();

our @EXPORT_OK = qw(results_path read_results replay_call public_names);

my %width = (
    f64 => { digits => 16, word => 'Q<', real => 'd<', nan => '7ff8000000000000', suffix => q{} },
    f32 => { digits => 8,  word => 'L<', real => 'f<', nan => '7fc00000', suffix => '_f32' },
);
my %family_code = (
    legendre    => 0,
    chebyshev_t => 1,
    chebyshev_u => 2,
    hermite_h   => 3,
    hermite_he  => 4,
    laguerre    => 5,
    gegenbauer  => 6,
    jacobi      => 7
);

# The family queries are in the C library but not in the Perl dist: bind them here.
my @family_names = qw(family_check family_support family_is_symmetric);
my %family_types = (
    family_check        => sub { return ( 'sint32', $_[0], $_[0], 'detail*' ) },
    family_support      => sub { return ( 'sint32', $_[0], $_[0], "$_[0]*", "$_[0]*" ) },
    family_is_symmetric => sub { return ( 'sint32', $_[0], $_[0], 'sint32*' ) },
);
my $ffi;

sub results_path {
    my $path = $ENV{RICEMATH_ORTHOPOLY_RESULTS};
    if ( !defined $path || $path eq q{} ) {
        croak 'RICEMATH_ORTHOPOLY_RESULTS is not set; it names the fixture results file';
    }
    croak "RICEMATH_ORTHOPOLY_RESULTS names a missing file: $path" if !-f $path;
    return $path;
}

sub decode {
    my ( $type, $hex ) = @_;
    my $w = $width{$type};
    $hex = $w->{nan} if $hex eq 'nan';
    no warnings 'portable';    ## no critic (TestingAndDebugging::ProhibitNoWarnings) -- 64-bit words.
    return unpack $w->{real}, pack $w->{word}, hex $hex;
}

sub encode {
    my ( $type, $value ) = @_;
    return 'nan' if $value != $value;
    my $w = $width{$type};
    return sprintf '%0*x', $w->{digits}, unpack $w->{word}, pack $w->{real}, $value;
}

sub scalar_out {
    my ( $type, $value ) = @_;
    return 'x' . encode( $type, $value );
}

sub array_out {
    my ( $type, $array ) = @_;
    return 'a' . join q{,}, map { encode( $type, $_ ) } @{$array};
}

sub parse_arg {
    my ( $type, $token ) = @_;
    my ( $tag,  $text )  = ( substr( $token, 0, 1 ), substr $token, 1 );
    return 0 + $text                                           if $tag eq 'i';
    return decode( $type, $text )                              if $tag eq 'x';
    return [ map { decode( $type, $_ ) } split /,/xms, $text ] if $tag eq 'a';
    if ( $tag eq 'F' ) {
        my ( $name, @param ) = split /:/xms, $text;
        return [ $name, map { decode( $type, $_ ) } @param ];
    }
    return croak "unknown argument token $token";
}

sub zeros {
    my ($count) = @_;
    return [ (0) x $count ];
}

# Each plan maps the parsed transcript arguments to the Perl arguments and a renderer.
my %plan = (
    scalar => sub {
        my ( $type, undef, $args ) = @_;
        return ( $args, sub { return scalar_out( $type, $_[0] ) } );
    },
    pair => sub {
        my ( $type, undef, $args ) = @_;
        return (
            $args,
            sub {
                my ($r) = @_;
                my @keys = exists $r->{alpha} ? qw(alpha beta) : qw(value derivative);
                return join q{ }, map { scalar_out( $type, $r->{$_} ) } @keys;
            }
        );
    },
    all => sub {
        my ( $type, undef, $args ) = @_;
        my @list = @{$args};
        my $out  = zeros( pop @list );
        return ( [ @list, $out ], sub { return array_out( $type, $out ) } );
    },
    table => sub {
        my ( $type, undef, $args ) = @_;
        my @list = @{$args};
        my $len  = pop @list;
        my ( $alpha, $beta ) = ( zeros($len), zeros($len) );
        return ( [ @list, $alpha, $beta ],
            sub { return join q{ }, array_out( $type, $alpha ), array_out( $type, $beta ) } );
    },
    rule => sub {
        my ( $type, $name, $args ) = @_;
        my @list = @{$args};
        my $n    = pop @list;
        my @out  = ( zeros($n), zeros($n) );
        my @work
            = $name =~ /\Agauss_(?:legendre|\w+_legendre|chebyshev_[tu])\z/xms ? () : zeros($n);
        return (
            [ @list, @out, @work ],
            sub {
                return join q{ }, map { array_out( $type, $_ ) } @out;
            }
        );
    },
    from_recurrence => sub {
        my ( $type, undef, $args ) = @_;
        my $n   = @{ $args->[0] };
        my @out = ( zeros($n), zeros($n) );
        return (
            [ @{$args}, @out, zeros($n) ],
            sub {
                return join q{ }, map { array_out( $type, $_ ) } @out;
            }
        );
    },
    discrete => sub {
        my ( $type, undef, $args ) = @_;
        my @list = @{$args};
        my $n    = pop @list;
        my @out  = ( zeros($n), zeros($n) );
        return (
            [ @list, @out, zeros( 2 * $n ) ],
            sub {
                return join q{ }, map { array_out( $type, $_ ) } @out;
            }
        );
    },
);

sub kind_of {
    my ($name) = @_;
    return
          $name =~ /\Afamily_/xms                 ? 'family'
        : $name =~ /_with_derivative\z/xms        ? 'pair'
        : $name eq 'recurrence_coefficients'      ? 'pair'
        : $name =~ /_all\z/xms                    ? 'all'
        : $name eq 'recurrence_table'             ? 'table'
        : $name eq 'gauss_from_recurrence'        ? 'from_recurrence'
        : $name =~ /\A(?:stieltjes|lanczos)\z/xms ? 'discrete'
        : $name =~ /\Agauss_/xms                  ? 'rule'
        :                                           'scalar';
}

sub family_call {
    my ( $type, $name, $args ) = @_;
    my $real = $type eq 'f32' ? 'float' : 'double';
    $ffi //= Math::RiceMath::Orthopoly::FFI::load();
    my $function = $ffi->function( "rm_orthopoly_$name$width{$type}{suffix}",
        [ $family_types{$name}->($real) ] => 'sint32' );
    my ( $family, $param_a, $param_b ) = @{ $args->[0] };
    my @head = ( $family_code{$family} // -1, $param_a // 0, $param_b // 0 );
    if ( $name eq 'family_check' ) {
        my $status = $function->call( @head, Math::RiceMath::Orthopoly::FFI::Detail->new );
        return ( $status, $status ? q{-} : q{} );
    }
    my ( $one, $two ) = ( 0, 0 );
    if ( $name eq 'family_support' ) {
        my $status = $function->call( @head, \$one, \$two );
        return (
            $status,
            $status ? q{-} : join q{ },
            scalar_out( $type, $one ),
            scalar_out( $type, $two )
        );
    }
    $one = -1;
    my $status = $function->call( @head, \$one );
    return ( $status, $status ? q{-} : "i$one" );
}

sub detail_problems {
    my ($error) = @_;
    my $status  = $error->status;
    my %need    = (
        1 => [qw(field reason)],
        2 => [qw(field max)],
        3 => [qw(field found expected)],
        4 => [qw(field)],
        5 => [qw(reason)],
    );
    return map {"status $status lacks detail $_"}
        grep { !defined $error->$_ } @{ $need{$status} // [] };
}

# Returns the status, the output text and a list of problems with the error detail fields.
sub replay_call {
    my ($call) = @_;
    my ( $type, $name ) = @{$call}{qw(type routine)};
    my @args = map { parse_arg( $type, $_ ) } split /[ ]/xms, $call->{args};
    my $kind = kind_of($name);
    return family_call( $type, $name, \@args ) if $kind eq 'family';
    my ( $list, $render ) = $plan{$kind}->( $type, $name, \@args );
    my $public = Math::RiceMath::Orthopoly->can( $name . $width{$type}{suffix} )
        or croak "no public sub for $name";
    my $result;

    if ( !eval { $result = $public->( @{$list} ); 1 } ) {
        my $error = $@;
        croak $error if !blessed $error || !$error->isa('Math::RiceMath::Orthopoly::Error');
        return ( $error->status, q{-}, detail_problems($error) );
    }
    return ( 0, $render->($result) );
}

# The routine names that a results file must hold for one precision.
sub public_names {
    my ($type) = @_;
    my $suffix = $width{$type}{suffix};
    my @names  = map {s/\Q$suffix\E\z//xmsr}
        grep { ( /_f32\z/xms ? '_f32' : q{} ) eq $suffix } @Math::RiceMath::Orthopoly::EXPORT_OK;
    my @sorted = sort @names, @family_names;
    return @sorted;
}

sub read_results {
    my ($path) = @_;
    open my $fh, '<', $path or croak "cannot read $path: $!";
    my @lines = <$fh>;
    close $fh or croak "cannot close $path: $!";
    my ( @calls, $end, $number );
    for my $line (@lines) {
        $number++;
        chomp $line;
        croak "line $number: data after END" if defined $end;
        my @field = split /\t/xms, $line, -1;
        if ( $field[0] eq 'END' ) {
            croak "line $number: malformed END" if @field != 2 || $field[1] !~ /\A\d+\z/xms;
            $end = $field[1];
            next;
        }
        if ( @field != 6 || $field[0] ne 'CALL' || !$width{ $field[1] } ) {
            croak "line $number: malformed CALL";
        }
        push @calls, { line => $number };
        @{ $calls[-1] }{qw(type routine args status output)} = @field[ 1 .. 5 ];
    }
    croak "missing END line in $path" if !defined $end;
    return ( \@calls, $end );
}

1;

__END__

=head1 NAME

Replay - fixture transcript helpers for the Perl binding tests

=head1 DESCRIPTION

C<results_path> requires C<RICEMATH_ORTHOPOLY_RESULTS> to name an existing
Rust core results file. C<read_results> reads its tab-separated C<CALL> records
and final C<END> count, rejecting malformed records and data after C<END>.

C<replay_call> decodes integer, float, array and family arguments, invokes the
binding, and returns the status, bit-encoded output and error detail problems.
The float codecs preserve f32 and f64 bits and normalize NaNs to the transcript
token. C<public_names> lists the routines required for each precision.

=head1 LICENSE

MIT OR Apache-2.0

=cut
